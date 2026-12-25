"""教材データ（content/）の整合性テスト。詳しい検証ツールは段階3で tools/validate に作る。"""

import builtins
import json
import keyword
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONTENT = ROOT / "content"
sys.path.insert(0, str(ROOT / "runners" / "python"))

import runner  # noqa: E402
import worker  # noqa: E402
STATUSES = {"available", "in_development", "planned"}


class CatalogTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((CONTENT / "catalog.json").read_text(encoding="utf-8"))

    def test_ids_are_unique(self):
        for key in ("languages", "genres"):
            ids = [entry["id"] for entry in self.catalog[key]]
            self.assertEqual(len(ids), len(set(ids)), f"{key} の id が重複しています")

    def test_required_fields(self):
        for key in ("languages", "genres"):
            for entry in self.catalog[key]:
                for field in ("id", "name", "description", "status"):
                    self.assertIn(field, entry, f"{key}/{entry.get('id')} に {field} がありません")
                self.assertIn(entry["status"], STATUSES)

    def test_genres_refer_to_existing_languages(self):
        language_ids = {entry["id"] for entry in self.catalog["languages"]}
        for genre in self.catalog["genres"]:
            self.assertTrue(genre["languages"], f"{genre['id']} に言語がありません")
            for language in genre["languages"]:
                self.assertIn(language, language_ids, f"{genre['id']} が知らない言語 {language} を参照しています")

    def test_available_languages_have_editor_config(self):
        for language in self.catalog["languages"]:
            if language["status"] != "planned":
                path = CONTENT / "languages" / language["id"] / "editor.json"
                self.assertTrue(path.is_file(), f"{path} がありません")

    def test_available_languages_have_error_catalog(self):
        for language in self.catalog["languages"]:
            if language["status"] != "planned":
                path = CONTENT / "languages" / language["id"] / "errors.json"
                self.assertTrue(path.is_file(), f"{path} がありません")


class PythonEditorConfigTest(unittest.TestCase):
    """エディタの色分け・補完に使う Python の言葉が、実際の Python と食い違っていないか。"""

    @classmethod
    def setUpClass(cls):
        cls.config = json.loads((CONTENT / "languages" / "python" / "editor.json").read_text(encoding="utf-8"))

    def test_keywords_match_python(self):
        self.assertEqual(sorted(self.config["keywords"]), sorted(keyword.kwlist))

    def test_soft_keywords_match_python(self):
        self.assertEqual(sorted(self.config["soft_keywords"]), sorted(keyword.softkwlist))

    def test_builtins_exist(self):
        for name in self.config["builtins"]:
            self.assertTrue(hasattr(builtins, name), f"{name} は組み込みではありません")
        self.assertEqual(len(self.config["builtins"]), len(set(self.config["builtins"])))

    def test_modules_match_sandbox(self):
        self.assertEqual(sorted(self.config["modules"]), sorted(worker.ALLOWED_MODULES),
                         "補完に出すモジュールと、実際に import できるモジュールが違います")

    def test_delimiters(self):
        self.assertEqual(self.config["comments"], ["#"])
        starts = [region["start"] for region in self.config["strings"]]
        self.assertEqual(sorted(starts), sorted(['"""', "'''", '"', "'"]))

    def test_starter_code_runs(self):
        result = runner.run_code(self.config["starter_code"])
        self.assertTrue(result["ok"], result["error"])
        self.assertEqual(result["stdout"], "Hello, Game Creator!\n")


class PythonErrorCatalogSyncTest(unittest.TestCase):
    """ランナー独自のエラー名と kind が errors.json と一致しているか。"""

    @classmethod
    def setUpClass(cls):
        catalog = json.loads((CONTENT / "languages" / "python" / "errors.json").read_text(encoding="utf-8"))
        cls.entries = {entry["name"]: entry for entry in catalog["errors"]}

    def assertMatchesCatalog(self, error: dict, expected_name: str):
        self.assertIsNotNone(error)
        self.assertEqual(error["name"], expected_name)
        self.assertIn(expected_name, self.entries, f"{expected_name} が errors.json にありません")
        entry = self.entries[expected_name]
        self.assertEqual(entry["kind"], error["kind"])
        self.assertFalse(entry["python_error"])

    def test_runner_custom_errors_are_registered(self):
        self.assertMatchesCatalog(
            runner.run_code("while True:\n    pass\n", timeout=0.2)["error"],
            "Timeout",
        )
        self.assertMatchesCatalog(
            runner.run_code("data = bytearray(1024 * 1024 * 1024)", memory_bytes=128 * 1024 * 1024)["error"],
            "MemoryLimit",
        )
        self.assertMatchesCatalog(
            runner.run_code("while True:\n    print('x' * 1000)\n", timeout=5)["error"],
            "OutputLimit",
        )
        self.assertMatchesCatalog(
            runner.handle_request({"code": "print(1)", "stdin": "x" * (runner.MAX_STDIN_CHARS + 1)})["error"],
            "InputLimit",
        )
        self.assertMatchesCatalog(
            runner.run_code("import os\n")["error"],
            "SandboxError",
        )
        graded = runner.handle_request({"code": "pass\n", "cases": [{"name": "t", "call": "f", "expect": "1"}]})
        self.assertMatchesCatalog(graded["cases"][0]["error"], "MissingFunction")

    def test_session_custom_errors_are_registered(self):
        invalid = runner.run_session_sample("def update(state):\n    return None\n", tick_timeout=1.0)
        self.assertMatchesCatalog(invalid["error"], "InvalidAction")

        tick_to = runner.run_session_sample("def update(state):\n    while True:\n        pass\n", tick_timeout=0.2)
        self.assertMatchesCatalog(tick_to["error"], "Timeout")

        missing = runner.run_session_sample("x = 1\n", tick_timeout=1.0)
        self.assertEqual(missing["error"]["name"], "MissingFunction")
        self.assertEqual(missing["error"]["kind"], "game")
        self.assertIn("MissingFunction", self.entries)

    def test_all_practices_have_unique_ids(self):
        for name, entry in self.entries.items():
            ids = []
            for item in entry.get("practice", []):
                pid = item.get("id", "")
                self.assertTrue(isinstance(pid, str) and pid != "", f"{name} の practice に id がありません")
                ids.append(pid)
            self.assertEqual(len(ids), len(set(ids)), f"{name} の practice.id が重複しています: {ids}")


class CurriculumQuizTest(unittest.TestCase):
    """全レッスンの理解度クイズの構成と安定 id の整合性。"""

    def test_snake_lessons_quiz_structure(self):
        course_dir = CONTENT / "curriculum" / "python" / "snake"
        course = json.loads((course_dir / "course.json").read_text(encoding="utf-8"))
        seen_types = set()
        for unit in course["units"]:
            for lesson_id in unit["lessons"]:
                lesson = json.loads((course_dir / "lessons" / lesson_id / "lesson.json").read_text(encoding="utf-8"))
                quizzes = lesson["quiz"]
                self.assertGreaterEqual(len(quizzes), 3, f"{lesson_id} のクイズが3問未満です")
                ids = [q.get("id") for q in quizzes]
                self.assertTrue(all(isinstance(qid, str) and qid != "" for qid in ids),
                                f"{lesson_id} に id のないクイズがあります")
                self.assertEqual(len(ids), len(set(ids)), f"{lesson_id} のクイズ id が重複しています: {ids}")
                types = {q["type"] for q in quizzes}
                seen_types.update(types)
                self.assertTrue(
                    bool(types & {"predict_output", "reorder"}),
                    f"{lesson_id} に生成系問題（predict_output / reorder）がありません",
                )
                for q in quizzes:
                    if q["type"] == "reorder":
                        self.assertIn(len(q["lines"]), (3, 4, 5),
                                      f"{lesson_id}/{q['id']} の並べ替え行数は 3〜5 行にしてください")
        self.assertEqual(
            seen_types,
            {"predict_output", "choice", "fill_blank", "error_cause", "reorder"},
            f"コース全体で全5形式のクイズを使っていません: {seen_types}",
        )

    def test_snake_u02_data_loops_lessons(self):
        course_dir = CONTENT / "curriculum" / "python" / "snake"
        course = json.loads((course_dir / "course.json").read_text(encoding="utf-8"))
        units = {u["id"]: u for u in course["units"]}
        self.assertIn("u02-data-loops", units)
        expected = ["l06-lists", "l07-for-loop", "l08-while-loop", "l09-dicts"]
        self.assertEqual(units["u02-data-loops"]["lessons"], expected)
        for lesson_id in expected:
            lesson = json.loads((course_dir / "lessons" / lesson_id / "lesson.json").read_text(encoding="utf-8"))
            self.assertEqual(len(lesson["quiz"]), 4, f"{lesson_id} のクイズは4問にしてください")


class GenreConfigTest(unittest.TestCase):
    """ジャンル設定（content/genres/<id>/config.json）とテンプレートの整合性。"""

    def test_snake_genre_config_and_templates(self):
        genre_dir = CONTENT / "genres" / "snake"
        config_path = genre_dir / "config.json"
        self.assertTrue(config_path.is_file(), f"{config_path} がありません")
        config = json.loads(config_path.read_text(encoding="utf-8"))
        self.assertEqual(config["id"], "snake")
        self.assertEqual(config["entry_function"], "update")
        self.assertEqual(config["actions"], ["up", "down", "left", "right"])
        for kind in ("starter", "sample"):
            template_path = genre_dir / config["templates"]["python"][kind]
            self.assertTrue(template_path.is_file(), f"{template_path} がありません")
            code = template_path.read_text(encoding="utf-8")
            result = runner.run_session_sample(code, tick_timeout=1.0)
            self.assertTrue(result["ok"], f"{kind}: {result}")
            self.assertIn(result["action"], config["actions"])


if __name__ == "__main__":
    unittest.main()
