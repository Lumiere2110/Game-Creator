"""教材の検証ツールが、言語ごとに正しいランナーを使うことのテスト。C は偽のランナーで確かめる。"""

import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "validate"))

import validate_content as vc  # noqa: E402

CATALOG = {
    "languages": [{"id": "c", "name": "C言語", "runner": "c", "status": "planned"}],
    "genres": [{"id": "snake", "languages": ["c"], "status": "in_development"}],
}
TASK = {"prompt": "数を出そう", "starter": "starter.c", "solution": "solution.c", "tests": [{"name": "出力", "stdout": "1\n"}],
        "wrong_solutions": [{"file": "wrong.c", "why": "数が違う", "fails": ["出力"]}]}
LESSON = {
    "id": "c01", "title": "はじめ", "concepts": ["print"], "review": {"status": "unreviewed"},
    "sections": [{"type": "text", "body": "説明"}, {"type": "code", "code": "OUT 5", "output": "5\n"}],
    "task": TASK,
    "quiz": [{"id": "q1", "type": "reorder", "question": "並べよう", "lines": ["A", "B", "C"], "expect_output": "abc\n", "explanation": "順番"}],
}


class FakeC:
    """「OUT 5」なら 5 を出し、BAD を含むとコンパイルエラー、WARN を含むと2行目の警告を返す、偽の C ランナー。"""

    def __init__(self) -> None:
        self.requests: list = []

    def handle_request(self, request: dict) -> dict:
        self.requests.append(request)
        code = request["code"]
        error = {"kind": "compile", "name": "CompileError", "message": "だめ", "line": 1} if "BAD" in code else None
        stdout = {"A\nB\nC\n": "abc\n"}.get(code, code.partition("OUT ")[2].split(" ")[0].strip() + "\n")
        warnings = [{"kind": "warning", "name": "UnusedVariable", "message": "unused 'x'", "line": 2}] if "WARN" in code else []
        if "cases" in request:
            cases = [{"name": one["name"], "passed": not error and one["stdout"] == stdout, "error": error, "actual": stdout}
                     for one in request["cases"]]
            return {"ok": True, "passed": all(one["passed"] for one in cases), "cases": cases, "error": None, "warnings": warnings}
        return {"ok": not error, "stdout": stdout, "error": error, "warnings": warnings}


def make_content(folder: str, lesson: dict, catalog: dict = CATALOG, files: dict | None = None) -> Path:
    content = Path(folder) / "content"
    lesson_dir = content / "curriculum/c/snake/lessons/c01"
    lesson_dir.mkdir(parents=True)
    course = {"version": 1, "language": "c", "genre": "snake", "title": "t", "c_standard": "c17",
              "units": [{"id": "u", "title": "t", "lessons": ["c01"]}]}
    texts = {"starter.c": "OUT 0", "solution.c": "OUT 1", "wrong.c": "OUT 2", **(files or {})}
    for path, data in ((content / "catalog.json", catalog), (lesson_dir.parents[1] / "course.json", course),
                       (lesson_dir / "lesson.json", lesson)):
        path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    for name, text in texts.items():
        (lesson_dir / name).write_text(text, encoding="utf-8")
    return content


class CCourseTest(unittest.TestCase):
    def validate(self, lesson: dict = LESSON, fake: FakeC | None = None, skip: bool = False, **content) -> vc.Report:
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(vc, "_load_c_runner", lambda: fake):
            return vc.validate(make_content(tmp, lesson, **content), skip_planned=skip)

    def assertFinds(self, report: vc.Report, text: str) -> None:
        self.assertTrue(any(text in one for one in report.errors), report.errors)

    def test_warnings_in_lessons(self):
        def with_section(section: dict, **files):
            return self.validate({**LESSON, "sections": [{"type": "code", **section}]}, FakeC(), files=files)

        code = {"code": "OUT 5 WARN"}
        self.assertFinds(with_section({**code, "output": "5\n"}), "警告 UnusedVariable")
        self.assertEqual(with_section({**code, "warning": "UnusedVariable", "warning_line": 2}).errors, [])
        self.assertFinds(with_section({**code, "warning": "UnusedVariable", "warning_line": 3}), "警告 UnusedVariable（3 行目）のはず")
        self.assertFinds(with_section({"code": "OUT 5", "warning": "UnusedVariable", "warning_line": 2}), "警告なし")
        self.assertFinds(with_section({**code, "output": "5\n", "warning": "UnusedVariable"}), "どれか1つ")
        self.assertFinds(self.validate({**LESSON, "sections": [LESSON["sections"][0]], "task": TASK}, FakeC(),
                                       files={"solution.c": "OUT 1 WARN"}), "警告 UnusedVariable")

    def test_missing_c_runner_is_an_error(self):
        report = self.validate()
        self.assertFinds(report, vc.C_RUNNER_MISSING_MESSAGE)
        self.assertEqual(report.verified, 0)

    def test_every_part_goes_to_the_c_runner(self):
        fake = FakeC()
        with mock.patch.object(vc.runner, "run_code", side_effect=AssertionError("Python で動かした")):
            report = self.validate(fake=fake)
        self.assertEqual(report.errors, [])
        sent = [(one["code"], one.get("mode"), "cases" in one) for one in fake.requests]
        for expected in (("OUT 5", None, False), ("OUT 1", None, True), ("OUT 0", "compile", False),
                         ("OUT 0", None, True), ("OUT 2", None, True), ("A\nB\nC\n", None, False),
                         ("C\nB\nA\n", "compile", False)):
            self.assertIn(expected, sent)

    def test_wrong_c_content_is_found(self):
        self.assertFinds(self.validate(fake=FakeC(), files={"solution.c": "OUT 3"}), "正解コード")
        self.assertFinds(self.validate(fake=FakeC(), files={"starter.c": "BAD"}), "構文エラーがあります")
        self.assertFinds(self.validate(fake=FakeC(), files={"starter.c": "OUT 1"}), "何も書かなくても")

    def test_basic_task(self):
        good = {**LESSON, "basic_task": {**TASK, "prompt": "基本"}}
        self.assertEqual(self.validate(good, FakeC()).errors, [])
        self.assertFinds(self.validate({**LESSON, "basic_task": {**TASK, "solution": "wrong.c"}}, FakeC()), "基本課題 正解コード")
        self.assertFinds(self.validate({**LESSON, "basic_task": "文"}, FakeC()), "基本課題")

    def test_skip_planned_only_skips_planned_languages(self):
        report = self.validate(skip=True)
        self.assertEqual((report.errors, report.skipped_languages), ([], ["c"]))
        opened = {**CATALOG, "languages": [{**CATALOG["languages"][0], "status": "in_development"}]}
        report = self.validate(skip=True, catalog=opened)
        self.assertFinds(report, vc.C_RUNNER_MISSING_MESSAGE)
        self.assertEqual(report.skipped_languages, [])

    def test_skipped_language_is_printed(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = io.TextIOWrapper(io.BytesIO(), encoding="utf-8")
            with mock.patch.object(sys, "stdout", out):
                vc.main(["--skip-planned", "--content", str(make_content(tmp, LESSON))])
            out.seek(0)
            self.assertIn("準備中のため飛ばした言語: c", out.read())

    def test_unknown_runner(self):
        broken = {**CATALOG, "languages": [{**CATALOG["languages"][0], "runner": "../c"}]}
        self.assertFinds(self.validate(catalog=broken), "runner")


class CatalogRulesTest(unittest.TestCase):
    def errors(self, **language) -> list:
        report = vc.Report()
        vc.check_catalog({"languages": [{"id": "c", "runner": "c", **language}]}, report)
        return report.errors

    def test_platforms(self):
        self.assertEqual(self.errors(), [])
        self.assertEqual(self.errors(platforms=["windows", "browser"]), [])
        for bad in ([], ["mac"], ["windows", "windows"], "windows", [1]):
            self.assertEqual(len(self.errors(platforms=bad)), 1, bad)


class WarningExampleTest(unittest.TestCase):
    ENTRY = {"name": "UnusedVariable", "kind": "warning", "python_error": True, "title": "t", "meaning": "m", "concepts": ["c"],
             "hints": ["a", "b"], "cause": "c", "fix": "f", "patterns": [{"id": "unused", "match": "unused '(?P<name>\\w+)'", "cause": "c", "fix": "f"}],
             "examples": [{"code": "WARN", "line": 2, "pattern": "unused"}],
             "practice": [{"id": "p1", "code": "WARN OUT 1", "fix_line": 1, "choices": ["OUT 1", "OUT 2", "WARN OUT 1"], "answer": 0,
                           "expect_output": "1\n", "explanation": "e"}]}

    def errors(self, **changes) -> list:
        report = vc.Report()
        with mock.patch.object(vc, "_load_c_runner", lambda fake=FakeC(): fake):
            vc.check_error_entry({**self.ENTRY, **changes}, report, "x", runner_name="c")
        return report.errors

    def test_warning_is_checked_in_warnings(self):
        self.assertEqual(self.errors(), [])
        self.assertTrue(self.errors(examples=[{"code": "OUT 1", "line": 2, "pattern": "unused"}]))
        self.assertTrue(self.errors(examples=[{"code": "WARN", "line": 3, "pattern": "unused"}]))
        self.assertTrue(self.errors(kind="environment"))


class DefaultRunnerTest(unittest.TestCase):
    def test_python_and_web_stay_the_default(self):
        self.assertEqual(vc.run_item("print(1)", {})["stdout"], "1\n")
        self.assertEqual(vc._infer_runner_name({"code_lang": "js"}), "web")
        catalog = json.loads((ROOT / "content/catalog.json").read_text(encoding="utf-8"))
        self.assertEqual([vc.resolve_runner(one, catalog) for one in ("python", "web", "c")], ["python", "web", "c"])


if __name__ == "__main__":
    unittest.main()
