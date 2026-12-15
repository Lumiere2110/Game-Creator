"""プレイヤーのプログラムを1つ実行し、結果を JSON で標準出力に書く。

runner.py から別プロセスとして起動される。プログラムは標準入力から受け取る。

このプロセスの中で受け持つ制限（サンドボックス）：
- import できるモジュールを許可リストに限る
- ファイルの読み書き・フォルダの一覧を禁止する（Python 本体のフォルダの読み取りだけ許可）
- ネットワーク・サブプロセス・スレッド・ctypes などを禁止する

時間・メモリ・プロセス数・出力量の制限は外側の runner.py が OS の機能で受け持つ。

注意：sys.addaudithook は完全なセキュリティ境界ではない（docs/architecture.md 参照）。
入力：input() は依頼の stdin を1行ずつ読む（EchoInput）。

-I で起動されるため、このファイルは他のファイルを import できない。すべてここに書く。
"""

import ast
import builtins
import contextlib
import io
import json
import os
import sys
import traceback

FILENAME = "main.py"
MAX_OUTPUT_CHARS = 100_000  # 結果として返す文字数
HARD_OUTPUT_CHARS = 1_000_000  # これを超えて出力したら実行を止める（終わらない print のループ対策）

# プレイヤーが import できるモジュール（標準ライブラリのうち、外の世界に触れないもの）。
ALLOWED_MODULES = frozenset({
    "abc", "bisect", "collections", "copy", "dataclasses", "datetime", "decimal",
    "enum", "fractions", "functools", "heapq", "itertools", "json", "math",
    "operator", "random", "re", "statistics", "string", "textwrap", "time", "typing",
})
# 許可したモジュールが内部で後から読み込むもの。プレイヤーが直接 import してもよい安全なものに限る。
INTERNAL_MODULES = frozenset({"_strptime"})

# 名前がこれで始まる監査イベントはすべて禁止する。
DENIED_EVENT_PREFIXES = (
    "socket.", "subprocess.", "shutil.", "ctypes.", "winreg.", "msvcrt.", "mmap.",
    "os.system", "os.exec", "os.spawn", "os.posix_spawn", "os.fork", "os.forkpty",
    "os.startfile", "os.kill", "os.killpg", "os.remove", "os.rename", "os.rmdir",
    "os.mkdir", "os.chmod", "os.chown", "os.chflags", "os.chdir", "os.symlink",
    "os.link", "os.truncate", "os.utime", "os.putenv", "os.unsetenv",
    "os.add_dll_directory", "os.setxattr", "os.removexattr",
    "_thread.start_new_thread", "gc.get_objects", "gc.get_referrers", "gc.get_referents",
    "sys.remote_exec", "webbrowser.", "urllib.", "http.", "ftplib.", "smtplib.",
)

_WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_APPEND | os.O_TRUNC


class OutputLimitExceeded(BaseException):
    """出力が多すぎる。except Exception で受け止められないよう BaseException から作る。"""


class CappedOutput(io.TextIOBase):
    """print() の出力を受け取る。先頭の keep 文字だけ覚え、hard 文字を超えたら止める。

    io.StringIO にため続けると、終わらない print のループでメモリを使い切ってしまうため。
    """

    def __init__(self, keep: int = MAX_OUTPUT_CHARS, hard: int = HARD_OUTPUT_CHARS):
        super().__init__()
        self._parts: list = []
        self._kept = 0
        self.total = 0
        self.keep, self.hard = keep, hard

    def writable(self) -> bool:
        return True

    def write(self, text) -> int:
        if not isinstance(text, str):
            raise TypeError(f"write() argument must be str, not {type(text).__name__}")
        self.total += len(text)
        if self._kept < self.keep:
            piece = text[: self.keep - self._kept]
            self._parts.append(piece)
            self._kept += len(piece)
        if self.total > self.hard:
            raise OutputLimitExceeded()
        return len(text)

    def getvalue(self) -> str:
        return "".join(self._parts)

    @property
    def truncated(self) -> bool:
        return self.total > self._kept


class SandboxViolation(PermissionError):
    """ゲームのサンドボックスで禁止された操作。Python 自体のエラーではない。"""


class BlockedImport(ImportError):
    """許可リストにないモジュールの import。"""


def _python_roots() -> tuple:
    roots = {os.path.normcase(os.path.realpath(p)) for p in (sys.base_prefix, sys.base_exec_prefix)}
    return tuple(root.rstrip("\\/") + os.sep for root in roots)


def _under(path: object, roots: tuple) -> bool:
    if isinstance(path, bytes):
        path = os.fsdecode(path)
    if not isinstance(path, str):  # ファイル記述子（数値）での open は許可しない
        return False
    return os.path.normcase(os.path.abspath(path)).startswith(roots)


def _is_read_only(mode: object, flags: object) -> bool:
    if isinstance(mode, str):
        return not any(c in mode for c in "wax+")
    if isinstance(flags, int):
        return flags & _WRITE_FLAGS == 0
    return False


def install_sandbox() -> None:
    """監査フックを入れる。一度入れると外せない。"""
    for name in ALLOWED_MODULES | INTERNAL_MODULES:
        __import__(name)  # フックを入れる前に読み込んでおく
    roots = _python_roots()

    def hook(event: str, args: tuple) -> None:
        if event == "import":
            name = args[0] or ""
            top = name.split(".")[0]
            if top in ALLOWED_MODULES or name in INTERNAL_MODULES:
                return
            raise BlockedImport(f"このゲームでは '{name}' モジュールは使えません。"
                                f"使えるモジュール: {', '.join(sorted(ALLOWED_MODULES))}")
        if event == "open":
            path, mode, flags = (tuple(args) + (None, None, None))[:3]
            if _is_read_only(mode, flags) and _under(path, roots):
                return
            raise SandboxViolation("このゲームではファイルを開けません。")
        if event in ("os.listdir", "os.scandir"):
            path = args[0] if args else "."
            if _under(path if path is not None else ".", roots):
                return
            raise SandboxViolation("このゲームではフォルダの中身を見られません。")
        if event.startswith(DENIED_EVENT_PREFIXES):
            raise SandboxViolation(f"このゲームでは使えない操作です（{event}）。")

    sys.addaudithook(hook)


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

    if isinstance(exc, (SandboxViolation, BlockedImport)):
        info["kind"] = "sandbox"
        info["name"] = "SandboxError"
    elif isinstance(exc, OutputLimitExceeded):
        info["kind"] = "limit"
        info["name"] = "OutputLimit"
        info["message"] = "出力が多すぎるため実行を止めました。print() が終わらないループの中にないか確認してください。"
    elif isinstance(exc, MemoryError):
        info["kind"] = "limit"
        info["name"] = "MemoryLimit"
        info["message"] = "使えるメモリの上限を超えました。とても大きなリストや文字列を作っていないか確認してください。"

    frames = [f for f in traceback.extract_tb(exc.__traceback__) if f.filename == FILENAME]
    info["traceback"] = [{"line": f.lineno, "function": f.name} for f in frames]
    if frames:
        info["line"] = frames[-1].lineno
    return info


def _grading_input(prompt: object = "") -> str:
    """採点用の input()。メッセージも入力した文字も出力に書かない（出力の比較に混ぜないため）。

    1行読んで末尾の改行を取る。入力が尽きたら本物の input() と同じ EOFError を出す。
    """
    line = sys.stdin.readline()
    if not line:
        raise EOFError("EOF when reading a line")
    return line[:-1] if line.endswith("\n") else line


def literal(text: str, what: str) -> object:
    """教材に書かれた Python のリテラル（数・文字列・タプル・リストなど）を値にする。"""
    try:
        return ast.literal_eval(text)
    except (ValueError, SyntaxError, TypeError, MemoryError, RecursionError) as exc:
        raise ValueError(f"教材の {what} を読めません: {text!r}") from exc


def run_checks(namespace: dict, checks: list) -> list:
    """プレイヤーの関数を呼んで、返した値を期待した値と比べる。

    check: {"call": 関数名, "args": "1, 2", "expect": "(1, 2)"}
    一致の条件：型が同じで、== が True。3 と 3.0、(1, 2) と [1, 2] は別物として扱う。
    """
    results = []
    for check in checks:
        entry = {"call": check["call"], "passed": False, "actual": None, "stdout": "", "error": None}
        results.append(entry)
        args_text = check.get("args", "").strip()
        args = literal(f"({args_text},)", "args") if args_text else ()
        expected = literal(check["expect"], "expect")
        function = namespace.get(check["call"])
        if not callable(function):
            entry["error"] = {"kind": "grading", "name": "MissingFunction",
                              "message": f"関数 {check['call']} が見つかりません。名前とつづりを確認してください。",
                              "file": FILENAME, "line": None, "column": None, "traceback": []}
            continue
        out = CappedOutput()
        try:
            with contextlib.redirect_stdout(out):
                actual = function(*args)
        except BaseException as exc:  # プレイヤーの関数のエラーも採点の結果として返す
            entry["error"] = describe_error(exc)
        else:
            entry["actual"] = repr(actual)[:2000]
            entry["passed"] = type(actual) is type(expected) and actual == expected
        entry["stdout"] = out.getvalue()
    return results


def run(source: str, checks: list | None = None, grading: bool = False) -> dict:
    result = {"ok": True, "stdout": "", "stderr": "", "truncated": False, "error": None, "exit_code": None}
    if checks:
        result["checks"] = []
    out, err = CappedOutput(), CappedOutput()
    try:
        code = compile(source, FILENAME, "exec")
    except SyntaxError as exc:
        result.update(ok=False, error=describe_error(exc))
        return result

    player_builtins = dict(vars(builtins), input=_grading_input) if grading else builtins
    namespace = {"__name__": "__main__", "__builtins__": player_builtins}
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            exec(code, namespace)
    except SystemExit as exc:
        result["exit_code"] = exc.code if isinstance(exc.code, (int, type(None))) else str(exc.code)
    except BaseException as exc:  # プレイヤーのコードのエラーはすべて結果として返す
        result.update(ok=False, error=describe_error(exc))
    if checks and result["ok"]:
        result["checks"] = run_checks(namespace, checks)

    for key, buffer in (("stdout", out), ("stderr", err)):
        text = buffer.getvalue()
        if buffer.truncated:
            result["truncated"] = True
        result[key] = text
    return result


class EchoInput(io.StringIO):
    """input() に渡す文字。読んだ行は端末と同じように出力にも表示する。

    標準入力が端末でないとき、組み込みの input() はプロンプトを sys.stdout に書き、
    sys.stdin.readline() で1行読む。入力が尽きたら EOFError になる（Python 本来の動き）。
    """

    def readline(self, size=-1):
        line = super().readline(size)
        if line:
            sys.stdout.write(line if line.endswith("\n") else line + "\n")
        return line


def main() -> None:
    request = json.loads(sys.stdin.read())
    source = request["code"]
    grading = bool(request.get("grading", False))
    stdin_text = request.get("stdin", "").replace("\r\n", "\n")
    sys.stdin = io.StringIO(stdin_text) if grading else EchoInput(stdin_text)

    # 結果を書く出口を確保してから、標準出力（記述子1）を捨て先につなぎ替える。
    # プレイヤーのコードが sys.__stdout__ に直接書いても、結果の JSON は壊れない。
    result_fd = os.dup(1)
    devnull = os.open(os.devnull, os.O_WRONLY)
    os.dup2(devnull, 1)
    os.close(devnull)
    sys.__stdout__.flush()
    channel = os.fdopen(result_fd, "w", encoding="utf-8")  # サンドボックスの後では開けないので先に開く

    install_sandbox()
    result = run(source, request.get("checks"), grading)
    with channel:
        channel.write(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
