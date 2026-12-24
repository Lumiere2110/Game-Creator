"""教材の検証ツールのテスト。

本物の教材が検証に通ることと、わざと壊した教材の誤りを見つけられることを確かめる。
"""

import copy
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
_run_cache: dict = {}


def _cached_run_code(*args, **kwargs):
    """同じコードと入力の実行結果を使い回す。

    壊した1か所以外は毎回同じものを動かすので、テストごとに実行し直すと Windows の CI で何分もかかる。
    コード・入力・制限時間のどれかが違えば必ず実際に動かす。教材すべての実行は CI の検証ツールでも別に行う。
    """
    key = json.dumps([args, kwargs], ensure_ascii=False, sort_keys=True)
    if key not in _run_cache:
        _run_cache[key] = _real_run_code(*args, **kwargs)
    return copy.deepcopy(_run_cache[key])


def setUpModule():
    patcher = mock.patch.object(validate_content.runner, "run_code", _cached_run_code)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)


class BrokenContent:
    """content/ の写しを作り、1か所だけ壊して検証する。"""

    def __init__(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "content"
        shutil.copytree(ROOT / "content", self.dir)
        # 速くするため、検証するコースのレッスンを1本にしぼる
        course_path = self.dir / "curriculum/python/snake/course.json"
        course = json.loads(course_path.read_text(encoding="utf-8"))
        course["units"] = [{"id": "u", "title": "t", "lessons": [LESSON.name]}]
        course_path.write_text(json.dumps(course, ensure_ascii=False), encoding="utf-8")
        for other in (self.dir / LESSON.parent).iterdir():
            if other.name != LESSON.name:
                shutil.rmtree(other)

    def lesson(self) -> dict:
        return json.loads((self.dir / LESSON / "lesson.json").read_text(encoding="utf-8"))

    def save(self, lesson: dict) -> None:
        (self.dir / LESSON / "lesson.json").write_text(json.dumps(lesson, ensure_ascii=False), encoding="utf-8")

    def write(self, name: str, text: str) -> None:
        (self.dir / LESSON / name).write_text(text, encoding="utf-8")

    def errors(self) -> list:
        return validate_content.validate(self.dir).errors

    def close(self) -> None:
        self.tmp.cleanup()


class RealContentTest(unittest.TestCase):
    def test_real_content_is_valid(self):
        report = validate_content.validate(ROOT / "content")
        self.assertEqual(report.errors, [])
        self.assertGreater(report.verified, 0)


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

    def test_session_mode_error_example_validation(self):
        invalid = next(e for e in self.full_catalog["errors"] if e["name"] == "InvalidAction")
        self.catalog["errors"] = [json.loads(json.dumps(invalid))]
        self.assertEqual(self.errors(), [])
        self.entry()["examples"][0]["code"] = "def update(state):\n    return 'right'\n"
        self.assertFinds("InvalidAction のはずが エラーなし")

    def test_session_mode_error_wrong_pattern_is_detected(self):
        invalid = next(e for e in self.full_catalog["errors"] if e["name"] == "InvalidAction")
        self.catalog["errors"] = [json.loads(json.dumps(invalid))]
        self.entry()["examples"][0]["pattern"] = "wrong-value"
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


if __name__ == "__main__":
    unittest.main()
