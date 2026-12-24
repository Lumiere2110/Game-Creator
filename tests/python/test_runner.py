"""Python ランナーのテスト。python -m unittest discover -s tests/python -v"""

import json
import subprocess
import sys
import tempfile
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
        result = runner.run_code("import dataclasses\nos = dataclasses.sys.modules['os']\nprint(os.path.basename(os.getcwd()))")
        self.assertTrue(result["stdout"].startswith("gc_run_"), result)

    def test_stderr_is_captured_separately(self):
        result = runner.run_code("import dataclasses\nprint('out')\nprint('err', file=dataclasses.sys.stderr)")
        self.assertEqual(result["stdout"], "out\n")
        self.assertEqual(result["stderr"], "err\n")


class InputTest(unittest.TestCase):
    def test_input_reads_lines_and_echoes(self):
        source = "a = input('名前: ')\nb = input()\nprint(a + b)\n"
        result = runner.run_code(source, stdin="ミク\nさん\n")
        self.assertTrue(result["ok"], result["error"])
        self.assertEqual(result["stdout"], "名前: ミク\nさん\nミクさん\n")

    def test_input_without_trailing_newline(self):
        result = runner.run_code("print(int(input()) * 2)", stdin="21")
        self.assertEqual(result["stdout"], "21\n42\n")

    def test_windows_newlines_are_normalized(self):
        result = runner.run_code("print(repr(input()))", stdin="abc\r\ndef")
        self.assertEqual(result["stdout"], "abc\n'abc'\n")

    def test_input_runs_out(self):
        result = runner.run_code("a = input()\nb = input()\n", stdin="1\n")
        error = result["error"]
        self.assertEqual(error["name"], "EOFError")
        self.assertEqual(error["message"], "EOF when reading a line")
        self.assertEqual(error["line"], 2)

    def test_sys_stdin_also_works(self):
        result = runner.run_code("import dataclasses\nprint(dataclasses.sys.stdin.readline().strip())", stdin="x\n")
        self.assertEqual(result["stdout"], "x\nx\n")

    def test_rejects_non_string_stdin(self):
        result = runner.handle_request({"protocol": 1, "code": "print(1)", "stdin": 5})
        self.assertEqual(result["error"]["name"], "BadRequest")

    def test_rejects_huge_stdin(self):
        result = runner.handle_request({"protocol": 1, "code": "print(1)", "stdin": "x" * (runner.MAX_STDIN_CHARS + 1)})
        self.assertEqual(result["error"]["name"], "InputLimit")

    def test_rejects_non_number_timeout(self):
        result = runner.handle_request({"protocol": 1, "code": "print(1)", "timeout": "5"})
        self.assertEqual(result["error"]["name"], "BadRequest")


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

    def test_cli_file_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            request_file = Path(tmp) / "依頼.json"
            response_file = Path(tmp) / "結果.json"
            request = {"protocol": 1, "code": "print(input() + '！')", "stdin": "ファイル"}
            request_file.write_text(json.dumps(request, ensure_ascii=False), encoding="utf-8")
            proc = subprocess.run(
                [sys.executable, "-I", str(RUNNER_DIR / "runner.py"),
                 "--request-file", str(request_file), "--response-file", str(response_file)],
                capture_output=True, timeout=30,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr.decode("utf-8", "replace"))
            self.assertEqual(proc.stdout, b"", "ファイルモードでは標準出力に何も書かない")
            result = json.loads(response_file.read_text(encoding="utf-8"))
        self.assertTrue(result["ok"], result["error"])
        self.assertEqual(result["stdout"], "ファイル\nファイル！\n")

    def test_cli_unreadable_request_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            response_file = Path(tmp) / "結果.json"
            subprocess.run(
                [sys.executable, str(RUNNER_DIR / "runner.py"),
                 "--request-file", str(Path(tmp) / "ない.json"), "--response-file", str(response_file)],
                capture_output=True, timeout=30,
            )
            result = json.loads(response_file.read_text(encoding="utf-8"))
        self.assertEqual(result["error"]["name"], "BadRequest")


if __name__ == "__main__":
    unittest.main()
