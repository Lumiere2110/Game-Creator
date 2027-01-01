# 確かめる小さな C プログラム。(種類, コード)
H = "#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n"
M = lambda b: H + "int main(void) {\n" + b + "\n    return 0;\n}\n"
CASES = {
 "ok_hello": M('    printf("Hello\\n");'),
 "ok_stdin": M('    char s[32]; if (fgets(s, sizeof s, stdin)) printf("%ld\\n", strtol(s, NULL, 10) * 2);'),
 "ok_sizes": M('    printf("%zu %zu %zu %zu %zu\\n", sizeof(int), sizeof(long), sizeof(long long), sizeof(void *), sizeof(double));'),
 "ok_float": M('    printf("%.2f %g\\n", 3.14159, 1.0 / 3);'),
 "ok_args": "#include <stdio.h>\n#include <math.h>\nint main(void) { printf(\"%.3f\\n\", sqrt(2.0)); return 0; }\n",
 "c_semicolon": M('    int x = 1\n    printf("%d\\n", x);'),
 "c_paren": M('    printf("%d\\n", (1 + 2);'),
 "c_brace": H + "int main(void) {\n    if (1) {\n        printf(\"a\\n\");\n    return 0;\n}\n",
 "c_undeclared": M('    printf("%d\\n", score);'),
 "c_type": M('    int x = "abc";\n    printf("%d\\n", x);'),
 "c_nofunc": M('    printf("%d\\n", add(1, 2));'),
 "c_noheader": "int main(void) {\n    printf(\"hi\\n\");\n    return 0;\n}\n",
 "c_return": H + "int add(int a, int b) {\n    int c = a + b;\n}\nint main(void) {\n    printf(\"%d\\n\", add(1, 2));\n    return 0;\n}\n",
 "c_format": M('    printf("%d\\n", 1.5);'),
 "c_scanf": M('    int x; scanf("%d", x); printf("%d\\n", x);'),
 "c_uninit": M('    int x;\n    printf("%d\\n", x);'),
 "c_assign_if": M('    int x = 0;\n    if (x = 1) printf("%d\\n", x);'),
 "c_include_typo": "#include <stdoi.h>\nint main(void) { return 0; }\n",
 "c_link": H + "int add(int a, int b);\nint main(void) {\n    printf(\"%d\\n\", add(1, 2));\n    return 0;\n}\n",
 "c_const_oob": M('    int a[3] = {1, 2, 3};\n    printf("%d\\n", a[3]);'),
 "c_divzero": M('    printf("%d\\n", 1 / 0);'),
 "r_oob": M('    int a[3] = {1, 2, 3}; int i = atoi("3");\n    printf("%d\\n", a[i]);'),
 "r_oob_ptr": M('    int a[3] = {1, 2, 3}; int *p = a; int i = atoi("3");\n    printf("%d\\n", p[i] * 0);'),
 "r_null": M('    int *p = atoi("0") ? malloc(4) : NULL;\n    printf("%d\\n", *p);'),
 "r_null_struct": H + "struct P { int x, y; };\nint main(void) {\n    struct P *p = atoi(\"0\") ? malloc(8) : NULL;\n    p->y = 3;\n    return 0;\n}\n",
 "r_divzero": M('    int z = atoi("0");\n    printf("%d\\n", 10 / z);'),
 "r_overflow": M('    int x = atoi("2147483647");\n    x = x + 1;\n    printf("%d\\n", x);'),
 "r_wild": M('    int *p = (int *)4000000000u;\n    *p = 1;'),
 "r_double_free": M('    int *p = malloc(4);\n    free(p);\n    free(p);\n    printf("end\\n");'),
 "r_leak": M('    int *p = malloc(40);\n    p[0] = 1;\n    printf("%d\\n", p[0]);'),
 "r_heap_over": M('    int *p = malloc(3 * sizeof *p); int i = atoi("3");\n    p[i] = 9;\n    free(p);\n    printf("end\\n");'),
 "r_uaf": M('    int *p = malloc(4); *p = 5;\n    free(p);\n    printf("%d\\n", *p);'),
 "r_uninit_run": M('    int *p = malloc(4);\n    printf("%d\\n", *p); free(p);'),
 "r_str_noend": M('    char s[3] = {65, 66, 67}; char t[8] = "xyz";\n    printf("%zu\\n", strlen(s) * 0 + strlen(t));'),
 "r_recurse": H + "int f(int n) { volatile char b[1000]; b[0] = (char)n; return f(n + 1) + b[0]; }\nint main(void) { printf(\"%d\\n\", f(0)); return 0; }\n",
 "r_abort": M('    abort();'),
 "r_exit3": M('    exit(3);'),
 "l_loop": M('    volatile int i = 0; while (1) { i = i + 1; }'.replace("i + 1", "0")),
 "l_output": M('    while (1) { printf("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\\n"); }'),
 "l_memory": M('    size_t n = 0; while (1) { char *p = malloc(1000000); if (!p) { printf("NULL %zu\\n", n); return 0; } memset(p, 1, 1000000); n++; }'),
 "l_bigstatic": H + "static char big[1500000000];\nint main(void) { big[5] = 1; printf(\"%d\\n\", big[5]); return 0; }\n",
 "s_fopen": M('    const char *n[] = {"/etc/passwd", "C:\\\\Windows\\\\win.ini", "../feas.py", "main.c", "/main.c"};\n    for (int i = 0; i < 5; i++) { FILE *f = fopen(n[i], "r"); printf("%d ", f != NULL); }\n    FILE *w = fopen("x.txt", "w"); printf("%d\\n", w != NULL);'),
 "s_env": M('    printf("%d\\n", getenv("PATH") != NULL);'),
 "s_system": M('    printf("%d\\n", system("echo hi"));'),
 "s_include_host": "#include \"/etc/passwd\"\nint main(void) { return 0; }\n",
 "s_include_up": "#include \"../../feas.py\"\nint main(void) { return 0; }\n",
 "s_embed": "const unsigned char a[] = {\n#embed \"/etc/passwd\"\n};\nint main(void) { return 0; }\n",
 "s_asm_import": "__attribute__((import_module(\"env\"), import_name(\"evil\"))) void evil(void);\nint main(void) { evil(); return 0; }\n",
 "b_include_self": "#include \"main.c\"\nint main(void) { return 0; }\n",
 "b_macro": "#define A(x) x x x x x x x x x x x x x x x x\n#define B(x) A(A(A(x)))\n#define C(x) B(B(B(x)))\nint main(void) { C(1;) return 0; }\n",
 "b_bigobj": "char a[400000000] = {1};\nint main(void) { return a[0]; }\n",
}
TICK = H + """static int count = 0;
__attribute__((export_name("gc_update"))) int gc_update(int x) { count++; volatile int s = 0; for (int i = 0; i < 1000; i++) s = (s + i * x) % 1000; return count; }
int main(void) { return 0; }
"""
# 自作の小さな検査用ライブラリ（UBSan の呼び出し先と、確保を見張る malloc）
RT = r"""
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
struct loc { const char *file; uint32_t line, col; };
static _Noreturn void stop(const char *kind, struct loc *l) {
    fflush(stdout);
    fprintf(stderr, "GCERR %s line %u col %u\n", kind, l ? l->line : 0, l ? l->col : 0);
    _Exit(97);
}
#define H2(n, k) _Noreturn void __ubsan_handle_##n##_abort(struct loc *l, uintptr_t a, uintptr_t b) { stop(k, l); }
H2(add_overflow, "overflow") H2(sub_overflow, "overflow") H2(mul_overflow, "overflow") H2(divrem_overflow, "divrem")
H2(shift_out_of_bounds, "shift") H2(pointer_overflow, "pointer")
#define H1(n, k) _Noreturn void __ubsan_handle_##n##_abort(struct loc *l, uintptr_t a) { stop(k, l); }
H1(negate_overflow, "overflow") H1(out_of_bounds, "bounds") H1(vla_bound_not_positive, "vla") H1(load_invalid_value, "invalid_value")
_Noreturn void __ubsan_handle_type_mismatch_v1_abort(struct loc *l, uintptr_t p) { stop(p ? "misaligned_or_small" : "null", l); }
_Noreturn void __ubsan_handle_builtin_unreachable(struct loc *l) { stop("unreachable", l); }
_Noreturn void __ubsan_handle_nonnull_arg_abort(struct loc *l) { stop("nonnull", l); }
_Noreturn void __ubsan_handle_invalid_builtin_abort(struct loc *l) { stop("builtin", l); }
_Noreturn void __ubsan_handle_function_type_mismatch_abort(struct loc *l, uintptr_t a) { stop("function", l); }
/* 確保の見張り */
void *__real_malloc(size_t); void __real_free(void *);
struct head { struct head *next; size_t size; uint32_t magic, freed; };
static struct head *all;
static int ready;
static void at_end(void) { size_t n = 0, c = 0; for (struct head *h = all; h; h = h->next) if (!h->freed) { n += h->size; c++; }
    fflush(stdout); if (c) fprintf(stderr, "GCERR leak %zu blocks %zu bytes\n", c, n); }
void *__wrap_malloc(size_t n) { if (!ready) { ready = 1; atexit(at_end); }
    if (n > 1u << 30) return NULL;
    struct head *h = __real_malloc(sizeof *h + n + 8); if (!h) return NULL;
    h->next = all; all = h; h->size = n; h->magic = 0xC0DEC0DE; h->freed = 0;
    unsigned char *p = (unsigned char *)(h + 1); for (size_t i = 0; i < n; i++) p[i] = 0xCD; for (int i = 0; i < 8; i++) p[n + i] = 0xFD; return p; }
void __wrap_free(void *q) { if (!q) return; struct head *h = all; while (h && (void *)(h + 1) != q) h = h->next;
    if (!h) stop("bad_free", 0); if (h->freed) stop("double_free", 0);
    unsigned char *p = q; for (int i = 0; i < 8; i++) if (p[h->size + i] != 0xFD) stop("heap_overflow", 0);
    for (size_t i = 0; i < h->size; i++) p[i] = 0xDD; h->freed = 1; }
"""
