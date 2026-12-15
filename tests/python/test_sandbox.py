"""実行ランナーの制限（サンドボックス）のテスト。

「禁止したいことが止まる」ことと、「学習に必要なことは止まらない」ことの両方を確かめる。
"""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import runner  # noqa: E402
import worker  # noqa: E402


def run(code: str, **kwargs) -> dict:
    return runner.run_code(code, **kwargs)


class BlockedTest(unittest.TestCase):
    def assertSandboxed(self, code: str, line: int = None):
        result = run(code)
        self.assertFalse(result["ok"], result)
        error = result["error"]
        self.assertEqual(error["kind"], "sandbox", result)
        self.assertEqual(error["name"], "SandboxError")
        if line is not None:
            self.assertEqual(error["line"], line)
        return result

    def test_cannot_write_file(self):
        self.assertSandboxed("x = 1\nopen('out.txt', 'w').write('x')\n", line=2)

    def test_cannot_read_project_file(self):
        self.assertSandboxed(f"open({str(ROOT / 'README.md')!r}).read()")

    def test_cannot_open_file_descriptor(self):
        self.assertSandboxed("open(1, 'w').write('x')")

    def test_cannot_list_directory(self):
        self.assertSandboxed("import os\nos.listdir('.')")

    def test_cannot_list_home(self):
        self.assertSandboxed("import os\nlist(os.scandir(os.path.expanduser('~')))")

    def test_cannot_remove_file(self):
        self.assertSandboxed("import os\nos.remove('x.txt')")

    def test_cannot_run_shell_command(self):
        self.assertSandboxed("import os\nos.system('echo hacked')")

    def test_cannot_import_subprocess(self):
        self.assertSandboxed("import subprocess")

    def test_cannot_import_socket(self):
        self.assertSandboxed("import socket")

    def test_cannot_import_urllib(self):
        self.assertSandboxed("import urllib.request")

    def test_cannot_import_ctypes(self):
        self.assertSandboxed("import ctypes")

    def test_cannot_import_pathlib(self):
        self.assertSandboxed("import pathlib")

    def test_cannot_dynamic_import(self):
        self.assertSandboxed("__import__('subprocess')")

    def test_cannot_start_thread(self):
        self.assertSandboxed("import _thread\n_thread.start_new_thread(print, ('x',))")

    def test_blocked_operation_cannot_be_retried_after_catching(self):
        code = ("try:\n    open('a.txt', 'w')\nexcept PermissionError:\n    pass\n"
                "open('a.txt', 'w')\n")
        self.assertSandboxed(code, line=5)

    def test_writing_to_real_stdout_does_not_break_result(self):
        result = run("import sys\nsys.__stdout__.write('garbage{')\nprint('ok')")
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["stdout"], "ok\n")


class LimitTest(unittest.TestCase):
    def test_memory_limit(self):
        result = run("data = bytearray(1024 * 1024 * 1024)\nprint('done')", memory_bytes=128 * 1024 * 1024)
        self.assertFalse(result["ok"], result)
        self.assertEqual(result["error"]["kind"], "limit", result)
        self.assertEqual(result["error"]["name"], "MemoryLimit")
        self.assertEqual(result["error"]["line"], 1)

    def test_growing_list_hits_memory_limit(self):
        result = run("items = []\nwhile True:\n    items.append('x' * 10000)\n",
                     timeout=20, memory_bytes=128 * 1024 * 1024)
        self.assertFalse(result["ok"], result)
        self.assertIn(result["error"]["name"], ("MemoryLimit", "RunnerCrash"), result)

    def test_output_flood_is_stopped(self):
        result = run("import sys\nwhile True:\n    sys.__stderr__.write('x' * 65536)\n", timeout=20)
        self.assertFalse(result["ok"], result)
        self.assertEqual(result["error"]["name"], "OutputLimit", result)

    def test_endless_print_loop_is_output_limit(self):
        result = run("i = 0\nwhile True:\n    print('x' * 100)\n", timeout=20)
        self.assertFalse(result["ok"], result)
        self.assertEqual(result["error"]["kind"], "limit")
        self.assertEqual(result["error"]["name"], "OutputLimit")
        self.assertEqual(result["error"]["line"], 3)
        self.assertTrue(result["truncated"])
        self.assertEqual(len(result["stdout"]), 100_000)

    def test_output_limit_cannot_be_caught_with_except_exception(self):
        code = "try:\n    while True:\n        print('x' * 100)\nexcept Exception:\n    pass\nprint('after')\n"
        result = run(code, timeout=20)
        self.assertEqual(result["error"]["name"], "OutputLimit")

    def test_timeout_with_sleep(self):
        result = run("import time\ntime.sleep(10)", timeout=1)
        self.assertEqual(result["error"]["name"], "Timeout")


class AllowedTest(unittest.TestCase):
    """学習に必要なものは使える。"""

    def test_every_allowed_module_imports(self):
        code = "\n".join(f"import {name}" for name in sorted(worker.ALLOWED_MODULES)) + "\nprint('ok')"
        result = run(code)
        self.assertTrue(result["ok"], result)

    def test_common_library_calls(self):
        code = (
            "import random, math, collections, itertools, json, re, heapq, dataclasses, time, datetime\n"
            "random.seed(1)\n"
            "print(random.randint(1, 6) in range(1, 7))\n"
            "print(math.sqrt(16))\n"
            "print(collections.Counter('abca').most_common(1))\n"
            "print(list(itertools.islice(itertools.count(), 3)))\n"
            "print(json.dumps({'a': [1, 2]}))\n"
            "print(re.findall(r'\\d+', 'a1b22'))\n"
            "h = [3, 1, 2]\nheapq.heapify(h)\nprint(h[0])\n"
            "@dataclasses.dataclass\nclass P:\n    x: int\nprint(P(1))\n"
            "print(type(time.time()).__name__)\n"
            "print(datetime.datetime.strptime('2026-01-02', '%Y-%m-%d').day)\n"
        )
        result = run(code)
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["stdout"].splitlines(), [
            "True", "4.0", "[('a', 2)]", "[0, 1, 2]", '{"a": [1, 2]}', "['1', '22']", "1", "P(x=1)",
            "float", "2",
        ])

    def test_classes_and_recursion(self):
        code = ("class Snake:\n    def __init__(self):\n        self.body = [(0, 0)]\n"
                "def fib(n):\n    return n if n < 2 else fib(n - 1) + fib(n - 2)\n"
                "print(Snake().body, fib(15))\n")
        result = run(code)
        self.assertEqual(result["stdout"], "[(0, 0)] 610\n")

    def test_python_errors_are_not_reported_as_sandbox(self):
        result = run("import math\nmath.sqrt(-1)")
        self.assertEqual(result["error"]["kind"], "runtime")
        self.assertEqual(result["error"]["name"], "ValueError")


if __name__ == "__main__":
    unittest.main()
