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
import time
import traceback
import types

FILENAME = "main.py"
MAX_OUTPUT_CHARS = 100_000  # 結果として返す文字数
HARD_OUTPUT_CHARS = 1_000_000  # これを超えて出力したら実行を止める（終わらない print のループ対策）
SESSION_OUTPUT_CHARS = 4_000  # 常駐モードで 1 ティックに返す文字数
SESSION_HARD_OUTPUT_CHARS = 50_000  # 常駐モードで 1 ティックにこれを超えたら強制停止
SESSION_DEFAULT_ACTIONS = ("up", "down", "left", "right")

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
    "sys._current_frames", "sys.settrace", "sys.setprofile", "sys.monitoring.",
    "sys.addaudithook", "sys.remote_exec", "webbrowser.", "urllib.", "http.", "ftplib.", "smtplib.",
)

_WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_APPEND | os.O_TRUNC


class OutputLimitExceeded(BaseException):
    """出力が多すぎる。except Exception で受け止められないよう BaseException から作る。"""


def make_capped_output(keep: int = MAX_OUTPUT_CHARS, hard: int = HARD_OUTPUT_CHARS):
    """print() の出力を受け取るストリームと、結果を読む関数を返す。

    io.StringIO にため続けると、終わらない print のループでメモリを使い切ってしまうため。
    状態（parts / kept / total / keep / hard）をクロージャに閉じ込め、
    属性の書き換えで上限を回避できないようにする。
    """
    parts: list = []
    kept = 0
    total = 0
    limit_exc = OutputLimitExceeded
    _isinstance = isinstance
    _str = str
    _type = type
    _len = len

    class CappedOutput:
        __slots__ = ()

        @property
        def encoding(self) -> str:
            return "utf-8"

        @property
        def errors(self) -> str:
            return "strict"

        @property
        def closed(self) -> bool:
            return False

        def isatty(self) -> bool:
            return False

        def readable(self) -> bool:
            return False

        def seekable(self) -> bool:
            return False

        def writable(self) -> bool:
            return True

        def flush(self) -> None:
            pass

        def write(self, text) -> int:
            nonlocal kept, total
            if not _isinstance(text, _str):
                raise TypeError(f"write() argument must be str, not {_type(text).__name__}")
            n = _len(text)
            total += n
            if kept < keep:
                piece = text[: keep - kept]
                parts.append(piece)
                kept += _len(piece)
            if total > hard:
                raise limit_exc()
            return n

        def writelines(self, lines) -> None:
            for line in lines:
                self.write(line)

        def __setattr__(self, name: str, value) -> None:
            raise AttributeError(f"'{_type(self).__name__}' object attribute '{name}' is read-only")

        def __delattr__(self, name: str) -> None:
            raise AttributeError(f"'{_type(self).__name__}' object attribute '{name}' is read-only")

    def read() -> tuple[str, bool]:
        return "".join(parts), total > kept

    return CappedOutput(), read


class SandboxViolation(PermissionError):
    """ゲームのサンドボックスで禁止された操作。Python 自体のエラーではない。"""


class BlockedImport(ImportError):
    """許可リストにないモジュールの import。"""


class _BlockedFrame(ValueError):
    """sys._getframe の禁止。

    collections.namedtuple / typing / enum / dataclasses は内部で sys._getframe() を呼び、
    ValueError でフォールバックするため、ValueError のサブクラスにする。
    プレイヤーが直接呼んで捕捉しなかった場合は describe_error で SandboxError として扱う。
    """


def _python_roots() -> tuple:
    roots = {os.path.normcase(os.path.realpath(p)) for p in (sys.base_prefix, sys.base_exec_prefix)}
    return tuple(root.rstrip("\\/") + os.sep for root in roots)


def _make_safe_import():
    """許可リスト外のモジュールを sys.modules キャッシュ経由でも拒否する __import__ ラッパー。"""
    real_import = builtins.__import__
    allowed = ALLOWED_MODULES
    internal = INTERNAL_MODULES
    allowed_text = ", ".join(sorted(allowed))
    blocked_import_cls = BlockedImport
    _isinstance = isinstance
    _str = str
    _type = type
    _type_error = TypeError

    def safe_import(name, globals=None, locals=None, fromlist=(), level=0):
        if not _isinstance(name, _str):
            raise _type_error(f"__import__() argument 1 must be str, not {_type(name).__name__}")
        if level != 0:
            raise blocked_import_cls("このゲームでは相対インポートは使えません。")
        top = name.split(".")[0]
        if top in allowed or name in internal:
            return real_import(name, globals, locals, fromlist, level)
        raise blocked_import_cls(f"このゲームでは '{name}' モジュールは使えません。"
                                 f"使えるモジュール: {allowed_text}")

    return safe_import


def install_sandbox() -> None:
    """監査フックを入れる。一度入れると外せない。

    フックが参照する値・関数・例外クラスはすべてクロージャに束縛し、
    モジュールグローバルの書き換えで制限が無効化されないようにする。
    """
    for name in ALLOWED_MODULES | INTERNAL_MODULES:
        __import__(name)  # フックを入れる前に読み込んでおく
    # 許可モジュールが実行時に遅延 import する内部モジュールも先に読み込んでおく
    __import__("random").Random().seed("init")
    __import__("datetime").datetime.strptime("2026-01-01", "%Y-%m-%d")

    roots = _python_roots()
    allowed = ALLOWED_MODULES
    internal = INTERNAL_MODULES
    allowed_text = ", ".join(sorted(allowed))
    denied_prefixes = DENIED_EVENT_PREFIXES
    write_flags = _WRITE_FLAGS
    blocked_import_cls = BlockedImport
    violation_cls = SandboxViolation
    blocked_frame_cls = _BlockedFrame
    fsdecode = os.fsdecode
    abspath = os.path.abspath
    normcase = os.path.normcase
    _isinstance = isinstance
    _bytes = bytes
    _str = str
    _int = int
    _tuple = tuple
    _any = any

    def is_under(path: object) -> bool:
        if _isinstance(path, _bytes):
            path = fsdecode(path)
        if not _isinstance(path, _str):  # ファイル記述子（数値）での open は許可しない
            return False
        return normcase(abspath(path)).startswith(roots)

    def is_read_only(mode: object, flags: object) -> bool:
        if _isinstance(mode, _str):
            return not _any(c in mode for c in "wax+")
        if _isinstance(flags, _int):
            return flags & write_flags == 0
        return False

    def hook(event: str, args: tuple) -> None:
        if event == "import":
            name = args[0] or ""
            top = name.split(".")[0]
            if top in allowed or name in internal:
                return
            raise blocked_import_cls(f"このゲームでは '{name}' モジュールは使えません。"
                                     f"使えるモジュール: {allowed_text}")
        if event == "open":
            path, mode, flags = (_tuple(args) + (None, None, None))[:3]
            if is_read_only(mode, flags) and is_under(path):
                return
            raise violation_cls("このゲームではファイルを開けません。")
        if event in ("os.listdir", "os.scandir"):
            path = args[0] if args else "."
            if is_under(path if path is not None else "."):
                return
            raise violation_cls("このゲームではフォルダの中身を見られません。")
        if event == "sys._getframe":
            raise blocked_frame_cls("このゲームでは使えない操作です（sys._getframe）。")
        if event.startswith(denied_prefixes):
            raise violation_cls(f"このゲームでは使えない操作です（{event}）。")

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

    if isinstance(exc, (SandboxViolation, BlockedImport, _BlockedFrame)):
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


def make_values_equal():
    """2つの値が、タプル・リスト・辞書・集合の中身も含めて型と値が同じかを比べる関数を返す。

    循環参照や深い入れ子でも RecursionError で落ちないよう、明示的なスタックと訪問済みペアで反復比較する。
    監査フックと同様に、参照する組み込み関数・型・メソッドはすべてクロージャに束縛し、
    プレイヤーのコードによる builtins 等の書き換えで採点比較が無効化されないようにする。
    """
    _type = type
    _len = len
    _id = id
    _list = list
    _tuple = tuple
    _dict = dict
    _set = set
    _frozenset = frozenset
    _zip = zip
    _bool = bool
    _Exception = Exception
    _missing = object()
    _seq_types = (_list, _tuple)
    _set_types = (_set, _frozenset)
    _dict_items = dict.items
    _dict_pop = dict.pop
    _list_append = list.append
    _list_extend = list.extend
    _list_pop = list.pop
    _set_add = set.add

    def values_equal(actual: object, expected: object) -> bool:
        stack = [(actual, expected)]
        seen = _set()
        while stack:
            a, e = _list_pop(stack)
            ta = _type(a)
            if ta is not _type(e):
                return False
            if ta in _seq_types:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                _list_extend(stack, _zip(a, e))
            elif ta is _dict:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                expected_key_types = {_type(ek) for ek in e}
                expected_key_map = {ek: ek for ek in e}
                for ak, av in _list(_dict_items(a)):
                    if _type(ak) not in expected_key_types:
                        return False
                    try:
                        ek = _dict_pop(expected_key_map, ak, _missing)
                    except _Exception:
                        return False
                    if ek is _missing:
                        return False
                    _list_append(stack, (ak, ek))
                    _list_append(stack, (av, e[ek]))
            elif ta in _set_types:
                pair = (_id(a), _id(e))
                if pair in seen:
                    continue
                _set_add(seen, pair)
                if _len(a) != _len(e):
                    return False
                expected_elem_types = {_type(ee) for ee in e}
                expected_elem_map = {ee: ee for ee in e}
                for ae in _list(a):
                    if _type(ae) not in expected_elem_types:
                        return False
                    try:
                        ee = _dict_pop(expected_elem_map, ae, _missing)
                    except _Exception:
                        return False
                    if ee is _missing:
                        return False
                    _list_append(stack, (ae, ee))
            else:
                try:
                    same = _bool(a == e)
                except _Exception:
                    return False
                if not same:
                    return False
        return True

    return values_equal


values_equal = make_values_equal()


def _make_safe_repr():
    """返り値を表示用文字列にする関数を返す（深い入れ子や壊れた __repr__ でも落ちない）。"""
    _repr = repr
    _type = type
    _RecursionError = RecursionError
    _Exception = Exception

    def safe_repr(value: object) -> str:
        try:
            return _repr(value)[:2000]
        except _RecursionError:
            return f"<{_type(value).__name__}（入れ子が深すぎるため省略）>"
        except _Exception:
            return f"<{_type(value).__name__}（表示できません）>"

    return safe_repr


def _make_check_runner(checks: list):
    """採点用のチェックを事前解釈し、プレイヤーの関数を呼んで採点する関数を返す。

    args / expect の literal_eval と出力ストリームの作成はプレイヤーのコードを実行する前に済ませ、
    比較に使う組み込み関数・型・メソッドもすべてクロージャに束縛することで、
    プレイヤーによる builtins や ast の書き換えで採点が壊れないようにする。
    """
    parsed = []
    for check in checks:
        args_text = check.get("args", "").strip()
        args = literal(f"({args_text},)", "args") if args_text else ()
        expected = literal(check["expect"], "expect")
        parsed.append((check["call"], args, expected, make_capped_output(), make_capped_output()))

    _callable = callable
    _redirect_stdout = contextlib.redirect_stdout
    _redirect_stderr = contextlib.redirect_stderr
    _describe_error = describe_error
    _values_equal = make_values_equal()
    _safe_repr = _make_safe_repr()
    _filename = FILENAME
    _BaseException = BaseException
    _dict_get = dict.get
    _list_append = list.append

    def run_checks_bound(namespace: dict) -> list:
        results = []
        for call_name, args, expected, (out, read_out), (err, read_err) in parsed:
            entry = {"call": call_name, "passed": False, "actual": None,
                     "stdout": "", "stderr": "", "truncated": False, "error": None}
            _list_append(results, entry)
            function = _dict_get(namespace, call_name)
            if not _callable(function):
                entry["error"] = {"kind": "grading", "name": "MissingFunction",
                                  "message": f"関数 {call_name} が見つかりません。名前とつづりを確認してください。",
                                  "file": _filename, "line": None, "column": None, "traceback": []}
                continue
            try:
                with _redirect_stdout(out), _redirect_stderr(err):
                    actual = function(*args)
                    entry["actual"] = _safe_repr(actual)
                    entry["passed"] = _values_equal(actual, expected)
            except _BaseException as exc:  # プレイヤーの関数のエラーも採点の結果として返す
                entry["error"] = _describe_error(exc)
            entry["stdout"], out_truncated = read_out()
            entry["stderr"], err_truncated = read_err()
            entry["truncated"] = out_truncated or err_truncated
        return results

    return run_checks_bound


def run_checks(namespace: dict, checks: list) -> list:
    """プレイヤーの関数を呼んで、返した値を期待した値と比べる。

    check: {"call": 関数名, "args": "1, 2", "expect": "(1, 2)"}
    一致の条件：タプル・リスト・辞書・集合の中身も含めて再帰的に型が同じで値が一致。
    3 と 3.0、(1, 2) と [1, 2]、(3, 4) と (3.0, 4.0) は別物として扱う。
    """
    return _make_check_runner(checks)(namespace)


def run(source: str, checks: list | None = None, grading: bool = False,
        namespace: dict | None = None) -> dict:
    result = {"ok": True, "stdout": "", "stderr": "", "truncated": False, "error": None, "exit_code": None}
    if checks:
        result["checks"] = []
    out, read_out = make_capped_output()
    err, read_err = make_capped_output()
    try:
        code = compile(source, FILENAME, "exec")
    except SyntaxError as exc:
        result.update(ok=False, error=describe_error(exc))
        return result

    check_runner = _make_check_runner(checks) if checks else None
    _any = any
    _isinstance = isinstance
    _exit_code_types = (int, type(None))
    _str = str
    _SystemExit = SystemExit
    _BaseException = BaseException
    _describe_error = describe_error
    _dict_get = dict.get

    player_builtins = dict(vars(builtins))
    player_builtins["__import__"] = _make_safe_import()
    if grading:
        player_builtins["input"] = _grading_input
    if namespace is None:
        namespace = {}
    namespace["__name__"] = "__main__"
    namespace["__builtins__"] = player_builtins
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            exec(code, namespace)
    except _SystemExit as exc:
        result["exit_code"] = exc.code if _isinstance(exc.code, _exit_code_types) else _str(exc.code)
    except _BaseException as exc:  # プレイヤーのコードのエラーはすべて結果として返す
        result.update(ok=False, error=_describe_error(exc))
    if check_runner is not None and result["ok"]:
        result["checks"] = check_runner(namespace)
        if _any(_dict_get(check, "truncated") for check in result["checks"]):
            result["truncated"] = True

    for key, reader in (("stdout", read_out), ("stderr", read_err)):
        text, truncated = reader()
        if truncated:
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
    checks = request.get("checks")
    grading = bool(request.get("grading", False))
    token = request.get("token")
    stdin_text = request.get("stdin", "").replace("\r\n", "\n")
    del request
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
    # sys.modules["__main__"] をプレイヤー用の空モジュールに差し替え、worker.py への到達を防ぐ。
    player_main = types.ModuleType("__main__")
    player_main.__file__ = FILENAME
    sys.modules["__main__"] = player_main
    result = run(source, checks, grading, namespace=player_main.__dict__)
    payload = {"token": token, "result": result} if token is not None else result
    with channel:
        channel.write(json.dumps(payload, ensure_ascii=False))


def _make_state_converter():
    """JSON 由来の state 辞書の座標リストを、Python のタプル (x, y) へ変換する関数を返す。"""
    _dict = dict
    _list = list
    _tuple = tuple
    _isinstance = isinstance
    _dict_items = dict.items
    _point_keys = frozenset({"head", "target"})
    _point_list_keys = frozenset({"body", "obstacles"})

    def convert(raw_state: object) -> dict:
        if not _isinstance(raw_state, _dict):
            return {}
        result = {}
        for key, value in _dict_items(raw_state):
            if key in _point_keys and _isinstance(value, _list):
                result[key] = _tuple(value)
            elif key in _point_list_keys and _isinstance(value, _list):
                result[key] = [_tuple(item) if _isinstance(item, _list) else item for item in value]
            else:
                result[key] = value
        return result

    return convert


def run_session_main() -> None:
    """常駐セッションモード（--session）。

    記述子 0（stdin）と 1（stdout）を両方退避して /dev/null へ差し替え、
    プレイヤーのコードがプロトコル入出力を盗み読み・破壊できないようにする。
    """
    proto_in_fd = os.dup(0)
    devnull_r = os.open(os.devnull, os.O_RDONLY)
    os.dup2(devnull_r, 0)
    os.close(devnull_r)

    proto_out_fd = os.dup(1)
    devnull_w = os.open(os.devnull, os.O_WRONLY)
    os.dup2(devnull_w, 1)
    os.close(devnull_w)
    sys.__stdout__.flush()

    proto_in = os.fdopen(proto_in_fd, "rb")
    proto_out = os.fdopen(proto_out_fd, "wb")
    sys.stdin = io.StringIO("")

    install_sandbox()
    # sys.modules["__main__"] をプレイヤー用の空モジュールに差し替え、worker.py への到達を防ぐ。
    player_main = types.ModuleType("__main__")
    player_main.__file__ = FILENAME
    sys.modules["__main__"] = player_main

    # プレイヤーコード実行前に必要な関数・型・メソッドをすべてローカルに束縛する。
    _json_encode = json.JSONEncoder(ensure_ascii=True).encode
    _json_decode = json.JSONDecoder().decode
    _read_line = proto_in.readline
    _write_bytes = proto_out.write
    _flush_out = proto_out.flush
    _close_in = proto_in.close
    _close_out = proto_out.close
    _monotonic = time.monotonic
    _compile = compile
    _exec = exec
    _callable = callable
    _isinstance = isinstance
    _type = type
    _str = str
    _int = int
    _dict = dict
    _list = list
    _tuple = tuple
    _frozenset = frozenset
    _dict_get = dict.get
    _str_encode = str.encode
    _bytes_decode = bytes.decode
    _SyntaxError = SyntaxError
    _BaseException = BaseException
    _OSError = OSError
    _redirect_stdout = contextlib.redirect_stdout
    _redirect_stderr = contextlib.redirect_stderr
    _StringIO = io.StringIO
    _sys = sys
    _describe_error = describe_error
    _make_capped_output = make_capped_output
    _safe_repr = _make_safe_repr()
    _convert_state = _make_state_converter()
    _filename = FILENAME
    _keep_chars = SESSION_OUTPUT_CHARS
    _hard_chars = SESSION_HARD_OUTPUT_CHARS
    _default_actions = SESSION_DEFAULT_ACTIONS
    _safe_import = _make_safe_import()
    _base_builtins = dict(vars(builtins))

    def send_packet(payload: dict) -> bool:
        raw = _str_encode(_json_encode(payload), "utf-8") + b"\n"
        try:
            _write_bytes(raw)
            _flush_out()
            return True
        except _OSError:
            return False

    def send_envelope(token: object, result: dict) -> bool:
        if token is not None:
            return send_packet({"token": token, "result": result})
        return send_packet(result)

    try:
        # Python 起動と install_sandbox() の完了を runner.py に通知する（init_timeout に起動時間を含めないため）。
        if not send_packet({"op": "ready"}):
            return

        raw_init = _read_line()
        if not raw_init:
            return
        init_req = _json_decode(_bytes_decode(raw_init, "utf-8"))
        source = init_req["code"]
        entry_name = _dict_get(init_req, "entry", "update")
        raw_actions = _dict_get(init_req, "actions")
        if _isinstance(raw_actions, _list) and raw_actions:
            valid_actions_order = _tuple(_str(a) for a in raw_actions)
        else:
            valid_actions_order = _default_actions
        valid_actions_set = _frozenset(valid_actions_order)
        allowed_actions_label = "・".join(f"'{a}'" for a in valid_actions_order)
        init_token = _dict_get(init_req, "token")
        del init_req, raw_init

        t0 = _monotonic()
        init_out, read_init_out = _make_capped_output(_keep_chars, _hard_chars)
        init_err, read_init_err = _make_capped_output(_keep_chars, _hard_chars)
        init_result = {
            "protocol": 1,
            "op": "init",
            "ok": True,
            "stdout": "",
            "stderr": "",
            "truncated": False,
            "elapsed_ms": 0,
            "error": None,
        }

        namespace = player_main.__dict__
        player_builtins = _dict(_base_builtins)
        player_builtins["__import__"] = _safe_import
        namespace["__name__"] = "__main__"
        namespace["__builtins__"] = player_builtins

        compiled = None
        try:
            compiled = _compile(source, _filename, "exec")
        except _SyntaxError as exc:
            init_result["ok"] = False
            init_result["error"] = _describe_error(exc)

        if init_result["ok"]:
            _sys.stdin = _StringIO("")
            try:
                with _redirect_stdout(init_out), _redirect_stderr(init_err):
                    _exec(compiled, namespace)
            except _BaseException as exc:
                init_result["ok"] = False
                init_result["error"] = _describe_error(exc)

        entry_fn = None
        if init_result["ok"]:
            candidate = _dict_get(namespace, entry_name)
            if not _callable(candidate):
                init_result["ok"] = False
                init_result["error"] = {
                    "kind": "game",
                    "name": "MissingFunction",
                    "message": f"関数 {entry_name} が見つかりません。def {entry_name}(state): の形で書いてください。",
                    "file": _filename,
                    "line": None,
                    "column": None,
                    "traceback": [],
                }
            else:
                entry_fn = candidate

        out_text, out_trunc = read_init_out()
        err_text, err_trunc = read_init_err()
        init_result["stdout"] = out_text
        init_result["stderr"] = err_text
        init_result["truncated"] = out_trunc or err_trunc
        init_result["elapsed_ms"] = _int((_monotonic() - t0) * 1000)
        if not send_envelope(init_token, init_result):
            return
        del init_token
        if not init_result["ok"]:
            return

        while True:
            raw_line = _read_line()
            if not raw_line:
                break
            req = _json_decode(_bytes_decode(raw_line, "utf-8"))
            op = _dict_get(req, "op")
            token = _dict_get(req, "token")
            if op == "quit":
                send_envelope(token, {"protocol": 1, "op": "quit", "ok": True})
                break
            if op != "tick":
                if not send_envelope(token, {
                    "protocol": 1,
                    "op": _str(op or ""),
                    "ok": False,
                    "error": {
                        "kind": "crash",
                        "name": "BadRequest",
                        "message": f"対応していない操作です: {op}",
                        "file": None,
                        "line": None,
                        "column": None,
                        "traceback": [],
                    },
                }):
                    break
                continue

            seq = _dict_get(req, "seq", 0)
            py_state = _convert_state(_dict_get(req, "state"))
            del req, raw_line

            t_tick = _monotonic()
            tick_out, read_tick_out = _make_capped_output(_keep_chars, _hard_chars)
            tick_err, read_tick_err = _make_capped_output(_keep_chars, _hard_chars)
            tick_result = {
                "protocol": 1,
                "op": "tick",
                "seq": seq,
                "ok": True,
                "action": None,
                "stdout": "",
                "stderr": "",
                "truncated": False,
                "elapsed_ms": 0,
                "error": None,
            }

            _sys.stdin = _StringIO("")
            try:
                with _redirect_stdout(tick_out), _redirect_stderr(tick_err):
                    action = entry_fn(py_state)
            except _BaseException as exc:
                tick_result["ok"] = False
                tick_result["error"] = _describe_error(exc)
            else:
                if _type(action) is _str and action in valid_actions_set:
                    tick_result["action"] = action
                else:
                    tick_result["ok"] = False
                    tick_result["error"] = {
                        "kind": "game",
                        "name": "InvalidAction",
                        "message": (f"{entry_name}() は {allowed_actions_label} のどれかの文字列を返す必要があります"
                                    f"（返された値: {_safe_repr(action)}）。"),
                        "file": _filename,
                        "line": None,
                        "column": None,
                        "traceback": [],
                    }

            out_text, out_trunc = read_tick_out()
            err_text, err_trunc = read_tick_err()
            tick_result["stdout"] = out_text
            tick_result["stderr"] = err_text
            tick_result["truncated"] = out_trunc or err_trunc
            tick_result["elapsed_ms"] = _int((_monotonic() - t_tick) * 1000)
            if not send_envelope(token, tick_result):
                break
            del token
    finally:
        for close_fn in (_close_in, _close_out):
            try:
                close_fn()
            except _OSError:
                pass


if __name__ == "__main__":
    if "--session" in sys.argv[1:]:
        run_session_main()
    else:
        main()
