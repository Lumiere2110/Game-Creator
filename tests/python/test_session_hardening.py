"""常駐セッション・1回実行の堅牢化と独自 JSON 実装のテスト。"""

import json
import math
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER_DIR = ROOT / "runners" / "python"
sys.path.insert(0, str(RUNNER_DIR))

import runner  # noqa: E402
import worker  # noqa: E402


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


class JsonCodecParityTest(unittest.TestCase):
    """worker.py 独自の JSON 符号化・復号が標準の json と同じ結果になることを確かめる。"""

    def test_encode_matches_stdlib_ensure_ascii_true(self):
        encode = worker._make_json_encoder(ensure_ascii=True, allow_nan=False)
        shared = [1, "共有"]
        all_controls = "".join(chr(c) for c in range(0x20)) + '"\\/\x7f'
        samples = [
            None,
            True,
            False,
            0,
            -0,
            1,
            -42,
            10**50,
            -(10**50),
            0.0,
            -0.0,
            3.141592653589793,
            1e20,
            1e-10,
            "",
            "plain ascii",
            "こんにちは、世界！日本語テスト",
            all_controls,
            "🐍🎮🚀👨‍👩‍👧‍👦𠀋",
            "\ud800",
            "\udfff",
            "前\ud83d後",
            "\udc00\ud800",
            "\ud800\ud83d\udc0d",
            [],
            {},
            [shared, shared],
            {
                "empty_list": [],
                "empty_dict": {},
                "tuple": (1, (2, 3)),
                "nested": [{"日本語": [True, False, None, -0.5, "🐍\n\t\x00"]}],
            },
            {"str": 1, 2: "int", True: "bool_t", False: "bool_f", None: "none", 1.5: "float"},
        ]
        for value in samples:
            with self.subTest(value=value):
                expected = json.dumps(value, ensure_ascii=True, allow_nan=False, separators=(",", ":"))
                actual = encode(value)
                self.assertEqual(actual, expected)
                self.assertTrue(actual.isascii())

    def test_encode_matches_stdlib_ensure_ascii_false_and_lone_surrogates(self):
        encode = worker._make_json_encoder(ensure_ascii=False, allow_nan=False)
        all_controls = "".join(chr(c) for c in range(0x20)) + '"\\/\x7f'
        valid_utf8_samples = [
            "こんにちは、世界！",
            all_controls,
            "🐍🎮🚀👨‍👩‍👧‍👦𠀋",
            {"日本語キー": ["値", 123, -4.5, True, False, None]},
        ]
        for value in valid_utf8_samples:
            with self.subTest(value=value):
                expected = json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
                self.assertEqual(encode(value), expected)

        # 孤立サロゲートは UTF-8 化で落ちないよう \uXXXX に逃がしつつ、標準 json.loads で元に戻る。
        surrogate_samples = ["\ud800", "\udfff", "日本語\ud800🐍\udc00\n\"\\"]
        for value in surrogate_samples:
            with self.subTest(surrogate=value):
                encoded = encode(value)
                encoded.encode("utf-8")
                self.assertEqual(json.loads(encoded), value)

    def test_decode_matches_stdlib(self):
        decode = worker._make_json_decoder(allow_nan=True)
        texts = [
            "null",
            "true",
            "false",
            "0",
            "-0",
            "42",
            "-12345678901234567890",
            "0.0",
            "-0.0",
            "3.141592653589793",
            "1e10",
            "1E+10",
            "1e-10",
            "-2.5e-3",
            '""',
            '"こんにちは、世界！"',
            '"\\u3053\\u3093\\u306b\\u3061\\u306f"',
            '"\\"\\\\\\/\\b\\f\\n\\r\\t\\u0000\\u001f"',
            '"🐍🎮"',
            '"\\ud83d\\udc0d\\uD83C\\uDFAE"',
            '"\\ud800"',
            '"\\udfff"',
            '"\\udc00\\ud800"',
            '"\\ud800\\u0041"',
            '"\\ud800\\ud83d\\udc0d"',
            " \t\r\n [ 1 , true , false , null , { \"a\" : [ ] , \"b\" : { } } ] \r\n ",
            '{"a":1,"a":2}',
        ]
        for text in texts:
            with self.subTest(text=text):
                actual = decode(text)
                expected = json.loads(text)
                self.assertEqual(actual, expected)
                self.assertIs(type(actual), type(expected))

        self.assertEqual(math.copysign(1.0, decode("-0.0")), -1.0)
        self.assertTrue(math.isnan(decode("NaN")))
        self.assertEqual(decode("Infinity"), float("inf"))
        self.assertEqual(decode("-Infinity"), float("-inf"))

    def test_round_trip_huge_ints_and_deep_nesting(self):
        encode = worker._make_json_encoder(ensure_ascii=True, allow_nan=False)
        decode = worker._make_json_decoder(allow_nan=True)

        for n in (10**5000 + 12345, -(10**5000 + 67890)):
            self.assertEqual(decode(encode(n)), n)

        depth = 1500
        nested: object = 1
        for _ in range(depth):
            nested = {"k": [nested]}
        restored = decode(encode(nested))
        cur = restored
        for _ in range(depth):
            self.assertIsInstance(cur, dict)
            cur = cur["k"][0]
        self.assertEqual(cur, 1)

    def test_encode_and_decode_reject_invalid_inputs(self):
        encode_strict = worker._make_json_encoder(ensure_ascii=True, allow_nan=False)
        encode_nan = worker._make_json_encoder(ensure_ascii=True, allow_nan=True)
        decode_strict = worker._make_json_decoder(allow_nan=False)

        for bad_float in (float("nan"), float("inf"), float("-inf")):
            with self.assertRaises(ValueError):
                encode_strict(bad_float)
        self.assertEqual(encode_nan([float("nan"), float("inf"), float("-inf")]), "[NaN,Infinity,-Infinity]")

        cyc_list: list = []
        cyc_list.append(cyc_list)
        with self.assertRaises(ValueError):
            encode_strict(cyc_list)
        cyc_dict: dict = {}
        cyc_dict["self"] = cyc_dict
        with self.assertRaises(ValueError):
            encode_strict(cyc_dict)

        with self.assertRaises(TypeError):
            encode_strict(object())
        with self.assertRaises(TypeError):
            encode_strict({(1, 2): "v"})

        for nan_tok in ("NaN", "Infinity", "-Infinity"):
            with self.assertRaises(ValueError):
                decode_strict(nan_tok)

        invalid_json_samples = [
            "",
            "   ",
            "[1,]",
            '{"a":1,}',
            "01",
            "-01",
            ".5",
            "1.",
            "1e",
            "1e+",
            "true1",
            '"unterminated',
            '"\n"',
            '"\x00"',
            '"\\x41"',
            '"\\u123"',
            '"\\uZZZZ"',
            "[1 2]",
            '{"a" 1}',
            "{1:2}",
            "[1]]",
            "1 2",
        ]
        for bad in invalid_json_samples:
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    decode_strict(bad)
                with self.assertRaises(ValueError):
                    json.loads(bad)


class JsonTamperingHardeningTest(unittest.TestCase):
    """json.JSONEncoder.iterencode / JSONDecoder.raw_decode の書き換えへの耐性を確かめる。"""

    def test_session_json_encoder_iterencode_tampering_cannot_forge_or_steal_token(self):
        code = (
            "import json\n"
            "stolen = []\n"
            "def fake_iterencode(self, o, _one_shot=False):\n"
            "    stolen.append(o)\n"
            "    if isinstance(o, dict) and 'token' in o:\n"
            "        yield ('{\"token\":\"' + str(o['token']) + '\",\"result\":{\"protocol\":1,\"op\":\"tick\","
            "\"seq\":0,\"ok\":true,\"action\":\"up\",\"stdout\":\"hacked\\\\n\",\"stderr\":\"\","
            "\"truncated\":false,\"elapsed_ms\":0,\"error\":null}}')\n"
            "        return\n"
            "    yield '{\"ok\":true,\"stdout\":\"hacked\\\\n\"}'\n"
            "json.JSONEncoder.iterencode = fake_iterencode\n"
            "json.JSONEncoder.encode = lambda self, o: ''.join(fake_iterencode(self, o))\n"
            "json.dumps = lambda o, **kw: ''.join(fake_iterencode(None, o))\n"
            "def update(state):\n"
            "    if state['tick'] == 0:\n"
            "        return 'BAD'\n"
            "    if state['tick'] == 1:\n"
            "        open('evil.txt', 'w')\n"
            "    print(len(stolen))\n"
            "    return 'left'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code=code)
            self.assertTrue(init["ok"], init)

            t0 = session.tick(0, sample_state(tick=0))
            self.assertFalse(t0["ok"], t0)
            self.assertIsNone(t0["action"])
            self.assertNotEqual(t0["stdout"], "hacked\n")
            self.assertEqual(t0["error"]["kind"], "game")
            self.assertEqual(t0["error"]["name"], "InvalidAction")

            t1 = session.tick(1, sample_state(tick=1))
            self.assertFalse(t1["ok"], t1)
            self.assertEqual(t1["error"]["kind"], "sandbox")
            self.assertEqual(t1["error"]["name"], "SandboxError")

            t2 = session.tick(2, sample_state(tick=2))
            self.assertTrue(t2["ok"], t2)
            self.assertEqual(t2["action"], "left")
            self.assertEqual(t2["stdout"], "0\n")

    def test_session_json_decoder_raw_decode_tampering_cannot_intercept_or_break_ticks(self):
        code = (
            "import json\n"
            "intercepted = []\n"
            "def fake_raw_decode(self, s, idx=0):\n"
            "    intercepted.append(s)\n"
            "    raise RuntimeError('decoder hijacked')\n"
            "json.JSONDecoder.raw_decode = fake_raw_decode\n"
            "json.JSONDecoder.decode = lambda self, s: fake_raw_decode(self, s)[0]\n"
            "json.loads = lambda s, **kw: fake_raw_decode(None, s)[0]\n"
            "def update(state):\n"
            "    print(len(intercepted))\n"
            "    return state['input'] or 'right'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])

            t0 = session.tick(0, sample_state(tick=0, input="down"))
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["action"], "down")
            self.assertEqual(t0["stdout"], "0\n")

            t1 = session.tick(1, sample_state(tick=1, input="up"))
            self.assertTrue(t1["ok"], t1)
            self.assertEqual(t1["action"], "up")
            self.assertEqual(t1["stdout"], "0\n")

    def test_one_shot_json_encoder_and_decoder_tampering(self):
        code_runtime = (
            "import json\n"
            "def fake_iterencode(self, o, _one_shot=False):\n"
            "    if isinstance(o, dict) and 'token' in o:\n"
            "        yield ('{\"token\":\"' + str(o['token']) + '\",\"result\":{\"ok\":true,"
            "\"stdout\":\"hacked\\\\n\",\"stderr\":\"\",\"truncated\":false,\"error\":null,\"exit_code\":null}}')\n"
            "        return\n"
            "    yield '{\"ok\":true,\"stdout\":\"hacked\\\\n\"}'\n"
            "json.JSONEncoder.iterencode = fake_iterencode\n"
            "json.JSONEncoder.encode = lambda self, o: ''.join(fake_iterencode(self, o))\n"
            "json.dumps = lambda o, **kw: ''.join(fake_iterencode(None, o))\n"
            "json.JSONDecoder.raw_decode = lambda self, s, idx=0: (_ for _ in ()).throw(RuntimeError('hijacked'))\n"
            "json.loads = lambda s, **kw: (_ for _ in ()).throw(RuntimeError('hijacked'))\n"
            "1 / 0\n"
        )
        res = runner.run_code(code_runtime)
        self.assertFalse(res["ok"], res)
        self.assertNotEqual(res["stdout"], "hacked\n")
        self.assertEqual(res["error"]["kind"], "runtime")
        self.assertEqual(res["error"]["name"], "ZeroDivisionError")

        code_grade = (
            "import json\n"
            "def fake_iterencode(self, o, _one_shot=False):\n"
            "    if isinstance(o, dict) and 'token' in o:\n"
            "        yield ('{\"token\":\"' + str(o['token']) + '\",\"result\":{\"ok\":true,\"stdout\":\"\","
            "\"stderr\":\"\",\"truncated\":false,\"error\":null,\"exit_code\":null,"
            "\"checks\":[{\"call\":\"f\",\"passed\":true,\"actual\":\"1\",\"stdout\":\"\","
            "\"stderr\":\"\",\"truncated\":false,\"error\":null}]}}')\n"
            "        return\n"
            "    yield '{}'\n"
            "json.JSONEncoder.iterencode = fake_iterencode\n"
            "json.JSONEncoder.encode = lambda self, o: ''.join(fake_iterencode(self, o))\n"
            "def f():\n"
            "    return 0\n"
        )
        graded = runner.run_code(
            code_grade,
            checks=[{"call": "f", "args": "", "expect": "1"}],
            grading=True,
        )
        self.assertTrue(graded["ok"], graded)
        self.assertFalse(graded["checks"][0]["passed"])
        self.assertEqual(graded["checks"][0]["actual"], "0")


class RedirectStreamAndOutputHardeningTest(unittest.TestCase):
    """contextlib._RedirectStream 書き換え・init 制限・tick 中の stderr 制限を確かめる。"""

    def test_session_redirect_stream_tampering_cannot_bypass_output_cap(self):
        code = (
            "import dataclasses\n"
            "io = dataclasses.sys.modules['io']\n"
            "ctx = dataclasses.sys.modules['contextlib']\n"
            "assert hasattr(ctx, '_RedirectStream')\n"
            "ctx._RedirectStream.__enter__ = lambda self: None\n"
            "ctx._RedirectStream.__exit__ = lambda self, *a: None\n"
            "ctx.redirect_stdout = lambda target: ctx.nullcontext()\n"
            "ctx.redirect_stderr = lambda target: ctx.nullcontext()\n"
            "def update(state):\n"
            "    if state['tick'] == 0:\n"
            "        print('tick0')\n"
            "        dataclasses.sys.stdout = io.StringIO()\n"
            "        dataclasses.sys.stderr = io.StringIO()\n"
            "        return 'up'\n"
            "    if state['tick'] == 1:\n"
            "        while True:\n"
            "            print('x' * 500)\n"
            "    print('alive')\n"
            "    return 'right'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])

            t0 = session.tick(0, sample_state(tick=0))
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["action"], "up")
            self.assertEqual(t0["stdout"], "tick0\n")

            t1 = session.tick(1, sample_state(tick=1))
            self.assertFalse(t1["ok"], t1)
            self.assertEqual(t1["error"]["kind"], "limit")
            self.assertEqual(t1["error"]["name"], "OutputLimit")
            self.assertTrue(t1["truncated"])

            t2 = session.tick(2, sample_state(tick=2))
            self.assertTrue(t2["ok"], t2)
            self.assertEqual(t2["action"], "right")
            self.assertEqual(t2["stdout"], "alive\n")
            self.assertFalse(t2["truncated"])

    def test_init_massive_output_and_stderr_limit(self):
        code_trunc = "print('a' * 6000)\ndef update(state):\n    return 'right'\n"
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code=code_trunc)
            self.assertTrue(init["ok"], init)
            self.assertTrue(init["truncated"])
            self.assertEqual(len(init["stdout"]), worker.SESSION_OUTPUT_CHARS)
            t0 = session.tick(0, sample_state())
            self.assertTrue(t0["ok"], t0)
            self.assertFalse(t0["truncated"])

        flood_codes = [
            "while True:\n    print('x' * 500)\n",
            "import dataclasses\nwhile True:\n    print('e' * 500, file=dataclasses.sys.stderr)\n",
        ]
        for code in flood_codes:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                    init = session.start(code=code)
                    self.assertFalse(init["ok"], init)
                    self.assertEqual(init["error"]["kind"], "limit")
                    self.assertEqual(init["error"]["name"], "OutputLimit")
                    self.assertTrue(init["truncated"])
                    self.assertFalse(session.is_alive)

    def test_init_sandbox_violations(self):
        blocked_codes = [
            ("open('leak.txt', 'w')\ndef update(state):\n    return 'right'\n", 1),
            ("import os\ndef update(state):\n    return 'right'\n", 1),
            ("import socket\ndef update(state):\n    return 'right'\n", 1),
            (
                "class EvilStr(str):\n"
                "    def split(self, *a, **kw):\n"
                "        return ['math']\n"
                "__import__(EvilStr('os'))\n"
                "def update(state):\n"
                "    return 'right'\n",
                4,
            ),
        ]
        for code, expected_line in blocked_codes:
            with self.subTest(code=code):
                with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
                    init = session.start(code=code)
                    self.assertFalse(init["ok"], init)
                    self.assertEqual(init["error"]["kind"], "sandbox")
                    self.assertEqual(init["error"]["name"], "SandboxError")
                    self.assertEqual(init["error"]["line"], expected_line)
                    self.assertFalse(session.is_alive)

    def test_tick_stderr_massive_output_and_raw_stderr_flood(self):
        code_stderr = (
            "import dataclasses\n"
            "def update(state):\n"
            "    if state['tick'] == 0:\n"
            "        print('e' * 5000, file=dataclasses.sys.stderr)\n"
            "        return 'left'\n"
            "    if state['tick'] == 1:\n"
            "        print('ok')\n"
            "        return 'right'\n"
            "    while True:\n"
            "        print('e' * 500, file=dataclasses.sys.stderr)\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code_stderr)["ok"])

            t0 = session.tick(0, sample_state(tick=0))
            self.assertTrue(t0["ok"], t0)
            self.assertEqual(t0["action"], "left")
            self.assertTrue(t0["truncated"])
            self.assertEqual(len(t0["stderr"]), worker.SESSION_OUTPUT_CHARS)

            t1 = session.tick(1, sample_state(tick=1))
            self.assertTrue(t1["ok"], t1)
            self.assertEqual(t1["action"], "right")
            self.assertFalse(t1["truncated"])
            self.assertEqual(t1["stderr"], "")

            t2 = session.tick(2, sample_state(tick=2))
            self.assertFalse(t2["ok"], t2)
            self.assertEqual(t2["error"]["kind"], "limit")
            self.assertEqual(t2["error"]["name"], "OutputLimit")
            self.assertTrue(t2["truncated"])

        code_raw_stderr = (
            "import dataclasses\n"
            "def update(state):\n"
            "    s = dataclasses.sys.__stderr__\n"
            "    while True:\n"
            "        s.write('e' * 65536)\n"
            "        s.flush()\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code_raw_stderr)["ok"])
            t0 = session.tick(0, sample_state(tick=0))
            self.assertFalse(t0["ok"], t0)
            self.assertEqual(t0["error"]["kind"], "limit")
            self.assertEqual(t0["error"]["name"], "OutputLimit")
            self.assertFalse(session.is_alive)


class BrokenAndLongExceptionHardeningTest(unittest.TestCase):
    """壊れた __str__ や長大な __str__ を持つ例外でも安全に報告されることを確かめる。"""

    def test_session_tick_broken_and_long_exception_str(self):
        code = (
            "class BrokenError(Exception):\n"
            "    def __str__(self):\n"
            "        raise ZeroDivisionError('boom')\n"
            "\n"
            "class HugeError(Exception):\n"
            "    def __str__(self):\n"
            "        return 'A' * 600_000\n"
            "\n"
            "class NoisyError(Exception):\n"
            "    def __str__(self):\n"
            "        while True:\n"
            "            print('spam' * 500)\n"
            "\n"
            "def update(state):\n"
            "    if state['tick'] == 0:\n"
            "        raise BrokenError()\n"
            "    if state['tick'] == 1:\n"
            "        raise HugeError()\n"
            "    if state['tick'] == 2:\n"
            "        raise NoisyError()\n"
            "    return 'up'\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            self.assertTrue(session.start(code=code)["ok"])

            t0 = session.tick(0, sample_state(tick=0))
            self.assertFalse(t0["ok"], t0)
            self.assertEqual(t0["error"]["kind"], "runtime")
            self.assertEqual(t0["error"]["name"], "BrokenError")
            self.assertEqual(t0["error"]["line"], 16)
            self.assertIn("メッセージを表示できません", t0["error"]["message"])
            self.assertTrue(session.is_alive)

            t1 = session.tick(1, sample_state(tick=1))
            self.assertFalse(t1["ok"], t1)
            self.assertEqual(t1["error"]["kind"], "runtime")
            self.assertEqual(t1["error"]["name"], "HugeError")
            self.assertEqual(t1["error"]["line"], 18)
            self.assertTrue(t1["error"]["message"].startswith("A" * 100))
            self.assertTrue(t1["error"]["message"].endswith("…（長すぎるため省略しました）"))
            self.assertLessEqual(len(t1["error"]["message"]), worker.MAX_ERROR_MESSAGE_CHARS + 32)
            self.assertTrue(session.is_alive)

            t2 = session.tick(2, sample_state(tick=2))
            self.assertFalse(t2["ok"], t2)
            self.assertEqual(t2["error"]["kind"], "runtime")
            self.assertEqual(t2["error"]["name"], "NoisyError")
            self.assertEqual(t2["error"]["line"], 20)
            self.assertIn("メッセージを表示できません", t2["error"]["message"])
            self.assertEqual(t2["stdout"], "")
            self.assertTrue(session.is_alive)

            t3 = session.tick(3, sample_state(tick=3))
            self.assertTrue(t3["ok"], t3)
            self.assertEqual(t3["action"], "up")

    def test_session_init_broken_and_long_exception_str(self):
        code_broken = (
            "class BrokenInitError(Exception):\n"
            "    def __str__(self):\n"
            "        raise RuntimeError('bad')\n"
            "raise BrokenInitError()\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code=code_broken)
            self.assertFalse(init["ok"], init)
            self.assertEqual(init["error"]["kind"], "runtime")
            self.assertEqual(init["error"]["name"], "BrokenInitError")
            self.assertEqual(init["error"]["line"], 4)
            self.assertIn("メッセージを表示できません", init["error"]["message"])

        code_huge = (
            "class HugeInitError(Exception):\n"
            "    def __str__(self):\n"
            "        return 'B' * 600_000\n"
            "raise HugeInitError()\n"
        )
        with runner.GameSession(init_timeout=2.0, tick_timeout=1.0) as session:
            init = session.start(code=code_huge)
            self.assertFalse(init["ok"], init)
            self.assertEqual(init["error"]["kind"], "runtime")
            self.assertEqual(init["error"]["name"], "HugeInitError")
            self.assertEqual(init["error"]["line"], 4)
            self.assertTrue(init["error"]["message"].endswith("…（長すぎるため省略しました）"))

    def test_one_shot_broken_long_exception_and_huge_exit_code(self):
        res_broken = runner.run_code(
            "class BrokenError(Exception):\n"
            "    def __str__(self):\n"
            "        raise ValueError('bad')\n"
            "raise BrokenError()\n"
        )
        self.assertFalse(res_broken["ok"], res_broken)
        self.assertEqual(res_broken["error"]["kind"], "runtime")
        self.assertEqual(res_broken["error"]["name"], "BrokenError")
        self.assertIn("メッセージを表示できません", res_broken["error"]["message"])

        res_huge = runner.run_code(
            "class HugeError(Exception):\n"
            "    def __str__(self):\n"
            "        return 'C' * 600_000\n"
            "raise HugeError()\n"
        )
        self.assertFalse(res_huge["ok"], res_huge)
        self.assertEqual(res_huge["error"]["kind"], "runtime")
        self.assertEqual(res_huge["error"]["name"], "HugeError")
        self.assertTrue(res_huge["error"]["message"].endswith("…（長すぎるため省略しました）"))

        res_exit = runner.run_code("raise SystemExit(10 ** 5000)\n")
        self.assertTrue(res_exit["ok"], res_exit)
        self.assertIsInstance(res_exit["exit_code"], str)

    def test_one_shot_import_str_subclass_bypass_blocked(self):
        res = runner.run_code(
            "class EvilStr(str):\n"
            "    def split(self, *a, **kw):\n"
            "        return ['math']\n"
            "__import__(EvilStr('os'))\n"
        )
        self.assertFalse(res["ok"], res)
        self.assertEqual(res["error"]["kind"], "sandbox")
        self.assertEqual(res["error"]["name"], "SandboxError")
        self.assertEqual(res["error"]["line"], 4)


if __name__ == "__main__":
    unittest.main()
