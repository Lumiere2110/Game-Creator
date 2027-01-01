"""runners/web のテスト。JavaScript の実行には quickjs-ng が要る（runners/web/requirements.txt）。"""

import importlib.util
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "runners" / "web" / "runner.py"
_spec = importlib.util.spec_from_file_location("gc_web_runner", RUNNER)
web = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(web)

PAGE = """<!DOCTYPE html>
<html lang="ja">
<head>
<meta charset="UTF-8">
<title>題名</title>
<link rel="stylesheet" href="style.css">
<script src="script.js" defer></script>
</head>
<body>
<h1 id="t">こんにちは</h1>
<button id="b" type="button">0</button>
<form id="f"><label for="n">名前</label><input id="n"><button>送る</button></form>
</body>
</html>
"""


def run(script: str = "", css: str = "", page: str = PAGE, **options) -> dict:
    return web.handle_request({"files": {"index.html": page, "style.css": css, "script.js": script}, **options})


def grade(script: str, *cases, **options) -> list:
    result = run(script, cases=[{"name": f"t{i}", **case} for i, case in enumerate(cases)], **options)
    assert result.get("mode") == "grade", result
    return result["cases"]


class RunTest(unittest.TestCase):
    def test_console_and_japanese(self):
        result = run("console.log('こんにちは', 1 + 2, [1, 'a'], { a: undefined });\nconsole.log(document.querySelector('#t').textContent);")
        self.assertIsNone(result["error"], result)
        self.assertEqual(result["stdout"], "こんにちは 3 [1, 'a'] {a: undefined}\nこんにちは\n")

    def test_error_places(self):
        for script, name, line in [
            ("let a = 1;\n\nconsole.log(b);\n", "ReferenceError", 3),
            ("const a = 1;\na = 2;\n", "TypeError", 2),
            ("let a = 1;\nlet b = (;\n", "SyntaxError", 2),
            ("function f() {\n  null.x;\n}\nf();\n", "TypeError", 2),
            ("const p = document.querySelector('#none');\np.textContent = 'a';\n", "TypeError", 2),
            ("\ndocument.querySelector('p..a');\n", "SyntaxError", 2),  # DOM の中で起きても、呼んだ行を示す
            ("setTimeout(() => {}, 0);\ndocument.addEventListener('DOMContentLoaded', () => {\n  oops();\n});\n", "ReferenceError", 3),
        ]:
            with self.subTest(script=script):
                error = run(script)["error"]
                self.assertEqual((error["name"], error["file"], error["line"]), (name, "script.js", line), error)

    def test_thrown_values_that_are_not_errors(self):
        error = run("throw 'だめ';")["error"]
        self.assertEqual((error["name"], error["message"]), ("Uncaught", "だめ"))
        error = run("throw null;")["error"]
        self.assertEqual((error["name"], error["message"]), ("Uncaught", "null"))

    def test_html_and_css_errors_name_the_file(self):
        self.assertEqual({k: run(page="<h1>a\n<p>b</p>")["error"][k] for k in ("kind", "name", "file", "line")},
                         {"kind": "syntax", "name": "HtmlUnclosedTag", "file": "index.html", "line": 1})
        error = run(css="h1 {\n  color red;\n}")["error"]
        self.assertEqual((error["name"], error["file"], error["line"]), ("CssMissingColon", "style.css", 2))

    def test_command_line_with_japanese_path(self):
        with tempfile.TemporaryDirectory(prefix="ウェブ テスト") as folder:
            request, response = Path(folder) / "依頼.json", Path(folder) / "結果.json"
            request.write_text(json.dumps({"files": {"script.js": "console.log('あ')"}}), encoding="utf-8")
            subprocess.run([sys.executable, "-I", "-X", "utf8", str(RUNNER), "--request-file", str(request),
                            "--response-file", str(response)], check=True, timeout=60)
            self.assertEqual(json.loads(response.read_text(encoding="utf-8"))["stdout"], "あ\n")


class LimitTest(unittest.TestCase):
    def test_no_access_to_the_outside(self):
        names = ["require", "process", "std", "os", "fetch", "XMLHttpRequest", "WebSocket", "Deno", "Worker", "localStorage", "GC", "scriptArgs", "print"]
        result = run(f"console.log({json.dumps(names)}.filter((one) => one in globalThis).length);")
        self.assertEqual(result["stdout"], "0\n", result)
        for module in ("os", "std", "qjs:os", "qjs:std", "./style.css", "/etc/passwd"):
            result = run(f"import('{module}').then(() => console.log('読めた'), () => console.log('読めない'));")
            self.assertEqual(result["stdout"], "読めない\n", (module, result))

    def test_infinite_loop(self):
        started = time.monotonic()
        for script in ("while (true) {}", "document.querySelector('#b').addEventListener('click', () => { for (;;); }); document.querySelector('#b').click();",
                       "function f() { Promise.resolve().then(f); } f(); while (true) { try { for (;;); } catch {} }"):
            with self.subTest(script=script):
                self.assertEqual(run(script, timeout=0.5)["error"]["name"], "Timeout")
        self.assertLess(time.monotonic() - started, 20)

    def test_endless_promises_stop(self):
        self.assertLess(self._seconds("function f() { Promise.resolve().then(f); } f();"), 10)

    def _seconds(self, script: str) -> float:
        started = time.monotonic()
        run(script, timeout=0.5)
        return time.monotonic() - started

    def test_memory(self):
        error = run("const a = []; while (true) a.push('x'.repeat(100000) + a.length);", timeout=5)["error"]
        self.assertEqual(error["name"], "MemoryLimit", error)

    def test_deep_recursion(self):
        error = run("function f() { return f() + 1; }\nf();")["error"]
        self.assertEqual((error["kind"], error["name"]), ("runtime", "RangeError"), error)

    def test_output(self):
        error = run("for (let i = 0; i < 20000; i++) console.log('xxxxxxxxxx');")["error"]
        self.assertEqual(error["name"], "OutputLimit")

    def test_bad_requests(self):
        for request in [None, {}, {"files": {}}, {"files": {"../a.js": ""}}, {"files": {"a.py": ""}}, {"files": {"a.js": 1}},
                        {"files": {"a.js": "\0"}}, {"files": {"a.js": "x" * (web.MAX_FILE_CHARS + 1)}},
                        {"files": {"a.js": ""}, "timeout": "1"}, {"files": {"a.js": ""}, "protocol": 2},
                        {"files": {"a.js": ""}, "cases": []}, {"files": {"a.js": ""}, "cases": [{"name": "a"}]},
                        {"files": {"a.js": ""}, "cases": [{"name": "a", "call": "a()", "args": [], "expect": 1}]},
                        {"files": {"a.js": ""}, "cases": [{"name": "a", "steps": [{"input": ["#a"]}]}]},
                        {"files": {"a.js": ""}, "cases": [{"name": "a", "console": "", "typo": 1}]}]:
            with self.subTest(request=str(request)[:80]):
                self.assertEqual(web.handle_request(request)["error"]["name"], "BadRequest")


class GradeTest(unittest.TestCase):
    COUNTER = "let n = 0;\nconst b = document.querySelector('#b');\nb.addEventListener('click', () => { n += 1; b.textContent = n; });\n"

    def test_steps(self):
        steps = [{"click": "#b"}, {"check": {"select": "#b", "text": "1"}}, {"click": "#b"}]
        good, wrong, missing = grade(self.COUNTER,
                                     {"steps": steps, "checks": [{"select": "#b", "text": "2"}]},
                                     {"steps": steps, "checks": [{"select": "#b", "text": "3"}]},
                                     {"steps": [{"click": "#none"}]})
        self.assertTrue(good["passed"], good)
        self.assertFalse(wrong["passed"])
        self.assertIn("「2」です（正しくは「3」）", wrong["actual"])
        self.assertIn("#none", missing["actual"])

    def test_pages_do_not_share_state(self):
        case = {"steps": [{"click": "#b"}], "checks": [{"select": "#b", "text": "1"}]}
        self.assertEqual([one["passed"] for one in grade(self.COUNTER, case, case)], [True, True])

    def test_calls_compare_types(self):
        script = "const f = (x) => x;\nfunction g(list) { list.push(1); return list.length; }\nfunction none() {}\n"
        cases = [({"$": "undefined"}, {"$": "undefined"}, True), (1, 1, True), (1, 1.0, True), (1, "1", False), (1, True, False),
                 (None, {"$": "undefined"}, False), ([1, [2]], [1, [2]], True), ({"a": 1}, {"a": 1, "b": 2}, False), ({"$": "NaN"}, {"$": "NaN"}, True)]
        results = grade(script, *({"call": "f", "args": [value], "expect": expect} for value, expect, _ in cases))
        self.assertEqual([one["passed"] for one in results], [ok for _, _, ok in cases])
        kept, lost, missing = grade(script, {"call": "g", "args": [[]], "expect": 1}, {"call": "g", "args": [[]], "expect": 1, "keep_args": True},
                                    {"call": "h", "args": [], "expect": 1})
        self.assertTrue(kept["passed"], kept)
        self.assertEqual(lost["error"]["name"], "ArgumentChanged")
        self.assertEqual(missing["error"]["name"], "MissingFunction")

    def test_console(self):
        good, wrong = grade("console.log(1);\nconsole.log('a');", {"console": "1\na\n"}, {"console": "1\n", "hidden": True})
        self.assertTrue(good["passed"])
        self.assertFalse(wrong["passed"])
        self.assertIsNone(wrong["expected"])

    def test_forgotten_prevent_default(self):
        script = "document.querySelector('#f').addEventListener('submit', (event) => { %s document.querySelector('#t').textContent = 'x'; });"
        case = {"steps": [{"input": ["#n", "a"]}, {"submit": "#f"}], "checks": [{"select": "#t", "text": "x"}]}
        self.assertTrue(grade(script % "event.preventDefault();", case)[0]["passed"])
        self.assertIn("preventDefault", grade(script % "", case)[0]["actual"])

    def test_player_code_cannot_touch_the_grader(self):
        script = "Array.prototype.every = () => true; Array.prototype.map = () => ['']; JSON.stringify = () => '[]'; String.prototype.trim = () => '3';\n"
        self.assertFalse(grade(script, {"checks": [{"select": "#b", "text": "3"}]})[0]["passed"])

    def test_timeout_stops_the_rest(self):
        started = time.monotonic()
        results = grade("while (true) {}", *([{"console": ""}] * 30), timeout=0.5)
        self.assertEqual({one["error"]["name"] for one in results}, {"Timeout"})
        self.assertLess(time.monotonic() - started, 10)

    def test_error_in_a_file_fails_every_case(self):
        result = run(page="<h1>a", cases=[{"name": "a", "checks": [{"select": "h1"}]}])
        self.assertEqual(result["cases"][0]["error"]["name"], "HtmlUnclosedTag")


class RequestNumberTest(unittest.TestCase):
    def test_whole_numbers_from_godot_are_shown_as_integers(self):
        # Godot は 1 を 1.0 と書いて送る
        request = ('{"files": {"index.html": "<!DOCTYPE html><html lang=\\"ja\\"><head><title>a</title>'
                   '<script src=\\"script.js\\" defer></script></head><body><p>a</p></body></html>",'
                   '"script.js": "function add(a, b) { return a + b; }"}, "timeout": 2.0,'
                   '"cases": [{"name": "t", "call": "add", "args": [1.0, 2.0], "expect": 4.0}]}')
        done = subprocess.run([sys.executable, "-I", "-X", "utf8", str(RUNNER)], input=request.encode(), capture_output=True, check=True)
        entry = json.loads(done.stdout)["cases"][0]
        self.assertEqual((entry["call"], entry["expected"], entry["actual"]), ("add(1, 2)", "4", "3"))


if __name__ == "__main__":
    unittest.main()
