"""CI で、教材の検証ツールを動かした後に残りのテストをすべて動かすための入口。

使い方：python tests/python/run_part.py after-validate

教材全体の検証（test_validate の RealContentTest）は validate_content.py を直接動かすのと同じ内容で、
何分もかかる。CI では直前に validate_content.py を動かすので、ここではそれだけを除く。
新しいテストは自動で入る。手元でまとめて動かすときは python -m unittest discover -s tests/python -v。
"""

import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
DONE_BY_VALIDATOR = "test_validate.RealContentTest.test_real_content_is_valid"


def flatten(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from flatten(item)
        else:
            yield item


def main() -> int:
    # Windows の CI では標準出力が UTF-8 とは限らず、日本語の表示で止まることがある
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    if sys.argv[1:] != ["after-validate"]:
        print(__doc__)
        return 2
    found = list(flatten(unittest.defaultTestLoader.discover(str(HERE))))
    chosen = [test for test in found if test.id() != DONE_BY_VALIDATOR]
    # 名前が変わるなどして、除くはずの1件が見つからないときは止める
    if len(found) - len(chosen) != 1:
        print(f"除くテストが1件に決まりません: {DONE_BY_VALIDATOR}")
        return 2
    print(f"見つけた {len(found)} 件のうち {len(chosen)} 件を動かします（残り1件は validate_content.py で確認）")
    suite = unittest.TestSuite(chosen)
    return 0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
