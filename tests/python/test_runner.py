"""Python ランナーのテスト。python -m unittest discover -s tests/python -v"""

import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER_DIR = ROOT / "runners" / "python"
sys.path.insert(0, str(RUNNER_DIR))

import runner  # noqa: E402


class RunCodeTest(unittest.TestCase):
    def test_prints_output(self):
        result = runner.run_code("print('Hello')\nprint(1 + 2)")
        self.assertTrue(result["ok"])
        self.assertEqual(result["stdout"], "Hello\n3\n")
        self.assertIsNone(result["error"])
        self.assertEqual(result["protocol"], runner.PROTOCOL)

    def test_japanese_output(self):
        result = runner.run_code("print('こんにちは、世界')")
        self.assertEqual(result["stdout"], "こんにちは、世界\n")

    def test_name_error_reports_line(self):
        result = runner.run_code("x = 1\nprint(y)\n")
        self.assertFalse(result["ok"])
        error = result["error"]
        self.assertEqual(error["kind"], "runtime")
        self.assertEqual(error["name"], "NameError")
        self.assertEqual(error["file"], "main.py")
        self.assertEqual(error["line"], 2)
        self.assertIn("'y'", error["message"])

    def test_output_before_error_is_kept(self):
        result = runner.run_code("print('before')\n1 / 0\n")
        self.assertEqual(result["stdout"], "before\n")
        self.assertEqual(result["error"]["name"], "ZeroDivisionError")

    def test_error_inside_function_reports_call_chain(self):
        source = "def f(n):\n    return 10 / n\n\nf(0)\n"
        error = runner.run_code(source)["error"]
        self.assertEqual(error["name"], "ZeroDivisionError")
        self.assertEqual(error["line"], 2)
        self.assertEqual(error["traceback"], [
            {"line": 4, "function": "<module>"},
            {"line": 2, "function": "f"},
        ])

    def test_syntax_error_reports_line(self):
        result = runner.run_code("print('ok')\nif True\n    print('x')\n")
        error = result["error"]
        self.assertEqual(error["kind"], "syntax")
        self.assertEqual(error["name"], "SyntaxError")
        self.assertEqual(error["line"], 2)
        self.assertEqual(result["stdout"], "", "構文エラーのときは1行も実行されない")

    def test_indentation_error(self):
        error = runner.run_code("def f():\nreturn 1\n")["error"]
        self.assertEqual(error["kind"], "syntax")
        self.assertEqual(error["name"], "IndentationError")
        self.assertEqual(error["line"], 2)

    def test_type_error(self):
        error = runner.run_code("'score: ' + 10\n")["error"]
        self.assertEqual(error["name"], "TypeError")
        self.assertEqual(error["line"], 1)

    def test_timeout_stops_infinite_loop(self):
        result = runner.run_code("while True:\n    pass\n", timeout=1)
        self.assertFalse(result["ok"])
        self.assertEqual(result["error"]["kind"], "limit")
        self.assertEqual(result["error"]["name"], "Timeout")

    def test_exit_is_not_an_error(self):
        result = runner.run_code("print('a')\nraise SystemExit(0)\nprint('b')\n")
        self.assertTrue(result["ok"])
        self.assertEqual(result["stdout"], "a\n")
        self.assertEqual(result["exit_code"], 0)

    def test_long_output_is_truncated(self):
        result = runner.run_code("print('x' * 200000)")
        self.assertTrue(result["truncated"])
        self.assertLessEqual(len(result["stdout"]), 100_000)

    def test_runs_in_temporary_directory(self):
        result = runner.run_code("import os\nprint(os.path.basename(os.getcwd()))")
        self.assertTrue(result["stdout"].startswith("gc_run_"), result)

    def test_stderr_is_captured_separately(self):
        result = runner.run_code("import sys\nprint('out')\nprint('err', file=sys.stderr)")
        self.assertEqual(result["stdout"], "out\n")
        self.assertEqual(result["stderr"], "err\n")


class RequestTest(unittest.TestCase):
    def test_rejects_request_without_code(self):
        result = runner.handle_request({"protocol": 1})
        self.assertEqual(result["error"]["name"], "BadRequest")

    def test_rejects_unknown_protocol(self):
        result = runner.handle_request({"protocol": 99, "code": "print(1)"})
        self.assertEqual(result["error"]["name"], "BadRequest")

    def test_cli_round_trip(self):
        request = json.dumps({"protocol": 1, "code": "print('通信テスト')"}, ensure_ascii=False)
        proc = subprocess.run(
            [sys.executable, str(RUNNER_DIR / "runner.py")],
            input=request.encode("utf-8"), capture_output=True, timeout=30,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr.decode("utf-8", "replace"))
        result = json.loads(proc.stdout.decode("utf-8"))
        self.assertTrue(result["ok"])
        self.assertEqual(result["stdout"], "通信テスト\n")


if __name__ == "__main__":
    unittest.main()
