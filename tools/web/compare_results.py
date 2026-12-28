"""パソコン版（record_cases.py）とブラウザ版（run_harness.mjs）の結果を比べる。

かかった時間（elapsed_ms）以外がすべて一致しなければ失敗にする。

    python tools/web/compare_results.py build/web_cases.json build/web_results.json
"""

import json
import sys
from pathlib import Path

IGNORED_KEYS = {"elapsed_ms"}


def normalize(value):
    if isinstance(value, dict):
        return {k: normalize(v) for k, v in value.items() if k not in IGNORED_KEYS}
    if isinstance(value, list):
        return [normalize(v) for v in value]
    return value


def first_difference(expect, actual, path="結果"):
    if type(expect) is not type(actual):
        return f"{path}: パソコン版 {expect!r} / ブラウザ版 {actual!r}"
    if isinstance(expect, dict):
        for key in sorted(set(expect) | set(actual)):
            if key not in expect or key not in actual:
                return f"{path}.{key}: 片方にしかありません"
            diff = first_difference(expect[key], actual[key], f"{path}.{key}")
            if diff:
                return diff
        return None
    if isinstance(expect, list):
        if len(expect) != len(actual):
            return f"{path}: 長さが違います（パソコン版 {len(expect)} / ブラウザ版 {len(actual)}）"
        for i, (e, a) in enumerate(zip(expect, actual)):
            diff = first_difference(e, a, f"{path}[{i}]")
            if diff:
                return diff
        return None
    if expect != actual:
        return f"{path}: パソコン版 {expect!r} / ブラウザ版 {actual!r}"
    return None


def describe(case) -> str:
    args = case["args"]
    code = args.get("source") or args.get("code") or (args.get("request") or {}).get("code") or ""
    if case["kind"] == "session_script":
        code = next((op[1] for op in args["ops"] if op[0] == "start"), "")
    first = next((line for line in str(code).splitlines() if line.strip()), "")
    return f"#{case['id']} {case['kind']}（{first[:60]}）"


def main(argv=None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    sys.stdout.reconfigure(encoding="utf-8")
    recorded = json.loads(Path(argv[0]).read_text(encoding="utf-8"))
    ran = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
    print(f"パソコン版: {recorded['python'].split()[0]} / ブラウザ版: {ran['info']['python'].split()[0]}")
    by_id = {r["id"]: r for r in ran["results"]}
    problems = []
    slow = sorted(ran["results"], key=lambda r: -r["ms"])[:5]
    for case in recorded["cases"]:
        result = by_id.get(case["id"])
        if result is None:
            problems.append(f"{describe(case)}: ブラウザ版で動かしていません")
        elif result["failure"]:
            problems.append(f"{describe(case)}: ブラウザ版で失敗しました: {result['failure']}")
        else:
            diff = first_difference(normalize(case["expect"]), normalize(result["actual"]))
            if diff:
                problems.append(f"{describe(case)}: {diff}")
    print("時間のかかった実行: " + ", ".join(f"#{r['id']} {r['ms']} ms" for r in slow))
    for problem in problems:
        print("不一致  " + problem)
    if problems:
        print(f"比較失敗：{len(recorded['cases'])} 件中 {len(problems)} 件がパソコン版と違います")
        return 1
    print(f"比較成功：{len(recorded['cases'])} 件すべてパソコン版と同じ結果です")
    return 0


if __name__ == "__main__":
    sys.exit(main())
