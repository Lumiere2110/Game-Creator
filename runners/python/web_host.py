"""ブラウザ版（Pyodide）のランナーの入口。メインスレッドの Pyodide で動く（信頼できるコードだけ）。

パソコン版の runner.py / grader.py をそのまま使い、「worker.py をどう動かすか」だけを差し替える。

- パソコン版：worker.py を別プロセスで起動する（runner.ProcessOneShot / ProcessSessionTransport）
- ブラウザ版：worker.py を Web Worker の中の別の Pyodide で動かす（このファイルの WebOneShot / WebSessionTransport）

Web Worker を動かすのは JavaScript 側（web/runtime/gc_runtime.js）。setup() で受け取る bridge が、
次の関数を持つ（どれも JavaScript の関数）：

    runOnce(依頼の文字, 制限秒, 上限バイト) -> Promise<{timedOut, overflow, stdout, stderr, returncode}>
    sessionOpen() -> Promise<{id, error}>
    sessionAlive(id) -> bool
    sessionSend(id, 1行の文字)
    sessionRecv(id, 待つ秒, 1行の上限バイト) -> Promise<null | [kind, 文字]>
    sessionClose(id) -> [stderr が多すぎたか, stderr の最後]

時間切れは Web Worker ごと止める（terminate）。止めた Worker は二度と使わない。
"""

import json
import secrets
import sys
from pathlib import Path

_THIS_DIR = str(Path(__file__).resolve().parent)
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

import runner  # noqa: E402

_bridge = None


def setup(bridge) -> None:
    """JavaScript 側の bridge を受け取る。"""
    global _bridge
    _bridge = bridge


def _py(value):
    """JavaScript の値を Python の値にする（すでに Python の値ならそのまま）。"""
    to_py = getattr(value, "to_py", None)
    return to_py() if callable(to_py) else value


class WebOneShot:
    """worker.py を新しい Web Worker で1回だけ動かす。runner.ProcessOneShot と同じ形の結果を返す。"""

    async def run(self, payload: bytes, timeout: float, memory_bytes: int) -> dict:
        res = _py(await _bridge.runOnce(payload.decode("utf-8"), float(timeout), runner.MAX_PIPE_BYTES))
        return {
            "timed_out": bool(res.get("timedOut")),
            "overflow": bool(res.get("overflow")),
            "stdout": str(res.get("stdout") or ""),
            "stderr": str(res.get("stderr") or ""),
            "returncode": res.get("returncode"),
        }


class WebSessionTransport:
    """常駐セッションの worker.py を Web Worker で動かす。runner.ProcessSessionTransport と同じ形。"""

    def __init__(self, workdir=None) -> None:  # workdir はパソコン版だけのもの。受け取って使わない
        self._id = None
        self._closed = False
        self.pid = None

    @property
    def alive(self) -> bool:
        return self._id is not None and bool(_bridge.sessionAlive(self._id))

    def prepare(self) -> dict | None:
        return None

    async def start(self, memory_bytes: int, cpu_limit: float) -> str | None:
        self._closed = False
        res = _py(await _bridge.sessionOpen())
        if isinstance(res.get("error"), str) and res["error"]:
            return f"実行環境（Web Worker）を起動できませんでした: {res['error']}"
        if self._closed:  # 待っている間に閉じられた。Worker を残さない
            _bridge.sessionClose(int(res["id"]))
            return "セッションはすでに閉じられています。"
        self._id = int(res["id"])
        return None

    def send(self, payload: dict) -> None:
        if not self.alive:
            raise BrokenPipeError("worker が動いていません")
        _bridge.sessionSend(self._id, json.dumps(payload, ensure_ascii=True))

    async def recv(self, timeout: float) -> tuple | None:
        if self._id is None:
            return ("eof", None)
        got = _py(await _bridge.sessionRecv(self._id, float(timeout), runner.SESSION_MAX_LINE_BYTES))
        if not isinstance(got, (list, tuple)):  # 時間切れ（JavaScript の undefined）
            return None
        kind, text = got[0], got[1]
        return (str(kind), text.encode("utf-8") if isinstance(text, str) else None)

    def quit(self) -> None:
        if self.alive:
            try:
                self.send({"op": "quit", "token": secrets.token_hex(16)})
            except (BrokenPipeError, OSError):
                pass

    def cleanup(self, kill: bool = True) -> tuple:
        self._closed = True
        if self._id is None:
            return None, False, ""
        res = _py(_bridge.sessionClose(self._id))
        self._id = None
        return None, bool(res[0]), str(res[1] or "")


def _web_session(**kwargs) -> runner.GameSession:
    return runner.GameSession(transport=WebSessionTransport(), **kwargs)


async def handle_request_json(text: str) -> str:
    """runner.py の1回の依頼（実行・採点）と同じ。JSON の文字で受け取り、JSON の文字で返す。"""
    try:
        request = runner.load_request(text)
    except (json.JSONDecodeError, ValueError):
        request = None
    result = await runner.handle_request_async(request, worker=WebOneShot(), session_factory=_web_session)
    return json.dumps(result, ensure_ascii=False)


# 常駐セッション CLI（パソコン版の runner.py --session と同じ依頼・応答を1行ずつ）
_clis: dict = {}
_next_cli_id = 1


def cli_open() -> int:
    global _next_cli_id
    cli_id = _next_cli_id
    _next_cli_id += 1
    _clis[cli_id] = runner.SessionCli(transport_factory=WebSessionTransport)
    return cli_id


async def cli_line(cli_id: int, line: str) -> str:
    """1行の依頼を処理して、1行の応答（改行なし）を返す。quit などで終わったら、その CLI は閉じる。"""
    cli = _clis.get(int(cli_id))
    if cli is None:
        return json.dumps({
            "protocol": runner.PROTOCOL, "op": "error", "ok": False,
            "error": runner._error("crash", "BadRequest", "セッションが開いていません。"),
        }, ensure_ascii=True)
    try:
        raw = line.encode("utf-8")
    except UnicodeEncodeError:
        raw = line.encode("utf-8", errors="replace")  # パソコン版は読めない文字を含む行を JSON の誤りとして返す
    req, error_resp, stop = runner.parse_session_line(raw)
    if error_resp is None:
        resp, stop = await cli.handle(req)
    else:
        resp = error_resp
    if stop or int(cli_id) not in _clis:  # 待っている間に閉じられたときも、セッションを残さない
        cli.close()
        _clis.pop(int(cli_id), None)
    return json.dumps(resp, ensure_ascii=True)


def cli_close(cli_id: int) -> None:
    cli = _clis.pop(int(cli_id), None)
    if cli is not None:
        cli.close()


# 検証用（tools/web）：パソコン版と同じ呼び方で動かす
async def run_code_json(text: str) -> str:
    args = json.loads(text)
    return json.dumps(await runner.run_code_async(**args, worker=WebOneShot()), ensure_ascii=False)


async def session_sample_json(text: str) -> str:
    args = json.loads(text)
    return json.dumps(await runner.run_session_sample_async(**args, transport=WebSessionTransport()),
                      ensure_ascii=False)


async def session_script_json(text: str) -> str:
    """GameSession を直接使う手順（start / tick）をそのまま再現する。"""
    script = json.loads(text)
    results = []
    with _web_session(**script["params"]) as session:
        for op in script["ops"]:
            if op[0] == "start":
                results.append(await session.astart(code=op[1]))
            else:
                results.append(await session.atick(op[1], op[2]))
    return json.dumps(results, ensure_ascii=False)


def info() -> str:
    return json.dumps({"python": sys.version, "version_info": list(sys.version_info[:3]),
                       "platform": sys.platform}, ensure_ascii=False)
