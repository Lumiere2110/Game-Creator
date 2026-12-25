"""CI でテストを2つに分けて同時に動かすための入口。

使い方：python tests/python/run_part.py content|rest

content は教材全体を動かす遅いテスト、rest はそれ以外のすべて。
新しいテストファイルは自動で rest に入るので、どちらにも入らないテストはできない。
手元でまとめて動かすときは、これまでどおり python -m unittest discover -s tests/python -v。
"""

import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SLOW_MODULES = {"test_validate", "test_content"}


def main() -> int:
    # Windows の CI では標準出力が UTF-8 とは限らず、日本語の表示で止まることがある
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    if len(sys.argv) != 2 or sys.argv[1] not in ("content", "rest"):
        print(__doc__)
        return 2
    sys.path.insert(0, str(HERE))
    modules = sorted(path.stem for path in HERE.glob("test_*.py"))
    missing = SLOW_MODULES - set(modules)
    if missing:
        print(f"テストファイルが見つかりません: {sorted(missing)}")
        return 2
    chosen = [name for name in modules if (name in SLOW_MODULES) == (sys.argv[1] == "content")]
    print("動かすテスト:", ", ".join(chosen))
    suite = unittest.defaultTestLoader.loadTestsFromNames(chosen)
    return 0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
