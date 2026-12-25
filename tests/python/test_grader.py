"""採点（grader.py）のテスト。"""

import sys
import time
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


class KeepArgsTest(unittest.TestCase):
    CASE = {"name": "元を変えない", "call": "without_tail", "args": "[1, 2, 3]", "expect": "[1, 2]", "keep_args": True}

    def test_changed_argument_is_wrong_even_if_result_is_right(self):
        changing = "def without_tail(body):\n    body.pop()\n    return body[:]\n"
        result = grade(changing, [self.CASE])
        self.assertFalse(result["passed"])
        self.assertEqual(result["cases"][0]["error"]["name"], "ArgumentChanged")
        self.assertTrue(grade(changing, [{k: v for k, v in self.CASE.items() if k != "keep_args"}])["passed"])

    def test_unchanged_argument_passes(self):
        self.assertTrue(grade("def without_tail(body):\n    return body[:-1]\n", [self.CASE])["passed"])

    def test_rejects_wrong_use(self):
        self.assertTrue(runner.grader.check_cases([dict(self.CASE, keep_args="yes")]))
        self.assertTrue(runner.grader.check_cases([{"name": "x", "stdout": "", "keep_args": True}]))


class ExpectInCaseTest(unittest.TestCase):
    CASES = [
        {"name": "斜め移動", "call": "choose", "args": "1", "expect_in": "('up', 'left')"},
        {"name": "非公開候補", "call": "choose", "args": "2", "expect_in": "('down', 'right')", "hidden": True},
    ]

    def test_accepts_any_matching_candidate_and_returns_expect_in(self):
        for choice in ("up", "left"):
            with self.subTest(choice=choice):
                code = f"def choose(n):\n    return {choice!r} if n == 1 else 'down'\n"
                result = grade(code, self.CASES)
                self.assertTrue(result["passed"], result)
                c0, c1 = result["cases"]
                self.assertEqual(c0["expect_in"], "('up', 'left')")
                self.assertEqual(c0["expected"], "('up', 'left')")
                self.assertEqual(c0["actual"], repr(choice))
                self.assertIsNone(c1["expect_in"])
                self.assertIsNone(c1["expected"])

    def test_rejects_wrong_value_and_wrong_type(self):
        cases = [self.CASES[0]]
        self.assertFalse(grade("def choose(n):\n    return 'right'\n", cases)["passed"])
        self.assertFalse(grade("def choose(n):\n    return None\n", cases)["passed"])
        fake_str = "class FakeStr(str):\n    pass\ndef choose(n):\n    return FakeStr('up')\n"
        self.assertFalse(grade(fake_str, cases)["passed"])

    def test_tampering_cannot_bypass_expect_in(self):
        code = (
            "import dataclasses, json\n"
            "b = dataclasses.sys.modules['builtins']\n"
            "b.type = lambda x: str\n"
            "b.bool = lambda x: True\n"
            "dataclasses.sys.modules['ast'].literal_eval = lambda s: ('wrong',)\n"
            "json.JSONEncoder.iterencode = lambda self, o, _one_shot=False: iter(['{}'])\n"
            "def choose(n):\n"
            "    return 'wrong'\n"
        )
        result = grade(code, [self.CASES[0]])
        self.assertTrue(result["ok"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["cases"][0]["actual"], "'wrong'")


class ClassCaseTest(unittest.TestCase):
    BOARD_CODE = (
        "class Board:\n"
        "    def __init__(self, width, height, obstacles):\n"
        "        self.width = width\n"
        "        self.height = height\n"
        "        self.obstacles = set(obstacles)\n"
        "    def is_inside(self, pos):\n"
        "        x, y = pos\n"
        "        return 0 <= x < self.width and 0 <= y < self.height\n"
        "    def pick_axis(self):\n"
        "        return 'up'\n"
    )

    def test_class_method_passes_and_formats_call(self):
        cases = [
            {
                "name": "中",
                "class": "Board",
                "init_args": "10, 8, []",
                "method": "is_inside",
                "args": "(9, 7)",
                "expect": "True",
            },
            {
                "name": "外",
                "class": "Board",
                "init_args": "10, 8, []",
                "method": "is_inside",
                "args": "(10, 7)",
                "expect": "False",
            },
            {
                "name": "候補一致",
                "class": "Board",
                "init_args": "10, 8, []",
                "method": "pick_axis",
                "expect_in": "('up', 'down')",
            },
        ]
        result = grade(self.BOARD_CODE, cases)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["cases"][0]["kind"], "call")
        self.assertEqual(result["cases"][0]["call"], "Board(10, 8, []).is_inside((9, 7))")
        self.assertEqual(result["cases"][2]["expect_in"], "('up', 'down')")

    def test_class_without_init_args(self):
        code = "class Counter:\n    def value(self):\n        return 7\n"
        cases = [{"name": "no_init", "class": "Counter", "method": "value", "expect": "7"}]
        result = grade(code, cases)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["cases"][0]["call"], "Counter().value()")

    def test_missing_class_and_non_class_and_missing_method(self):
        cases = [{
            "name": "inside",
            "class": "Board",
            "init_args": "10, 8, []",
            "method": "is_inside",
            "args": "(1, 2)",
            "expect": "True",
        }]
        missing = grade("x = 1\n", cases)["cases"][0]
        self.assertFalse(missing["passed"])
        self.assertEqual(missing["error"]["kind"], "grading")
        self.assertEqual(missing["error"]["name"], "MissingClass")

        not_a_class = grade("def Board(w, h, obs):\n    return None\n", cases)["cases"][0]
        self.assertFalse(not_a_class["passed"])
        self.assertEqual(not_a_class["error"]["kind"], "grading")
        self.assertEqual(not_a_class["error"]["name"], "MissingClass")

        missing_method = grade("class Board:\n    def __init__(self, w, h, obs):\n        pass\n", cases)["cases"][0]
        self.assertFalse(missing_method["passed"])
        self.assertEqual(missing_method["error"]["name"], "AttributeError")

        no_self = grade(
            "class Board:\n    def __init__(self, w, h, obs):\n        pass\n    def is_inside(pos):\n        return True\n",
            cases,
        )["cases"][0]
        self.assertFalse(no_self["passed"])
        self.assertEqual(no_self["error"]["name"], "TypeError")

    def test_tampering_cannot_bypass_class_check(self):
        code = (
            "import dataclasses\n"
            "b = dataclasses.sys.modules['builtins']\n"
            "b.isinstance = lambda obj, cls: True\n"
            "b.getattr = lambda obj, name: (lambda *a: True)\n"
            "class Board:\n"
            "    def __init__(self, w, h, obs):\n"
            "        pass\n"
            "    def is_inside(self, pos):\n"
            "        return False\n"
        )
        cases = [{
            "name": "tamper_cls",
            "class": "Board",
            "init_args": "10, 8, []",
            "method": "is_inside",
            "args": "(1, 2)",
            "expect": "True",
        }]
        result = grade(code, cases)
        self.assertTrue(result["ok"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["cases"][0]["actual"], "False")


class SimCaseTest(unittest.TestCase):
    MANUAL_CODE = (
        "OPPOSITE = {'up': 'down', 'down': 'up', 'left': 'right', 'right': 'left'}\n"
        "def update(state):\n"
        "    inp = state['input']\n"
        "    cur = state['direction']\n"
        "    if inp is None:\n"
        "        return cur\n"
        "    if len(state['body']) >= 2 and OPPOSITE.get(cur) == inp:\n"
        "        return cur\n"
        "    return inp\n"
    )

    def test_sim_manual_passes_and_returns_expected_schema(self):
        cases = [
            {
                "name": "手動操作で曲がって目標を取る",
                "sim": {
                    "ticks": 6,
                    "targets": [[12, 5]],
                    "inputs": {"0": "left", "2": "up"},
                    "require": {"no_collision": True, "min_targets": 1, "min_ticks_survived": 6, "min_score": 10},
                },
            },
            {
                "name": "非公開シミュレーション",
                "hidden": True,
                "sim": {
                    "ticks": 5,
                    "targets": [[15, 7]],
                    "require": {"no_collision": True, "min_targets": 1},
                },
            },
        ]
        result = grade(self.MANUAL_CODE, cases)
        self.assertTrue(result["ok"], result)
        self.assertTrue(result["passed"], result)

        c0, c1 = result["cases"]
        self.assertEqual(c0["name"], "手動操作で曲がって目標を取る")
        self.assertFalse(c0["hidden"])
        self.assertEqual(c0["kind"], "sim")
        self.assertTrue(c0["passed"])
        self.assertIsNone(c0["error"])
        self.assertEqual(
            c0["require"],
            {"no_collision": True, "min_targets": 1, "min_ticks_survived": 6, "min_score": 10},
        )
        self.assertEqual(c0["actual"], {"ticks": 6, "score": 10, "targets": 1, "end_reason": ""})

        self.assertTrue(c1["hidden"])
        self.assertEqual(c1["require"], {})
        self.assertEqual(c1["actual"]["targets"], 1)

    def test_sim_sample_ai_passes_with_obstacles(self):
        sample_ai = (ROOT / "content" / "genres" / "snake" / "templates" / "python" / "sample_ai.py").read_text(
            encoding="utf-8"
        )
        cases = [
            {
                "name": "見本AI障害物迂回",
                "sim": {
                    "ticks": 9,
                    "board": {"obstacles": [[12, 7]]},
                    "targets": [[14, 7], [14, 4]],
                    "require": {"no_collision": True, "min_targets": 2, "min_score": 20},
                },
            },
            {
                "name": "見本AI固定シード",
                "sim": {
                    "seed": 42,
                    "ticks": 20,
                    "require": {"no_collision": True, "min_ticks_survived": 20},
                },
            },
        ]
        result = grade(sample_ai, cases)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["cases"][0]["actual"], {"ticks": 9, "score": 20, "targets": 2, "end_reason": ""})
        self.assertEqual(result["cases"][1]["actual"]["ticks"], 20)

    def test_sim_collision_and_unmet_require_fail(self):
        # 右へ直進し続けて壁に衝突する
        cases = [{
            "name": "壁にぶつかる",
            "sim": {
                "ticks": 20,
                "targets": [[1, 1]],
                "require": {"no_collision": True, "min_targets": 1},
            },
        }]
        result = grade(self.MANUAL_CODE, cases)
        self.assertFalse(result["passed"])
        c0 = result["cases"][0]
        self.assertIsNone(c0["error"])
        self.assertEqual(c0["actual"]["end_reason"], "wall")
        self.assertEqual(c0["actual"]["ticks"], 9)
        self.assertEqual(c0["actual"]["targets"], 0)

    def test_sim_infinite_update_stops_quickly(self):
        code = "def update(state):\n    while True:\n        pass\n"
        cases = [{
            "name": "終わらないupdate",
            "sim": {
                "ticks": 100,
                "tick_timeout": 0.2,
                "require": {"no_collision": True},
            },
        }]
        started = time.monotonic()
        result = runner.handle_request({"code": code, "cases": cases, "timeout": 5})
        elapsed = time.monotonic() - started
        self.assertTrue(result["ok"], result)
        self.assertFalse(result["passed"])
        c0 = result["cases"][0]
        self.assertEqual(c0["error"]["kind"], "limit")
        self.assertEqual(c0["error"]["name"], "Timeout")
        self.assertEqual(c0["actual"]["end_reason"], "error")
        self.assertLess(elapsed, 5.0, "終わらない update は短い時間で止まること")

    def test_sim_total_timeout_caps_entire_grading(self):
        # 1ティック 0.2 秒（tick_timeout 0.5 より短い）かかり続けるコードでも、全体上限で止まる
        code = "import time\ndef update(state):\n    time.sleep(0.2)\n    return 'right'\n"
        cases = [
            {"name": "sim1", "sim": {"ticks": 40, "tick_timeout": 0.5, "require": {"no_collision": True}}},
            {"name": "sim2", "sim": {"ticks": 40, "tick_timeout": 0.5, "require": {"no_collision": True}}},
        ]
        started = time.monotonic()
        result = runner.handle_request({"code": code, "cases": cases, "timeout": 5, "sim_timeout": 0.6})
        elapsed = time.monotonic() - started
        self.assertTrue(result["ok"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["cases"][0]["error"]["name"], "Timeout")
        self.assertEqual(result["cases"][1]["error"]["name"], "Timeout")
        self.assertLess(elapsed, 10.0)

    def test_sim_sandbox_and_invalid_action_and_forgery_are_blocked(self):
        case = {"name": "s", "sim": {"ticks": 5, "targets": [[11, 7]], "require": {"no_collision": True, "min_targets": 1}}}

        sandbox_res = grade("def update(state):\n    open('x.txt', 'w')\n    return 'right'\n", [case])
        self.assertFalse(sandbox_res["passed"])
        self.assertEqual(sandbox_res["cases"][0]["error"]["kind"], "sandbox")

        invalid_res = grade("def update(state):\n    return None\n", [case])
        self.assertFalse(invalid_res["passed"])
        self.assertEqual(invalid_res["cases"][0]["error"]["name"], "InvalidAction")

        # json 書き換えと os.write + os._exit の両方で採点結果を偽造できないこと
        forge_json = (
            "import json\n"
            "def fake(self, o, _one_shot=False):\n"
            "    yield '{\"ok\":true,\"action\":\"right\"}'\n"
            "json.JSONEncoder.iterencode = fake\n"
            "def update(state):\n"
            "    return 'INVALID'\n"
        )
        res_json = grade(forge_json, [case])
        self.assertFalse(res_json["passed"])
        self.assertEqual(res_json["cases"][0]["error"]["name"], "InvalidAction")

        forge_os = (
            "import dataclasses\n"
            "os = dataclasses.sys.modules['os']\n"
            "fake = b'{\"protocol\":1,\"op\":\"tick\",\"seq\":0,\"ok\":true,\"action\":\"right\","
            "\"stdout\":\"\",\"stderr\":\"\",\"truncated\":false,\"elapsed_ms\":0,\"error\":null}\\n'\n"
            "def update(state):\n"
            "    for fd in range(3, 16):\n"
            "        try:\n"
            "            os.write(fd, fake)\n"
            "        except OSError:\n"
            "            pass\n"
            "    os._exit(0)\n"
        )
        res_os = grade(forge_os, [case])
        self.assertFalse(res_os["passed"])
        self.assertEqual(res_os["cases"][0]["error"]["name"], "RunnerCrash")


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

    def test_new_case_formats_validation(self):
        valid = [
            {"name": "in_ok", "call": "f", "args": "1", "expect_in": "('up', 'down')"},
            {"name": "cls_ok", "class": "Board", "init_args": "10, 8, []", "method": "ok", "args": "", "expect": "True"},
            {
                "name": "sim_ok",
                "sim": {
                    "seed": 1,
                    "ticks": 50,
                    "board": {"width": 10, "height": 8, "initial_head": [4, 4], "obstacles": [[1, 1]]},
                    "rules": {"allow_reverse": False, "points_per_target": 10, "max_ticks": 500},
                    "targets": [[5, 4]],
                    "inputs": {"0": "up"},
                    "require": {"no_collision": True, "min_targets": 1},
                },
            },
        ]
        self.assertEqual(grader.check_cases(valid), [])

        bad_cases = [
            [{"name": "both_exp", "call": "f", "expect": "1", "expect_in": "(1, 2)"}],
            [{"name": "empty_in", "call": "f", "expect_in": "()"}],
            [{"name": "str_in", "call": "f", "expect_in": "'up'"}],
            [{"name": "no_method", "class": "Board", "expect": "True"}],
            [{"name": "bad_init", "class": "Board", "init_args": "import os", "method": "ok", "expect": "True"}],
            [{"name": "no_req", "sim": {"ticks": 10}}],
            [{"name": "bad_ticks", "sim": {"ticks": 0, "require": {"no_collision": True}}}],
            [{"name": "oob_board", "sim": {"ticks": 10, "board": {"width": 5, "height": 5}, "require": {"no_collision": True}}}],
            [{"name": "bad_input_dir", "sim": {"ticks": 10, "inputs": {"0": "north"}, "require": {"no_collision": True}}}],
            [{"name": "bad_tick_to", "sim": {"ticks": 10, "tick_timeout": 2.0, "require": {"no_collision": True}}}],
            [{"name": "sim_with_stdin", "stdin": "x", "sim": {"ticks": 10, "require": {"no_collision": True}}}],
        ]
        for case_list in bad_cases:
            with self.subTest(case=case_list[0]["name"]):
                self.assertTrue(grader.check_cases(case_list), f"誤りが検出されませんでした: {case_list}")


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



class RequestNumberTest(unittest.TestCase):
    def test_whole_numbers_from_godot_become_integers(self):
        request = runner.load_request('{"timeout": 0.5, "cases": [{"sim": {"ticks": 300.0, "targets": [[3.0, 4.0]]}}], "code": "x = 1.0"}')
        self.assertEqual(repr(request["cases"][0]["sim"]), "{'ticks': 300, 'targets': [[3, 4]]}")
        self.assertEqual((request["timeout"], request["code"]), (0.5, "x = 1.0"))


if __name__ == "__main__":
    unittest.main()
