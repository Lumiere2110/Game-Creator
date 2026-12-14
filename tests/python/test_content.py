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


if __name__ == "__main__":
    unittest.main()
