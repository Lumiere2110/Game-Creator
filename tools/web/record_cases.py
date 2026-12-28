"""ブラウザ版との比較用に、教材の検証で動かすすべての実行をパソコン版（CPython）で記録する。

tools/validate/validate_content.py をそのまま（1プロセスで順番に）動かし、
ランナーの入口（run_code / handle_request / run_session_sample / GameSession）への呼び出しと結果を書き出す。
ブラウザ版（tools/web/run_harness.mjs）が同じ呼び出しを Pyodide で行い、compare_results.py が結果を比べる。

    python tools/web/record_cases.py --out build/web_cases.json
"""

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))
sys.path.insert(0, str(ROOT / "tools" / "validate"))

import runner  # noqa: E402
import validate_content  # noqa: E402

cases: list = []
_depth = 0


def _record(kind: str, args: dict, result) -> None:
    cases.append({"id": len(cases), "kind": kind, "args": args, "expect": result})


def _wrap(kind: str, func, to_args):
    def wrapper(*a, **k):
        global _depth
        _depth += 1
        try:
            result = func(*a, **k)
        finally:
            _depth -= 1
        if _depth == 0:
            _record(kind, to_args(*a, **k), result)
        return result
    return wrapper


def _run_code_args(source, timeout=runner.DEFAULT_TIMEOUT, memory_bytes=runner.MEMORY_LIMIT_BYTES,
                   stdin="", checks=None, grading=False):
    return {"source": source, "timeout": timeout, "memory_bytes": memory_bytes, "stdin": stdin,
            "checks": checks, "grading": grading}


def _request_args(request):
    return {"request": request}


def _sample_args(code, states=None, **kwargs):
    return {"code": code, "states": states, **kwargs}


_OriginalSession = runner.GameSession


class RecordingSession(_OriginalSession):
    """validate_content が直接使う GameSession の start / tick を記録する。"""

    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self._top = _depth == 0
        self._params = {k: v for k, v in kwargs.items() if k not in ("workdir", "transport")}
        if isinstance(self._params.get("actions"), tuple):
            self._params["actions"] = list(self._params["actions"])
        self._ops: list = []
        self._results: list = []

    def start(self, code=None, code_file=None):
        result = super().start(code=code, code_file=code_file)
        self._ops.append(["start", code])
        self._results.append(result)
        return result

    def tick(self, seq, state):
        result = super().tick(seq, state)
        self._ops.append(["tick", seq, state])
        self._results.append(result)
        return result

    def close(self):
        super().close()
        if self._top and self._ops:
            _record("session_script", {"params": self._params, "ops": self._ops}, self._results)
            self._ops = []


CLI_SCRIPTS = [
    # Godot がゲームを動かすときの流れ（init → tick → quit）
    [{"op": "init", "code": "def update(state):\n    print(state['tick'])\n    return 'up'\n"},
     {"op": "tick", "seq": 0, "state": runner.DEFAULT_SAMPLE_STATE},
     {"op": "tick", "seq": 1, "state": dict(runner.DEFAULT_SAMPLE_STATE, tick=1)},
     {"op": "quit"}],
    # 1ティックの時間切れ、その後の tick
    [{"op": "init", "code": "def update(state):\n    while True:\n        pass\n", "tick_timeout": 0.2},
     {"op": "tick", "seq": 0, "state": runner.DEFAULT_SAMPLE_STATE},
     {"op": "tick", "seq": 1, "state": runner.DEFAULT_SAMPLE_STATE}],
    # 誤った依頼
    ["{これは JSON ではない", [1, 2], {"op": "tick", "seq": 0, "state": {}}, {"op": "dance"},
     {"op": "init", "code": "x = 1\n"}, {"op": "init", "code": "def update(state)\n    return 'up'\n"}],
]


def record_cli_cases() -> None:
    """runner.py --session（SessionCli）の1行ずつの依頼と応答を記録する。"""
    for script in CLI_SCRIPTS:
        lines = [item if isinstance(item, str) else json.dumps(item, ensure_ascii=False) for item in script]
        cli = runner.SessionCli()
        responses = []
        try:
            for line in lines:
                req, error_resp, stop = runner.parse_session_line(line.encode("utf-8"))
                if error_resp is None:
                    resp, stop = runner.run_sync(cli.handle(req))
                else:
                    resp = error_resp
                responses.append(json.loads(json.dumps(resp, ensure_ascii=True)))
                if stop:
                    break
        finally:
            cli.close()
        _record("cli", {"lines": lines[:len(responses)]}, responses)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)
    sys.stdout.reconfigure(encoding="utf-8")

    runner.run_code = _wrap("run_code", runner.run_code, _run_code_args)
    runner.handle_request = _wrap("request", runner.handle_request, _request_args)
    runner.run_session_sample = _wrap("session_sample", runner.run_session_sample, _sample_args)
    runner.GameSession = RecordingSession
    validate_content.MAX_LESSON_WORKERS = 1  # 記録はこのプロセスの中で行うので、並列にしない

    report = validate_content.validate(ROOT / "content")
    record_cli_cases()
    if report.errors:
        for message in report.errors:
            print(f"誤り  {message}")
        print("検証に失敗したので記録しません")
        return 1
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps({"python": sys.version, "cases": cases}, ensure_ascii=False), encoding="utf-8")
    counts: dict = {}
    for case in cases:
        counts[case["kind"]] = counts.get(case["kind"], 0) + 1
    print(f"{len(cases)} 件を記録しました: {counts}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
