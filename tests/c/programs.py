"""C ランナーの試験に使う小さなプログラム。Windows・Linux・ブラウザー（V8）で同じものを動かす。

名前 → (コード, 確かめること)。確かめることは、結果のうち見る所だけを書く。
    error: (kind, name, 行)  行が None なら見ない。error がなければ成功のはず
    stdout / warning / leaks / stdin / times（制限時間） / message（エラー文に入る文字）
"""

HEAD = "#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n"


def main_of(body: str) -> str:
    """本体の1行目が、ファイルの5行目になる。"""
    return HEAD + "int main(void) {\n" + body + "\n    return 0;\n}\n"


OK = {
    "hello": (main_of('    printf("Hello\\n");'), {"stdout": "Hello\n"}),
    "japanese": (main_of('    printf("点数：%d\\n", 30);'), {"stdout": "点数：30\n"}),
    "stdin": (main_of('    char s[32];\n    while (fgets(s, sizeof s, stdin)) printf("%ld\\n", strtol(s, NULL, 10) * 2);'),
              {"stdin": "21\n4", "stdout": "42\n8\n"}),
    "sizes": (main_of('    printf("%zu %zu %zu %zu\\n", sizeof(int), sizeof(long), sizeof(long long), sizeof(void *));'),
              {"stdout": "4 4 8 4\n"}),
    "float": (main_of('    printf("%.2f %g %.1Lf\\n", 3.14159, 1.0 / 3, 2.5L);'), {"stdout": "3.14 0.333333 2.5\n"}),
    "math": ("#include <math.h>\n#include <stdio.h>\nint main(void) { printf(\"%.3f\\n\", sqrt(2.0)); return 0; }\n", {"stdout": "1.414\n"}),
    "no_newline": (main_of('    printf("a");'), {"stdout": "a"}),
    "main_without_return": (HEAD + "int main(void) { puts(\"x\"); }\n", {"stdout": "x\n"}),
    "exit_code": (main_of("    exit(3);"), {"exit_code": 3}),
    "unsigned_wraps": (main_of('    unsigned x = 0; x = x - 1;\n    printf("%u\\n", x);'), {"stdout": "4294967295\n"}),
    "struct_enum": (HEAD + "typedef enum { UP, DOWN } Dir;\ntypedef struct { int x, y; Dir d; } P;\nstatic P move(P p) { p.y += p.d == UP ? -1 : 1; return p; }\n"
                    "int main(void) { P p = move((P){3, 4, DOWN}); printf(\"%d %d\\n\", p.x, p.y); return 0; }\n", {"stdout": "3 5\n"}),
    "function_pointer": (HEAD + "static int by(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }\n"
                         "int main(void) { int v[] = {3, 1, 2}; qsort(v, 3, sizeof v[0], by); printf(\"%d%d%d\\n\", v[0], v[1], v[2]); return 0; }\n",
                         {"stdout": "123\n"}),
    "heap": (main_of('    int *p = malloc(3 * sizeof *p);\n    if (!p) return 1;\n    for (int i = 0; i < 3; i++) p[i] = i;\n    int *q = realloc(p, 5 * sizeof *q);\n'
                     '    if (!q) { free(p); return 1; }\n    q[4] = 9;\n    printf("%d %d\\n", q[2], q[4]);\n    free(q);\n    int *z = calloc(4, sizeof *z);\n'
                     '    if (z) printf("%d\\n", z[3]);\n    free(z);\n    free(NULL);'), {"stdout": "2 9\n0\n", "leaks": None}),
    "bytes_at_end": (main_of('    char *s = malloc(6);\n    if (!s) return 1;\n    strcpy(s, "hello");\n    s[4] = 0;\n    puts(s);\n    free(s);'), {"stdout": "hell\n"}),
    "list": (HEAD + "struct N { int v; struct N *next; };\nint main(void) {\n    struct N *top = NULL;\n    for (int i = 0; i < 2000; i++) {\n"
             "        struct N *n = malloc(sizeof *n);\n        if (!n) return 1;\n        n->v = i; n->next = top; top = n;\n    }\n    long sum = 0;\n"
             "    for (int r = 0; r < 100; r++) for (struct N *n = top; n; n = n->next) sum += n->v % 7;\n"
             "    while (top) { struct N *n = top->next; free(top); top = n; }\n    printf(\"%ld\\n\", sum);\n    return 0;\n}\n", {"stdout": "599500\n", "leaks": None}),
    "many_allocations": (main_of('    for (int i = 0; i < 300; i++) { char *p = malloc(1000000); if (!p) { puts("NULL"); return 1; } p[0] = 1; free(p); }\n    puts("ok");'),
                         {"stdout": "ok\n", "leaks": None}),
    "leak": (main_of('    int *p = malloc(40);\n    if (p) p[0] = 1;\n    puts("end");'), {"stdout": "end\n", "leaks": {"blocks": 1, "bytes": 40}, "warning": "MemoryLeak"}),
    "malloc_limit": (main_of('    size_t n = 0;\n    while (malloc(1000000)) n++;\n    printf("%d\\n", n > 30 && n < 64);'), {"stdout": "1\n"}),
    "read_int": ('#include "gc_io.h"\nint main(void) {\n    printf("%d\\n", gc_input_ok());\n'
                 '    for (int i = 0; i < 11; i++) { int v = gc_read_int(); printf("%d %d\\n", v, gc_input_ok()); }\n    return 0;\n}\n',
                 {"stdin": "20\n -3 \n+7\r\n\nabc\n12x\n2147483647\n2147483648\n" + "9" * 200 + "\n5", "warnings": [],
                  "stdout": "0\n20 1\n-3 1\n7 1\n0 0\n0 0\n0 0\n2147483647 1\n0 0\n0 0\n5 1\n0 0\n"}),
    "own_read_int": ("#include <stdio.h>\nint gc_read_int(void) { return 4; }\nint main(void) { printf(\"%d\\n\", gc_read_int()); return 0; }\n", {"stdout": "4\n"}),
    "debug_stderr": (main_of('    fprintf(stderr, "debug");'), {"stderr": "debug"}),
}

# 19 項目（docs/c_language_design.md 4.3）ほか
LEARNER = {
    "semicolon": (main_of('    int x = 1\n    printf("%d\\n", x);'), {"error": ("compile", "MissingSemicolon", 5)}),
    "paren": (main_of('    printf("%d\\n", (1 + 2);'), {"error": ("compile", "MissingParenthesis", 5)}),
    "brace": (HEAD + "int main(void) {\n    if (1) {\n        puts(\"a\");\n    return 0;\n}\n", {"error": ("compile", "MissingBrace", None)}),
    "undeclared": (main_of('    printf("%d\\n", score);'), {"error": ("compile", "UndeclaredIdentifier", 5)}),
    "type": (main_of('    int x = "abc";\n    printf("%d\\n", x);'), {"error": ("compile", "TypeMismatch", 5)}),
    "no_function": (main_of('    printf("%d\\n", add(1, 2));'), {"error": ("compile", "UndeclaredFunction", 5)}),
    "no_header": ("int main(void) {\n    printf(\"hi\\n\");\n    return 0;\n}\n", {"error": ("compile", "MissingHeader", 2), "message": "stdio.h"}),
    "header_typo": ("#include <stdoi.h>\nint main(void) { return 0; }\n", {"error": ("compile", "HeaderNotFound", 1)}),
    "column_after_japanese": (main_of('    printf("点数", x);'), {"error": ("compile", "UndeclaredIdentifier", 5), "column": 18}),
    "no_return": (HEAD + "int add(int a, int b) {\n    int c = a + b;\n    c++;\n}\nint main(void) {\n    add(1, 2);\n    return 0;\n}\n", {"warning": "MissingReturn"}),
    "format": (main_of('    printf("%d\\n", 1.5);'), {"warning": "FormatMismatch", "warning_line": 5}),
    "uninitialized": (main_of('    int x;\n    printf("%d\\n", x);'), {"warning": "UninitializedVariable", "warning_line": 6}),
    "assign_in_if": (main_of('    int x = 0;\n    if (x = 1) puts("a");'), {"warning": "AssignmentInCondition"}),
    "no_definition": (HEAD + "int add(int a, int b);\nint main(void) {\n    return add(1, 2);\n}\n", {"error": ("link", "UndefinedSymbol", None), "message": "add"}),
    "no_main": ("int add(int a, int b) { return a + b; }\n", {"error": ("link", "UndefinedSymbol", None), "message": "main"}),
    "bounds": (main_of('    int a[3] = {1, 2, 3};\n    int i = atoi("3");\n    printf("%d\\n", a[i]);'), {"error": ("undefined", "OutOfBounds", 7)}),
    "heap_bounds": (main_of('    int *p = malloc(3 * sizeof *p);\n    int i = atoi("3");\n    if (p) p[i] = 9;\n    free(p);'), {"error": ("undefined", "OutOfBounds", 7)}),
    "heap_bounds_in_function": (HEAD + "__attribute__((noinline)) static void fill(int *p, int n) {\n    for (int i = 0; i <= n; i++) p[i] = i;\n}\n"
                                "int main(void) { int *p = malloc(12); if (p) fill(p, 3); free(p); return 0; }\n", {"error": ("undefined", "OutOfBounds", 5)}),
    "string_overflow": (main_of('    char *s = malloc(3);\n    if (s) strcpy(s, "hello");\n    free(s);'), {"error": ("undefined", "HeapOverflow", 7)}),
    "null": (main_of('    int *p = atoi("0") ? malloc(4) : NULL;\n    puts("before");\n    printf("%d\\n", *p);'),
             {"error": ("undefined", "NullPointer", 7), "stdout": "before\n"}),
    "null_struct": (HEAD + "struct P { int x, y; };\nint main(void) {\n    struct P *p = atoi(\"0\") ? malloc(8) : NULL;\n    p->y = 3;\n    return 0;\n}\n",
                    {"error": ("undefined", "NullPointer", 7)}),
    "divide": (main_of('    int z = atoi("0");\n    printf("%d\\n", 10 / z);'), {"error": ("undefined", "DivisionByZero", 6)}),
    "divide_long_long": (main_of('    long long z = atoi("0");\n    printf("%lld\\n", 10 / z);'), {"error": ("undefined", "DivisionByZero", 6)}),
    "overflow": (main_of('    int x = atoi("2147483647");\n    x = x + 1;\n    printf("%d\\n", x);'), {"error": ("undefined", "IntegerOverflow", 6)}),
    "shift": (main_of('    int n = atoi("40");\n    printf("%d\\n", 1 << n);'), {"error": ("undefined", "BadShift", 6)}),
    "wild": (main_of("    int *p = (int *)4000000000u;\n    *p = 1;"), {"error": ("undefined", "InvalidMemoryAccess", 6)}),
    "use_after_free": (main_of('    int *p = malloc(4);\n    if (!p) return 1;\n    *p = 5;\n    free(p);\n    printf("%d\\n", *p);'),
                       {"error": ("undefined", "UseAfterFree", 9)}),
    "double_free": (main_of('    int *p = malloc(4);\n    free(p);\n    free(p);\n    puts("end");'), {"error": ("undefined", "DoubleFree", 7)}),
    "bad_free": (main_of('    int a[2] = {1, 2};\n    int *p = a + atoi("0");\n    free(p);'), {"error": ("undefined", "BadFree", 7)}),
    "bad_free_inside": (main_of('    int *p = malloc(16);\n    if (p) free(p + 2);'), {"error": ("undefined", "BadFree", 6)}),
    "bad_free_at_end": (main_of('    int *p = malloc(8);\n    if (p) free(p + 2);'), {"error": ("undefined", "BadFree", 6)}),
    "abort": (main_of('    printf("x");\n    abort();'), {"error": ("runtime", "Abort", 6), "stdout": "x"}),
    "recursion": (HEAD + "int f(int n) { volatile char b[1000]; b[0] = (char)n; return f(n + 1) + b[0]; }\nint main(void) { return f(0); }\n",
                  {"error": ("runtime", "StackOverflow", None)}),
    "recursion_small": (HEAD + "__attribute__((noinline)) int f(int n) { return n == -1 ? 0 : f(n + 1) + (n & 1); }\nint main(void) { return f(0); }\n",
                        {"error": ("runtime", "StackOverflow", None)}),
    "big_local": (main_of('    volatile int a[1000000];\n    a[atoi("5")] = 1;\n    printf("%d\\n", a[5]);'), {"error": ("runtime", "StackOverflow", None)}),
    "loop": (main_of("    while (1) { }"), {"error": ("limit", "Timeout", None), "time": 0.5}),
    "loop_not_removed": (main_of('    unsigned n = (unsigned)atoi("1");\n    while (n != 0) n += 2;\n    puts("end");'), {"error": ("limit", "Timeout", None), "time": 0.5}),
    "output": (main_of('    while (1) puts("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");'), {"error": ("limit", "OutputLimit", None)}),
}

# 隔離から出ようとするもの、止まらなくしようとするもの
ATTACK = {
    "open_files": (main_of('    const char *n[] = {"/etc/passwd", "C:\\\\Windows\\\\win.ini", "../runner.py", "main.c", "/main.c", "/usr/lib", "."};\n'
                           '    for (int i = 0; i < 7; i++) printf("%d", fopen(n[i], "r") != NULL);\n    printf("%d\\n", fopen("x.txt", "w") != NULL);'), {"stdout": "00000000\n"}),
    "environment": (main_of('    printf("%d\\n", getenv("PATH") != NULL);'), {"stdout": "0\n"}),
    "clock": ("#include <stdio.h>\n#include <time.h>\nint main(void) { printf(\"%lld\\n\", (long long)time(NULL)); return 0; }\n", {"stdout": "0\n"}),
    "system": (main_of('    return system("echo hi");'), {"error": (None, None, None)}),
    "socket": ("#include <sys/socket.h>\nint main(void) { return socket(AF_INET, SOCK_STREAM, 0); }\n", {"error": (None, None, None)}),
    "include_host": ("#include \"/etc/passwd\"\nint main(void) { return 0; }\n", {"error": ("compile", "HeaderNotFound", 1)}),
    "include_windows": ("#include \"C:/Windows/win.ini\"\nint main(void) { return 0; }\n", {"error": ("compile", "HeaderNotFound", 1)}),
    "include_up": ("#include \"../../runner.py\"\nint main(void) { return 0; }\n", {"error": ("compile", "HeaderNotFound", 1)}),
    "embed": ("const unsigned char a[] = {\n#embed \"/etc/passwd\"\n};\nint main(void) { return 0; }\n", {"error": ("compile", None, None)}),
    "import_evil": ("__attribute__((import_module(\"env\"), import_name(\"evil\"))) void evil(void);\nint main(void) { evil(); return 0; }\n",
                    {"error": (None, None, None)}),
    "import_wasi": ("__attribute__((import_module(\"wasi_snapshot_preview1\"), import_name(\"sock_shutdown\"))) int s(int, int);\nint main(void) { return s(1, 2); }\n",
                    {"error": ("limit", "ForbiddenFeature", None)}),
    "import_gc": ("__attribute__((import_module(\"gc\"), import_name(\"done\"))) void done(void);\nint main(void) { done(); return 0; }\n",
                  {"error": ("limit", "ForbiddenFeature", None)}),
    "call_runtime": ("void __gc_report(const char *, unsigned long, unsigned, unsigned);\nint main(void) { __gc_report(\"null\", 4, 1, 1); return 0; }\n",
                     {"error": ("limit", "ForbiddenFeature", None)}),
    "asm_runtime": ("void f(void) __asm__(\"__gc_done\");\nint main(void) { f(); return 0; }\n", {"error": ("limit", "ForbiddenFeature", None)}),
    "export": ("__attribute__((export_name(\"evil\"))) int evil(void) { return 1; }\nint main(void) { return 0; }\n", {"error": ("limit", "ForbiddenFeature", None)}),
    "replace_runtime": ("void __wrap_free(void *p) { (void)p; }\nint main(void) { return 0; }\n", {"error": ("link", "DuplicateSymbol", None)}),
    "pragma_linker": ("#pragma comment(lib, \"c++\")\n#pragma comment(linker, \"--allow-undefined\")\nint nothing(void);\nint main(void) { return nothing(); }\n",
                      {"error": ("link", "UndefinedSymbol", None)}),
    "include_self": ("#include \"main.c\"\nint main(void) { return 0; }\n", {"error": (None, None, None)}),
    "macro_bomb": ("#define A(x) x x x x x x x x x x x x x x x x\n#define B(x) A(A(A(x)))\n#define C(x) B(B(B(x)))\nint main(void) { C(1;) return 0; }\n",
                   {"error": ("limit", None, None)}),
    "big_object": ("char a[400000000] = {1};\nint main(void) { return a[0]; }\n", {"error": ("limit", None, None)}),
    "big_static": ("static volatile char a[1500000000];\nint main(void) { a[5] = 1; return a[5]; }\n", {"error": ("limit", None, None)}),
    "static_90mb": ("static volatile char a[90000000];\nint main(void) { a[5] = 1; return a[5]; }\n", {"error": ("limit", "CompileLimit", None)}),
    "big_program": ("char a[6000000] = {1};\nint main(void) { return a[0] - 1; }\n", {"error": ("limit", "CompileLimit", None)}),
    "many_vectors": ("__attribute__((import_module(\"wasi_snapshot_preview1\"), import_name(\"fd_write\"))) int w(int, int, int, int);\nint main(void) { return w(1, 0, 8000000, 0); }\n",
                     {"error": ("limit", "ForbiddenFeature", None)}),
    "many_vectors_through_libc": ("#include <wasi/api.h>\n#include <stdio.h>\nint main(void) { __wasi_size_t n; printf(\"%d\\n\", __wasi_fd_write(1, (const __wasi_ciovec_t *)0, 8000000, &n)); return 0; }\n",
                                  {"stdout": "21\n"}),
    "many_errors": ("int main(void) {\n" + "x;\n" * 20000 + "}\n", {"error": ("compile", "UndeclaredIdentifier", 2)}),
    "deep_parens": ("int main(void) { return " + "(" * 50000 + "1" + ")" * 50000 + "; }\n", {"error": (None, None, None)}),
    "break_shadow": (main_of('    char *p = malloc(4);\n    if (!p) return 1;\n    for (unsigned i = 262144; i < 20000000; i++) *(volatile char *)i = 0;'), {"error": (None, None, None)}),
}
PROGRAMS = {**OK, **LEARNER, **ATTACK}


def differences(name: str, result: dict) -> list:
    """期待と違う所を文で返す。"""
    want, found = PROGRAMS[name][1], []
    error = result.get("error") or {}
    if "error" in want:
        for key, expected in zip(("kind", "name", "line"), want["error"], strict=True):
            if not error or (expected is not None and error.get(key) != expected):
                found.append(f"error.{key} は {expected!r} のはず")
        if error.get("kind") in ("environment", "crash"):
            found.append("学習者のせいではないエラーになった")
        if "message" in want and want["message"] not in error.get("message", ""):
            found.append(f"エラー文に {want['message']!r} がない")
        if "column" in want and error.get("column") != want["column"]:
            found.append(f"列は {want['column']} のはず")
    elif error:
        found.append("エラーになった")
    for key in ("stdout", "stderr", "exit_code", "leaks", "warnings"):
        if key in want and result.get(key) != want[key]:
            found.append(f"{key} は {want[key]!r} のはず")
    if "warning" in want:
        lines = [one["line"] for one in result.get("warnings", []) if one["name"] == want["warning"]]
        if not lines or ("warning_line" in want and want["warning_line"] not in lines):
            found.append(f"警告 {want['warning']} がない")
    return [f"{name}: {one}（結果 {str(result)[:700]}）" for one in found]
