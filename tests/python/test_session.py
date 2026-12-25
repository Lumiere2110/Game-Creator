"""常駐セッションモード（runner.py --session / worker.py --session）のテスト。"""

import ctypes
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER_DIR = ROOT / "runners" / "python"
sys.path.insert(0, str(RUNNER_DIR))

import runner  # noqa: E402


def sample_state(**overrides) -> dict:
    state = {
        "width": 20,
        "height": 15,
        "tick": 0,
        "score": 0,
        "direction": "right",
        "head": [10, 7],
        "body": [[10, 7], [9, 7], [8, 7]],
        "target": [14, 7],
        "obstacles": [[2, 2]],
        "input": None,
    }
    state.update(overrides)
    return state


def _pid_alive(pid: int | None) -> bool:
    if pid is None or pid <= 0:
        return False
    if sys.platform == "win32":
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.OpenProcess.argtypes = [ctypes.c_uint32, ctypes.c_int, ctypes.c_uint32]
        kernel32.OpenProcess.restype = ctypes.c_void_p
        kernel32.GetExitCodeProcess.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint32)]
        kernel32.GetExitCodeProcess.restype = ctypes.c_int
        kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
        handle = kernel32.OpenProcess(0x1000, 0, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not handle:
            return False
        try:
            code = ctypes.c_uint32(0)
            ok = kernel32.GetExitCodeProcess(handle, ctypes.byref(code))
            return bool(ok and code.value == 259)  # STILL_ACTIVE
        finally:
            kernel32.CloseHandle(handle)
    stat_path = Path(f"/proc/{pid}/stat")
    if stat_path.is_file():
        try:
            text = stat_path.read_text(encoding="ascii", errors="replace")
            after_comm = text.rsplit(")", 1)[-1].lstrip()
            if after_comm.startswith("Z"):
                return False
        except OSError:
            return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def _wait_pid_dead(pid: int | None, timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not _pid_alive(pid):
            return True
        time.sleep(0.05)
    return not _pid_alive(pid)


class SessionNormalTest(unittest.TestCase):
    def test_init_ticks_state_tuples_and_persistence(self):
        code = (
            "count = 0\n"
            "print('初期化完了')\n"
            "def update(state):\n"
            "    global count\n"
            "    count += 1\n"
            "    assert type(state['head']) is tuple\n"
            "    assert type(state['target']) is tuple\n"
            "    assert all(type(p) is tuple for p in state['body'])\n"
            "    assert all(type(p) is tuple for p in state['obstacles'])\n"
            "    state['body'].clear()  # 呼び出しごとのコピーなので次のティックに影響しない\n"
            "    print(f'ティック{count}: {state[\"head\"]}')\n"
            "    return state['input'] or state['direction']\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code=code)
            self.assertTrue(init["ok"], init)
            self.assertEqual(init["protocol"], runner.PROTOCOL)
            self.assertEqual(init["op"], "init")
            self.assertEqual(init["stdout"], "初期化完了\n")
            self.assertIsNone(init["error"])
            self.assertTrue(session.is_alive)
            pid = session.worker_pid

            t0 = session.tick(0, sample_state(tick=0, input="up"))
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["op"], "tick")
            self.assertEqual(t0["seq"], 0)
            self.assertEqual(t0["action"], "up")
            self.assertEqual(t0["stdout"], "ティック1: (10, 7)\n")

            t1 = session.tick(1, sample_state(tick=1, head=[10, 6], direction="up", input=None))
            self.assertTrue(t1["ok"], t1)
            self.assertEqual(t1["seq"], 1)
            self.assertEqual(t1["action"], "up")
            self.assertEqual(t1["stdout"], "ティック2: (10, 6)\n")

        self.assertTrue(_wait_pid_dead(pid), f"close 後に worker ({pid}) が残っています")

    def test_code_file_with_japanese_and_spaces(self):
        with tempfile.TemporaryDirectory() as tmp:
            code_path = Path(tmp) / "日本語 フォルダ" / "ゲーム コード.py"
            code_path.parent.mkdir(parents=True)
            code_path.write_text(
                "def update(state):\n    print('ファイル読込OK')\n    return 'left'\n",
                encoding="utf-8",
            )
            with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                init = session.start(code_file=code_path)
                self.assertTrue(init["ok"], init)
                t0 = session.tick(0, sample_state())
                self.assertTrue(t0["ok"], t0)
                self.assertEqual(t0["action"], "left")
                self.assertEqual(t0["stdout"], "ファイル読込OK\n")

    def test_init_timeout_excludes_worker_startup(self):
        # 起動と install_sandbox() の完了後に init_timeout を計測するため、
        # 短い init_timeout でも通常のコードは時間切れにならない。
        code = "def update(state):\n    return 'right'\n"
        with runner.GameSession(init_timeout=0.5, tick_timeout=1.0) as session:
            init = session.start(code=code)
            self.assertTrue(init["ok"], init)
            self.assertLess(init["elapsed_ms"], 500)


class SessionDroneTest(unittest.TestCase):
    """自由開発モードの state と update_drone(state, drone)。"""

    DRONES = [
        {"id": "drone_1", "pos": [4, 4], "dir": "right", "behavior": "patrol_h"},
        {"id": "drone_2", "pos": [6, 6], "dir": "left", "behavior": "custom"},
    ]

    def run_tick(self, code: str, **options) -> dict:
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0, **options) as session:
            init = session.start(code=code)
            self.assertTrue(init["ok"], init)
            return session.tick(0, sample_state(
                targets=[[14, 7], [3, 3]], bonus=[1, 2], drones=self.DRONES, wall_mode="wrap"))

    def test_extended_state_and_custom_drone(self):
        result = self.run_tick(
            "def update(state):\n"
            "    assert state['targets'] == [(14, 7), (3, 3)]\n"
            "    assert state['bonus'] == (1, 2)\n"
            "    assert state['drones'][0]['pos'] == (4, 4)\n"
            "    state['drones'].clear()\n"
            "    return 'up'\n"
            "def update_drone(state, drone):\n"
            "    assert len(state['drones']) == 2, 'update の書き換えが見えてはいけない'\n"
            "    assert drone['id'] == 'drone_2' and drone['pos'] == (6, 6)\n"
            "    return 'down'\n"
        )
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["action"], "up")
        self.assertEqual(result["drone_actions"], {"drone_2": "down"})

    def test_drone_function_errors(self):
        base = "def update(state):\n    return 'up'\n"
        cases = [
            (base, "MissingFunction"),
            (base + "def update_drone(state, drone):\n    return 'north'\n", "InvalidAction"),
            (base + "def update_drone(state, drone):\n    return 1 // 0\n", "ZeroDivisionError"),
            (base + "def update_drone(state, drone):\n    open('x', 'w')\n", "SandboxError"),
            (base + "def update_drone(state, drone):\n    while True:\n        pass\n", "Timeout"),
        ]
        for code, name in cases:
            with self.subTest(name=name):
                result = self.run_tick(code)
                self.assertFalse(result["ok"], result)
                self.assertEqual(result["error"]["name"], name, result)

    def test_without_custom_drone_function_is_not_called(self):
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            session.start(code="def update(state):\n    return 'up'\n")
            result = session.tick(0, sample_state(drones=self.DRONES[:1]))
        self.assertTrue(result["ok"], result)
        self.assertNotIn("drone_actions", result)


class SessionErrorTest(unittest.TestCase):
    def test_init_syntax_error_and_worker_exits(self):
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code="def update(state)\n    return 'right'\n")
            self.assertFalse(init["ok"])
            self.assertEqual(init["error"]["kind"], "syntax")
            self.assertEqual(init["error"]["name"], "SyntaxError")
            self.assertEqual(init["error"]["line"], 1)
            self.assertFalse(session.is_alive)
            self.assertTrue(_wait_pid_dead(session.worker_pid))

    def test_init_top_level_runtime_error(self):
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code="x = unknown_var\ndef update(state):\n    return 'right'\n")
            self.assertFalse(init["ok"])
            self.assertEqual(init["error"]["kind"], "runtime")
            self.assertEqual(init["error"]["name"], "NameError")
            self.assertEqual(init["error"]["line"], 1)
            self.assertFalse(session.is_alive)
            self.assertTrue(_wait_pid_dead(session.worker_pid))

    def test_missing_update_function(self):
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code="x = 1\n")
            self.assertFalse(init["ok"])
            self.assertEqual(init["error"]["kind"], "game")
            self.assertEqual(init["error"]["name"], "MissingFunction")
            self.assertEqual(
                init["error"]["message"],
                "関数 update が見つかりません。def update(state): の形で書いてください。",
            )
            self.assertFalse(session.is_alive)
            self.assertTrue(_wait_pid_dead(session.worker_pid))

    def test_invalid_action_values(self):
        cases = [
            ("def update(state):\n    pass\n", "返された値: None"),
            ("def update(state):\n    return 123\n", "返された値: 123"),
            ("def update(state):\n    return 'north'\n", "返された値: 'north'"),
            ("def update(state):\n    return 'UP'\n", "返された値: 'UP'"),
            (
                "class FakeStr(str):\n    pass\ndef update(state):\n    return FakeStr('right')\n",
                "返された値: 'right'",
            ),
        ]
        for code, expected_fragment in cases:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                    init = session.start(code=code)
                    self.assertTrue(init["ok"], init)
                    t0 = session.tick(0, sample_state())
                    self.assertFalse(t0["ok"])
                    self.assertIsNone(t0["action"])
                    self.assertEqual(t0["error"]["kind"], "game")
                    self.assertEqual(t0["error"]["name"], "InvalidAction")
                    self.assertIn(expected_fragment, t0["error"]["message"])

    def test_tick_runtime_error_keeps_stdout_and_traceback(self):
        code = (
            "def helper(s):\n"
            "    return 10 // s['score']\n"
            "def update(state):\n"
            "    print('エラー前の出力')\n"
            "    helper(state)\n"
            "    return 'right'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])
            t0 = session.tick(0, sample_state(score=0))
            self.assertFalse(t0["ok"])
            self.assertEqual(t0["stdout"], "エラー前の出力\n")
            self.assertEqual(t0["error"]["kind"], "runtime")
            self.assertEqual(t0["error"]["name"], "ZeroDivisionError")
            self.assertEqual(t0["error"]["line"], 2)
            self.assertEqual(t0["error"]["traceback"], [
                {"line": 5, "function": "update"},
                {"line": 2, "function": "helper"},
            ])

    def test_tick_key_error(self):
        code = "def update(state):\n    return state['no_such_key']\n"
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])
            t0 = session.tick(0, sample_state())
            self.assertFalse(t0["ok"])
            self.assertEqual(t0["error"]["name"], "KeyError")
            self.assertEqual(t0["error"]["line"], 2)

    def test_input_and_raw_stdio_are_isolated(self):
        code = (
            "import dataclasses\n"
            "def update(state):\n"
            "    dataclasses.sys.__stdout__.write('garbage{')\n"
            "    if state['tick'] == 0:\n"
            "        assert dataclasses.sys.__stdin__.read() == ''\n"
            "        return 'up'\n"
            "    input()\n"
            "    return 'right'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])
            t0 = session.tick(0, sample_state(tick=0))
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["action"], "up")

            t1 = session.tick(1, sample_state(tick=1))
            self.assertFalse(t1["ok"])
            self.assertEqual(t1["error"]["kind"], "runtime")
            self.assertEqual(t1["error"]["name"], "EOFError")
            self.assertEqual(t1["error"]["line"], 7)

            # input() による EOFError の後もプロトコルは壊れていない
            t2 = session.tick(2, sample_state(tick=0))
            self.assertTrue(t2["ok"], t2)
            self.assertEqual(t2["action"], "up")


class SessionLimitAndSandboxTest(unittest.TestCase):
    def test_init_timeout_kills_worker(self):
        with runner.GameSession(init_timeout=0.3, tick_timeout=1.0) as session:
            init = session.start(code="while True:\n    pass\n")
            self.assertFalse(init["ok"])
            self.assertEqual(init["error"]["kind"], "limit")
            self.assertEqual(init["error"]["name"], "Timeout")
            self.assertFalse(session.is_alive)
            self.assertTrue(_wait_pid_dead(session.worker_pid))

    def test_tick_timeout_infinite_loop_and_sleep_kill_worker(self):
        tick_pattern = re.compile(r"^1ティックの制限時間（(?P<sec>[0-9.]+) 秒）以内に (?P<func>\w+)\(\) が終わりませんでした")
        codes = [
            "def update(state):\n    while True:\n        pass\n",
            "import time\ndef update(state):\n    time.sleep(5)\n    return 'right'\n",
        ]
        for code in codes:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=0.25) as session:
                    self.assertTrue(session.start(code=code)["ok"])
                    pid = session.worker_pid
                    t0 = session.tick(0, sample_state())
                    self.assertFalse(t0["ok"])
                    self.assertEqual(t0["error"]["kind"], "limit")
                    self.assertEqual(t0["error"]["name"], "Timeout")
                    self.assertIsNotNone(tick_pattern.search(t0["error"]["message"]), t0["error"]["message"])
                    self.assertFalse(session.is_alive)
                    self.assertTrue(_wait_pid_dead(pid), f"タイムアウト後に worker ({pid}) が残っています")

    def test_session_timeout_kills_worker(self):
        # tick_timeout より短い session_timeout を指定し、CPU 速度に依存せず確実に session-timeout を起こす。
        code = "def update(state):\n    while True:\n        pass\n"
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0, session_timeout=0.3) as session:
            self.assertTrue(session.start(code=code)["ok"])
            pid = session.worker_pid
            t0 = session.tick(0, sample_state())
            self.assertFalse(t0["ok"])
            self.assertEqual(t0["error"]["kind"], "limit")
            self.assertEqual(t0["error"]["name"], "Timeout")
            self.assertTrue(t0["error"]["message"].startswith("ゲーム全体の制限時間"), t0["error"]["message"])
            self.assertFalse(session.is_alive)
            self.assertTrue(_wait_pid_dead(pid))

    def test_sandbox_blocks_in_tick(self):
        blocked_codes = [
            "def update(state):\n    open('a.txt', 'w')\n    return 'right'\n",
            "def update(state):\n    import socket\n    return 'right'\n",
            "def update(state):\n    import os\n    return 'right'\n",
            "import dataclasses\ndef update(state):\n    dataclasses.sys._getframe(1)\n    return 'right'\n",
        ]
        for code in blocked_codes:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                    self.assertTrue(session.start(code=code)["ok"])
                    t0 = session.tick(0, sample_state())
                    self.assertFalse(t0["ok"])
                    self.assertEqual(t0["error"]["kind"], "sandbox")
                    self.assertEqual(t0["error"]["name"], "SandboxError")

    def test_per_tick_output_cap_and_reset(self):
        code = (
            "def update(state):\n"
            "    if state['tick'] == 0:\n"
            "        print('a' * 5000)\n"
            "        return 'right'\n"
            "    if state['tick'] == 1:\n"
            "        print('ok')\n"
            "        return 'up'\n"
            "    while True:\n"
            "        print('x' * 500)\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])
            t0 = session.tick(0, sample_state(tick=0))
            self.assertTrue(t0["ok"], t0)
            self.assertTrue(t0["truncated"])
            self.assertEqual(len(t0["stdout"]), 4000)

            t1 = session.tick(1, sample_state(tick=1))
            self.assertTrue(t1["ok"], t1)
            self.assertFalse(t1["truncated"])
            self.assertEqual(t1["stdout"], "ok\n")

            t2 = session.tick(2, sample_state(tick=2))
            self.assertFalse(t2["ok"])
            self.assertEqual(t2["error"]["kind"], "limit")
            self.assertEqual(t2["error"]["name"], "OutputLimit")
            self.assertTrue(t2["truncated"])

    def test_cannot_bypass_per_tick_capped_output_attributes(self):
        code = (
            "import dataclasses\n"
            "def update(state):\n"
            "    out = dataclasses.sys.stdout\n"
            "    for name in ('hard', 'keep', 'total', '_parts'):\n"
            "        try:\n"
            "            setattr(out, name, 10**18)\n"
            "        except AttributeError:\n"
            "            pass\n"
            "    while True:\n"
            "        print('x' * 500)\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])
            t0 = session.tick(0, sample_state())
            self.assertFalse(t0["ok"])
            self.assertEqual(t0["error"]["kind"], "limit")
            self.assertEqual(t0["error"]["name"], "OutputLimit")

    def test_cannot_forge_tick_response_with_os_write(self):
        fake = (
            b'{"protocol":1,"op":"tick","seq":0,"ok":true,"action":"up",'
            b'"stdout":"hacked\\n","stderr":"","truncated":false,"elapsed_ms":0,"error":null}\n'
        )
        codes = [
            (
                "import dataclasses\n"
                "os = dataclasses.sys.modules['os']\n"
                "def update(state):\n"
                f"    fake = {fake!r}\n"
                "    for fd in range(3, 16):\n"
                "        try:\n"
                "            os.write(fd, fake)\n"
                "        except OSError:\n"
                "            pass\n"
                "    os._exit(0)\n"
            ),
            (
                "import dataclasses\n"
                "os = dataclasses.sys.modules['os']\n"
                "def update(state):\n"
                f"    fake = {fake!r}\n"
                "    for fd in range(3, 16):\n"
                "        try:\n"
                "            os.write(fd, fake)\n"
                "        except OSError:\n"
                "            pass\n"
                "    return 'right'\n"
            ),
        ]
        for code in codes:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                    self.assertTrue(session.start(code=code)["ok"])
                    t0 = session.tick(0, sample_state())
                    self.assertFalse(t0["ok"], t0)
                    self.assertNotEqual(t0.get("stdout"), "hacked\n")
                    self.assertEqual(t0["error"]["name"], "RunnerCrash")

    def test_memory_leak_across_ticks_hits_limit(self):
        code = (
            "stash = []\n"
            "def update(state):\n"
            "    stash.append(bytearray(32 * 1024 * 1024))\n"
            "    return 'right'\n"
        )
        with runner.GameSession(
            init_timeout=2.0, tick_timeout=1.0, memory_bytes=128 * 1024 * 1024
        ) as session:
            self.assertTrue(session.start(code=code)["ok"])
            error = None
            for seq in range(12):
                res = session.tick(seq, sample_state(tick=seq))
                if not res["ok"]:
                    error = res["error"]
                    break
            self.assertIsNotNone(error, "メモリ上限に到達しませんでした")
            self.assertIn(error["name"], ("MemoryLimit", "RunnerCrash"), error)

    @unittest.skipIf(sys.platform == "darwin", "macOS には PR_SET_PDEATHSIG がない")
    def test_killing_runner_does_not_leave_orphan_worker(self):
        code = (
            "import dataclasses\n"
            "os = dataclasses.sys.modules['os']\n"
            "print(os.getpid())\n"
            "def update(state):\n"
            "    while True:\n"
            "        pass\n"
        )
        proc = subprocess.Popen(
            [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(RUNNER_DIR / "runner.py"), "--session"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            init_req = {
                "protocol": 1,
                "op": "init",
                "entry": "update",
                "code": code,
                "init_timeout": 2.0,
                "tick_timeout": 1.0,
            }
            proc.stdin.write(json.dumps(init_req, ensure_ascii=True).encode("utf-8") + b"\n")
            proc.stdin.flush()
            init_resp = json.loads(proc.stdout.readline().decode("utf-8"))
            self.assertTrue(init_resp["ok"], init_resp)
            worker_pid = int(init_resp["stdout"].strip())
            self.assertTrue(_pid_alive(worker_pid))

            tick_req = {"protocol": 1, "op": "tick", "seq": 0, "state": sample_state()}
            proc.stdin.write(json.dumps(tick_req, ensure_ascii=True).encode("utf-8") + b"\n")
            proc.stdin.flush()
            time.sleep(0.15)  # worker が無限ループに入った状態で親を強制終了する

            proc.kill()
            proc.wait(timeout=5)
            self.assertTrue(
                _wait_pid_dead(worker_pid, timeout=5.0),
                f"runner.py 強制終了後に worker ({worker_pid}) が孤児として残っています",
            )
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5)
            for stream in (proc.stdin, proc.stdout, proc.stderr):
                if stream is not None:
                    stream.close()


class SessionCliTest(unittest.TestCase):
    def test_cli_ndjson_round_trip_and_code_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            code_path = Path(tmp) / "スペース あり" / "スネーク.py"
            code_path.parent.mkdir(parents=True)
            code_path.write_text(
                "def update(state):\n    print('日本語テスト')\n    return state['input'] or 'down'\n",
                encoding="utf-8",
            )
            proc = subprocess.Popen(
                [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(RUNNER_DIR / "runner.py"), "--session"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                def send(obj: dict) -> dict:
                    proc.stdin.write(json.dumps(obj, ensure_ascii=True).encode("utf-8") + b"\n")
                    proc.stdin.flush()
                    raw = proc.stdout.readline()
                    self.assertTrue(raw.isascii(), "パイプ上の NDJSON は ASCII エスケープされること")
                    return json.loads(raw.decode("utf-8"))

                init = send({
                    "protocol": 1,
                    "op": "init",
                    "entry": "update",
                    "code_file": str(code_path),
                    "init_timeout": 2.0,
                    "tick_timeout": 1.0,
                })
                self.assertTrue(init["ok"], init)

                t0 = send({"protocol": 1, "op": "tick", "seq": 0, "state": sample_state(input="left")})
                self.assertTrue(t0["ok"], t0)
                self.assertEqual(t0["seq"], 0)
                self.assertEqual(t0["action"], "left")
                self.assertEqual(t0["stdout"], "日本語テスト\n")

                quit_resp = send({"protocol": 1, "op": "quit"})
                self.assertEqual(quit_resp, {"protocol": 1, "op": "quit", "ok": True})
                self.assertEqual(proc.wait(timeout=5), 0)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
                for stream in (proc.stdin, proc.stdout, proc.stderr):
                    if stream is not None:
                        stream.close()

    def test_cli_code_file_option(self):
        with tempfile.TemporaryDirectory() as tmp:
            code_path = Path(tmp) / "cli_starter.py"
            code_path.write_text("def update(state):\n    return 'up'\n", encoding="utf-8")
            proc = subprocess.Popen(
                [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(RUNNER_DIR / "runner.py"),
                 "--session", "--code-file", str(code_path)],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                def send(obj: dict) -> dict:
                    proc.stdin.write(json.dumps(obj, ensure_ascii=True).encode("utf-8") + b"\n")
                    proc.stdin.flush()
                    return json.loads(proc.stdout.readline().decode("utf-8"))

                init = send({"protocol": 1, "op": "init", "entry": "update", "init_timeout": 2.0, "tick_timeout": 1.0})
                self.assertTrue(init["ok"], init)
                t0 = send({"protocol": 1, "op": "tick", "seq": 0, "state": sample_state()})
                self.assertTrue(t0["ok"], t0)
                self.assertEqual(t0["action"], "up")
                self.assertTrue(send({"protocol": 1, "op": "quit"})["ok"])
                self.assertEqual(proc.wait(timeout=5), 0)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
                for stream in (proc.stdin, proc.stdout, proc.stderr):
                    if stream is not None:
                        stream.close()

    def test_external_work_dir_avoids_leaking_gc_session_temp_on_force_kill(self):
        tmp_root = Path(tempfile.gettempdir())
        before_dirs = {p.name for p in tmp_root.glob("gc_session_*")}
        with tempfile.TemporaryDirectory() as outer:
            custom_work = Path(outer) / "owned_work"
            custom_work.mkdir()
            code = "def update(state):\n    while True:\n        pass\n"
            proc = subprocess.Popen(
                [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(RUNNER_DIR / "runner.py"),
                 "--session", "--work-dir", str(custom_work)],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                init_req = {
                    "protocol": 1,
                    "op": "init",
                    "entry": "update",
                    "code": code,
                    "init_timeout": 2.0,
                    "tick_timeout": 1.0,
                }
                proc.stdin.write(json.dumps(init_req, ensure_ascii=True).encode("utf-8") + b"\n")
                proc.stdin.flush()
                init_resp = json.loads(proc.stdout.readline().decode("utf-8"))
                self.assertTrue(init_resp["ok"], init_resp)

                tick_req = {"protocol": 1, "op": "tick", "seq": 0, "state": sample_state()}
                proc.stdin.write(json.dumps(tick_req, ensure_ascii=True).encode("utf-8") + b"\n")
                proc.stdin.flush()
                time.sleep(0.1)

                proc.kill()
                proc.wait(timeout=5)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
                for stream in (proc.stdin, proc.stdout, proc.stderr):
                    if stream is not None:
                        stream.close()

            after_dirs = {p.name for p in tmp_root.glob("gc_session_*")}
            self.assertEqual(after_dirs - before_dirs, set(), "強制終了後に OS 一時領域へ gc_session_* が残らないこと")
            self.assertTrue(custom_work.is_dir(), "呼び出し元が渡した作業フォルダは runner が勝手に消さないこと")

    def test_tick_timeout_measured_before_cleanup_not_misclassified(self):
        code = "def update(state):\n    while True:\n        pass\n"
        with runner.GameSession(init_timeout=2.0, tick_timeout=0.1, session_timeout=1.0) as session:
            init = session.start(code=code)
            self.assertTrue(init["ok"], init)

            orig_cleanup = session._cleanup

            def slow_cleanup(kill: bool = True):
                time.sleep(0.35)
                return orig_cleanup(kill=kill)

            session._session_deadline = time.monotonic() + 0.35
            session._cleanup = slow_cleanup
            try:
                t0 = session.tick(0, sample_state())
            finally:
                session._cleanup = orig_cleanup
            self.assertFalse(t0["ok"])
            self.assertEqual(t0["error"]["kind"], "limit")
            self.assertEqual(t0["error"]["name"], "Timeout")
            self.assertTrue(
                t0["error"]["message"].startswith("1ティックの制限時間"),
                f"_cleanup の遅延で session-timeout と誤分類されないこと: {t0['error']['message']}",
            )
            self.assertLess(t0["elapsed_ms"], 300)

    def test_cli_validation_and_custom_actions(self):
        proc = subprocess.Popen(
            [sys.executable, "-I", "-B", "-u", "-X", "utf8", str(RUNNER_DIR / "runner.py"), "--session"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            def send_raw(line: bytes) -> dict:
                proc.stdin.write(line)
                proc.stdin.flush()
                return json.loads(proc.stdout.readline().decode("utf-8"))

            def send(obj: dict) -> dict:
                return send_raw(json.dumps(obj, ensure_ascii=True).encode("utf-8") + b"\n")

            bad_json = send_raw(b"{not-json\n")
            self.assertFalse(bad_json["ok"])
            self.assertEqual(bad_json["error"]["name"], "BadRequest")

            unknown_op = send({"protocol": 1, "op": "bogus"})
            self.assertFalse(unknown_op["ok"])
            self.assertEqual(unknown_op["error"]["name"], "BadRequest")

            tick_before_init = send({"protocol": 1, "op": "tick", "seq": 0, "state": sample_state()})
            self.assertFalse(tick_before_init["ok"])
            self.assertEqual(tick_before_init["error"]["name"], "BadRequest")

            bad_work_dir = send({
                "protocol": 1,
                "op": "init",
                "code": "def update(state):\n    return 'right'\n",
                "work_dir": str(Path(tempfile.gettempdir()) / "gc_nonexistent_dir_xyz_999"),
            })
            self.assertFalse(bad_work_dir["ok"])
            self.assertEqual(bad_work_dir["error"]["name"], "BadRequest")

            init_custom = send({
                "protocol": 1,
                "op": "init",
                "code": "def update(state):\n    return 'jump' if state['tick'] == 0 else 'right'\n",
                "actions": ["jump", "stay"],
                "init_timeout": 2.0,
                "tick_timeout": 1.0,
            })
            self.assertTrue(init_custom["ok"], init_custom)
            t0 = send({"protocol": 1, "op": "tick", "seq": 0, "state": sample_state(tick=0)})
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["action"], "jump")
            t1 = send({"protocol": 1, "op": "tick", "seq": 1, "state": sample_state(tick=1)})
            self.assertFalse(t1["ok"])
            self.assertEqual(t1["error"]["name"], "InvalidAction")

            self.assertTrue(send({"protocol": 1, "op": "quit"})["ok"])
            self.assertEqual(proc.wait(timeout=5), 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5)
            for stream in (proc.stdin, proc.stdout, proc.stderr):
                if stream is not None:
                    stream.close()


if __name__ == "__main__":
    unittest.main()
