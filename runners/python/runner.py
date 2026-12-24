"""Game Creator の Python ランナー。

標準入力から JSON の依頼を1つ読み、標準出力に JSON の結果を1つ書く。

    依頼: {"protocol": 1, "code": "print('hi')", "stdin": "", "timeout": 5}
    結果: {"protocol": 1, "ok": true, "stdout": "hi\\n", "error": null, ...}

ファイルで受け渡すこともできる（Godot から呼ぶときはこちら。OS ごとの文字コードの違いを避ける）。

    python runner.py --request-file 依頼.json --response-file 結果.json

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
import secrets
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from limits import ProcessLimiter  # noqa: E402
import grader  # noqa: E402

PROTOCOL = 1
WORKER = Path(__file__).resolve().with_name("worker.py")
DEFAULT_TIMEOUT = 5.0
MAX_TIMEOUT = 30.0
MEMORY_LIMIT_BYTES = 256 * 1024 * 1024
MAX_PIPE_BYTES = 2 * 1024 * 1024
MAX_STDIN_CHARS = 100_000
CPU_GRACE_SECONDS = 2.0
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
    timeout = max(0.1, min(float(timeout), MAX_TIMEOUT))
    command = [sys.executable, "-I", "-B", "-X", "utf8", str(WORKER)]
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
                payload = json.dumps({"code": source, "stdin": stdin, "checks": checks or [],
                                      "grading": grading, "token": token}, ensure_ascii=False)
                proc.stdin.write(payload.encode("utf-8"))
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
    if "cases" in request:
        problems = grader.check_cases(request["cases"])
        if problems:
            return _failure(_error("crash", "BadRequest", "採点のテストが正しくありません: " + " / ".join(problems)))
        return grader.grade(request["code"], request["cases"], timeout, run_code)
    return run_code(request["code"], timeout, stdin=stdin)


def main(argv: list | None = None) -> None:
    parser = argparse.ArgumentParser(description="Game Creator の Python ランナー")
    parser.add_argument("--request-file", help="依頼の JSON ファイル（省略すると標準入力から読む）")
    parser.add_argument("--response-file", help="結果を書く JSON ファイル（省略すると標準出力に書く）")
    args = parser.parse_args(argv)

    request = None
    try:
        if args.request_file:
            text = Path(args.request_file).read_text(encoding="utf-8")
        else:
            sys.stdin.reconfigure(encoding="utf-8")
            text = sys.stdin.read()
        request = json.loads(text)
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
