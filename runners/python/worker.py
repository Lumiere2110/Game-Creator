"""プレイヤーのプログラムを1つ実行し、結果を JSON で標準出力に書く。

runner.py から別プロセスとして起動される。プログラムは標準入力から受け取る。
制限（時間・メモリなど）は外側の runner.py が受け持つ。
"""

import contextlib
import io
import json
import sys
import traceback

FILENAME = "main.py"
MAX_OUTPUT_CHARS = 100_000


def describe_error(exc: BaseException) -> dict:
    """例外を、画面に出しやすい形の辞書にする。"""
    info = {
        "kind": "runtime",
        "name": type(exc).__name__,
        "message": str(exc),
        "file": FILENAME,
        "line": None,
        "column": None,
        "traceback": [],
    }
    if isinstance(exc, SyntaxError):  # IndentationError と TabError も含む
        info["kind"] = "syntax"
        info["message"] = exc.msg
        if exc.filename == FILENAME:
            info["line"] = exc.lineno
            info["column"] = exc.offset
        return info

    frames = [f for f in traceback.extract_tb(exc.__traceback__) if f.filename == FILENAME]
    info["traceback"] = [{"line": f.lineno, "function": f.name} for f in frames]
    if frames:
        info["line"] = frames[-1].lineno
    return info


def run(source: str) -> dict:
    result = {"ok": True, "stdout": "", "truncated": False, "error": None, "exit_code": None}
    output = io.StringIO()
    try:
        code = compile(source, FILENAME, "exec")
    except SyntaxError as exc:
        result.update(ok=False, error=describe_error(exc))
        return result

    namespace = {"__name__": "__main__", "__builtins__": __builtins__}
    try:
        with contextlib.redirect_stdout(output):
            exec(code, namespace)
    except SystemExit as exc:
        result["exit_code"] = exc.code
    except BaseException as exc:  # プレイヤーのコードのエラーはすべて結果として返す
        result.update(ok=False, error=describe_error(exc))

    text = output.getvalue()
    if len(text) > MAX_OUTPUT_CHARS:
        text = text[:MAX_OUTPUT_CHARS]
        result["truncated"] = True
    result["stdout"] = text
    return result


def main() -> None:
    source = sys.stdin.read()
    sys.stdin = io.StringIO("")  # input() はまだ使えない（段階2で対応）
    result = run(source)
    sys.__stdout__.write(json.dumps(result, ensure_ascii=False))
    sys.__stdout__.flush()


if __name__ == "__main__":
    main()
