"""教材データ（content/）の整合性テスト。詳しい検証ツールは段階3で tools/validate に作る。"""

import json
import unittest
from pathlib import Path

CONTENT = Path(__file__).resolve().parents[2] / "content"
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


if __name__ == "__main__":
    unittest.main()
