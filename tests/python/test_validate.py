"""教材の検証ツールのテスト。

本物の教材が検証に通ることと、わざと壊した教材の誤りを見つけられることを確かめる。
"""

import copy
import io
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "validate"))

import validate_content  # noqa: E402

LESSON = Path("curriculum/python/snake/lessons/l01-print")  # 動かす数が少ないレッスン

_real_run_code = validate_content.runner.run_code
_real_run_session_sample = validate_content.runner.run_session_sample
_run_cache: dict = {}
_session_sample_cache: dict = {}


def _cached_run_code(*args, **kwargs):
    """同じコードと入力の実行結果を使い回す。

    壊した1か所以外は毎回同じものを動かすので、テストごとに実行し直すと Windows の CI で何分もかかる。
    コード・入力・制限時間のどれかが違えば必ず実際に動かす。教材すべての実行は CI の検証ツールでも別に行う。
    """
    key = json.dumps([args, kwargs], ensure_ascii=False, sort_keys=True)
    if key not in _run_cache:
        _run_cache[key] = _real_run_code(*args, **kwargs)
    return copy.deepcopy(_run_cache[key])


def _cached_run_session_sample(*args, **kwargs):
    """同じコード・状態・制限時間の常駐セッション検証結果を使い回す。"""
    key = json.dumps([args, kwargs], ensure_ascii=False, sort_keys=True)
    if key not in _session_sample_cache:
        _session_sample_cache[key] = _real_run_session_sample(*args, **kwargs)
    return copy.deepcopy(_session_sample_cache[key])


def setUpModule():
    for name, fn in (
        ("run_code", _cached_run_code),
        ("run_session_sample", _cached_run_session_sample),
    ):
        patcher = mock.patch.object(validate_content.runner, name, fn)
        patcher.start()
        unittest.addModuleCleanup(patcher.stop)


class BrokenContent:
    """コース（対象1レッスン）の写しを作り、1か所だけ壊して検証する。"""

    def __init__(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "content"
        self.dir.mkdir()
        shutil.copy2(ROOT / "content" / "catalog.json", self.dir / "catalog.json")
        # 速くするため、検証するコースのレッスンを1本にしぼり、エラー解説やジャンル設定は対象外にする
        course_dir = self.dir / "curriculum" / "python" / "snake"
        (course_dir / "lessons").mkdir(parents=True)
        shutil.copytree(ROOT / "content" / LESSON, self.dir / LESSON)
        src_course = ROOT / "content" / "curriculum" / "python" / "snake" / "course.json"
        course = json.loads(src_course.read_text(encoding="utf-8"))
        course["units"] = [{"id": "u", "title": "t", "lessons": [LESSON.name]}]
        self.course_path = course_dir / "course.json"
        self.course_path.write_text(json.dumps(course, ensure_ascii=False), encoding="utf-8")
        self.catalog = json.loads((self.dir / "catalog.json").read_text(encoding="utf-8"))

    def lesson(self) -> dict:
        return json.loads((self.dir / LESSON / "lesson.json").read_text(encoding="utf-8"))

    def save(self, lesson: dict) -> None:
        (self.dir / LESSON / "lesson.json").write_text(json.dumps(lesson, ensure_ascii=False), encoding="utf-8")

    def write(self, name: str, text: str) -> None:
        (self.dir / LESSON / name).write_text(text, encoding="utf-8")

    def errors(self) -> list:
        report = validate_content.Report()
        validate_content.check_course(self.course_path, self.catalog, report)
        return report.errors

    def close(self) -> None:
        self.tmp.cleanup()


class RealContentTest(unittest.TestCase):
    def test_real_content_is_valid(self):
        # 準備中の言語（C）は動かす部品が要るので、C 用のジョブで --language c を付けて確かめる
        report = validate_content.validate(ROOT / "content", skip_planned=True)
        self.assertEqual(report.errors, [])
        self.assertGreater(report.verified, 0)


class EmptyContentTest(unittest.TestCase):
    def test_nothing_to_run_is_a_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "catalog.json").write_text("{}", encoding="utf-8")
            out = io.TextIOWrapper(io.BytesIO(), encoding="utf-8")
            with mock.patch.object(sys, "stdout", out):
                code = validate_content.main(["--content", tmp])
        self.assertEqual(code, 1)


class BrokenContentTest(unittest.TestCase):
    def setUp(self):
        self.content = BrokenContent()

    def tearDown(self):
        self.content.close()

    def assertFinds(self, fragment: str):
        errors = self.content.errors()
        self.assertTrue(any(fragment in e for e in errors), f"「{fragment}」が見つかりません: {errors}")

    def test_unbroken_copy_is_valid(self):
        self.assertEqual(self.content.errors(), [])

    def test_wrong_example_output(self):
        lesson = self.content.lesson()
        lesson["sections"][1]["output"] = "GAME OVER\n"
        self.content.save(lesson)
        self.assertFinds("出力が違います")

    def test_wrong_example_error_name(self):
        lesson = self.content.lesson()
        lesson["sections"][7]["error"] = "SyntaxError"
        self.content.save(lesson)
        self.assertFinds("エラー SyntaxError のはずが NameError")

    def test_wrong_example_error_line(self):
        lesson = self.content.lesson()
        lesson["sections"][7]["error_line"] = 2
        self.content.save(lesson)
        self.assertFinds("エラーの行が違います")

    def test_solution_that_fails(self):
        self.content.write("solution.py", "print('GAME START')\n")
        self.assertFinds("正解コード")

    def test_starter_that_already_passes(self):
        lesson = self.content.lesson()
        lesson["task"]["starter"] = "solution.py"
        self.content.save(lesson)
        self.assertFinds("何も書かなくても全テストに通ってしまいます")

    def test_wrong_solution_that_passes(self):
        self.content.write("wrong_one_line.py", (self.content.dir / LESSON / "solution.py").read_text(encoding="utf-8"))
        self.assertFinds("wrong_one_line.py が落ちるテストが違います")

    def test_wrong_solution_fails_different_tests(self):
        lesson = self.content.lesson()
        # 2つ目のテストを足すと、wrong_one_line.py は両方に落ちるが、書いてあるのは1つだけ
        lesson["task"]["tests"].append({"name": "もう一度", "stdout": "GAME START\nSCORE: 0\n"})
        self.content.save(lesson)
        self.assertFinds("落ちるテストが違います")

    def test_missing_wrong_solutions(self):
        lesson = self.content.lesson()
        del lesson["task"]["wrong_solutions"]
        self.content.save(lesson)
        self.assertFinds("wrong_solutions")

    def test_wrong_quiz_answer(self):
        lesson = self.content.lesson()
        lesson["quiz"][0]["answer"] = "B\n"
        self.content.save(lesson)
        self.assertFinds("答えが違います")

    def test_wrong_choice_answer(self):
        lesson = self.content.lesson()
        lesson["quiz"][1]["answer"] = 0
        self.content.save(lesson)
        self.assertFinds("正解の選択肢")

    def test_missing_quiz(self):
        lesson = self.content.lesson()
        lesson["quiz"] = []
        self.content.save(lesson)
        self.assertFinds("quiz")

    def test_reviewed_without_reviewer(self):
        lesson = self.content.lesson()
        lesson["review"] = {"status": "reviewed"}
        self.content.save(lesson)
        self.assertFinds("reviewer")

    def test_typo_in_key(self):
        lesson = self.content.lesson()
        lesson["sections"][0]["bdy"] = lesson["sections"][0].pop("body")
        self.content.save(lesson)
        self.assertFinds("知らない項目")

    def test_text_section_rejects_code_keys(self):
        lesson = self.content.lesson()
        lesson["sections"][0]["output"] = "GAME START\n"
        self.content.save(lesson)
        self.assertFinds("知らない項目")

    def test_code_section_rejects_body_key(self):
        lesson = self.content.lesson()
        lesson["sections"][1]["body"] = "余分な文章"
        self.content.save(lesson)
        self.assertFinds("知らない項目")

    def test_wrong_solution_with_empty_why(self):
        lesson = self.content.lesson()
        lesson["task"]["wrong_solutions"][0]["why"] = "   "
        self.content.save(lesson)
        self.assertFinds("why")

    def test_choice_verify_code_uses_stdin(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-stdin-choice",
            "type": "choice",
            "question": "入力に 5 を入れたときの出力は？",
            "choices": ["5\n6", "5\n5"],
            "answer": 0,
            "stdin": "5\n",
            "verify_code": "n = int(input())\nprint(n + 1)\n",
            "explanation": "input() で 5 を読み、n + 1 で 6 が出ます。",
        })
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_quiz_missing_id(self):
        lesson = self.content.lesson()
        del lesson["quiz"][0]["id"]
        self.content.save(lesson)
        self.assertFinds("必要な項目がありません: id")

    def test_quiz_duplicate_id(self):
        lesson = self.content.lesson()
        lesson["quiz"][1]["id"] = lesson["quiz"][0]["id"]
        self.content.save(lesson)
        self.assertFinds("クイズの id が重複しています")

    def test_quiz_invalid_id(self):
        lesson = self.content.lesson()
        lesson["quiz"][0]["id"] = "q1/bad"
        self.content.save(lesson)
        self.assertFinds("英数字・ハイフン・アンダースコア")

    def _sample_fill_blank(self) -> dict:
        return {
            "id": "q-fill-test",
            "type": "fill_blank",
            "question": "3 を出力するように空欄を選ぼう。",
            "code": "print(7 ___ 2)\n",
            "blank": "___",
            "choices": ["//", "/", "%"],
            "answer": 0,
            "expect_output": "3\n",
            "explanation": "正の整数どうしの // は小数点以下を切り捨てます。",
        }

    def test_fill_blank_valid(self):
        lesson = self.content.lesson()
        lesson["quiz"].append(self._sample_fill_blank())
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_fill_blank_missing_blank(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["code"] = "print(7 // 2)\n"
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("ちょうど1回")

    def test_fill_blank_two_blanks(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["code"] = "print(7 ___ 2 ___ 1)\n"
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("ちょうど1回")

    def test_fill_blank_wrong_answer(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["answer"] = 1
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("正解の選択肢")

    def test_fill_blank_two_correct_choices(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["code"] = "print(6 ___ 2)\n"
        item["choices"] = ["//", "// 1 //", "%"]
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("間違いのはずの選択肢")

    def test_fill_blank_too_few_choices(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["choices"] = ["//", "/"]
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("3つ以上")

    def test_fill_blank_check_based(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-fill-check",
            "type": "fill_blank",
            "question": "2倍を返す関数を完成させよう。",
            "code": "def double(x):\n    ___ x * 2\n",
            "choices": ["return", "print", "pass"],
            "answer": 0,
            "check": {"call": "double", "args": "4", "expect": "8"},
            "explanation": "return で値を返します。",
        })
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_fill_blank_both_expect_output_and_check(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        item["check"] = {"call": "f", "args": "", "expect": "3"}
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("expect_output か check のどちらか一方")

    def test_fill_blank_missing_expect_output_and_check(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        del item["expect_output"]
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("expect_output か check のどちらか一方")

    def test_fill_blank_check_rejects_stdout(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        del item["expect_output"]
        item["check"] = {"stdout": "3\n"}
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("check には stdout を書けません")

    def test_fill_blank_check_rejects_name_and_hidden(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        del item["expect_output"]
        item["check"] = {"call": "f", "args": "1", "expect": "2", "name": "x", "hidden": True}
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("check には hidden, name を書けません")

    def test_error_cause_check_based_valid(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-err-check-valid",
            "type": "error_cause",
            "question": "関数 add_one(x) に文字列を渡すと TypeError になります。原因はどれ？",
            "code": "def add_one(x):\n    return x + 1\n",
            "expected_error": "TypeError",
            "expected_line": 2,
            "show_error_name": True,
            "choices": [
                "文字列の x と整数 1 を + で足そうとしている",
                "return を書き忘れている",
            ],
            "answer": 0,
            "verify_fix": "def add_one(x):\n    return int(x) + 1\n",
            "check": {"call": "add_one", "args": "'5'", "expect": "6"},
            "explanation": "文字列の '5' を int(x) で整数に変えてから 1 を足します。",
        })
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_error_cause_check_based_no_error(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-err-check-noerr",
            "type": "error_cause",
            "question": "関数 add_one(x) がエラーになる原因はどれ？",
            "code": "def add_one(x):\n    return int(x) + 1\n",
            "expected_error": "TypeError",
            "expected_line": 2,
            "choices": ["原因A", "原因B"],
            "answer": 0,
            "verify_fix": "def add_one(x):\n    return int(x) + 1\n",
            "check": {"call": "add_one", "args": "'5'", "expect": "6"},
            "explanation": "解説。",
        })
        self.content.save(lesson)
        self.assertFinds("code が TypeError ではなく エラーなし")

    def test_error_cause_expected_line_out_of_range(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["expected_line"] = 2
        self.content.save(lesson)
        self.assertFinds("expected_line は 1〜1 の行番号にしてください")

    def test_error_cause_expected_line_cannot_be_bool(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["expected_line"] = True
        self.content.save(lesson)
        self.assertFinds("expected_line は 1〜1 の行番号にしてください")

    def test_error_cause_show_error_name_not_bool(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["show_error_name"] = "true"
        self.content.save(lesson)
        self.assertFinds("show_error_name は true か false にしてください")

    def test_error_cause_wrong_error_name(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["expected_error"] = "SyntaxError"
        self.content.save(lesson)
        self.assertFinds("code が SyntaxError ではなく NameError")

    def test_error_cause_wrong_line(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["code"] = "x = 1\nprint(START)\n"
        lesson["quiz"][2]["expected_line"] = 1
        self.content.save(lesson)
        self.assertFinds("エラーの行が違います")

    def test_error_cause_broken_verify_fix(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["verify_fix"] = "print(\"END\")\n"
        self.content.save(lesson)
        self.assertFinds("verify_fix で期待どおりになりません")

    def test_error_cause_choice_mismatch_with_expected_error(self):
        lesson = self.content.lesson()
        lesson["quiz"][2]["choices"] = ["NameError", "TypeError", "ValueError"]
        lesson["quiz"][2]["answer"] = 1
        self.content.save(lesson)
        self.assertFinds("expected_error (NameError) と正解の選択肢")

    def test_reorder_ambiguous_permutation(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-reorder-ambig",
            "type": "reorder",
            "question": "並べ替えよう。",
            "lines": ["a = 1", "b = 2", "print(a + b)"],
            "initial_order": [2, 0, 1],
            "expect_output": "3\n",
            "explanation": "順番非依存な行があると別順列でも正解になる。",
        })
        self.content.save(lesson)
        self.assertFinds("別の並べ順")

    def test_reorder_correct_order_fails(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["expect_output"] = "WRONG\n"
        self.content.save(lesson)
        self.assertFinds("正解の順で期待どおりになりません")

    def test_reorder_initial_order_matches_answer(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["initial_order"] = [0, 1, 2]
        self.content.save(lesson)
        self.assertFinds("initial_order が正解の順と同じです")

    def test_reorder_initial_order_not_permutation(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["initial_order"] = [0, 0, 1]
        self.content.save(lesson)
        self.assertFinds("initial_order は 0〜2 の並べ替えにしてください")

    def test_reorder_too_few_lines(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["lines"] = ["print('A')", "print('B')"]
        lesson["quiz"][3]["initial_order"] = [1, 0]
        self.content.save(lesson)
        self.assertFinds("3〜5 行")

    def test_reorder_too_many_lines(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["lines"] = [f"print({i})" for i in range(6)]
        lesson["quiz"][3]["initial_order"] = [5, 0, 1, 2, 3, 4]
        self.content.save(lesson)
        self.assertFinds("3〜5 行")

    def test_reorder_duplicate_lines(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["lines"] = ["print('A')", "print('A')", "print('B')"]
        self.content.save(lesson)
        self.assertFinds("lines に同じ行があります")

    def test_reorder_with_prefix_suffix_and_check(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-reorder-check",
            "type": "reorder",
            "question": "関数の中身を正しく並べよう。",
            "prefix": "def calc(x):",
            "lines": [
                "    y = x + 1",
                "    y = y * 2",
                "    return y",
            ],
            "initial_order": [2, 0, 1],
            "check": {"call": "calc", "args": "3", "expect": "8"},
            "explanation": "1を足してから2倍して返します。",
        })
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_reorder_without_initial_order(self):
        lesson = self.content.lesson()
        del lesson["quiz"][3]["initial_order"]
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_reorder_five_lines_valid(self):
        lesson = self.content.lesson()
        lesson["quiz"].append({
            "id": "q-reorder-5",
            "type": "reorder",
            "question": "正の数なら 1、そうでなければ -1 を返す関数を正しい順に並べよう。",
            "lines": [
                "def sign(x):",
                "    if x > 0:",
                "        return 1",
                "    else:",
                "        return -1",
            ],
            "initial_order": [4, 2, 0, 3, 1],
            "check": {"call": "sign", "args": "5", "expect": "1"},
            "explanation": "関数定義のあとに if / else を順に並べます。",
        })
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

    def test_reorder_line_with_newline_is_rejected(self):
        lesson = self.content.lesson()
        lesson["quiz"][3]["lines"][0] = "print('READY')\nprint('EXTRA')"
        self.content.save(lesson)
        self.assertFinds("改行を含まない")

    def test_reorder_compile_value_error_is_handled(self):
        real_compile = compile

        def fake_compile(source, filename, mode, *args, **kwargs):
            if filename == "<reorder>":
                raise ValueError("source code string cannot contain null bytes")
            return real_compile(source, filename, mode, *args, **kwargs)

        with mock.patch("validate_content.compile", side_effect=fake_compile, create=True):
            self.assertEqual(self.content.errors(), [])

    def test_bad_test_case(self):
        lesson = self.content.lesson()
        lesson["task"]["tests"][0]["stdout"] = 5
        self.content.save(lesson)
        self.assertFinds("stdout が文字列ではありません")

    def test_file_outside_lesson_folder(self):
        lesson = self.content.lesson()
        lesson["task"]["solution"] = "../l01-print/solution.py"
        self.content.save(lesson)
        self.assertFinds("レッスンのフォルダの直下")

    def test_game_mode_flag_validation(self):
        lesson = self.content.lesson()
        lesson["game_mode"] = True
        self.content.save(lesson)
        self.assertEqual(self.content.errors(), [])

        lesson["game_mode"] = "yes"
        self.content.save(lesson)
        self.assertFinds("game_mode は true か false")

    def test_fill_blank_check_rejects_sim(self):
        lesson = self.content.lesson()
        item = self._sample_fill_blank()
        del item["expect_output"]
        item["check"] = {"sim": {"ticks": 5, "require": {"no_collision": True}}}
        lesson["quiz"].append(item)
        self.content.save(lesson)
        self.assertFinds("check には sim を書けません")

    def test_task_with_sim_and_expect_in_and_class_validation(self):
        lesson = self.content.lesson()
        lesson["game_mode"] = True
        lesson["task"] = {
            "prompt": "update(state) と Helper クラスを作る。",
            "starter": "starter.py",
            "solution": "solution.py",
            "tests": [
                {"name": "方向候補", "call": "update", "args": "{'direction': 'right'}", "expect_in": "('right', 'up')"},
                {"name": "クラス確認", "class": "Helper", "init_args": "2", "method": "scale", "args": "5", "expect": "10"},
                {
                    "name": "直進sim",
                    "sim": {
                        "ticks": 5,
                        "targets": [[12, 7]],
                        "require": {"no_collision": True, "min_targets": 1},
                    },
                },
            ],
            "wrong_solutions": [
                {"file": "wrong_one_line.py", "why": "左へ進み目標を取れない", "fails": ["方向候補", "直進sim"]},
            ],
        }
        self.content.save(lesson)
        self.content.write(
            "solution.py",
            "class Helper:\n    def __init__(self, k):\n        self.k = k\n"
            "    def scale(self, v):\n        return self.k * v\n"
            "def update(state):\n    return 'right'\n",
        )
        self.content.write("starter.py", "def update(state):\n    return 'up'\n")
        self.content.write(
            "wrong_one_line.py",
            "class Helper:\n    def __init__(self, k):\n        self.k = k\n"
            "    def scale(self, v):\n        return self.k * v\n"
            "def update(state):\n    return 'down'\n",
        )
        self.assertEqual(self.content.errors(), [])

        # sim テストの require が壊れていれば検出する
        lesson["task"]["tests"][2]["sim"]["require"] = {}
        self.content.save(lesson)
        self.assertFinds("sim.require")


class BrokenErrorCatalogTest(unittest.TestCase):
    """エラー解説（errors.json）の誤りを見つけられるか。速くするため NameError だけにしぼる。"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "languages" / "python" / "errors.json"
        self.path.parent.mkdir(parents=True)
        self.full_catalog = json.loads((ROOT / "content/languages/python/errors.json").read_text(encoding="utf-8"))
        catalog = json.loads(json.dumps(self.full_catalog))
        catalog["errors"] = [e for e in catalog["errors"] if e["name"] == "NameError"]
        self.catalog = catalog

    def tearDown(self):
        self.tmp.cleanup()

    def report(self) -> validate_content.Report:
        self.path.write_text(json.dumps(self.catalog, ensure_ascii=False), encoding="utf-8")
        report = validate_content.Report()
        validate_content.check_error_catalog(self.path, report)
        return report

    def errors(self) -> list:
        return self.report().errors

    def entry(self) -> dict:
        return self.catalog["errors"][0]

    def assertFinds(self, fragment: str):
        errors = self.errors()
        self.assertTrue(any(fragment in e for e in errors), f"「{fragment}」が見つかりません: {errors}")

    def test_unbroken_is_valid(self):
        self.assertEqual(self.errors(), [])

    def test_pattern_that_does_not_match_real_message(self):
        self.entry()["patterns"][0]["match"] = r"^name (?P<name>\w+) is undefined$"
        self.assertFinds("当たるパターンが違います")

    def test_invalid_regex(self):
        self.entry()["patterns"][0]["match"] = r"[unclosed"
        self.assertFinds("正規表現が正しくありません")

    def test_duplicate_pattern_id(self):
        self.entry()["patterns"].append(dict(self.entry()["patterns"][0]))
        self.assertFinds("id が重複しています")

    def test_duplicate_error_name(self):
        self.catalog["errors"].append(json.loads(json.dumps(self.entry())))
        self.assertFinds("NameError が重複しています")

    def test_unknown_key_in_error_entry(self):
        self.entry()["typo"] = 1
        self.assertFinds("知らない項目")

    def test_wrong_kind(self):
        self.entry()["kind"] = "syntax"
        self.assertFinds("kind が違います")

    def test_example_with_wrong_line(self):
        self.entry()["examples"][0]["line"] = 1
        self.assertFinds("行が違います")

    def test_example_with_wrong_error(self):
        self.entry()["examples"][0]["code"] = "print(1 / 0)\n"
        self.assertFinds("NameError のはずが ZeroDivisionError")

    def test_placeholder_without_group(self):
        self.entry()["patterns"][0]["cause"] = "{variable} が見つかりません"
        self.assertFinds("{variable} に入る値がありません")

    def test_placeholder_in_generic_text(self):
        self.entry()["cause"] = "{name} が見つかりません"
        self.assertFinds("{name} に入る値がありません")

    def test_pattern_with_empty_hints_list(self):
        self.entry()["patterns"][0]["hints"] = []
        self.assertFinds("hints を書くなら2つ以上の文字列にしてください")

    def test_pattern_with_empty_cause(self):
        self.entry()["patterns"][0]["cause"] = "   "
        self.assertFinds("cause が空です")

    def test_practice_with_two_correct_choices(self):
        practice = self.entry()["practice"][0]
        practice["choices"][1] = "print(40)"
        self.assertFinds("間違いのはずの選択肢")

    def test_practice_with_wrong_answer(self):
        self.entry()["practice"][0]["answer"] = 1
        self.assertFinds("正解の選択肢")

    def test_practice_that_is_not_this_error(self):
        self.entry()["practice"][0]["code"] = "width = 20\nprint(width / 0)\n"
        self.assertFinds("直す前のコードが NameError ではなく ZeroDivisionError")

    def test_practice_with_wrong_error_line(self):
        self.entry()["practice"][0]["error_line"] = 1
        self.assertFinds("エラーの行が違います")

    def test_practice_fix_line_on_trailing_blank_line(self):
        # 末尾改行の後ろの空行は UI で選べないため、範囲外として検出する
        self.entry()["practice"][0]["fix_line"] = 3
        self.assertFinds("fix_line は 1〜2 の行番号にしてください")

    def test_practice_fix_line_cannot_be_bool(self):
        self.entry()["practice"][0]["fix_line"] = True
        self.assertFinds("fix_line は 1〜2 の行番号にしてください")

    def test_practice_with_duplicate_choices(self):
        choices = self.entry()["practice"][0]["choices"]
        choices[1] = choices[0]
        self.assertFinds("choices は2つ以上の、違う文字列にしてください")

    def test_practice_with_non_string_choice(self):
        self.entry()["practice"][0]["choices"][1] = 123
        self.assertFinds("choices は2つ以上の、違う文字列にしてください")

    def test_practice_with_empty_explanation(self):
        self.entry()["practice"][0]["explanation"] = ""
        self.assertFinds("explanation が空です")

    def test_practice_missing_id(self):
        del self.entry()["practice"][0]["id"]
        self.assertFinds("必要な項目がありません: id")

    def test_practice_invalid_id(self):
        self.entry()["practice"][0]["id"] = "bad/id"
        self.assertFinds("英数字・ハイフン・アンダースコア")

    def test_practice_duplicate_id(self):
        self.entry()["practice"][1]["id"] = self.entry()["practice"][0]["id"]
        self.assertFinds("類似問題の id が重複しています")

    def test_missing_practice(self):
        self.entry()["practice"] = []
        self.assertFinds("practice")

    def test_untested_pattern(self):
        self.entry()["patterns"].append({"id": "extra", "match": "^never$", "cause": "x", "fix": "y"})
        self.assertFinds("パターン extra を確かめる例がありません")

    def test_python_version_mismatch_warns(self):
        self.catalog["python_version"] = "3.0"
        warnings = self.report().warnings
        self.assertTrue(any("Python 3.0 向け" in w for w in warnings), warnings)

    def test_check_based_practice_validation(self):
        missing = next(e for e in self.full_catalog["errors"] if e["name"] == "MissingFunction")
        self.catalog["errors"] = [json.loads(json.dumps(missing))]
        self.assertEqual(self.errors(), [])
        self.entry()["practice"][0]["choices"][1] = "def double(x): # extra"
        self.assertFinds("間違いのはずの選択肢")

    def test_practice_check_rejects_stdout(self):
        self.entry()["practice"][0]["check"] = {"stdout": "40\n"}
        self.assertFinds("check には stdout を書けません")

    def test_session_mode_error_example_validation(self):
        invalid = next(e for e in self.full_catalog["errors"] if e["name"] == "InvalidAction")
        self.catalog["errors"] = [json.loads(json.dumps(invalid))]
        self.assertEqual(self.errors(), [])
        self.entry()["examples"][0]["code"] = "def update(state):\n    return 'right'\n"
        self.assertFinds("InvalidAction のはずが エラーなし")

    def test_session_mode_error_wrong_pattern_is_detected(self):
        invalid = next(e for e in self.full_catalog["errors"] if e["name"] == "InvalidAction")
        self.catalog["errors"] = [json.loads(json.dumps(invalid))]
        self.entry()["examples"][0]["pattern"] = "returned-none"  # 実際は wrong-value
        self.assertFinds("当たるパターンが違います")


class BrokenGenreConfigTest(unittest.TestCase):
    """ジャンル設定（content/genres/<id>/config.json）とテンプレートの誤りを見つけられるか。"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.content_dir = Path(self.tmp.name) / "content"
        (self.content_dir / "genres").mkdir(parents=True)
        shutil.copy2(ROOT / "content" / "catalog.json", self.content_dir / "catalog.json")
        shutil.copytree(ROOT / "content" / "genres" / "snake", self.content_dir / "genres" / "snake")
        self.catalog = json.loads((self.content_dir / "catalog.json").read_text(encoding="utf-8"))
        self.config_path = self.content_dir / "genres" / "snake" / "config.json"

    def tearDown(self):
        self.tmp.cleanup()

    def load_config(self) -> dict:
        return json.loads(self.config_path.read_text(encoding="utf-8"))

    def save_config(self, config: dict) -> None:
        self.config_path.write_text(json.dumps(config, ensure_ascii=False), encoding="utf-8")

    def errors(self) -> list:
        report = validate_content.Report()
        validate_content.check_genre_config(self.config_path, self.catalog, report)
        return report.errors

    def assertFinds(self, fragment: str):
        errors = self.errors()
        self.assertTrue(any(fragment in e for e in errors), f"「{fragment}」が見つかりません: {errors}")

    def test_unbroken_genre_is_valid(self):
        self.assertEqual(self.errors(), [])

    def test_unknown_key_in_config(self):
        config = self.load_config()
        config["typo"] = 1
        self.save_config(config)
        self.assertFinds("知らない項目")

    def test_initial_body_out_of_board(self):
        config = self.load_config()
        config["board"]["initial_head"] = [0, 7]
        config["board"]["initial_direction"] = "right"
        config["board"]["initial_length"] = 3
        self.save_config(config)
        self.assertFinds("盤面の外にはみ出します")

    def test_template_path_traversal_is_rejected(self):
        config = self.load_config()
        config["templates"]["python"]["starter"] = "../../catalog.json"
        self.save_config(config)
        self.assertFinds("ジャンルフォルダの外を参照できません")

    def test_syntax_error_in_starter_template(self):
        starter_path = self.content_dir / "genres" / "snake" / "templates" / "python" / "starter.py"
        starter_path.write_text("def update(state)\n    return 'right'\n", encoding="utf-8")
        self.assertFinds("構文エラー")

    def test_invalid_action_in_sample_template(self):
        sample_path = self.content_dir / "genres" / "snake" / "templates" / "python" / "sample_ai.py"
        sample_path.write_text("def update(state):\n    return 'UP'\n", encoding="utf-8")
        self.assertFinds("InvalidAction")

    def test_runtime_error_in_sample_template(self):
        sample_path = self.content_dir / "genres" / "snake" / "templates" / "python" / "sample_ai.py"
        sample_path.write_text("def update(state):\n    return 1 / 0\n", encoding="utf-8")
        self.assertFinds("ZeroDivisionError")


class ChallengeTest(unittest.TestCase):
    """自由開発モードのお題（challenges.json）の誤りを見つけられるか。"""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="gc_challenge_")
        self.addCleanup(self.temp.cleanup)
        self.genre_dir = Path(self.temp.name) / "snake"
        shutil.copytree(ROOT / "content" / "genres" / "snake", self.genre_dir)
        self.path = self.genre_dir / "challenges.json"

    def check(self, change=None) -> list:
        data = json.loads(self.path.read_text(encoding="utf-8"))
        data["challenges"] = data["challenges"][-1:]  # 自作ドローンのお題だけで確かめる
        if change is not None:
            change(data["challenges"][0])
        self.path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        report = validate_content.Report()
        validate_content.check_challenges(self.path, report)
        return report.errors

    def test_unbroken(self):
        self.assertEqual(self.check(), [])

    def test_broken_values(self):
        original = self.path.read_text(encoding="utf-8")
        changes = {
            "id": lambda c: c.update(id="../x"),
            "seeds": lambda c: c.update(seeds=[1, 1]),
            "条件なし": lambda c: c.update(goal={"max_ticks": 100}),
            "知らない条件": lambda c: c["goal"].update(speed=3),
            "盤面の大きさ": lambda c: c["config"]["board"].update(width=99),
            "開始位置の障害物": lambda c: c["config"]["board"].update(obstacles=[[10, 7]]),
            "ドローンの重なり": lambda c: c["config"]["board"].update(obstacles=[c["config"]["drones"][0]["pos"]]),
            "フォルダの外の見本": lambda c: c.update(samples={"python": "../../x.py"}),
            "update_drone のない見本": lambda c: c.update(samples={"python": "templates/python/starter.py"}),
        }
        for name, change in changes.items():
            with self.subTest(name=name):
                self.path.write_text(original, encoding="utf-8")
                self.assertTrue(self.check(change))


if __name__ == "__main__":
    unittest.main()
