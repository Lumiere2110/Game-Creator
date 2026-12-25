"""ウェブ教材の検証（tools/validate/web_content.py）が、わざと壊した教材の誤りを見つけられるか。"""

import copy
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "validate"))

import validate_content  # noqa: E402

LESSON = ROOT / "content" / "curriculum" / "web" / "website" / "lessons" / "w01-html-basics"
JS_ITEM = {"id": "q", "type": "predict_output", "question": "?", "code_lang": "js", "code": "console.log(1 + 1);\n",
           "answer": "2\n", "explanation": "x"}
CSS_CHOICE = {"id": "c", "type": "choice", "question": "?", "code_lang": "css", "code": ".a { color: red; }\np { color: blue; }\n",
              "files": {"index.html": '<link rel="stylesheet" href="style.css"><p class="a">x</p>'}, "choices": ["赤", "青"], "answer": 0,
              "choice_checks": [{"select": "p", "style": {"color": "red"}}, {"select": "p", "style": {"color": "blue"}}], "explanation": "x"}


class WebLessonTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name) / LESSON.name
        shutil.copytree(LESSON, self.dir)
        self.lesson = json.loads((self.dir / "lesson.json").read_text(encoding="utf-8"))

    def errors(self) -> list:
        (self.dir / "lesson.json").write_text(json.dumps(self.lesson, ensure_ascii=False), encoding="utf-8")
        report = validate_content.Report()
        validate_content.check_lesson(self.dir, LESSON.name, report, "w")
        return report.errors

    def assertFinds(self, fragment: str):
        errors = self.errors()
        self.assertTrue(any(fragment in one for one in errors), f"「{fragment}」が見つかりません: {errors}")

    def test_unbroken_is_valid(self):
        self.assertEqual(self.errors(), [])

    def test_solution_must_pass(self):
        shutil.copy2(self.dir / "wrong_no_lang" / "index.html", self.dir / "solution" / "index.html")
        self.assertFinds("に通りません")

    def test_starter_must_not_pass(self):
        shutil.copy2(self.dir / "solution" / "index.html", self.dir / "starter" / "index.html")
        self.assertFinds("何も書かなくても全テストに通ってしまいます")

    def test_wrong_solution_must_fail_exactly_as_written(self):
        self.lesson["task"]["wrong_solutions"][0]["fails"] = ["文書宣言がある"]
        self.assertFinds("落ちるテストが違います")

    def test_external_url_and_unlisted_file(self):
        (self.dir / "starter" / "index.html").write_text('<img src="https://example.com/a.png" alt="">', encoding="utf-8")
        (self.dir / "solution" / "extra.css").write_text("", encoding="utf-8")
        errors = self.errors()
        self.assertTrue(any("外のサーバーの URL" in one for one in errors), errors)
        self.assertTrue(any("files に書いてありません" in one for one in errors), errors)

    def test_section_error_is_really_run(self):
        section = next(one for one in self.lesson["sections"] if "error" in one)
        section["error_line"] = 2
        self.assertFinds("エラーの行が違います")
        section["error"] = "HtmlDuplicateId"
        self.assertFinds("のはずが HtmlUnclosedTag")


class WebQuizTest(unittest.TestCase):
    def errors(self, item: dict, **changes) -> list:
        report = validate_content.Report()
        validate_content.check_quiz({**copy.deepcopy(item), **changes}, report, "q")
        return report.errors

    def test_predict_output(self):
        self.assertEqual(self.errors(JS_ITEM), [])
        self.assertIn("答えが違います", self.errors(JS_ITEM, answer="3\n")[0])
        self.assertIn("code_lang は", self.errors(JS_ITEM, code_lang="py")[0])

    def test_choice_checks(self):
        self.assertEqual(self.errors(CSS_CHOICE), [])
        self.assertEqual(len(self.errors(CSS_CHOICE, answer=1)), 2)
        self.assertIn("同じ数", self.errors(CSS_CHOICE, choice_checks=[])[0])


if __name__ == "__main__":
    unittest.main()
