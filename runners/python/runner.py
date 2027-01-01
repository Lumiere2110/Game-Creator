"""Game Creator の Python ランナー。

標準入力から JSON の依頼を1つ読み、標準出力に JSON の結果を1つ書く。

    依頼: {"protocol": 1, "code": "print('hi')", "stdin": "", "timeout": 5}
    結果: {"protocol": 1, "ok": true, "stdout": "hi\\n", "error": null, ...}

ファイルで受け渡すこともできる（Godot から呼ぶときはこちら。OS ごとの文字コードの違いを避ける）。

    python runner.py --request-file 依頼.json --response-file 結果.json

常駐セッションモード（段階5・ゲーム実行用）：

    python runner.py --session [--code-file コード.py]

標準入出力で 1 行 1 JSON（NDJSON）の init / tick / quit をやり取りする。

プレイヤーのコードは worker.py を別プロセスで起動して実行する。
このファイルは外側の制限を受け持つ：
- 時間：ウォールクロックのタイムアウト
- メモリ・CPU 時間・子プロセス：limits.py（OS の機能）
- 出力量：worker から受け取るバイト数の上限
- 作業フォルダ：実行ごとに空の一時フォルダ
ファイル・ネットワーク・import の制限は worker.py の中のサンドボックスが受け持つ。
"""

import argparse
import json
import os
import queue
import secrets
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from limits import ProcessLimiter  # noqa: E402
import grader  # noqa: E402
import snake_sim  # noqa: E402

PROTOCOL = 1
WORKER = Path(__file__).resolve().with_name("worker.py")
DEFAULT_TIMEOUT = 5.0
MAX_TIMEOUT = 30.0
MEMORY_LIMIT_BYTES = 256 * 1024 * 1024
MAX_PIPE_BYTES = 2 * 1024 * 1024
MAX_STDIN_CHARS = 100_000
CPU_GRACE_SECONDS = 2.0

SESSION_DEFAULT_INIT_TIMEOUT = 2.0
SESSION_MAX_INIT_TIMEOUT = 5.0
SESSION_DEFAULT_TICK_TIMEOUT = 0.2
SESSION_MAX_TICK_TIMEOUT = 1.0
SESSION_DEFAULT_TIMEOUT = 300.0
SESSION_DEFAULT_CPU_LIMIT = 30.0
SESSION_MAX_LINE_BYTES = 512 * 1024
SESSION_MAX_CODE_CHARS = 512 * 1024
SESSION_WORKER_STARTUP_TIMEOUT = 15.0  # Python 起動 + 許可モジュール事前読み込みの待ち上限
SESSION_DEFAULT_ACTIONS = ("up", "down", "left", "right")
DEFAULT_SAMPLE_STATE = {
    "width": 20,
    "height": 15,
    "tick": 0,
    "score": 0,
    "direction": "right",
    "head": [10, 7],
    "body": [[10, 7], [9, 7], [8, 7]],
    "target": [14, 7],
    "obstacles": [],
    "input": None,
}
# POSIX で CPU 時間の上限を超えたときに送られるシグナル（Windows にはない）
_SIGXCPU = getattr(__import__("signal"), "SIGXCPU", None)


def _error(kind: str, name: str, message: str) -> dict:
    return {"kind": kind, "name": name, "message": message,
            "file": None, "line": None, "column": None, "traceback": []}


def _failure(error: dict, exit_code=None) -> dict:
    return {"protocol": PROTOCOL, "ok": False, "stdout": "", "stderr": "", "truncated": False,
            "exit_code": exit_code, "error": error}


def _worker_env() -> dict:
    """子プロセスに渡す環境変数。必要最小限にする。"""
    env = {}
    for key in ("SYSTEMROOT", "PATH"):  # Windows では SYSTEMROOT がないと起動に失敗することがある
        if key in os.environ:
            env[key] = os.environ[key]
    return env


class _CappedReader(threading.Thread):
    """パイプを読み、上限を超えたらプロセスを止める。"""

    def __init__(self, stream, proc: subprocess.Popen, limit: int):
        super().__init__(daemon=True)
        self.stream, self.proc, self.limit = stream, proc, limit
        self.chunks: list = []
        self.size = 0
        self.overflow = False

    def run(self) -> None:
        while True:
            chunk = self.stream.read(65536)
            if not chunk:
                break
            self.size += len(chunk)
            if self.size > self.limit:
                self.overflow = True
                self.proc.kill()
                break
            self.chunks.append(chunk)
        self.stream.close()

    def text(self) -> str:
        return b"".join(self.chunks).decode("utf-8", errors="replace")


def run_code(source: str, timeout: float = DEFAULT_TIMEOUT, memory_bytes: int = MEMORY_LIMIT_BYTES,
             stdin: str = "", checks: list | None = None, grading: bool = False) -> dict:
    """source を実行する。stdin は input() が1行ずつ読む文字。

    checks を渡すと、実行の後でプレイヤーの関数を呼んで結果を比べる（grader.py が使う）。
    grading が True のときは、input() のメッセージと入力した文字を出力に書かない。
    """
    return run_worker(WORKER, {"code": source, "stdin": stdin, "checks": checks or [], "grading": grading},
                      timeout, memory_bytes)


def run_worker(worker: Path, payload: dict, timeout: float, memory_bytes: int = MEMORY_LIMIT_BYTES) -> dict:
    """worker を制限つきの別プロセスで起動し、payload を渡して結果を受け取る（runners/web も使う）。"""
    timeout = max(0.1, min(float(timeout), MAX_TIMEOUT))
    command = [sys.executable, "-I", "-B", "-X", "utf8", str(worker)]
    # CPU 時間の上限は予備の安全策。先に壁時計のタイムアウトが効くよう、少し長くする。
    limiter = ProcessLimiter(memory_bytes, timeout + CPU_GRACE_SECONDS)
    token = secrets.token_hex(16)
    timed_out = False

    with tempfile.TemporaryDirectory(prefix="gc_run_") as workdir:
        proc = subprocess.Popen(
            command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            cwd=workdir, env=_worker_env(), **limiter.popen_kwargs(),
        )
        try:
            limiter.attach(proc)
            readers = [_CappedReader(proc.stdout, proc, MAX_PIPE_BYTES),
                       _CappedReader(proc.stderr, proc, MAX_PIPE_BYTES)]
            for reader in readers:
                reader.start()
            try:
                proc.stdin.write(json.dumps({**payload, "token": token}, ensure_ascii=False).encode("utf-8"))
                proc.stdin.close()
            except (BrokenPipeError, OSError):
                pass  # worker が先に終わった。結果は下で判定する
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                timed_out = True
                proc.kill()
                proc.wait()
            for reader in readers:
                reader.join()
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            limiter.close()

    out_reader, err_reader = readers
    if timed_out or (_SIGXCPU is not None and proc.returncode == -_SIGXCPU):
        return _failure(_error("limit", "Timeout", f"{timeout:g} 秒以内に終わりませんでした。"
                                                   "終わらないループがないか確認してください。"))
    if out_reader.overflow or err_reader.overflow:
        return _failure(_error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"))
    try:
        envelope = json.loads(out_reader.text())
    except json.JSONDecodeError:
        message = err_reader.text().strip()[-2000:]
        return _failure(_error("crash", "RunnerCrash",
                               message or f"実行プロセスが異常終了しました（終了コード {proc.returncode}）。"
                                          "メモリや CPU 時間の上限を超えた可能性があります。"),
                        exit_code=proc.returncode)
    if (not isinstance(envelope, dict)
            or not isinstance(envelope.get("token"), str)
            or not secrets.compare_digest(envelope["token"], token)
            or not isinstance(envelope.get("result"), dict)):
        return _failure(_error("crash", "RunnerCrash", "実行結果が正しく返りませんでした。"),
                        exit_code=proc.returncode)
    result = envelope["result"]
    result["protocol"] = PROTOCOL
    return result


def load_request(text: str) -> object:
    """依頼の JSON を読む。Godot は JSON の数をすべて小数で持ち、300 を 300.0 と書いて送るので、整数に戻す。"""
    def number(raw: str) -> int | float:
        value = float(raw)
        return int(value) if value.is_integer() else value

    return json.loads(text, parse_float=number)


def handle_request(request: object) -> dict:
    if not isinstance(request, dict) or not isinstance(request.get("code"), str):
        return _failure(_error("crash", "BadRequest", "依頼に code（文字列）がありません"))
    if request.get("protocol", PROTOCOL) != PROTOCOL:
        return _failure(_error("crash", "BadRequest", f"対応していないプロトコルです: {request.get('protocol')}"))
    stdin = request.get("stdin", "")
    if not isinstance(stdin, str):
        return _failure(_error("crash", "BadRequest", "stdin は文字列にしてください"))
    if len(stdin) > MAX_STDIN_CHARS:
        return _failure(_error("limit", "InputLimit", f"入力が長すぎます（{MAX_STDIN_CHARS} 文字まで）。"))
    timeout = request.get("timeout", DEFAULT_TIMEOUT)
    if isinstance(timeout, bool) or not isinstance(timeout, (int, float)):
        return _failure(_error("crash", "BadRequest", "timeout は数値にしてください"))
    sim_timeout = request.get("sim_timeout")
    if sim_timeout is not None and (isinstance(sim_timeout, bool) or not isinstance(sim_timeout, (int, float))):
        return _failure(_error("crash", "BadRequest", "sim_timeout は数値にしてください"))
    if "cases" in request:
        problems = grader.check_cases(request["cases"])
        if problems:
            return _failure(_error("crash", "BadRequest", "採点のテストが正しくありません: " + " / ".join(problems)))
        has_sim = any(isinstance(c, dict) and "sim" in c for c in request["cases"])
        genre_config = snake_sim.load_genre_config() if has_sim else None
        return grader.grade(
            request["code"],
            request["cases"],
            timeout,
            run_code,
            session_cls=GameSession,
            genre_config=genre_config,
            sim_total_timeout=sim_timeout,
        )
    return run_code(request["code"], timeout, stdin=stdin)


class _SessionLineReader(threading.Thread):
    """常駐 worker の標準出力を 1 行ずつ読み、行サイズ上限を超えたら即座に終了させる。"""

    def __init__(self, stream, proc: subprocess.Popen, out_queue: queue.Queue, limit: int):
        super().__init__(daemon=True)
        self.stream = stream
        self.proc = proc
        self.out_queue = out_queue
        self.limit = limit
        self.overflow = False

    def run(self) -> None:
        try:
            while True:
                line = self.stream.readline(self.limit + 1)
                if not line:
                    self.out_queue.put(("eof", None))
                    break
                if len(line) > self.limit:
                    self.overflow = True
                    try:
                        self.proc.kill()
                    except OSError:
                        pass
                    self.out_queue.put(("overflow", None))
                    break
                self.out_queue.put(("line", line))
        except OSError:
            self.out_queue.put(("eof", None))
        finally:
            try:
                self.stream.close()
            except OSError:
                pass


class _SessionStderrDrain(threading.Thread):
    """常駐 worker の標準エラーを排出し、パイプ詰まりと大量出力の両方を防ぐ。"""

    def __init__(self, stream, proc: subprocess.Popen, limit: int, tail_bytes: int = 4096):
        super().__init__(daemon=True)
        self.stream = stream
        self.proc = proc
        self.limit = limit
        self.tail_bytes = tail_bytes
        self.size = 0
        self.overflow = False
        self._tail = bytearray()

    def run(self) -> None:
        try:
            while True:
                chunk = self.stream.read(4096)
                if not chunk:
                    break
                self.size += len(chunk)
                if self.size > self.limit:
                    self.overflow = True
                    try:
                        self.proc.kill()
                    except OSError:
                        pass
                    break
                self._tail.extend(chunk)
                if len(self._tail) > self.tail_bytes:
                    del self._tail[:-self.tail_bytes]
        except OSError:
            pass
        finally:
            try:
                self.stream.close()
            except OSError:
                pass

    def text(self) -> str:
        return bytes(self._tail).decode("utf-8", errors="replace").strip()


def _is_number(value: object) -> bool:
    return not isinstance(value, bool) and isinstance(value, (int, float))


def _init_failure(error: dict, elapsed_ms: int = 0) -> dict:
    return {
        "protocol": PROTOCOL,
        "op": "init",
        "ok": False,
        "stdout": "",
        "stderr": "",
        "truncated": False,
        "elapsed_ms": elapsed_ms,
        "error": error,
    }


def _tick_failure(seq: object, error: dict, elapsed_ms: int = 0) -> dict:
    return {
        "protocol": PROTOCOL,
        "op": "tick",
        "seq": seq,
        "ok": False,
        "action": None,
        "stdout": "",
        "stderr": "",
        "truncated": False,
        "elapsed_ms": elapsed_ms,
        "error": error,
    }


class GameSession:
    """常駐 worker.py を管理し、init / tick / quit を安全に実行する。"""

    def __init__(
        self,
        entry: str = "update",
        init_timeout: float = SESSION_DEFAULT_INIT_TIMEOUT,
        tick_timeout: float = SESSION_DEFAULT_TICK_TIMEOUT,
        session_timeout: float = SESSION_DEFAULT_TIMEOUT,
        cpu_limit: float = SESSION_DEFAULT_CPU_LIMIT,
        memory_bytes: int = MEMORY_LIMIT_BYTES,
        actions: tuple[str, ...] | list[str] = SESSION_DEFAULT_ACTIONS,
        workdir: str | Path | None = None,
    ) -> None:
        self.entry = entry
        self.init_timeout = max(0.1, min(float(init_timeout), SESSION_MAX_INIT_TIMEOUT))
        self.tick_timeout = max(0.05, min(float(tick_timeout), SESSION_MAX_TICK_TIMEOUT))
        self.session_timeout = max(0.1, min(float(session_timeout), SESSION_DEFAULT_TIMEOUT))
        self.cpu_limit = max(0.5, min(float(cpu_limit), SESSION_DEFAULT_CPU_LIMIT))
        self.memory_bytes = max(16 * 1024 * 1024, min(int(memory_bytes), MEMORY_LIMIT_BYTES))
        self.actions = tuple(str(a) for a in actions) if actions else SESSION_DEFAULT_ACTIONS
        self._external_workdir: Path | None = Path(workdir) if workdir is not None else None

        self._proc: subprocess.Popen | None = None
        self._limiter: ProcessLimiter | None = None
        self._workdir: tempfile.TemporaryDirectory | None = None
        self._queue: queue.Queue = queue.Queue()
        self._out_reader: _SessionLineReader | None = None
        self._err_reader: _SessionStderrDrain | None = None
        self._session_deadline: float = 0.0
        self._alive: bool = False
        self._worker_pid: int | None = None

    @property
    def is_alive(self) -> bool:
        return self._alive and self._proc is not None and self._proc.poll() is None

    @property
    def worker_pid(self) -> int | None:
        return self._worker_pid

    def __enter__(self) -> "GameSession":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.close()

    def timeout_message(self, op: str = "session") -> str:
        if op == "init":
            return (f"初期化の制限時間（{self.init_timeout:g} 秒）以内に終わりませんでした。"
                    "終わらないループがないか確認してください。")
        if op == "tick":
            return (f"1ティックの制限時間（{self.tick_timeout:g} 秒）以内に {self.entry}() が"
                    "終わりませんでした。終わらないループがないか確認してください。")
        return f"ゲーム全体の制限時間（{self.session_timeout:g} 秒）を超えました。"

    def _write_worker(self, payload: dict) -> None:
        assert self._proc is not None and self._proc.stdin is not None
        raw = json.dumps(payload, ensure_ascii=True).encode("utf-8") + b"\n"
        self._proc.stdin.write(raw)
        self._proc.stdin.flush()

    def _cleanup(self, kill: bool = True) -> tuple[int | None, bool, str]:
        """worker と周辺リソースを確実に片付け、(returncode, stderr_overflow, stderr_tail) を返す。"""
        proc = self._proc
        self._proc = None
        self._alive = False
        returncode = None
        if proc is not None:
            if proc.stdin is not None:
                try:
                    proc.stdin.close()
                except OSError:
                    pass
            if kill and proc.poll() is None:
                try:
                    proc.kill()
                except OSError:
                    pass
            try:
                returncode = proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                try:
                    proc.kill()
                except OSError:
                    pass
                try:
                    returncode = proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    returncode = proc.poll()
        if self._limiter is not None:
            self._limiter.close()
            self._limiter = None
        if self._out_reader is not None:
            self._out_reader.join(timeout=2)
            self._out_reader = None
        err_overflow = False
        err_tail = ""
        if self._err_reader is not None:
            self._err_reader.join(timeout=2)
            err_overflow = self._err_reader.overflow
            err_tail = self._err_reader.text()
            self._err_reader = None
        if self._workdir is not None:
            try:
                self._workdir.cleanup()
            except OSError:
                pass
            self._workdir = None
        return returncode, err_overflow, err_tail

    def _crash_or_limit_error(self, returncode: int | None, err_overflow: bool, err_tail: str) -> dict:
        if err_overflow:
            return _error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。")
        if _SIGXCPU is not None and returncode == -_SIGXCPU:
            return _error("limit", "Timeout", f"ゲーム全体の制限時間（CPU {self.cpu_limit:g} 秒）を超えました。")
        return _error(
            "crash",
            "RunnerCrash",
            err_tail or f"実行プロセスが異常終了しました（終了コード {returncode}）。"
                        "メモリや CPU 時間の上限を超えた可能性があります。",
        )

    def start(self, code: str | None = None, code_file: str | Path | None = None) -> dict:
        self.close()
        self._worker_pid = None
        if code is not None:
            if not isinstance(code, str):
                return _init_failure(_error("crash", "BadRequest", "code は文字列にしてください。"))
            source = code
        elif code_file is not None:
            if not isinstance(code_file, (str, Path)) or not str(code_file):
                return _init_failure(_error("crash", "BadRequest", "code_file が正しくありません。"))
            try:
                source = Path(code_file).read_text(encoding="utf-8")
            except (OSError, UnicodeDecodeError) as exc:
                return _init_failure(_error("crash", "BadRequest", f"コードファイルを読めません: {exc}"))
        else:
            return _init_failure(_error("crash", "BadRequest", "依頼に code または code_file がありません。"))

        if len(source) > SESSION_MAX_CODE_CHARS:
            return _init_failure(_error("limit", "InputLimit", f"コードが長すぎます（{SESSION_MAX_CODE_CHARS} 文字まで）。"))

        self._queue = queue.Queue()
        if self._external_workdir is not None:
            if not self._external_workdir.is_dir():
                return _init_failure(_error("crash", "BadRequest", f"作業フォルダが見つかりません: {self._external_workdir}"))
            self._workdir = None
            cwd = str(self._external_workdir)
        else:
            self._workdir = tempfile.TemporaryDirectory(prefix="gc_session_", ignore_cleanup_errors=True)
            cwd = self._workdir.name
        self._limiter = ProcessLimiter(self.memory_bytes, self.cpu_limit)
        command = [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(WORKER), "--session"]
        try:
            self._proc = subprocess.Popen(
                command,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                cwd=cwd,
                env=_worker_env(),
                **self._limiter.popen_kwargs(),
            )
            self._worker_pid = self._proc.pid
            self._limiter.attach(self._proc)
        except OSError as exc:
            self._cleanup(kill=True)
            return _init_failure(_error("crash", "RunnerCrash", f"実行プロセスを起動できませんでした: {exc}"))

        self._out_reader = _SessionLineReader(self._proc.stdout, self._proc, self._queue, SESSION_MAX_LINE_BYTES)
        self._err_reader = _SessionStderrDrain(self._proc.stderr, self._proc, SESSION_MAX_LINE_BYTES)
        self._out_reader.start()
        self._err_reader.start()

        # Python 起動と install_sandbox() が終わるのを待ってから init_timeout の計測を始める。
        try:
            kind, raw = self._queue.get(timeout=SESSION_WORKER_STARTUP_TIMEOUT)
        except queue.Empty:
            self._cleanup(kill=True)
            return _init_failure(_error("crash", "RunnerCrash", "実行プロセスの起動が制限時間内に終わりませんでした。"))

        if kind == "overflow":
            self._cleanup(kill=True)
            return _init_failure(_error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"))
        if kind != "line":
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _init_failure(self._crash_or_limit_error(rc, err_overflow, err_tail))
        try:
            ready_msg = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _init_failure(self._crash_or_limit_error(rc, err_overflow, err_tail))
        if not isinstance(ready_msg, dict) or ready_msg.get("op") != "ready":
            self._cleanup(kill=True)
            return _init_failure(_error("crash", "RunnerCrash", "実行プロセスの初期化応答が正しくありません。"))

        # ここから初期化・セッション全体の制限時間を計測する。
        started = time.monotonic()
        self._session_deadline = started + self.session_timeout
        token = secrets.token_hex(16)
        try:
            self._write_worker({
                "op": "init",
                "code": source,
                "entry": self.entry,
                "actions": list(self.actions),
                "token": token,
            })
        except (BrokenPipeError, OSError):
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _init_failure(self._crash_or_limit_error(rc, err_overflow, err_tail))

        session_limited = self.session_timeout < self.init_timeout
        wait_sec = self.session_timeout if session_limited else self.init_timeout
        try:
            kind, raw = self._queue.get(timeout=wait_sec)
        except queue.Empty:
            now = time.monotonic()
            elapsed_ms = int((now - started) * 1000)
            self._cleanup(kill=True)
            if session_limited:
                msg = self.timeout_message()
            else:
                msg = self.timeout_message("init")
            return _init_failure(_error("limit", "Timeout", msg), elapsed_ms=elapsed_ms)

        elapsed_ms = int((time.monotonic() - started) * 1000)
        if kind == "overflow":
            self._cleanup(kill=True)
            return _init_failure(_error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"), elapsed_ms=elapsed_ms)
        if kind != "line":
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _init_failure(self._crash_or_limit_error(rc, err_overflow, err_tail), elapsed_ms=elapsed_ms)

        try:
            envelope = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _init_failure(self._crash_or_limit_error(rc, err_overflow, err_tail), elapsed_ms=elapsed_ms)

        if (not isinstance(envelope, dict)
                or not isinstance(envelope.get("token"), str)
                or not secrets.compare_digest(envelope["token"], token)
                or not isinstance(envelope.get("result"), dict)
                or envelope["result"].get("op") != "init"):
            self._cleanup(kill=True)
            return _init_failure(_error("crash", "RunnerCrash", "実行結果が正しく返りませんでした。"), elapsed_ms=elapsed_ms)

        result = envelope["result"]
        result["protocol"] = PROTOCOL
        if not result.get("ok"):
            self._cleanup(kill=True)
            return result
        self._alive = True
        return result

    def tick(self, seq: int, state: dict) -> dict:
        if not self.is_alive:
            return _tick_failure(seq, _error("crash", "BadRequest", "セッションが開始されていません。"))
        if not isinstance(state, dict):
            return _tick_failure(seq, _error("crash", "BadRequest", "state は辞書にしてください。"))

        started = time.monotonic()
        remaining_session = self._session_deadline - started
        if remaining_session <= 0:
            self._cleanup(kill=True)
            return _tick_failure(
                seq,
                _error("limit", "Timeout", self.timeout_message()),
            )

        token = secrets.token_hex(16)
        try:
            self._write_worker({"op": "tick", "seq": seq, "state": state, "token": token})
        except (BrokenPipeError, OSError):
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _tick_failure(seq, self._crash_or_limit_error(rc, err_overflow, err_tail))

        session_limited = remaining_session <= self.tick_timeout
        wait_sec = remaining_session if session_limited else self.tick_timeout
        try:
            kind, raw = self._queue.get(timeout=wait_sec)
        except queue.Empty:
            now = time.monotonic()
            elapsed_ms = int((now - started) * 1000)
            self._cleanup(kill=True)
            if session_limited or now >= self._session_deadline:
                msg = self.timeout_message()
            else:
                msg = self.timeout_message("tick")
            return _tick_failure(seq, _error("limit", "Timeout", msg), elapsed_ms=elapsed_ms)

        elapsed_ms = int((time.monotonic() - started) * 1000)
        if kind == "overflow":
            self._cleanup(kill=True)
            return _tick_failure(seq, _error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"),
                                 elapsed_ms=elapsed_ms)
        if kind != "line":
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _tick_failure(seq, self._crash_or_limit_error(rc, err_overflow, err_tail), elapsed_ms=elapsed_ms)

        try:
            envelope = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            rc, err_overflow, err_tail = self._cleanup(kill=True)
            return _tick_failure(seq, self._crash_or_limit_error(rc, err_overflow, err_tail), elapsed_ms=elapsed_ms)

        if (not isinstance(envelope, dict)
                or not isinstance(envelope.get("token"), str)
                or not secrets.compare_digest(envelope["token"], token)
                or not isinstance(envelope.get("result"), dict)
                or envelope["result"].get("op") != "tick"
                or envelope["result"].get("seq") != seq):
            self._cleanup(kill=True)
            return _tick_failure(seq, _error("crash", "RunnerCrash", "実行結果が正しく返りませんでした。"),
                                 elapsed_ms=elapsed_ms)

        result = envelope["result"]
        result["protocol"] = PROTOCOL
        return result

    def close(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            try:
                self._write_worker({"op": "quit", "token": secrets.token_hex(16)})
            except (BrokenPipeError, OSError):
                pass
            if self._proc.stdin is not None:
                try:
                    self._proc.stdin.close()
                except OSError:
                    pass
            try:
                self._proc.wait(timeout=0.5)
            except subprocess.TimeoutExpired:
                pass
        self._cleanup(kill=True)


def run_session_sample(
    code: str,
    states: list[dict] | None = None,
    *,
    entry: str = "update",
    init_timeout: float = SESSION_DEFAULT_INIT_TIMEOUT,
    tick_timeout: float = SESSION_DEFAULT_TICK_TIMEOUT,
    session_timeout: float = SESSION_DEFAULT_TIMEOUT,
    cpu_limit: float = SESSION_DEFAULT_CPU_LIMIT,
    memory_bytes: int = MEMORY_LIMIT_BYTES,
    actions: tuple[str, ...] | list[str] = SESSION_DEFAULT_ACTIONS,
) -> dict:
    """常駐セッションで init と指定回数の tick を実行し、最後の応答（または最初のエラー応答）を返す。"""
    with GameSession(
        entry=entry,
        init_timeout=init_timeout,
        tick_timeout=tick_timeout,
        session_timeout=session_timeout,
        cpu_limit=cpu_limit,
        memory_bytes=memory_bytes,
        actions=actions,
    ) as session:
        init_res = session.start(code=code)
        if not init_res.get("ok"):
            return init_res
        tick_states = [DEFAULT_SAMPLE_STATE] if states is None else states
        last_res = init_res
        for seq, state in enumerate(tick_states):
            last_res = session.tick(seq, state)
            if not last_res.get("ok"):
                return last_res
        return last_res


def _write_ndjson(stream, payload: dict) -> None:
    stream.write(json.dumps(payload, ensure_ascii=True).encode("utf-8") + b"\n")
    stream.flush()


def run_session_cli(default_code_file: str | None = None, default_work_dir: str | None = None) -> None:
    """常駐セッション CLI（--session）。標準入出力で NDJSON の init / tick / quit を処理する。"""
    in_stream = sys.stdin.buffer
    out_stream = sys.stdout.buffer
    session: GameSession | None = None

    try:
        while True:
            raw_line = in_stream.readline(SESSION_MAX_LINE_BYTES + 1)
            if not raw_line:
                break
            if len(raw_line) > SESSION_MAX_LINE_BYTES:
                _write_ndjson(out_stream, {
                    "protocol": PROTOCOL,
                    "op": "error",
                    "ok": False,
                    "error": _error("limit", "OutputLimit", "1 行の通信サイズが上限を超えました。"),
                })
                break
            try:
                req = json.loads(raw_line.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                _write_ndjson(out_stream, {
                    "protocol": PROTOCOL,
                    "op": "error",
                    "ok": False,
                    "error": _error("crash", "BadRequest", f"依頼の JSON を読めません: {exc}"),
                })
                continue
            if not isinstance(req, dict):
                _write_ndjson(out_stream, {
                    "protocol": PROTOCOL,
                    "op": "error",
                    "ok": False,
                    "error": _error("crash", "BadRequest", "依頼は JSON オブジェクトにしてください。"),
                })
                continue
            if req.get("protocol", PROTOCOL) != PROTOCOL:
                _write_ndjson(out_stream, {
                    "protocol": PROTOCOL,
                    "op": str(req.get("op") or ""),
                    "ok": False,
                    "error": _error("crash", "BadRequest", f"対応していないプロトコルです: {req.get('protocol')}"),
                })
                continue

            op = req.get("op")
            if op == "quit":
                if session is not None:
                    session.close()
                    session = None
                _write_ndjson(out_stream, {"protocol": PROTOCOL, "op": "quit", "ok": True})
                break

            if op == "init":
                if session is not None:
                    session.close()
                    session = None
                entry = req.get("entry", "update")
                if not isinstance(entry, str) or not entry.isidentifier():
                    _write_ndjson(out_stream, _init_failure(_error("crash", "BadRequest", "entry は関数名にしてください。")))
                    continue
                init_timeout = req.get("init_timeout", SESSION_DEFAULT_INIT_TIMEOUT)
                tick_timeout = req.get("tick_timeout", SESSION_DEFAULT_TICK_TIMEOUT)
                session_timeout = req.get("session_timeout", SESSION_DEFAULT_TIMEOUT)
                cpu_limit = req.get("cpu_limit", SESSION_DEFAULT_CPU_LIMIT)
                memory_bytes = req.get("memory_bytes", MEMORY_LIMIT_BYTES)
                if not all(_is_number(v) for v in (init_timeout, tick_timeout, session_timeout, cpu_limit, memory_bytes)):
                    _write_ndjson(out_stream, _init_failure(
                        _error("crash", "BadRequest", "タイムアウトやメモリ上限は数値にしてください。"),
                    ))
                    continue
                actions = req.get("actions", list(SESSION_DEFAULT_ACTIONS))
                if not isinstance(actions, list) or not actions or not all(isinstance(a, str) and a for a in actions):
                    _write_ndjson(out_stream, _init_failure(
                        _error("crash", "BadRequest", "actions は1つ以上の文字列リストにしてください。"),
                    ))
                    continue
                work_dir = req.get("work_dir", default_work_dir)
                if work_dir is not None and (not isinstance(work_dir, str) or not work_dir):
                    _write_ndjson(out_stream, _init_failure(
                        _error("crash", "BadRequest", "work_dir は空でない文字列にしてください。"),
                    ))
                    continue
                code = req.get("code")
                code_file = req.get("code_file", default_code_file) if code is None else None
                session = GameSession(
                    entry=entry,
                    init_timeout=init_timeout,
                    tick_timeout=tick_timeout,
                    session_timeout=session_timeout,
                    cpu_limit=cpu_limit,
                    memory_bytes=memory_bytes,
                    actions=actions,
                    workdir=work_dir,
                )
                resp = session.start(code=code, code_file=code_file)
                if not resp.get("ok"):
                    session.close()
                    session = None
                _write_ndjson(out_stream, resp)
                continue

            if op == "tick":
                seq = req.get("seq")
                if isinstance(seq, bool) or not isinstance(seq, int):
                    _write_ndjson(out_stream, _tick_failure(
                        seq, _error("crash", "BadRequest", "seq は整数にしてください。"),
                    ))
                    continue
                if session is None or not session.is_alive:
                    _write_ndjson(out_stream, _tick_failure(
                        seq, _error("crash", "BadRequest", "セッションが開始されていません。"),
                    ))
                    continue
                resp = session.tick(seq, req.get("state"))
                _write_ndjson(out_stream, resp)
                continue

            _write_ndjson(out_stream, {
                "protocol": PROTOCOL,
                "op": str(op or ""),
                "ok": False,
                "error": _error("crash", "BadRequest", f"対応していない操作です: {op}"),
            })
    finally:
        if session is not None:
            session.close()


def main(argv: list | None = None) -> None:
    parser = argparse.ArgumentParser(description="Game Creator の Python ランナー")
    parser.add_argument("--request-file", help="依頼の JSON ファイル（省略すると標準入力から読む）")
    parser.add_argument("--response-file", help="結果を書く JSON ファイル（省略すると標準出力に書く）")
    parser.add_argument("--session", action="store_true", help="常駐セッションモード（NDJSON で init / tick / quit）")
    parser.add_argument("--code-file", help="常駐セッションモードで読み込むコードファイル（省略可）")
    parser.add_argument("--work-dir", help="常駐セッションモードで使う作業フォルダ（省略時は自動作成）")
    args = parser.parse_args(argv)

    if args.session:
        run_session_cli(default_code_file=args.code_file, default_work_dir=args.work_dir)
        return

    request = None
    try:
        if args.request_file:
            text = Path(args.request_file).read_text(encoding="utf-8")
        else:
            sys.stdin.reconfigure(encoding="utf-8")
            text = sys.stdin.read()
        request = load_request(text)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        print(f"依頼を読めません: {exc}", file=sys.stderr)

    response = json.dumps(handle_request(request), ensure_ascii=False)
    if args.response_file:
        Path(args.response_file).write_text(response, encoding="utf-8")
    else:
        sys.stdout.reconfigure(encoding="utf-8")
        print(response)


if __name__ == "__main__":
    main()
