"""C のコンパイル・実行・採点の決まり。wasm の動かし方には触れないので、Windows 版とブラウザー版で同じものを使う。

steps() はジェネレーターで、必要な作業を1つずつ yield し、結果を受け取って続ける。

    {"op": "tool", "files": {名前: 中身}, "steps": [引数の並び, …], "keep": [名前, …]}
        → {"steps": [{"exit", "trap", "text"}, …], "files": {名前: 中身}}
    {"op": "program", "wasm": 中身, "stdins": [標準入力, …], "timeout": 秒}
        → {"runs": [{"exit", "trap", "frames", "stdout", "stderr", "report", "leak", "result", "done"}, …]}

戻り値は Python ランナーと同じ形の結果。引数の並びはここだけで決め、教材やプレイヤーからは変えられない。
"""

import json
import re

import grader
import wasmfile

PROTOCOL = 1
SOURCE = "main.c"
DEFAULT_TIMEOUT, MAX_TIMEOUT = 5.0, 30.0
MAX_CODE_CHARS = 256 * 1024
MAX_STDIN_CHARS = 100_000
MAX_CASES = 50
MAX_PROGRAM_BYTES = 4 << 20  # これより大きいと、動かす準備だけで時間とメモリを使いすぎる
MAX_WARNINGS = 50

TOOL_LIMITS = {"time": 10.0, "memory": 512 << 20, "output": 64 * 1024, "disk": 16 << 20}
PROGRAM_LIMITS = {"memory": wasmfile.MAX_PAGES << 16, "output": 100_000, "total": 20.0}

LIB = "/usr/lib/wasm32-wasip1/"
LIBRARY_FILES = ("crt1-command.o", "libc.a", "libc-printscan-long-double.a", "gc_rt.o", "gc_test_main.o")
BUILTINS = "/usr/lib/wasm32-unknown-wasip1/libclang_rt.builtins.a"
_BASE = ["clang", "--target=wasm32-wasip1", "-std=c17", "-O1", "-fno-color-diagnostics", "-fmessage-length=0"]
COMPILE = [
    *_BASE, "-Wall", "-Wextra", "-pedantic-errors", "-g",
    "-fno-finite-loops",  # 終わらないループを、コンパイラが消さないようにする
    # 二重解放や解放忘れが、最適化で消えて見えなくなるのを防ぐ
    "-fno-builtin-malloc", "-fno-builtin-free", "-fno-builtin-calloc", "-fno-builtin-realloc",
    "-fsanitize=undefined", "-fno-sanitize=alignment", "-fno-sanitize-recover=undefined",
    "-Xclang", "-fsanitize-coverage-type=3", "-Xclang", "-fsanitize-coverage-trace-loads",
    "-Xclang", "-fsanitize-coverage-trace-stores",
]
COMPILE_LIBRARY = [*_BASE, "-Wall", "-Wextra", "-Werror", "-fno-builtin"]  # 準備のときに gc_rt.c などを作る
LINK = [
    "wasm-ld", "--fatal-warnings", "--no-color-diagnostics", "--stack-first", "-z", "stack-size=262144",
    f"--max-memory={wasmfile.MAX_PAGES << 16}", "--export=__stack_pointer",
    "--wrap=malloc", "--wrap=free", "--wrap=calloc", "--wrap=realloc",
]
PLAYER_MAIN = "gc_player_main"
MAIN_SYMBOLS = (b"__original_main", b"__main_void", b"__main_argc_argv")  # Clang が main に付ける名前

_UNDEFINED = {  # 見張りが見つけた種類 → (名前, 説明)
    "null": ("NullPointer", "NULL ポインタの先を使おうとしました。"),
    "bounds": ("OutOfBounds", "配列や確保した場所の範囲の外を使おうとしました。"),
    "overflow": ("IntegerOverflow", "計算の結果が、符号付き整数の型に入りきりませんでした。"),
    "divide": ("DivisionByZero", "0 で割ろうとしました。"),
    "shift": ("BadShift", "ビットをずらす数が正しくありません。"),
    "pointer": ("PointerOverflow", "ポインタの計算が、使える範囲を超えました。"),
    "array_size": ("BadArraySize", "配列の大きさが正の数ではありません。"),
    "invalid_value": ("InvalidValue", "その型では使えない値を読み取りました。"),
    "function": ("BadFunctionCall", "関数を、宣言と違う型で呼び出しました。"),
    "builtin": ("BadBuiltinCall", "決められていない値で関数を呼び出しました。"),
    "unreachable": ("Unreachable", "来ないはずの場所に来ました。"),
    "missing_return": ("MissingReturn", "値を返す関数が、return なしで終わりました。"),
    "use_after_free": ("UseAfterFree", "free した後の場所を使おうとしました。"),
    "double_free": ("DoubleFree", "同じ場所を2回 free しました。"),
    "bad_free": ("BadFree", "malloc で確保した先頭ではない場所を free しました。"),
    "heap_overflow": ("HeapOverflow", "確保した場所の範囲の外に書き込んだ跡があります。"),
}
_TRAPS = {  # 止まった理由 → (kind, 名前, 説明)
    "output": ("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"),
    "stack": ("runtime", "StackOverflow", "関数の呼び出しが深すぎるか、関数の中の配列が大きすぎて、スタックを使い切りました。"),
    "memory": ("undefined", "InvalidMemoryAccess", "使えない場所のメモリを読み書きしようとしました。"),
    "unreachable": ("runtime", "Abort", "abort() などで、プログラムが途中で止まりました。"),
    "number": ("undefined", "BadConversion", "実数を整数に変えるときに、型に入りきりませんでした。"),
    "function": ("undefined", "BadFunctionCall", "正しくない関数ポインタを呼び出しました。"),
}
# 警告の番号（-W…）とエラー文 → 名前。エラー学習の見出しに使う
_WARNING_NAMES = {
    "format": "FormatMismatch", "format-extra-args": "FormatMismatch", "format-insufficient-args": "FormatMismatch",
    "return-type": "MissingReturn", "uninitialized": "UninitializedVariable", "sometimes-uninitialized": "UninitializedVariable",
    "conditional-uninitialized": "UninitializedVariable", "array-bounds": "OutOfBounds", "division-by-zero": "DivisionByZero",
    "parentheses": "AssignmentInCondition", "unused-variable": "UnusedVariable", "unused-parameter": "UnusedVariable",
    "unused-but-set-variable": "UnusedVariable", "integer-overflow": "IntegerOverflow", "infinite-recursion": "InfiniteRecursion",
}
_ERROR_NAMES = [(re.compile(pattern), name) for pattern, name in (
    (r"^expected ';'", "MissingSemicolon"),
    (r"^expected '[()\[\]]'", "MissingParenthesis"),
    (r"^expected '[{}]'|^extraneous closing brace|^expected function body after function declarator", "MissingBrace"),
    (r"^use of undeclared identifier", "UndeclaredIdentifier"),
    (r"^call to undeclared library function|^unknown type name '(bool|size_t|FILE|u?int\d+_t)'", "MissingHeader"),
    (r"^call to undeclared function", "UndeclaredFunction"),
    (r"file not found$", "HeaderNotFound"),
    (r"^incompatible |^initializing |^assigning to |^passing |^returning |^invalid operands", "TypeMismatch"),
    (r"^non-void function .* should return a value|^void function .* should not return a value", "MissingReturn"),
    (r"^redefinition of|^conflicting types", "Redefinition"),
    (r"^too (many|few) arguments", "ArgumentCount"),
)]
_LINE = re.compile(r"^(?P<file>[^:\n]+):(?P<line>\d+):(?P<column>\d+): (?P<level>fatal error|error|warning|note): (?P<text>.*?)(?: \[(?P<flag>[^\[\]]+)\])?$")


def make_error(kind: str, name: str, message: str, line: int | None = None, column: int | None = None, file: str | None = None) -> dict:
    return {"kind": kind, "name": name, "message": message, "file": (file or SOURCE) if line else file, "line": line, "column": column,
            "traceback": []}


def make_response(error: dict | None, **values) -> dict:
    return {"protocol": PROTOCOL, "ok": error is None, "stdout": "", "stderr": "", "truncated": False, "exit_code": None,
            "error": error, "warnings": [], "leaks": None, **values}


def environment(message: str = "この言語は、お使いの環境ではまだ動かせません。", name: str = "LanguageNotReady") -> dict:
    return make_response(make_error("environment", name, message))


def _column(source_lines: list, line: int, column: int) -> int:
    """Clang の列は UTF-8 のバイト数なので、文字数に直す。"""
    if not 1 <= line <= len(source_lines):
        return column
    return len(source_lines[line - 1].encode("utf-8")[:column - 1].decode("utf-8", "ignore")) + 1


def read_diagnostics(text: str, code: str) -> tuple:
    """Clang の表示から (エラーの並び, 警告の並び) を作る。元の英語の文は残し、補足（note）は後ろに付ける。"""
    source = code.split("\n")
    errors, warnings, last = [], [], None
    for raw in text.split("\n"):
        found = _LINE.match(raw)
        if not found:
            continue
        name_of_file = found["file"].removeprefix("./")
        line, column = int(found["line"]), int(found["column"])
        if name_of_file == SOURCE:
            column = _column(source, line, column)
        if found["level"] == "note":
            if last is not None:
                last["message"] += f"\n（{line} 行目：{found['text']}）" if name_of_file == SOURCE else f"\n（{found['text']}）"
            continue
        flag = (found["flag"] or "").split(",")[-1].removeprefix("-W")
        if found["level"] == "warning":
            last = make_error("warning", _WARNING_NAMES.get(flag, "CompilerWarning"), found["text"], line, column, name_of_file)
            warnings.append(last)
        else:
            name = next((name for pattern, name in _ERROR_NAMES if pattern.search(found["text"])), None)
            last = make_error("compile", name or _WARNING_NAMES.get(flag, "CompileError"), found["text"], line, column, name_of_file)
            errors.append(last)
    return errors, warnings[:MAX_WARNINGS]


def _tool_failure(step: dict, what: str) -> dict | None:
    """コンパイラそのものが途中で止まったとき。"""
    if step["trap"] is None and step["exit"] in (0, 1):
        return None
    if step["trap"] == "time":
        return make_error("limit", "CompileTimeout", f"{what}が {TOOL_LIMITS['time']:g} 秒以内に終わりませんでした。")
    if step["trap"] in ("disk", "stack", "memory") or "out of memory" in step["text"] or "bad_alloc" in step["text"]:
        return make_error("limit", "CompileLimit", f"{what}に使える大きさを超えました。大きすぎる配列や、膨らみすぎるマクロがないか確認してください。")
    return make_error("environment", "CompilerCrash", f"{what}の道具が途中で止まりました。あなたのコードの間違いとは限りません。")


def _link_error(text: str) -> dict:
    found = re.search(r"undefined symbol: (\S+)", text)
    if found:
        name = found[1]
        return make_error("link", "UndefinedSymbol", "main 関数がありません。" if name == "main"
                          else f"関数や変数「{name}」の中身が見つかりません。（undefined symbol: {name}）")
    found = re.search(r"duplicate symbol: (\S+)", text)
    if found:
        return make_error("link", "DuplicateSymbol", f"「{found[1]}」が2回作られているか、使えない名前です。（duplicate symbol: {found[1]}）")
    found = re.search(r"function signature mismatch: (\S+)", text)
    if found:
        return make_error("link", "SignatureMismatch", f"関数「{found[1]}」の引数か戻り値の型が、呼び出す側と違います。")
    return make_error("link", "LinkError", text.strip()[:500])


def _link(objects: list, output: str) -> list:
    return [*LINK, LIB + "crt1-command.o", *objects, LIB + "gc_rt.o", LIB + "libc-printscan-long-double.a", LIB + "libc.a", BUILTINS,
            "-o", output]


class _Stop(Exception):
    """学習者に見せるエラーで終わる。"""

    def __init__(self, error: dict, warnings: list = ()):
        super().__init__(error["name"])
        self.error, self.warnings = error, list(warnings)


def _build(code: str):
    """main.c からプログラムを作る。(プログラム, 警告) を返す。"""
    steps = [[*COMPILE, "-c", SOURCE, "-o", "main.o"], _link(["main.o"], "main.wasm")]
    answer = yield {"op": "tool", "files": {SOURCE: code.encode("utf-8")}, "steps": steps, "keep": ["main.o", "main.wasm"]}
    compiled = answer["steps"][0]
    errors, warnings = read_diagnostics(compiled["text"], code)
    if errors:
        raise _Stop(errors[0], warnings)
    failure = _tool_failure(compiled, "コンパイル")
    if failure or compiled["exit"] != 0:
        raise _Stop(failure or make_error("compile", "CompileError", compiled["text"].strip()[:500]), warnings)
    _refuse(lambda: wasmfile.check_object(answer["files"]["main.o"]), warnings)
    if not any(name in answer["files"]["main.o"] for name in MAIN_SYMBOLS):  # main がなくてもリンクは通り、始めたとたんに止まる形になる
        raise _Stop(_link_error("undefined symbol: main"), warnings)
    linked = answer["steps"][1]
    failure = _tool_failure(linked, "リンク")
    if failure or linked["exit"] != 0:
        raise _Stop(failure or _link_error(linked["text"]), warnings)
    wasm = answer["files"]["main.wasm"]
    if len(wasm) > MAX_PROGRAM_BYTES:
        raise _Stop(make_error("limit", "CompileLimit", "できたプログラムが大きすぎます。最初の値が入った大きな配列などを小さくしてください。"), warnings)
    _refuse(lambda: wasmfile.check_program(wasm, testing=False), warnings)
    return wasm, warnings


def _refuse(check, warnings: list) -> None:
    try:
        check()
    except wasmfile.BadWasm as problem:
        raise _Stop(make_error("limit", "ForbiddenFeature", f"このゲームでは使えない機能が入っています。（{problem}）"), warnings) from None


def _locate(wasm: bytes, frames: list):
    """止まった場所を、main.c の行と列に直す。分からなければ (None, None)。"""
    if not frames:
        return None, None
    begin = wasmfile.parse(wasm)["code"]
    argv = ["llvm-symbolizer", "--obj=main.wasm", "--output-style=JSON", *(hex(max(0, at - begin)) for at in frames)]
    answer = yield {"op": "tool", "files": {"main.wasm": wasm}, "steps": [argv], "keep": []}
    for raw in answer["steps"][0]["text"].split("\n"):
        try:
            places = json.loads(raw)
        except json.JSONDecodeError:
            continue
        for place in [p for one in (places if isinstance(places, list) else [places]) for p in one.get("Symbol") or []]:
            if place.get("FileName", "").rsplit("/", 1)[-1] == SOURCE and place.get("Line"):
                return place["Line"], place.get("Column") or None
    return None, None


def _run_error(run: dict, wasm: bytes, code: str, timeout: float):
    report, trap = run["report"], run["trap"]
    if report is None and trap is None:
        return None
    if trap == "time":
        return make_error("limit", "Timeout", f"{timeout:g} 秒以内に終わりませんでした。終わらないループがないか確認してください。")
    if report is not None and trap != "output":
        kind, (name, message) = "undefined", _UNDEFINED.get(report["kind"], ("UndefinedBehavior", "決められていない動作を見つけました。"))
    else:
        kind, name, message = _TRAPS.get(trap, ("environment", "RunnerCrash", "プログラムを動かす部品が途中で止まりました。"))
    line, column = (report["line"], report["column"]) if report and report["line"] else (None, None)
    if line is None and trap != "output" and kind != "environment":
        line, column = yield from _locate(wasm, run["frames"])
    if trap == "stack":
        column = None  # どこで使い切るかは環境で少し変わるので、行だけを見せる
    if line and column:
        column = _column(code.split("\n"), line, column)
    return make_error(kind, name, message, line, column)


def _check_cases(cases: object) -> list:
    if not isinstance(cases, list) or not 1 <= len(cases) <= MAX_CASES:
        return [f"cases は 1〜{MAX_CASES} 件のリストにしてください"]
    problems, names = [], set()
    for index, case in enumerate(cases):
        where = f"{index + 1} 番目のテスト"
        if not isinstance(case, dict) or not isinstance(case.get("name"), str) or not case["name"] or case["name"] in names:
            problems.append(f"{where} に、重複しない name が必要です")
            continue
        names.add(case["name"])
        extra = set(case) - {"name", "hidden", "stdin", "stdout", "harness", "result"}
        if extra:
            problems.append(f"{where} に知らない項目があります: {sorted(extra)}")
        if not all(isinstance(case.get(key, ""), str) for key in ("stdin", "stdout", "harness", "result")):
            problems.append(f"{where} の stdin・stdout・harness・result は文字列にしてください")
        elif len(case.get("stdin", "")) > MAX_STDIN_CHARS:
            problems.append(f"{where} の stdin が長すぎます")
        if not isinstance(case.get("hidden", False), bool):
            problems.append(f"{where} の hidden は true か false にしてください")
        if ("stdout" in case) == ("harness" in case) or ("harness" in case) != ("result" in case):
            problems.append(f"{where} は stdout か、harness と result の組のどちらかを書いてください")
    return problems


def _build_harnesses(code: str, sources: list):
    """採点側の C ごとにプログラムを作る。{採点側の C: プログラムかエラー}。"""
    steps = [[*COMPILE, "-w", f"-Dmain={PLAYER_MAIN}", "-c", SOURCE, "-o", "main.o"]]
    files = {SOURCE: code.encode("utf-8")}
    for index, source in enumerate(sources):
        files[f"harness{index}.c"] = source.encode("utf-8", "replace")
        steps.append([*_BASE, "-Wall", "-Werror", "-c", f"harness{index}.c", "-o", f"harness{index}.o"])
    answer = yield {"op": "tool", "files": files, "steps": steps, "keep": ["main.o", *(f"harness{i}.o" for i in range(len(sources)))]}
    bad = next((i for i, step in enumerate(answer["steps"]) if step["exit"] != 0), None)
    if bad is not None:
        step = answer["steps"][bad]
        raise _Stop(_tool_failure(step, "採点用のコンパイル") or make_error(
            "environment", "BadHarness", f"教材の採点側に誤りがあります。\n{step['text'].strip()[:500]}"))
    _refuse(lambda: wasmfile.check_object(answer["files"]["main.o"]), [])
    built = {}
    for index, source in enumerate(sources):
        objects = {name: answer["files"][name] for name in ("main.o", f"harness{index}.o")}
        linked = yield {"op": "tool", "files": objects, "keep": ["main.wasm"],
                        "steps": [_link([*objects, LIB + "gc_test_main.o"], "main.wasm")]}
        step = linked["steps"][0]
        if step["exit"] != 0:
            built[source] = _tool_failure(step, "リンク") or _link_error(step["text"])
            continue
        _refuse(lambda: wasmfile.check_program(linked["files"]["main.wasm"], testing=True), [])
        built[source] = linked["files"]["main.wasm"]
    return built


def _grade(code: str, cases: list, timeout: float, forbid_leaks: bool):
    wasm, warnings = None, []
    failure = None
    try:
        wasm, warnings = yield from _build(code)
        built = {None: wasm}
        sources = list(dict.fromkeys(case["harness"] for case in cases if "harness" in case))
        if sources:
            built.update((yield from _build_harnesses(code, sources)))
    except _Stop as stop:
        failure, warnings = stop.error, stop.warnings or warnings
        if failure["kind"] == "environment":
            return make_response(failure, warnings=warnings)
    results = {}
    if failure is None:
        for source, program in built.items():  # 同じプログラムのケースをまとめて動かす（メモリは1件ごとにまっさら）
            mine = [index for index, case in enumerate(cases) if case.get("harness") == source]
            if mine and isinstance(program, bytes):
                answer = yield {"op": "program", "wasm": program, "stdins": [cases[i].get("stdin", "") for i in mine], "timeout": timeout}
                results.update({index: (program, run) for index, run in zip(mine, answer["runs"], strict=True)})
            else:
                results.update({index: (program, None) for index in mine})
    entries = []
    for index, case in enumerate(cases):
        hidden, harness = case.get("hidden", False), "harness" in case
        expected = case["result"] if harness else case["stdout"]
        entry = {"name": case["name"], "hidden": hidden, "kind": "harness" if harness else "stdout", "passed": False,
                 "expected": None if hidden else expected, "actual": None, "stdout": "", "error": failure, "leaks": None}
        entries.append(entry)
        if failure is not None:
            continue
        program, run = results[index]
        if run is None:
            entry["error"] = program
            continue
        entry["error"] = yield from _run_error(run, program, code, timeout)
        if entry["error"] and entry["error"]["kind"] == "environment":
            return make_response(entry["error"], warnings=warnings)
        entry.update(stdout=run["stdout"], leaks=run["leak"], actual=run["result"] if harness else run["stdout"])
        if entry["error"] is None and harness and not run["done"]:
            entry["error"] = make_error("runtime", "EarlyExit", "関数の途中で、プログラムが終わってしまいました。")
        if entry["error"] is None and forbid_leaks and run["leak"]:
            entry["error"] = make_error("warning", "MemoryLeak", _leak_message(run["leak"]))
        entry["passed"] = entry["error"] is None and grader.normalize_output(entry["actual"]) == grader.normalize_output(expected)
    passed = sum(entry["passed"] for entry in entries)
    return {"protocol": PROTOCOL, "mode": "grade", "ok": True, "passed": passed == len(entries), "passed_count": passed,
            "total": len(entries), "cases": entries, "error": None, "warnings": warnings}


def _leak_message(leak: dict) -> str:
    return f"free していない場所が {leak['blocks']} 個（{leak['bytes']} バイト）あります。"


def _check_request(request: object) -> str | None:
    if not isinstance(request, dict) or not isinstance(request.get("code"), str):
        return "依頼に code（文字列）がありません"
    if request.get("protocol", PROTOCOL) != PROTOCOL:
        return f"対応していないプロトコルです: {request.get('protocol')}"
    if request.get("mode", "run") not in ("run", "compile"):
        return "mode は run か compile にしてください"
    if not isinstance(request.get("stdin", ""), str):
        return "stdin は文字列にしてください"
    timeout = request.get("timeout", DEFAULT_TIMEOUT)
    if isinstance(timeout, bool) or not isinstance(timeout, (int, float)):
        return "timeout は数値にしてください"
    if not isinstance(request.get("forbid_leaks", False), bool):
        return "forbid_leaks は true か false にしてください"
    problems = _check_cases(request["cases"]) if "cases" in request else []
    return "採点のテストが正しくありません: " + " / ".join(problems) if problems else None


def _clean(text: str) -> str:
    """改行をそろえ、UTF-8 で書けない文字を置き換える。"""
    return text.replace("\r\n", "\n").encode("utf-8", "replace").decode("utf-8")


def steps(request: object):
    problem = _check_request(request)
    if problem:
        return make_response(make_error("crash", "BadRequest", problem))
    code, stdin = (_clean(request[key]) if key in request else "" for key in ("code", "stdin"))
    if len(code) > MAX_CODE_CHARS:
        return make_response(make_error("limit", "InputLimit", f"コードが長すぎます（{MAX_CODE_CHARS} 文字まで）。"))
    if "\0" in code:
        return make_response(make_error("compile", "CompileError", "コードに使えない文字（NUL）があります。"))
    if len(stdin) > MAX_STDIN_CHARS:
        return make_response(make_error("limit", "InputLimit", f"入力が長すぎます（{MAX_STDIN_CHARS} 文字まで）。"))
    timeout = max(0.1, min(float(request.get("timeout", DEFAULT_TIMEOUT)), MAX_TIMEOUT))
    if "cases" in request:
        return (yield from _grade(code, request["cases"], timeout, request.get("forbid_leaks", False)))
    try:
        wasm, warnings = yield from _build(code)
    except _Stop as stop:
        return make_response(stop.error, warnings=stop.warnings)
    if request.get("mode") == "compile":
        return make_response(None, warnings=warnings)
    run = (yield {"op": "program", "wasm": wasm, "stdins": [stdin], "timeout": timeout})["runs"][0]
    error = yield from _run_error(run, wasm, code, timeout)
    if run["leak"]:
        warnings = [*warnings, make_error("warning", "MemoryLeak", _leak_message(run["leak"]))]
    return make_response(error, stdout="" if run["trap"] == "time" else run["stdout"], stderr="" if run["trap"] == "time" else run["stderr"],
                         truncated=run["trap"] == "output", exit_code=run["exit"], warnings=warnings, leaks=run["leak"])
