"""HTML・CSS・JavaScript を調べて動かすワーカー。runner.py が制限つきの別プロセスとして起動する。

プレイヤーの JavaScript は QuickJS の中で動く。QuickJS にはファイル・ネットワーク・OS の機能を
1つも渡していないので、それらに触れるコードは書けない。時間とメモリは QuickJS の上限と、
外側の OS の制限（limits.py）の両方で止める。

採点する側（grade.js）は、プレイヤーのコードとは別の Context で動かす。
"""

import json
import re
import sys
from pathlib import Path

import quickjs

JS_DIR = Path(__file__).resolve().parent / "js"
LIBRARIES = "\n".join((JS_DIR / name).read_text(encoding="utf-8") for name in ("html.js", "css.js", "dom.js"))
GRADE = LIBRARIES + "\n" + (JS_DIR / "grade.js").read_text(encoding="utf-8")
PLAYER = LIBRARIES + "\n" + (JS_DIR / "player.js").read_text(encoding="utf-8")

JS_MEMORY_BYTES = 64 * 1024 * 1024
JS_STACK_BYTES = 512 * 1024
MAX_OUTPUT_CHARS = 100_000
MAX_PENDING_JOBS = 10_000
# QuickJS のエラーの場所はファイル名が全部 <input> になる。空行を足して行番号をずらし、どのファイルの行かを見分ける。
# 1ファイルは 256 KB までなので、30万行を超えることはない（runner.py の MAX_FILE_CHARS）。
LINE_STRIDE = 300_000
_FRAME = re.compile(r"<input>:(\d+)(?::(\d+))?")


class PlayerError(Exception):
    """プレイヤーのコードのエラー。error はランナーの結果に入れる辞書。"""

    def __init__(self, error: dict):
        super().__init__(error["message"])
        self.error = error


def make_error(kind: str, name: str, message: str, file=None, line=None, column=None) -> dict:
    return {"kind": kind, "name": name, "message": message, "file": file, "line": line, "column": column, "traceback": []}


def new_context(time_limit: float) -> "quickjs.Context":
    context = quickjs.Context()
    context.set_memory_limit(JS_MEMORY_BYTES)
    context.set_max_stack_size(JS_STACK_BYTES)
    context.set_time_limit(time_limit)
    return context


class Grader:
    """HTML と CSS を読み、結果のページを確かめる側。"""

    def __init__(self, time_limit: float):
        self.context = new_context(time_limit)
        self.context.eval(GRADE)
        self._evaluate = self.context.eval("GC.evaluate")

    def prepare(self, files: dict) -> dict:
        return json.loads(self.context.eval("GC.prepare")(json.dumps(files)))

    def evaluate(self, page: dict, checks: list) -> list:
        return json.loads(self._evaluate(json.dumps(page), json.dumps(checks)))


class Page:
    """プレイヤーのページを1つ開いて操作する。"""

    def __init__(self, files: dict, prepared: dict, time_limit: float):
        self.files, self.prepared, self.time_limit = files, prepared, time_limit
        self.sources = []
        for script in prepared["scripts"]:
            if script["file"] not in self.sources:
                self.sources.append(script["file"])
        self.logs: list = []
        self.errors: list = []
        self.notes: list = []
        self.truncated = False
        self.dump: dict = {"children": []}
        self.context = new_context(time_limit)
        self.context.eval("\n" * (len(self.sources) * LINE_STRIDE) + PLAYER)
        self._call_function = self.context.eval("GC.callFunction")
        install = self.context.eval("(() => { const gc = GC; delete globalThis.GC; return gc.install; })()")
        self._send = install(json.dumps(prepared["tree"]), self.context.eval("globalThis"))

    def open(self) -> None:
        scripts = self.prepared["scripts"]
        for script in (one for one in scripts if not one["defer"]):
            self.send("hide", script["index"])
            self.run_script(script["file"])
            self.send("unhide")
        self.send("parsed")
        for script in (one for one in scripts if one["defer"]):
            self.run_script(script["file"])
        self.send("ready")
        self.collect()

    def run_script(self, file: str) -> None:
        source = "\n" * (self.sources.index(file) * LINE_STRIDE) + self.files[file]
        try:
            self.context.eval(source)
        except quickjs.JSException as exc:
            self.errors.append(self._from_exception(exc))
        self.run_jobs()

    def run_jobs(self) -> None:
        """Promise の続きを動かす。"""
        try:
            for _ in range(MAX_PENDING_JOBS):
                if not self.context.execute_pending_job():
                    return
        except quickjs.JSException as exc:
            self.errors.append(self._from_exception(exc))

    def send(self, name: str, argument=None):
        try:
            answer = json.loads(self._send(name, json.dumps(argument)))
        except quickjs.JSException as exc:  # 時間切れやメモリ不足は、JavaScript の中では受け止められない
            raise PlayerError(self._from_exception(exc)) from None
        if name != "take":
            self.run_jobs()
        if not answer["ok"]:
            raise PlayerError(self._from_parts(**answer["error"]))
        return answer["value"]

    def collect(self) -> None:
        out = self.send("take")
        self.logs += out["logs"]
        self.truncated = self.truncated or out["truncated"]
        self.errors += [self._from_parts(**one) for one in out["errors"]]
        self.notes += out["notes"]
        self.dump = out["dump"]
        if self.truncated:
            raise PlayerError(make_error("limit", "OutputLimit", "console.log の出力が多すぎるため止めました。"))

    def call_function(self, name: str, args: list) -> dict:
        try:
            function = self.context.eval(f"typeof {name} === 'function' ? {name} : null")
        except quickjs.JSException:
            function = None
        if function is None:
            raise PlayerError(make_error("grading", "MissingFunction", f"関数 {name} が見つかりません。名前を確かめてください。"))
        try:
            return json.loads(self._call_function(function, json.dumps(args)))
        except quickjs.JSException as exc:
            raise PlayerError(self._from_exception(exc)) from None

    def stdout(self) -> str:
        return "".join(line + "\n" for line in self.logs)

    def _from_exception(self, exc: Exception) -> dict:
        head, _, stack = str(exc).partition("\n    at ")
        if stack:
            stack = "    at " + stack
        head = head.removesuffix("\nundefined")  # Error ではない値を投げたとき、stack の代わりに付く
        name, separator, message = head.strip().partition(": ")
        if not separator or not re.fullmatch(r"[A-Za-z_$][\w$]*", name):
            name, message = "Uncaught", head.strip()
        return self._from_parts(name, message, stack)

    def _from_parts(self, name: str, message: str, stack: str) -> dict:
        if name == "InternalError" and "interrupted" in message:
            return make_error("limit", "Timeout", f"{self.time_limit:g} 秒以内に終わりませんでした。終わらないループがないか確認してください。")
        # メモリが尽きてエラーの値も作れないとき、QuickJS は null を投げる。プレイヤーが throw null と書いたときは除く
        no_memory = message == "null" and not any(re.search(r"throw\s+null", self.files[one]) for one in self.sources)
        if "out of memory" in message or no_memory:
            return make_error("limit", "MemoryLimit", "メモリを使いすぎたため止めました。")
        file = line = column = None
        for found in _FRAME.finditer(stack):
            index, place = divmod(int(found.group(1)) - 1, LINE_STRIDE)
            if index < len(self.sources):  # それより大きい行は、DOM を作っている側のコード
                file, line = self.sources[index], place + 1
                column = int(found.group(2)) if found.group(2) else None
                break
        return make_error("syntax" if name == "SyntaxError" else "runtime", name, message, file, line, column)


def first_error(prepared: dict) -> dict | None:
    if not prepared["errors"]:
        return None
    one = prepared["errors"][0]
    return make_error(one["kind"], one["name"], one["message"], one["file"], one["line"], one.get("column"))


def run_page(files: dict, time_limit: float) -> dict:
    prepared = Grader(time_limit).prepare(files)
    error = first_error(prepared)
    stdout, truncated = "", False
    if error is None:
        page = None
        try:
            page = Page(files, prepared, time_limit)
            page.open()
        except PlayerError as exc:
            error = exc.error
        if page is not None:
            stdout, truncated = page.stdout()[:MAX_OUTPUT_CHARS], page.truncated
            error = error or (page.errors[0] if page.errors else None)
    return {"ok": error is None, "stdout": stdout, "stderr": "", "truncated": truncated, "exit_code": 0, "error": error}


def same_value(actual, expected) -> bool:
    """型も同じかを確かめる（True と 1 を区別する。JavaScript の数は整数と小数を区別しない）。"""
    if isinstance(actual, bool) or isinstance(expected, bool):
        return actual is expected
    if isinstance(actual, (int, float)) and isinstance(expected, (int, float)):
        return actual == expected
    if type(actual) is not type(expected):
        return False
    if isinstance(actual, list):
        return len(actual) == len(expected) and all(map(same_value, actual, expected))
    if isinstance(actual, dict):
        return actual.keys() == expected.keys() and all(same_value(actual[key], expected[key]) for key in actual)
    return actual == expected


def show_value(value) -> str:
    if isinstance(value, dict) and set(value) == {"$"}:
        return value["$"]
    return json.dumps(value, ensure_ascii=False)


def normalize_output(text: str) -> str:
    return "\n".join(line.rstrip() for line in text.replace("\r\n", "\n").split("\n")).rstrip("\n")


def grade_case(files: dict, prepared: dict, grader: Grader, case: dict, time_limit: float) -> dict:
    hidden = bool(case.get("hidden", False))
    entry = {"name": case["name"], "hidden": hidden, "kind": "page", "passed": False,
             "expected": None, "actual": None, "stdout": "", "error": None}
    page = Page(files, prepared, time_limit)
    problems: list = []

    def check(checks: list) -> None:
        page.collect()
        problems.extend(one for one in grader.evaluate({**page.dump, "doctype": prepared["tree"]["doctype"]}, checks) if one)

    try:
        page.open()
        if "call" in case and not page.errors:
            entry["kind"] = "call"
            entry["call"] = f"{case['call']}({', '.join(show_value(one) for one in case['args'])})"
            result = page.call_function(case["call"], case["args"])
            page.collect()
            entry["actual"] = show_value(result["value"])
            if not hidden:
                entry["expected"] = show_value(case["expect"])
            if case.get("keep_args") and result["changed"]:
                raise PlayerError(make_error("grading", "ArgumentChanged", "渡された引数の中身が書き換わっています。新しい値を作って返してください。"))
            if not same_value(result["value"], case["expect"]):
                problems.append("戻り値が違います。")
        for step in case.get("steps", []):
            if page.errors or problems:
                break
            (name, argument), = step.items()
            if name == "check":
                check(argument if isinstance(argument, list) else [argument])
                continue
            try:
                page.send(name, argument)
            except PlayerError as exc:
                if exc.error["message"] != "NO_TARGET":
                    raise
                problems.append(f"操作する要素 {argument if isinstance(argument, str) else argument[0]} がありません。")
        page.collect()
        if not page.errors and not problems:
            check(case.get("checks", []))
        if "console" in case and not page.errors:
            entry["kind"] = "stdout"
            entry["actual"] = page.stdout()
            if not hidden:
                entry["expected"] = case["console"]
            if normalize_output(page.stdout()) != normalize_output(case["console"]):
                problems.append("console.log の出力が違います。")
        if any(one["kind"] == "submit" for one in page.notes) and not page.errors:
            problems.append("フォームが送信され、ページが読み込み直されます。event.preventDefault() を呼びます。")
        entry["error"] = page.errors[0] if page.errors else None
    except PlayerError as exc:
        entry["error"] = exc.error
    entry["stdout"] = page.stdout()[:MAX_OUTPUT_CHARS]
    entry["passed"] = entry["error"] is None and not problems
    if entry["kind"] == "page" and problems:
        entry["actual"] = "\n".join(problems)
    return entry


def grade(files: dict, cases: list, time_limit: float) -> dict:
    grader = Grader(time_limit)
    prepared = grader.prepare(files)
    error = first_error(prepared)
    results = []
    for case in cases:
        if error is not None:  # 読めないページは、どのテストも調べられない
            results.append({"name": case["name"], "hidden": bool(case.get("hidden", False)), "kind": "page", "passed": False,
                            "expected": None, "actual": None, "stdout": "", "error": error})
            continue
        entry = grade_case(files, prepared, grader, case, time_limit)
        results.append(entry)
        if entry["error"] and entry["error"]["name"] == "Timeout":
            error = entry["error"]  # 残りも同じように時間切れになるので、待たない
    return {"mode": "grade", "ok": True, "passed": all(one["passed"] for one in results),
            "passed_count": sum(one["passed"] for one in results), "total": len(results), "cases": results, "error": None}


def main() -> None:
    request = json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    if "cases" in request:
        result = grade(request["files"], request["cases"], request["js_timeout"])
    else:
        result = run_page(request["files"], request["js_timeout"])
    sys.stdout.buffer.write(json.dumps({"token": request["token"], "result": result}).encode("ascii"))
    sys.stdout.buffer.flush()


if __name__ == "__main__":
    main()
