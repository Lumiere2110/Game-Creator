"""C ランナーの試験。準備済みのコンパイラ（tools/c_toolchain/build.py）が要るので、CI の専用のジョブで動かす。

    python tests/c/test_c_runner.py

コンパイラがなければ飛ばさずに失敗する。
"""

import concurrent.futures
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(ROOT / "runners" / "c")]

import programs  # noqa: E402
import runner  # noqa: E402

import wasi  # noqa: E402
import wasmfile  # noqa: E402

core = runner.core


class ProgramsTest(unittest.TestCase):
    """正しいプログラム、学習者の間違い、攻撃的なプログラムを全部動かす。"""

    def test_all(self):
        def one(name):
            code, want = programs.PROGRAMS[name]
            begin = time.monotonic()
            result = runner.handle_request({"code": code, "stdin": want.get("stdin", ""), "timeout": want.get("time", 5)})
            return name, result, time.monotonic() - begin

        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            done = list(pool.map(one, programs.PROGRAMS))
        folder = os.environ.get("C_RESULTS")
        if folder:
            Path(folder).mkdir(parents=True, exist_ok=True)
            (Path(folder) / "results.json").write_text(json.dumps({name: result for name, result, _ in done}, ensure_ascii=False, indent=1), "utf-8")
        print("時間がかかったもの:", sorted(((round(seconds, 1), name) for name, _, seconds in done), reverse=True)[:6])
        for name, result, seconds in done:
            with self.subTest(name):
                self.assertEqual(programs.differences(name, result), [])
                self.assertLess(seconds, 40)


class RequestTest(unittest.TestCase):
    def test_compile_only_does_not_run(self):
        result = runner.handle_request({"code": programs.PROGRAMS["abort"][0], "mode": "compile"})
        self.assertEqual((result["ok"], result["stdout"]), (True, ""))

    def test_bad_requests(self):
        for bad in (None, {}, {"code": 1}, {"code": "", "timeout": "5"}, {"code": "", "stdin": 1}, {"code": "", "mode": "x"},
                    {"code": "", "protocol": 2}, {"code": "", "cases": []}, {"code": "", "cases": [{"name": "a"}]},
                    {"code": "", "cases": [{"name": "a", "stdout": "", "harness": "", "result": ""}]},
                    {"code": "", "cases": [{"name": "a", "stdout": ""}, {"name": "a", "stdout": ""}]}):
            result = runner.handle_request(bad)
            self.assertEqual(result["error"]["name"], "BadRequest", bad)
        self.assertEqual(runner.handle_request({"code": " " * (core.MAX_CODE_CHARS + 1)})["error"]["name"], "InputLimit")
        self.assertEqual(runner.handle_request({"code": "// \ud800\nint main(void){return 0;}", "stdin": "\ud800"})["ok"], True)
        self.assertEqual(runner.handle_request({"code": "int main(void){return 0;}\0"})["error"]["kind"], "compile")

    def test_time_limits_of_every_stage(self):
        hello = {"code": programs.PROGRAMS["hello"][0]}
        with mock.patch.dict(core.TOOL_LIMITS, time=0.001):
            self.assertEqual(runner.handle_request(hello)["error"]["name"], "CompileTimeout")
        # wasm の中の時間の上限が効かなかったときも、子プロセスごと止める
        real = runner._run_worker

        def stuck(request, seconds, memory):
            if request["op"] == "program":
                request["limits"] = {**request["limits"], "time": 60, "total": 60}
            return real(request, seconds, memory)
        begin = time.monotonic()
        with mock.patch.object(runner, "_run_worker", stuck), mock.patch.object(runner, "STARTUP_SECONDS", 2), \
                mock.patch.dict(core.PROGRAM_LIMITS, total=1):
            result = runner.handle_request({"code": programs.PROGRAMS["loop"][0], "timeout": 1})
        self.assertEqual(result["error"]["name"], "Timeout")
        self.assertLess(time.monotonic() - begin, 15)

    def test_session_is_not_ready_yet(self):
        done = subprocess.run([sys.executable, runner.HERE / "runner.py", "--session"], input=b'{"op": "init", "code": ""}\n', capture_output=True, check=True)
        answer = json.loads(done.stdout)
        self.assertEqual((answer["op"], answer["ok"], answer["error"]["name"]), ("init", False, "LanguageNotReady"))

    def test_command_line(self):
        with tempfile.TemporaryDirectory(prefix="日本 語 ") as folder:
            asked, answered = Path(folder) / "依頼.json", Path(folder) / "結果.json"
            asked.write_text(json.dumps({"code": programs.PROGRAMS["japanese"][0]}), encoding="utf-8")
            subprocess.run([sys.executable, runner.HERE / "runner.py", "--request-file", asked, "--response-file", answered], check=True)
            self.assertEqual(json.loads(answered.read_text(encoding="utf-8"))["stdout"], "点数：30\n")


class GradeTest(unittest.TestCase):
    ADD = programs.HEAD + "int add(int a, int b) { printf(\"debug\"); return a + b; }\nint main(void) { printf(\"%d\\n\", add(1, 2)); }\n"
    HARNESS = '#include "gc_test.h"\nint add(int a, int b);\nvoid gc_test(void) { gc_result("%d", add(2, 3)); }\n'

    def grade(self, code, *cases, **more):
        return runner.handle_request({"code": code, "cases": list(cases), **more})

    def test_stdout_cases(self):
        double = programs.PROGRAMS["stdin"][0]
        result = self.grade(double, {"name": "a", "stdin": "3\n", "stdout": "6\n"}, {"name": "b", "stdin": "4\n", "stdout": "9", "hidden": True})
        self.assertEqual([one["passed"] for one in result["cases"]], [True, False])
        self.assertEqual((result["passed"], result["passed_count"], result["total"]), (False, 1, 2))
        self.assertIsNone(result["cases"][1]["expected"])

    def test_harness(self):
        case = {"name": "足し算", "harness": self.HARNESS, "result": "5"}
        result = self.grade(self.ADD, case, {"name": "出力", "stdout": "debug3"})
        self.assertTrue(result["passed"], result)
        self.assertEqual((result["cases"][0]["actual"], result["cases"][0]["stdout"]), ("5", "debug"))
        for code, name in ((self.ADD.replace("return a + b", "exit(0)"), "EarlyExit"), (self.ADD.replace("add", "plus"), "UndefinedSymbol"),
                           (self.ADD.replace("int add(int a, int b)", "int add(int a, long long b)"), "SignatureMismatch"),
                           (self.ADD.replace("a + b", "a + b + 2147483647"), "IntegerOverflow")):
            entry = self.grade(code, case)["cases"][0]
            self.assertEqual((entry["passed"], entry["error"]["name"]), (False, name))
        self.assertEqual(self.grade(self.ADD, {**case, "harness": "x"})["error"]["kind"], "environment")

    def test_each_case_starts_fresh(self):
        code = programs.HEAD + "int n = 0;\nint next(void) { return ++n; }\nint main(void) { return 0; }\n"
        harness = '#include "gc_test.h"\nint next(void);\nvoid gc_test(void) { gc_result("%d", next()); }\n'
        self.assertTrue(self.grade(code, *({"name": str(i), "harness": harness, "result": "1"} for i in range(3)))["passed"])

    def test_undefined_behavior_fails_even_if_output_matches(self):
        code = programs.main_of('    int a[2] = {1, 2};\n    puts("ok");\n    return a[atoi("2")] * 0;')
        entry = self.grade(code, {"name": "a", "stdout": "ok"})["cases"][0]
        self.assertEqual((entry["passed"], entry["error"]["name"], entry["error"]["line"]), (False, "OutOfBounds", 7))

    def test_leaks_fail_only_when_asked(self):
        code, case = programs.PROGRAMS["leak"][0], {"name": "a", "stdout": "end"}
        self.assertTrue(self.grade(code, case)["passed"])
        self.assertEqual(self.grade(code, case, forbid_leaks=True)["cases"][0]["error"]["name"], "MemoryLeak")

    def test_compile_error_is_shown_in_every_case(self):
        result = self.grade(programs.PROGRAMS["semicolon"][0], {"name": "a", "stdout": ""}, {"name": "b", "stdout": ""})
        self.assertEqual([one["error"]["name"] for one in result["cases"]], ["MissingSemicolon"] * 2)


class RefuseTest(unittest.TestCase):
    """制限や部品が1つでもそろわなければ、動かさない。"""

    def assertRefused(self):
        result = runner.handle_request({"code": programs.PROGRAMS["hello"][0]})
        self.assertEqual((result["ok"], result["stdout"], result["error"]["kind"]), (False, "", "environment"))

    def test_limits_that_cannot_be_applied(self):
        broken = mock.Mock(side_effect=OSError("だめ"))
        name = "attach" if sys.platform == "win32" else "_strict_preexec"
        with mock.patch.object(runner.StrictLimiter, name, broken):
            self.assertRefused()
        with mock.patch.object(sys, "platform", "darwin"):
            self.assertRefused()

    def test_missing_or_broken_compiler(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(runner, "TOOLCHAIN", Path(folder)):
            self.assertRefused()
            (Path(folder) / "llvm.cwasm").write_bytes(b"broken")
            (Path(folder) / "manifest.json").write_text(json.dumps({"files": {"llvm.cwasm": "0" * 64}}))
            self.assertRefused()

    def test_process_limits_work(self):
        def run(code, memory, cpu=5):
            limiter = runner.StrictLimiter(memory, cpu)
            proc = subprocess.Popen([sys.executable, "-I", "-c", "import sys; sys.stdin.read()\n" + code], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, **limiter.popen_kwargs())
            limiter.attach(proc)
            try:
                return proc.communicate(b"", timeout=30)[0].decode().strip()
            finally:
                limiter.close()
        self.assertEqual(run("print(len(bytearray(50 << 20)))", 300 << 20), str(50 << 20))
        self.assertEqual(run("print(len(bytearray(600 << 20)))", 300 << 20), "")
        self.assertEqual(run("while True: pass", 300 << 20, 1), "")


def wasm(*sections) -> bytes:
    return b"\0asm\1\0\0\0" + b"".join(bytes([kind, len(body)]) + body for kind, body in sections)


class WasmFileTest(unittest.TestCase):
    MEMORY = (5, b"\1\1\1\x80\x08")

    def refused(self, *sections) -> bool:
        try:
            wasmfile.check_program(wasm(*sections), testing=False)
            return False
        except wasmfile.BadWasm:
            return True

    def test_program_rules(self):
        self.assertFalse(self.refused(self.MEMORY))
        for bad in ((), ((5, b"\1\0\1"),), ((5, b"\1\1\1\x81\x08"),), ((5, b"\1\3\1\1"),), ((5, b"\2\1\1\1\1\1\1"),),
                    (self.MEMORY, (8, b"\0")), (self.MEMORY, (4, b"\1\x70\0\1")), (self.MEMORY, (7, b"\1\1x\0\0")),
                    (self.MEMORY, (2, b"\1\3env\1x\0\0")), (self.MEMORY, (2, b"\1\2gc\4done\0\0")), (self.MEMORY, (2, b"\xff"))):
            self.assertTrue(self.refused(*bad), bad)


class ToolHostTest(unittest.TestCase):
    """コンパイラに見せる作業場所。"""

    def setUp(self):
        self.host = wasi.ToolHost(["x"], {"/main.c": bytearray(b"abc")}, {"/usr/a.h": lambda: b"header"}, 100, 1000)
        self.data = bytearray(4096)
        self.host.read = lambda start, size: bytes(self.data[start:start + size])
        self.host.write = lambda start, data: self.data.__setitem__(slice(start, start + len(data)), data)

    def open(self, path, flags=0, rights=2):
        self.host.write(0, path.encode())
        code = self.host.wasi_path_open(3, 0, 0, len(path.encode()), flags, rights, 0, 0, 2000)
        return code, int.from_bytes(self.data[2000:2004], "little")

    def test_only_known_files(self):
        for path in ("main.c", "/main.c", "../main.c", "../../usr/a.h", "usr/./a.h"):
            self.assertEqual(self.open(path)[0], wasi.OK, path)
        for path in ("/etc/passwd", "../etc/passwd", "C:/Windows/win.ini", "usr/b.h"):
            self.assertEqual(self.open(path)[0], wasi.NOENT, path)

    def test_library_is_read_only(self):
        for path, flags in (("usr/a.h", 0), ("usr/a.h", 8), ("usr/new.h", 1), ("a/b", 1)):
            self.assertEqual(self.open(path, flags, 64)[0], wasi.PERM, path)

    def test_disk_limit(self):
        code, fd = self.open("big", 1, 64)
        self.assertEqual(code, wasi.OK)
        self.host.wasi_fd_filestat_set_size(fd, 900)
        for action in (lambda: self.host.wasi_fd_filestat_set_size(fd, 5000), lambda: self.skip_and_write(fd)):
            with self.assertRaises(wasi.Stop):
                action()

    def skip_and_write(self, fd):
        self.host.wasi_fd_seek(fd, 1 << 40, 0, 3000)
        self.host.put(100, (200, 4), (1, 4))
        self.host.wasi_fd_write(fd, 100, 1, 300)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    unittest.main(verbosity=2)
