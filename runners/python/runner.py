"""Game Creator の Python ランナー。

標準入力から JSON の依頼を1つ読み、標準出力に JSON の結果を1つ書く。

    依頼: {"protocol": 1, "code": "print('hi')", "timeout": 5}
    結果: {"protocol": 1, "ok": true, "stdout": "hi\\n", "error": null, ...}

プレイヤーのコードは worker.py を別プロセスで起動して実行する。
このファイルは制限（現在は時間のみ。メモリ・ファイル・ネットワークは段階1）を受け持つ。
"""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

PROTOCOL = 1
WORKER = Path(__file__).resolve().with_name("worker.py")
DEFAULT_TIMEOUT = 5.0
MAX_TIMEOUT = 30.0


def _limit_error(name: str, message: str) -> dict:
    return {"kind": "limit", "name": name, "message": message,
            "file": None, "line": None, "column": None, "traceback": []}


def _worker_env() -> dict:
    """子プロセスに渡す環境変数。必要最小限にする。"""
    env = {}
    for key in ("SYSTEMROOT", "PATH"):  # Windows では SYSTEMROOT がないと起動に失敗することがある
        if key in os.environ:
            env[key] = os.environ[key]
    return env


def run_code(source: str, timeout: float = DEFAULT_TIMEOUT) -> dict:
    timeout = max(0.1, min(float(timeout), MAX_TIMEOUT))
    command = [sys.executable, "-I", "-X", "utf8", str(WORKER)]
    with tempfile.TemporaryDirectory(prefix="gc_run_") as workdir:
        try:
            proc = subprocess.run(
                command,
                input=source,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout,
                cwd=workdir,
                env=_worker_env(),
            )
        except subprocess.TimeoutExpired:
            return {"protocol": PROTOCOL, "ok": False, "stdout": "", "truncated": False,
                    "exit_code": None,
                    "error": _limit_error("Timeout", f"{timeout:g} 秒以内に終わりませんでした。"
                                                     "終わらないループがないか確認してください。")}

    try:
        result = json.loads(proc.stdout)
    except json.JSONDecodeError:
        error = {"kind": "crash", "name": "RunnerCrash",
                 "message": proc.stderr.strip()[-2000:] or f"実行プロセスが異常終了しました (終了コード {proc.returncode})",
                 "file": None, "line": None, "column": None, "traceback": []}
        return {"protocol": PROTOCOL, "ok": False, "stdout": "", "truncated": False,
                "exit_code": proc.returncode, "error": error}
    result["protocol"] = PROTOCOL
    return result


def handle_request(request: object) -> dict:
    if not isinstance(request, dict) or not isinstance(request.get("code"), str):
        return {"protocol": PROTOCOL, "ok": False, "stdout": "", "truncated": False, "exit_code": None,
                "error": {"kind": "crash", "name": "BadRequest", "message": "依頼に code（文字列）がありません",
                          "file": None, "line": None, "column": None, "traceback": []}}
    if request.get("protocol", PROTOCOL) != PROTOCOL:
        return {"protocol": PROTOCOL, "ok": False, "stdout": "", "truncated": False, "exit_code": None,
                "error": {"kind": "crash", "name": "BadRequest",
                          "message": f"対応していないプロトコルです: {request.get('protocol')}",
                          "file": None, "line": None, "column": None, "traceback": []}}
    return run_code(request["code"], request.get("timeout", DEFAULT_TIMEOUT))


def main() -> None:
    sys.stdin.reconfigure(encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    try:
        request = json.loads(sys.stdin.read())
    except json.JSONDecodeError as exc:
        request = None
        print(f"JSON を読めません: {exc}", file=sys.stderr)
    print(json.dumps(handle_request(request), ensure_ascii=False))


if __name__ == "__main__":
    main()
