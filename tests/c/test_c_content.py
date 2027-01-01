"""C のエディタの設定とエラー解説が、本物のコンパイラとランナーに合っているか。

解説の例と類似問題は tools/validate/validate_content.py --language c が1つずつ動かして確かめる。
"""

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "c"))

import runner  # noqa: E402

core = runner.core
CONFIG = json.loads((ROOT / "content/languages/c/editor.json").read_text(encoding="utf-8"))
ERRORS = json.loads((ROOT / "content/languages/c/errors.json").read_text(encoding="utf-8"))["errors"]
# C17（ISO/IEC 9899:2018 6.4.1）のキーワード
KEYWORDS = """auto break case char const continue default do double else enum extern float for goto if inline int long register
restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Alignas _Alignof _Atomic _Bool
_Complex _Generic _Imaginary _Noreturn _Static_assert _Thread_local""".split()
TYPES = {"bool", "size_t"} | {f"{sign}int{bits}_t" for sign in ("", "u") for bits in (8, 16, 32, 64)}
# めったに起きず、短い例で確かめられないもの。画面では「解説はまだありません」と読み方の案内を出す
WITHOUT_ENTRY = {"PointerOverflow", "BadArraySize", "InvalidValue", "BadFunctionCall", "BadBuiltinCall", "Unreachable", "BadConversion",
                 "InfiniteRecursion"}


class EditorConfigTest(unittest.TestCase):
    def test_keywords_are_c17(self):
        self.assertEqual(sorted(CONFIG["keywords"]), sorted(KEYWORDS))

    def test_words_exist_in_the_headers(self):
        """補完に出す名前が全部、補完に出すヘッダーの中にある。"""
        names = CONFIG["builtins"]
        self.assertEqual(len(names), len(set(names)))
        lines = [f"#include <{name}>" for name in CONFIG["modules"]] + ["int main(void) {"]
        for name in names:
            if name in TYPES:
                lines.append(f"    (void)sizeof({name});")
            elif name == "assert":
                lines.append("    assert(1);")
            else:
                lines.append(f"    (void)({name});")
        result = runner.handle_request({"code": "\n".join([*lines, "    return 0;", "}", ""]), "mode": "compile"})
        self.assertIsNone(result["error"])

    def test_starter_code_runs(self):
        result = runner.handle_request({"code": CONFIG["starter_code"]})
        self.assertEqual((result["error"], result["stdout"], result["warnings"]), (None, "Hello, Game Creator!\n", []))


class ErrorCatalogTest(unittest.TestCase):
    def test_every_error_name_has_an_entry(self):
        names = {name for name, _ in core._UNDEFINED.values()} | {name for _, name, _ in core._TRAPS.values()}
        names |= set(core._WARNING_NAMES.values()) | {name for _, name in core._ERROR_NAMES}
        names |= {"CompileError", "CompilerWarning", "UndefinedSymbol", "DuplicateSymbol", "MemoryLeak", "Timeout", "CompileLimit",
                  "ForbiddenFeature", "InputLimit"}
        entries = {entry["name"] for entry in ERRORS}
        self.assertEqual(names - entries, WITHOUT_ENTRY)
        self.assertEqual(entries - names, set(), "ランナーが出さない名前の解説があります")


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    unittest.main()
