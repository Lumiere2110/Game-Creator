"""Game Creator のウェブ用ランナー（HTML・CSS・JavaScript）。

    依頼: {"protocol": 1, "files": {"index.html": "...", "style.css": "...", "script.js": "..."}, "timeout": 2}
    結果: Python ランナーと同じ形。error.file には、誤りのあるファイルの名前が入る。

"cases" を付けると採点する。1件は次のどれか（組み合わせてよい）：

    ページを確かめる  ：{"name": "...", "checks": [{"select": "h1", "count": 1}, {"rule": "headings"}]}
    操作して確かめる  ：{"name": "...", "steps": [{"click": "#b"}, {"check": {"select": "#n", "text": "1"}}]}
    出力を比べる      ：{"name": "...", "console": "3\\n"}
    関数を呼ぶ        ：{"name": "...", "call": "add", "args": [1, 2], "expect": 3, "keep_args": true}

確かめる項目の一覧は js/grade.js の CHECK_KEYS と RULES。
実行は worker_js.py が別プロセスで行い、制限は Python ランナーと同じもの（limits.py）を使う。
"""

import argparse
import importlib.util
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def _load_python_runner():
    # ファイル名が同じ（runner.py）なので、別の名前で読み込む
    spec = importlib.util.spec_from_file_location("gc_python_runner", HERE.parent / "python" / "runner.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


base = _load_python_runner()

PROTOCOL = 1
WORKER = HERE / "worker_js.py"
DEFAULT_TIMEOUT = 2.0  # JavaScript の1回の実行の上限（秒）
MAX_TIMEOUT = 5.0
TOTAL_TIMEOUT = 20.0  # 採点全体の上限（秒）
MAX_FILES = 20
MAX_FILE_CHARS = 256 * 1024
MAX_TOTAL_CHARS = 1024 * 1024
FILE_NAME = re.compile(r"[a-z0-9][a-z0-9_-]{0,40}\.(html|css|js|svg)")
STEPS = {"click": str, "submit": str, "input": list, "key": list, "wait": (int, float), "check": (dict, list)}
CASE_KEYS = {"name", "hidden", "checks", "steps", "console", "call", "args", "expect", "keep_args"}
IDENTIFIER = re.compile(r"[A-Za-z_$][\w$]*")


def _bad_request(message: str) -> dict:
    return base._failure(base._error("crash", "BadRequest", message))


def check_files(files: object) -> str:
    if not isinstance(files, dict) or not files:
        return "依頼に files（ファイル名と中身の辞書）がありません"
    if len(files) > MAX_FILES:
        return f"ファイルは {MAX_FILES} 個までです"
    for name, text in files.items():
        if not isinstance(name, str) or not FILE_NAME.fullmatch(name):
            return f"ファイル名が正しくありません: {name}"
        if not isinstance(text, str):
            return f"{name} の中身が文字列ではありません"
        if len(text) > MAX_FILE_CHARS:
            return f"{name} が大きすぎます（{MAX_FILE_CHARS} 文字まで）"
        if "\0" in text:
            return f"{name} に使えない文字（NUL）があります"
    if sum(map(len, files.values())) > MAX_TOTAL_CHARS:
        return f"ファイルの合計が大きすぎます（{MAX_TOTAL_CHARS} 文字まで）"
    return ""


def check_cases(cases: object) -> list:
    """テストの書き方の誤りを一覧で返す（教材の検証ツールも使う）。"""
    if not isinstance(cases, list) or not cases:
        return ["テストが1つもありません"]
    problems = []
    for number, case in enumerate(cases, 1):
        where = f"テスト{number}"
        if not isinstance(case, dict) or not isinstance(case.get("name"), str) or not case["name"]:
            problems.append(f"{where} に name がありません")
            continue
        where = f"テスト「{case['name']}」"
        if unknown := sorted(set(case) - CASE_KEYS):
            problems.append(f"{where} に知らない項目があります: {unknown}")
        if not {"checks", "steps", "console", "call"} & set(case):
            problems.append(f"{where} に確かめる内容がありません")
        if "console" in case and not isinstance(case["console"], str):
            problems.append(f"{where} の console が文字列ではありません")
        if "call" in case:
            if not isinstance(case["call"], str) or not IDENTIFIER.fullmatch(case["call"]):
                problems.append(f"{where} の call が関数の名前ではありません")
            if not isinstance(case.get("args"), list) or "expect" not in case:
                problems.append(f"{where} には args（リスト）と expect が必要です")
        for step in case.get("steps", []):
            if not isinstance(step, dict) or len(step) != 1 or next(iter(step)) not in STEPS:
                problems.append(f"{where} の steps が正しくありません: {step}")
                continue
            (name, value), = step.items()
            if not isinstance(value, STEPS[name]) or (name in ("input", "key") and len(value) != 2):
                problems.append(f"{where} の {name} の書き方が正しくありません")
    return problems


def handle_request(request: object) -> dict:
    if not isinstance(request, dict):
        return _bad_request("依頼が読めません")
    if request.get("protocol", PROTOCOL) != PROTOCOL:
        return _bad_request(f"対応していないプロトコルです: {request.get('protocol')}")
    if problem := check_files(request.get("files")):
        return _bad_request(problem)
    timeout = request.get("timeout", DEFAULT_TIMEOUT)
    if isinstance(timeout, bool) or not isinstance(timeout, (int, float)):
        return _bad_request("timeout は数値にしてください")
    payload = {"files": request["files"], "js_timeout": max(0.1, min(float(timeout), MAX_TIMEOUT))}
    if "cases" in request:
        if problems := check_cases(request["cases"]):
            return _bad_request("採点のテストが正しくありません: " + " / ".join(problems))
        payload["cases"] = request["cases"]
    return base.run_worker(WORKER, payload, TOTAL_TIMEOUT)


def main(argv: list | None = None) -> None:
    parser = argparse.ArgumentParser(description="Game Creator のウェブ用ランナー")
    parser.add_argument("--request-file", help="依頼の JSON ファイル（省略すると標準入力から読む）")
    parser.add_argument("--response-file", help="結果を書く JSON ファイル（省略すると標準出力に書く）")
    args = parser.parse_args(argv)
    request = None
    try:
        text = Path(args.request_file).read_text(encoding="utf-8") if args.request_file else sys.stdin.buffer.read().decode("utf-8")
        request = base.load_request(text)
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
