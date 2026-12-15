"""採点（grader.py）のテスト。"""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import grader  # noqa: E402
import runner  # noqa: E402


def grade(code: str, cases: list) -> dict:
    return runner.handle_request({"code": code, "cases": cases, "timeout": 5})


class OutputCaseTest(unittest.TestCase):
    CASES = [
        {"name": "20×15", "stdin": "20\n15\n", "stdout": "マスの数: 300\n"},
        {"name": "3×4", "stdin": "3\n4\n", "stdout": "マスの数: 12\n"},
    ]

    def test_correct_program_passes(self):
        result = grade("w = int(input())\nh = int(input())\nprint('マスの数:', w * h)", self.CASES)
        self.assertTrue(result["passed"], result)
        self.assertEqual((result["passed_count"], result["total"]), (2, 2))

    def test_prompts_and_echo_are_not_compared(self):
        code = "w = int(input('幅は？ '))\nh = int(input('高さは？ '))\nprint('マスの数:', w * h)"
        self.assertTrue(grade(code, self.CASES)["passed"])

    def test_hardcoded_answer_fails_other_case(self):
        result = grade("print('マスの数: 300')", self.CASES)
        self.assertFalse(result["passed"])
        self.assertEqual([c["passed"] for c in result["cases"]], [True, False])
        self.assertEqual(result["cases"][1]["actual"], "マスの数: 300\n")

    def test_trailing_spaces_and_blank_lines_are_ignored(self):
        cases = [{"name": "a", "stdout": "A\nB\n"}]
        self.assertTrue(grade("print('A  ')\nprint('B')\nprint()\n", cases)["passed"])

    def test_inner_differences_are_not_ignored(self):
        cases = [{"name": "a", "stdout": "A B\n"}]
        self.assertFalse(grade("print('A  B')", cases)["passed"])
        self.assertFalse(grade("print('a b')", cases)["passed"])

    def test_runtime_error_fails_with_error(self):
        result = grade("w = input()\nprint(w + 1)", self.CASES[:1])
        case = result["cases"][0]
        self.assertFalse(case["passed"])
        self.assertEqual(case["error"]["name"], "TypeError")
        self.assertEqual(case["error"]["line"], 2)

    def test_running_out_of_input_is_eof_error(self):
        result = grade("a = input()\nb = input()\nc = input()", self.CASES[:1])
        self.assertEqual(result["cases"][0]["error"]["name"], "EOFError")
        self.assertEqual(result["cases"][0]["error"]["message"], "EOF when reading a line")


class CallCaseTest(unittest.TestCase):
    CASES = [
        {"name": "上", "call": "step", "args": "5, 5, 'up'", "expect": "(5, 4)"},
        {"name": "右", "call": "step", "args": "5, 5, 'right'", "expect": "(6, 5)"},
    ]
    GOOD = ("def step(x, y, d):\n"
            "    if d == 'up':\n        return (x, y - 1)\n"
            "    if d == 'right':\n        return (x + 1, y)\n")

    def test_correct_function_passes(self):
        result = grade(self.GOOD, self.CASES)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["cases"][0]["actual"], "(5, 4)")
        self.assertEqual(result["cases"][0]["call"], "step(5, 5, 'up')")

    def test_type_must_match(self):
        code = "def step(x, y, d):\n    return [x, y - 1]\n"
        case = grade(code, self.CASES[:1])["cases"][0]
        self.assertFalse(case["passed"])
        self.assertEqual(case["actual"], "[5, 4]")

    def test_int_and_float_are_different(self):
        cases = [{"name": "half", "call": "half", "args": "8", "expect": "4"}]
        self.assertFalse(grade("def half(n):\n    return n / 2\n", cases)["passed"])
        self.assertTrue(grade("def half(n):\n    return n // 2\n", cases)["passed"])

    def test_print_instead_of_return_fails(self):
        code = "def step(x, y, d):\n    print((x, y - 1))\n"
        case = grade(code, self.CASES[:1])["cases"][0]
        self.assertFalse(case["passed"])
        self.assertEqual(case["actual"], "None")
        self.assertEqual(case["stdout"], "(5, 4)\n")

    def test_missing_function(self):
        case = grade("def stpe(x, y, d):\n    pass\n", self.CASES[:1])["cases"][0]
        self.assertFalse(case["passed"])
        self.assertEqual(case["error"]["name"], "MissingFunction")

    def test_error_inside_function_has_line(self):
        code = "def step(x, y, d):\n    return (x, y) + d\n"
        case = grade(code, self.CASES[:1])["cases"][0]
        self.assertEqual(case["error"]["name"], "TypeError")
        self.assertEqual(case["error"]["line"], 2)

    def test_top_level_error_stops_before_call(self):
        case = grade("print(undefined)\ndef step(x, y, d):\n    return (x, y)\n", self.CASES[:1])["cases"][0]
        self.assertEqual(case["error"]["name"], "NameError")

    def test_hidden_case_does_not_reveal_expected(self):
        cases = [dict(self.CASES[0], hidden=True)]
        case = grade(self.GOOD, cases)["cases"][0]
        self.assertTrue(case["passed"])
        self.assertIsNone(case["expected"])

    def test_sandbox_still_applies_while_grading(self):
        code = "def step(x, y, d):\n    open('x.txt', 'w')\n"
        case = grade(code, self.CASES[:1])["cases"][0]
        self.assertEqual(case["error"]["kind"], "sandbox")

    def test_infinite_loop_in_function_times_out(self):
        code = "def step(x, y, d):\n    while True:\n        pass\n"
        result = runner.handle_request({"code": code, "cases": self.CASES[:1], "timeout": 1})
        self.assertEqual(result["cases"][0]["error"]["name"], "Timeout")


class CheckCasesTest(unittest.TestCase):
    def test_valid_cases(self):
        self.assertEqual(grader.check_cases(OutputCaseTest.CASES + CallCaseTest.CASES), [])

    def test_problems_are_reported(self):
        bad = [
            {"name": "a", "stdout": "x", "call": "f", "expect": "1"},  # 両方ある
            {"name": "a", "stdout": "x"},  # 名前の重複
            {"stdout": "x"},  # 名前がない
            {"name": "b", "call": "f", "expect": "import os"},  # リテラルではない
            {"name": "c", "call": "1f", "expect": "1"},  # 関数名ではない
            {"name": "d", "stdout": "x", "typo": 1},  # 知らない項目
        ]
        problems = grader.check_cases(bad)
        self.assertEqual(len(problems), 6, problems)

    def test_bad_cases_are_rejected_by_runner(self):
        result = runner.handle_request({"code": "", "cases": []})
        self.assertEqual(result["error"]["name"], "BadRequest")


class NormalizeTest(unittest.TestCase):
    def test_normalize(self):
        self.assertEqual(grader.normalize_output("a  \r\nb\n\n\n"), "a\nb")
        self.assertEqual(grader.normalize_output(""), "")


if __name__ == "__main__":
    unittest.main()
