"""ブラウザー版（試作）で、Python ランナーを Pyodide の中から使うためのつなぎ。

ブラウザーでは別のプロセスを作れないので、runner.py が worker.py を起動するところだけを置き換える。
採点の決まり（runner.py・grader.py・worker.py）は Windows 版と同じものをそのまま使う。

- 親の側（プレイヤーのコードを動かさない）：plan() で「何を動かすか」を集め、finish() で結果から採点をまとめる。
- 盤面を使うもの：sim_next() が採点を1手ずつ進め、session_plan()・session_failure() が制限時間と時間切れの文を決める。
- プレイヤーの側（1回ごとに使い捨てる別の Web Worker）：run_player() で1つだけ動かす。
  盤面を使うときは session_open() のあと、session_send() を1手ごとに呼ぶ。
"""

import functools
import importlib.util
import json
import sys
import time
from pathlib import Path

_sims = []  # plan() で見つけた、盤面を使うテスト。finish() まで持っておく
_HERE = Path(__file__).resolve().parent


@functools.cache
def _web_runner():
    """ウェブ制作用の runners/web/runner.py。Python 用と名前が同じなので、別の名前で読み込む。"""
    spec = importlib.util.spec_from_file_location("gc_web_runner", _HERE.parent / "web" / "runner.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _handle_web(request: dict, run_worker) -> dict:
    web = _web_runner()
    web.base.run_worker = run_worker
    return web.handle_request(request)


def _handle(request: dict, run_code, grade_sim) -> dict:
    import grader
    import runner

    originals = runner.run_code, grader._grade_sim_case
    runner.run_code, grader._grade_sim_case = run_code, grade_sim
    try:
        return runner.handle_request(request)
    finally:
        runner.run_code, grader._grade_sim_case = originals


def _load(request_text: str) -> dict:
    import runner

    return runner.load_request(request_text)


def plan(request_text: str) -> str:
    """依頼を処理するのに必要な実行の一覧を返す。テストどうしは独立なので、空の結果を渡して最後まで進めてよい。"""
    calls = []
    _sims.clear()

    def record(source, timeout=5.0, memory_bytes=0, stdin="", checks=None, grading=False):
        calls.append({"timeout": max(0.1, min(float(timeout), 30.0)),
                      "payload": {"code": source, "stdin": stdin, "checks": checks or [], "grading": grading}})
        return {"stdout": "", "error": None}

    def record_sim(code, case, *, session_cls, **options):
        calls.append({"sim": len(_sims)})
        _sims.append({"code": code, "case": case, "options": options, "steps": None, "entry": None})
        return {"passed": False}

    def record_web(_worker, payload, timeout):
        calls.append({"web": True, "timeout": timeout, "payload": payload})
        return {}

    request = _load(request_text)
    if "files" in request:
        _handle_web(request, record_web)
    else:
        _handle(request, record, record_sim)
    return json.dumps({"calls": calls}, ensure_ascii=False)


def sim_next(index: int, response_text: str) -> str:
    """盤面を使うテストを1手進める。{"open": …} か {"tick": 番号, "state": …} を返し、終わったら {"done": true}。"""
    sim = _sims[index]
    try:
        if sim["steps"] is None:
            import grader

            options = sim["options"]
            if index == 0:  # 採点全体の制限時間は、最初の盤面を動かすときから数える
                deadline = time.monotonic() + options["total_budget"]
                for one in _sims:
                    one["options"]["sim_deadline"] = deadline
            sim["steps"] = grader.sim_case_steps(sim["code"], sim["case"], **options)
            return json.dumps({"open": {**next(sim["steps"]), "code": sim["code"]}}, ensure_ascii=False)
        seq, state = sim["steps"].send(json.loads(response_text))
        return json.dumps({"tick": seq, "state": state}, ensure_ascii=False)
    except StopIteration as done:
        sim["entry"] = done.value
        return '{"done": true}'


def finish(request_text: str, results_text: str) -> str:
    """集めた実行結果（plan と同じ順）を使って、採点をまとめる。"""
    import runner

    results = iter(json.loads(results_text))
    entries = iter([sim["entry"] for sim in _sims])

    def replay(source, timeout=5.0, *_args, **_kwargs):
        result = next(results)
        if "stopped" in result:
            return runner._failure(runner._error("limit", "Timeout", f"{float(timeout):g} 秒以内に終わりませんでした。"
                                                                    "終わらないループがないか確認してください。"))
        if "crashed" in result:
            return runner._failure(runner._error("crash", "RunnerCrash", result["crashed"]))
        return {**result, "protocol": runner.PROTOCOL}

    request = _load(request_text)
    if "files" in request:
        return json.dumps(_handle_web(request, lambda _worker, _payload, timeout: replay("", timeout)), ensure_ascii=False)
    return json.dumps(_handle(request, replay, lambda *_args, **_kwargs: next(entries)),
                      ensure_ascii=False)


_SESSION_OPTIONS = ("entry", "init_timeout", "tick_timeout", "session_timeout", "actions")


def _session(options: dict):
    import runner

    return runner.GameSession(**{key: options[key] for key in _SESSION_OPTIONS if options.get(key) is not None})


def session_plan(options_text: str) -> str:
    """セッションの制限時間（runner.py と同じ範囲に収めたもの）と、プレイヤーの側へ最初に送る依頼を返す。"""
    import runner

    options = _load(options_text)
    if len(options["code"]) > runner.SESSION_MAX_CODE_CHARS:
        return json.dumps({"failure": runner._init_failure(runner._error(
            "limit", "InputLimit", f"コードが長すぎます（{runner.SESSION_MAX_CODE_CHARS} 文字まで）。"))}, ensure_ascii=False)
    session = _session(options)
    return json.dumps({
        "init_timeout": session.init_timeout, "tick_timeout": session.tick_timeout, "session_timeout": session.session_timeout,
        "init": {"op": "init", "code": options["code"], "entry": session.entry, "actions": list(session.actions)},
    }, ensure_ascii=False)


def session_failure(options_text: str, op: str, seq: int, reason: str, detail: str) -> str:
    """返事が来なかったときの結果。reason は、時間切れなら init・tick・session、それ以外は crash。"""
    import runner

    if reason == "crash":
        error = runner._error("crash", "RunnerCrash", detail)
    else:
        error = runner._error("limit", "Timeout", _session(_load(options_text)).timeout_message(reason))
    failed = runner._init_failure(error) if op == "init" else runner._tick_failure(seq, error)
    return json.dumps(failed, ensure_ascii=False)


def failure(message: str) -> str:
    import runner

    return json.dumps(runner._failure(runner._error("crash", "RunnerCrash", message)), ensure_ascii=False)


def prepare_player() -> None:
    """プレイヤーのコードを動かす前の準備。監査フックは一度入れると外せない。"""
    global worker
    import worker

    # Pyodide では sys.base_prefix が "/" になり、そのままだと採点プログラムも読めてしまう。標準ライブラリの場所だけにする。
    worker._python_roots = lambda: ("/lib/python",)
    worker.install_sandbox()
    # 許可したモジュールが持つ sys（dataclasses.sys など）から、ページ側の機能やランナーを引けないようにする
    for name in list(sys.modules):
        if name.partition(".")[0] in ("js", "pyodide", "_pyodide", "pyodide_js", "_pyodide_core", "worker", "bridge"):
            del sys.modules[name]


def _player_main():
    import types

    player_main = types.ModuleType("__main__")
    player_main.__file__ = worker.FILENAME
    sys.modules["__main__"] = player_main
    return player_main


def run_player(payload_text: str) -> str:
    import io

    encode = worker._make_json_encoder(ensure_ascii=False, allow_nan=False)
    request = json.loads(payload_text)
    text = request["stdin"].replace("\r\n", "\n")
    sys.stdin = io.StringIO(text) if request["grading"] else worker.EchoInput(text)
    return encode(worker.run(request["code"], request["checks"], request["grading"], namespace=_player_main().__dict__))


_send_line = None


def session_open() -> None:
    """プレイヤーのコードを読み込む前に、返事のしくみを用意する。"""
    global _send_line

    written = []
    steps = worker.session_steps(_player_main(), written.append, lambda: None)
    send, take, decode, encode, ended = steps.send, written.pop, bytes.decode, str.encode, StopIteration
    send(None)
    take()  # 「準備ができた」の知らせ。ここでは使わない

    def send_line(line: str) -> str:
        try:
            send(encode(line, "utf-8"))
        except ended:
            pass  # 初期化に失敗すると、返事を書いたあとで終わる
        return decode(take(), "utf-8")

    _send_line = send_line


def session_send(line: str) -> str:
    return _send_line(line)


def run_web(payload_text: str) -> str:
    """HTML・CSS・JavaScript を1回分動かす（worker_js.py の main と同じ分け方）。JavaScript は QuickJS の中で動く。"""
    import worker_js

    # ブラウザーの Web Worker は C の呼び出しの深さも限られる。Chrome では 192 KB でも、終わらない再帰でエンジンごと止まった（128 KB では止まらない）
    worker_js.JS_STACK_BYTES = 96 * 1024
    request = json.loads(payload_text)
    if "cases" in request:
        result = worker_js.grade(request["files"], request["cases"], request["js_timeout"])
    else:
        result = worker_js.run_page(request["files"], request["js_timeout"])
    return json.dumps(result)


_c_work = None  # 動いている C の依頼（runners/c/core.py の steps）


def _c_answer(answer) -> str:
    import base64

    import core

    try:
        job = _c_work.send(answer)
    except StopIteration as done:
        return json.dumps({"done": done.value}, ensure_ascii=False)
    job["limits"] = core.TOOL_LIMITS if job["op"] == "tool" else core.PROGRAM_LIMITS
    if "files" in job:
        job["files"] = {name: base64.b64encode(data).decode() for name, data in job["files"].items()}
    if "wasm" in job:
        job["wasm"] = base64.b64encode(job["wasm"]).decode()
    return json.dumps({"job": job}, ensure_ascii=False)


def c_start(request_text: str) -> str:
    """C の依頼を始める。{"job": 次にすること} か {"done": 結果} を返す。"""
    global _c_work
    import core

    _c_work = core.steps(_load(request_text))
    return _c_answer(None)


def c_next(answer_text: str) -> str:
    import base64

    answer = json.loads(answer_text)
    if "files" in answer:
        answer["files"] = {name: base64.b64decode(data) for name, data in answer["files"].items()}
    return _c_answer(answer)


def c_failure(message: str) -> str:
    """コンパイラを読み込めないときなど。学習者の間違いではない。"""
    import core

    print(message, file=sys.stderr)
    return json.dumps(core.environment("お使いの環境では、C 言語を動かせません。Python やウェブのコースは使えます。", "SandboxUnavailable"), ensure_ascii=False)
