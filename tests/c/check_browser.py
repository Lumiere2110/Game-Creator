"""ブラウザー版（tests/web/c_runner.mjs）の C の結果を確かめる。

    python tests/c/check_browser.py requests <依頼を書く JSON>
    python tests/c/check_browser.py compare <ブラウザー版の結果> <Windows・Linux 版の結果>
"""

import json
import sys
from pathlib import Path

import programs

GRADE = {
    "grade_harness": ({"code": programs.HEAD + "int add(int a, int b) { printf(\"debug\"); return a + b; }\nint main(void) { return 0; }\n", "cases": [
        {"name": "a", "harness": '#include "gc_test.h"\nint add(int a, int b);\nvoid gc_test(void) { gc_result("%d", add(2, 3)); }\n', "result": "5"},
        {"name": "b", "harness": '#include "gc_test.h"\nint add(int a, int b);\nvoid gc_test(void) { gc_result("%d", add(2, 4)); }\n', "result": "5"}]}, [True, False]),
    "grade_stdout": ({"code": programs.PROGRAMS["stdin"][0], "cases": [{"name": str(n), "stdin": f"{n}\n", "stdout": f"{n * 2}\n"} for n in range(5)]}, [True] * 5),
    "grade_loop": ({"code": programs.PROGRAMS["loop"][0], "timeout": 0.3, "cases": [{"name": "a", "stdout": ""}, {"name": "b", "stdout": ""}]}, [False, False]),
}


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    mode, first, *rest = sys.argv[1:]
    if mode == "requests":
        asked = {name: {"code": code, "stdin": want.get("stdin", ""), "timeout": want.get("time", 5)} for name, (code, want) in programs.PROGRAMS.items()}
        Path(first).write_text(json.dumps({**asked, **{name: request for name, (request, _) in GRADE.items()}}), encoding="utf-8")
        return 0
    browser, native = (json.loads(Path(path).read_text(encoding="utf-8")) for path in (first, rest[0]))
    problems = []
    for name in programs.PROGRAMS:
        problems += programs.differences(name, browser[name])
        if browser[name] != native[name]:
            problems.append(f"{name}: Windows・Linux 版と違う\n    ブラウザー {str(browser[name])[:600]}\n    パソコン   {str(native[name])[:600]}")
    for name, (_, passed) in GRADE.items():
        if [one["passed"] for one in browser[name].get("cases", [])] != passed:
            problems.append(f"{name}: {str(browser[name])[:600]}")
    print("\n".join(problems))
    print(f"{len(programs.PROGRAMS) + len(GRADE)} 件中、違い {len(problems)} 件")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
