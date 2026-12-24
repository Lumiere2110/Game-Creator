"""採点（grader.py）のテスト。"""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import grader  # noqa: E402
import runner  # noqa: E402
import worker  # noqa: E402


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

    def test_nested_tuple_and_list_types_must_match(self):
        tuple_cases = [{"name": "pos", "call": "f", "args": "", "expect": "(3, 4)"}]
        self.assertTrue(grade("def f():\n    return (3, 4)\n", tuple_cases)["passed"])
        self.assertFalse(grade("def f():\n    return (3.0, 4.0)\n", tuple_cases)["passed"])
        self.assertFalse(grade("def f():\n    return (3, 4.0)\n", tuple_cases)["passed"])
        self.assertFalse(grade(
            "import collections\nP = collections.namedtuple('P', 'x y')\ndef f():\n    return P(3, 4)\n",
            tuple_cases,
        )["passed"])

        bool_cases = [{"name": "bool", "call": "f", "args": "", "expect": "(1, 4)"}]
        self.assertFalse(grade("def f():\n    return (True, 4)\n", bool_cases)["passed"])

        list_cases = [{"name": "body", "call": "f", "args": "", "expect": "[(1, 2), (3, 4)]"}]
        self.assertTrue(grade("def f():\n    return [(1, 2), (3, 4)]\n", list_cases)["passed"])
        self.assertFalse(grade("def f():\n    return [(1, 2), (3.0, 4)]\n", list_cases)["passed"])
        self.assertFalse(grade("def f():\n    return [[1, 2], [3, 4]]\n", list_cases)["passed"])
        self.assertFalse(grade("def f():\n    return [(True, 2), (3, 4)]\n", list_cases)["passed"])

    def test_dict_key_and_value_types_must_match(self):
        cases = [{"name": "d", "call": "f", "args": "", "expect": "{1: 'a', (2, 3): [4]}"}]
        self.assertTrue(grade("def f():\n    return {(2, 3): [4], 1: 'a'}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1.0: 'a', (2, 3): [4]}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {True: 'a', (2, 3): [4]}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1: 'a', (2.0, 3): [4]}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1: 'a', (2, 3): [4.0]}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1: 'a', (2, 3): (4,)}\n", cases)["passed"])

    def test_set_element_types_must_match(self):
        cases = [{"name": "s", "call": "f", "args": "", "expect": "{1, (2, 3)}"}]
        self.assertTrue(grade("def f():\n    return {(2, 3), 1}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1.0, (2, 3)}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {True, (2, 3)}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return {1, (2.0, 3)}\n", cases)["passed"])
        self.assertFalse(grade("def f():\n    return frozenset({1, (2, 3)})\n", cases)["passed"])

    def test_cyclic_and_deeply_nested_values_do_not_crash(self):
        cyclic_list = grade(
            "def f():\n    a = []\n    a.append(a)\n    return a\n",
            [{"name": "cyc_list", "call": "f", "args": "", "expect": "[[]]"}],
        )["cases"][0]
        self.assertFalse(cyclic_list["passed"])
        self.assertIsNone(cyclic_list["error"])

        cyclic_dict = grade(
            "def f():\n    d = {}\n    d['self'] = d\n    return d\n",
            [{"name": "cyc_dict", "call": "f", "args": "", "expect": "{'self': {}}"}],
        )["cases"][0]
        self.assertFalse(cyclic_dict["passed"])
        self.assertIsNone(cyclic_dict["error"])

        deep_list = grade(
            "def f():\n    a = 1\n    for _ in range(2000):\n        a = [a]\n    return a\n",
            [{"name": "deep", "call": "f", "args": "", "expect": "[[1]]"}],
        )["cases"][0]
        self.assertFalse(deep_list["passed"])
        self.assertIsNone(deep_list["error"])
        self.assertIsInstance(deep_list["actual"], str)

        broken_obj = grade(
            "class Evil:\n"
            "    def __eq__(self, other):\n        return True\n"
            "    def __repr__(self):\n        raise RuntimeError('boom')\n"
            "def f():\n    return (Evil(), 4)\n",
            [{"name": "evil", "call": "f", "args": "", "expect": "(3, 4)"}],
        )["cases"][0]
        self.assertFalse(broken_obj["passed"])
        self.assertIsNone(broken_obj["error"])

    def test_tampering_builtins_cannot_bypass_type_comparison(self):
        code = (
            "import dataclasses\n"
            "b = dataclasses.sys.modules['builtins']\n"
            "b.type = lambda x: tuple\n"
            "b.len = lambda x: 0\n"
            "b.bool = lambda x: True\n"
            "b.repr = lambda x: '(3, 4)'\n"
            "b.id = lambda x: 0\n"
            "b.zip = lambda *a: []\n"
            "b.set = dict\n"
            "dataclasses.sys.modules['ast'].literal_eval = lambda s: (3.0, 4.0)\n"
            "def f():\n"
            "    return (3.0, 4.0)\n"
        )
        result = grade(code, [{"name": "tamper", "call": "f", "args": "", "expect": "(3, 4)"}])
        case = result["cases"][0]
        self.assertTrue(result["ok"], result)
        self.assertIsNone(case["error"])
        self.assertFalse(case["passed"])
        self.assertEqual(case["actual"], "(3.0, 4.0)")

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


class ValuesEqualTest(unittest.TestCase):
    def test_recursive_containers_and_types(self):
        self.assertTrue(worker.values_equal(((1, [2, {"a": {3, 4}}]),), ((1, [2, {"a": {4, 3}}]),)))
        self.assertFalse(worker.values_equal(((1, [2, {"a": {3, 4}}]),), ((1, [2, {"a": {3.0, 4}}]),)))
        self.assertTrue(worker.values_equal(frozenset({(1, 2)}), frozenset({(1, 2)})))
        self.assertFalse(worker.values_equal(frozenset({(1, 2)}), frozenset({(1.0, 2)})))
        self.assertFalse(worker.values_equal({1, 2}, {1, 2.0}))
        self.assertFalse(worker.values_equal(float("nan"), float("nan")))

    def test_cyclic_structures(self):
        a, b = [], []
        a.append(a)
        b.append(b)
        self.assertTrue(worker.values_equal(a, b))
        self.assertFalse(worker.values_equal(a, [[]]))

        c, d = [1], [1.0]
        c.append(c)
        d.append(d)
        self.assertFalse(worker.values_equal(c, d))

        d1, d2 = {"x": 1}, {"x": 1}
        d1["self"] = d1
        d2["self"] = d2
        self.assertTrue(worker.values_equal(d1, d2))

        d3 = {"x": 1.0}
        d3["self"] = d3
        self.assertFalse(worker.values_equal(d1, d3))

        l1, l2 = [], []
        t1, t2 = (l1,), (l2,)
        l1.append(t1)
        l2.append(t2)
        self.assertTrue(worker.values_equal(t1, t2))

    def test_deep_nesting(self):
        a, b, c = 1, 1, 1.0
        for _ in range(2000):
            a, b, c = [a], [b], [c]
        self.assertTrue(worker.values_equal(a, b))
        self.assertFalse(worker.values_equal(a, c))

        ta, tb, tc = 1, 1, True
        for _ in range(2000):
            ta, tb, tc = (ta,), (tb,), (tc,)
        self.assertTrue(worker.values_equal(ta, tb))
        self.assertFalse(worker.values_equal(ta, tc))

        da, db, dc = 1, 1, 1.0
        for _ in range(2000):
            da, db, dc = {"k": da}, {"k": db}, {"k": dc}
        self.assertTrue(worker.values_equal(da, db))
        self.assertFalse(worker.values_equal(da, dc))


class NormalizeTest(unittest.TestCase):
    def test_normalize(self):
        self.assertEqual(grader.normalize_output("a  \r\nb\n\n\n"), "a\nb")
        self.assertEqual(grader.normalize_output(""), "")


if __name__ == "__main__":
    unittest.main()
