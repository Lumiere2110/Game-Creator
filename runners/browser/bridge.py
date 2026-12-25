"""ブラウザー版（試作）で、Python ランナーを Pyodide の中から使うためのつなぎ。

ブラウザーでは別のプロセスを作れないので、runner.py が worker.py を起動するところだけを置き換える。
採点の決まり（runner.py・grader.py・worker.py）は Windows 版と同じものをそのまま使う。

- 親の側（プレイヤーのコードを動かさない）：plan() で「何を動かすか」を集め、finish() で結果から採点をまとめる。
- プレイヤーの側（1回ごとに使い捨てる別の Web Worker）：run_player() で1つだけ動かす。
"""

import json


def _handle(request: dict, run_code) -> dict:
    import runner

    original, runner.run_code = runner.run_code, run_code
    try:
        return runner.handle_request(request)
    finally:
        runner.run_code = original


def plan(request_text: str) -> str:
    """依頼を処理するのに必要な実行の一覧を返す。テストどうしは独立なので、空の結果を渡して最後まで進めてよい。"""
    calls = []

    def record(source, timeout=5.0, memory_bytes=0, stdin="", checks=None, grading=False):
        calls.append({"timeout": max(0.1, min(float(timeout), 30.0)),
                      "payload": {"code": source, "stdin": stdin, "checks": checks or [], "grading": grading}})
        return {"stdout": "", "error": None}

    request = json.loads(request_text)
    if any("sim" in case for case in request.get("cases", [])):
        return json.dumps({"unsupported": "ゲームの盤面を使う採点は、ブラウザー版の試作ではまだ動きません。"}, ensure_ascii=False)
    _handle(request, record)
    return json.dumps({"calls": calls}, ensure_ascii=False)


def finish(request_text: str, results_text: str) -> str:
    """集めた実行結果（plan と同じ順）を使って、採点をまとめる。"""
    import runner

    results = iter(json.loads(results_text))

    def replay(source, timeout=5.0, *_args, **_kwargs):
        result = next(results)
        if "stopped" in result:
            return runner._failure(runner._error("limit", "Timeout", f"{float(timeout):g} 秒以内に終わりませんでした。"
                                                                    "終わらないループがないか確認してください。"))
        if "crashed" in result:
            return runner._failure(runner._error("crash", "RunnerCrash", result["crashed"]))
        return {**result, "protocol": runner.PROTOCOL}

    return json.dumps(_handle(json.loads(request_text), replay), ensure_ascii=False)


def failure(message: str) -> str:
    import runner

    return json.dumps(runner._failure(runner._error("crash", "RunnerCrash", message)), ensure_ascii=False)


def prepare_player() -> None:
    """プレイヤーのコードを動かす前の準備。監査フックは一度入れると外せない。"""
    import worker

    # Pyodide では sys.base_prefix が "/" になり、そのままだと採点プログラムも読めてしまう。標準ライブラリの場所だけにする。
    worker._python_roots = lambda: ("/lib/python",)
    worker.install_sandbox()


def run_player(payload_text: str) -> str:
    import io
    import sys
    import types

    import worker

    encode = worker._make_json_encoder(ensure_ascii=False, allow_nan=False)
    request = json.loads(payload_text)
    text = request["stdin"].replace("\r\n", "\n")
    sys.stdin = io.StringIO(text) if request["grading"] else worker.EchoInput(text)
    player_main = types.ModuleType("__main__")
    player_main.__file__ = worker.FILENAME
    sys.modules["__main__"] = player_main
    return encode(worker.run(request["code"], request["checks"], request["grading"], namespace=player_main.__dict__))
