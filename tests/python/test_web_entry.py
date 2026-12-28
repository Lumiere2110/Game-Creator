"""ブラウザ版の入口（worker.web_oneshot / web_session_begin / web_session_feed と web_host）のテスト。

ブラウザ（Pyodide）そのものでの確認は CI の web-runner ジョブ（tools/web）で行う。
ここでは同じ入口を CPython で動かし、パソコン版の main() / run_session_main() と同じ結果になることを確かめる。
サンドボックスは一度入れると外せないので、worker の入口は別プロセスで動かす。
"""

import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNERS = ROOT / "runners" / "python"
sys.path.insert(0, str(RUNNERS))

import runner  # noqa: E402
import syncrun  # noqa: E402

ONESHOT_SCRIPT = r"""
import json, sys
sys.path.insert(0, sys.argv[1])
import worker
request = sys.stdin.read()
sys.stdout.write(worker.web_oneshot(request))
"""

SESSION_SCRIPT = r"""
import json, sys
sys.path.insert(0, sys.argv[1])
import worker
lines_in = json.loads(sys.stdin.read())
out = []
protocol = worker.web_session_begin(out.append)
alive = True
for line in lines_in:
    alive = worker.web_session_feed(protocol, line + "\n")
    if not alive:
        break
sys.stdout.write(json.dumps({"lines": out, "alive": alive}))
"""


def run_script(script: str, stdin: str) -> str:
    proc = subprocess.run([sys.executable, "-I", "-X", "utf8", "-c", script, str(RUNNERS)], input=stdin.encode("utf-8"),
                          capture_output=True, timeout=30)
    if proc.returncode != 0:
        raise AssertionError(proc.stderr.decode("utf-8", errors="replace"))
    return proc.stdout.decode("utf-8")


class WebOneshotTest(unittest.TestCase):
    def oneshot(self, request: dict) -> dict:
        return json.loads(run_script(ONESHOT_SCRIPT, json.dumps(request, ensure_ascii=False)))

    def test_same_result_as_desktop(self):
        request = {"code": "a = input('名前: ')\nprint('やあ', a)\nprint(1 / 0)\n", "stdin": "ミク\n",
                   "checks": [], "grading": False, "token": "t"}
        web = self.oneshot(request)
        self.assertEqual(web["token"], "t")
        desktop = runner.run_code(request["code"], stdin=request["stdin"])
        desktop.pop("protocol")
        self.assertEqual(web["result"], desktop)
        self.assertEqual(web["result"]["error"]["name"], "ZeroDivisionError")
        self.assertEqual(web["result"]["stdout"], "名前: ミク\nやあ ミク\n")

    def test_checks_and_grading_input(self):
        request = {"code": "n = int(input('数: '))\ndef twice(x):\n    return x * 2\n", "stdin": "3\n",
                   "checks": [{"call": "twice", "args": "4", "expect": "8"}], "grading": True, "token": "t"}
        web = self.oneshot(request)["result"]
        self.assertEqual(web["stdout"], "")
        self.assertTrue(web["checks"][0]["passed"], web)

    def test_sandbox_is_installed(self):
        web = self.oneshot({"code": "import os\n", "token": "t"})["result"]
        self.assertEqual((web["error"]["kind"], web["error"]["name"]), ("sandbox", "SandboxError"))
        web = self.oneshot({"code": "open('x.txt', 'w')\n", "token": "t"})["result"]
        self.assertEqual((web["error"]["kind"], web["error"]["name"]), ("sandbox", "SandboxError"))


class WebSessionTest(unittest.TestCase):
    def session(self, requests: list) -> dict:
        lines = [json.dumps(r, ensure_ascii=True) for r in requests]
        return json.loads(run_script(SESSION_SCRIPT, json.dumps(lines)))

    def test_ready_init_tick_quit(self):
        code = "def update(state):\n    print('tick', state['tick'])\n    return 'left'\n"
        res = self.session([
            {"op": "init", "code": code, "entry": "update", "actions": ["up", "down", "left", "right"], "token": "a"},
            {"op": "tick", "seq": 0, "state": runner.DEFAULT_SAMPLE_STATE, "token": "b"},
            {"op": "quit", "token": "c"},
        ])
        packets = [json.loads(line) for line in res["lines"]]
        self.assertEqual(packets[0], {"op": "ready"})
        self.assertEqual(packets[1]["token"], "a")
        self.assertTrue(packets[1]["result"]["ok"], packets[1])
        tick = packets[2]["result"]
        self.assertEqual((tick["action"], tick["stdout"]), ("left", "tick 0\n"))
        self.assertEqual(packets[3]["result"]["op"], "quit")
        self.assertFalse(res["alive"], "quit の後はセッションが終わる")

    def test_init_error_ends_session(self):
        res = self.session([{"op": "init", "code": "x = 1\n", "token": "a"}])
        packets = [json.loads(line) for line in res["lines"]]
        self.assertEqual(packets[1]["result"]["error"]["name"], "MissingFunction")
        self.assertFalse(res["alive"])


class SyncRunTest(unittest.TestCase):
    def test_returns_value(self):
        async def f():
            return 42
        self.assertEqual(syncrun.run_sync(f()), 42)

    def test_refuses_real_waiting(self):
        import asyncio

        async def f():
            await asyncio.sleep(0)
        with self.assertRaises(RuntimeError):
            syncrun.run_sync(f())


class SessionCliTest(unittest.TestCase):
    """パソコン版の runner.py --session と、共通にした SessionCli の応答が同じであること。"""

    def test_cli_process_matches_session_cli(self):
        requests = [
            {"op": "init", "code": "def update(state):\n    return 'up'\n"},
            {"op": "tick", "seq": 0, "state": runner.DEFAULT_SAMPLE_STATE},
            {"op": "quit"},
        ]
        lines = "".join(json.dumps(r) + "\n" for r in requests)
        proc = subprocess.run([sys.executable, str(RUNNERS / "runner.py"), "--session"], input=lines.encode(),
                              capture_output=True, timeout=60)
        from_process = [json.loads(line) for line in proc.stdout.decode().splitlines()]

        cli = runner.SessionCli()
        direct = []
        try:
            for r in requests:
                resp, stop = runner.run_sync(cli.handle(r))
                direct.append(resp)
                if stop:
                    break
        finally:
            cli.close()
        strip = lambda items: [{k: v for k, v in i.items() if k != "elapsed_ms"} for i in items]  # noqa: E731
        self.assertEqual(strip(from_process), strip(direct))
        self.assertEqual(direct[1]["action"], "up")


if __name__ == "__main__":
    unittest.main()
