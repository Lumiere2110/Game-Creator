"""課題の採点。

プレイヤーのコードをテストケースごとに1回ずつ実行し、結果を比べる。
Godot（RunnerClient）も教材の検証ツール（tools/validate）もこの処理を使う。
そのため「検証ツールで確かめた採点」と「プレイヤーが受ける採点」は同じものになる。

テストケースは2種類：

    出力を比べる：{"name": "...", "stdin": "20\\n15\\n", "stdout": "マスの数: 300\\n"}
    関数を呼ぶ  ：{"name": "...", "call": "next_position", "args": "5, 5, 'up'", "expect": "(5, 4)"}

- 採点では input() のメッセージと入力した文字は出力に含めない。
- 出力は、各行の末尾の空白と、最後の空行を無視して比べる。
- 関数の結果は、タプル・リスト・辞書・集合の中身も含めて再帰的に型が同じで値が一致すれば合格（3 と 3.0、(1, 2) と [1, 2]、(3, 4) と (3.0, 4.0) や (True, 4) は別物）。
- "hidden": true のケースは、期待した値をプレイヤーに見せない。
"""

import ast

CASE_KEYS = {"name", "stdin", "stdout", "call", "args", "expect", "hidden"}


def normalize_output(text: str) -> str:
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").split("\n")]
    while lines and lines[-1] == "":
        lines.pop()
    return "\n".join(lines)


def _is_literal(text: object) -> bool:
    if not isinstance(text, str):
        return False
    try:
        ast.literal_eval(text)
        return True
    except (ValueError, SyntaxError, TypeError, MemoryError, RecursionError):
        return False


def check_cases(cases: object) -> list:
    """テストケースの書き方の誤りを返す（なければ空）。"""
    if not isinstance(cases, list) or not cases:
        return ["cases は1つ以上のテストケースのリストにしてください"]
    problems = []
    names = set()
    for i, case in enumerate(cases):
        where = f"{i + 1} 番目のテスト"
        if not isinstance(case, dict):
            problems.append(f"{where} が辞書ではありません")
            continue
        unknown = set(case) - CASE_KEYS
        if unknown:
            problems.append(f"{where} に知らない項目があります: {sorted(unknown)}")
        name = case.get("name")
        if not isinstance(name, str) or not name:
            problems.append(f"{where} に name がありません")
        elif name in names:
            problems.append(f"テスト名「{name}」が重複しています")
        names.add(name)
        if not isinstance(case.get("stdin", ""), str):
            problems.append(f"{where} の stdin が文字列ではありません")
        has_stdout, has_call = "stdout" in case, "call" in case
        if has_stdout == has_call:
            problems.append(f"{where} は stdout か call のどちらか一方を書いてください")
        if has_stdout and not isinstance(case["stdout"], str):
            problems.append(f"{where} の stdout が文字列ではありません")
        if has_call:
            if not isinstance(case["call"], str) or not case["call"].isidentifier():
                problems.append(f"{where} の call が関数名になっていません")
            args = case.get("args", "")
            if not isinstance(args, str) or (args.strip() and not _is_literal(f"({args},)")):
                problems.append(f"{where} の args を Python の値として読めません")
            if not _is_literal(case.get("expect")):
                problems.append(f"{where} の expect を Python の値として読めません")
    return problems


def grade(code: str, cases: list, timeout: float, run_code) -> dict:
    """run_code は runner.run_code（循環 import を避けるため引数で受け取る）。"""
    results = []
    for case in cases:
        is_call = "call" in case
        checks = [{k: case[k] for k in ("call", "args", "expect") if k in case}] if is_call else None
        run = run_code(code, timeout, stdin=case.get("stdin", ""), checks=checks, grading=True)
        hidden = bool(case.get("hidden", False))
        entry = {
            "name": case["name"],
            "hidden": hidden,
            "kind": "call" if is_call else "stdout",
            "passed": False,
            "expected": None if hidden else (case["expect"] if is_call else case["stdout"]),
            "actual": None,
            "stdout": run.get("stdout", ""),
            "error": run.get("error"),
        }
        if is_call:
            entry["call"] = f"{case['call']}({case.get('args', '')})"
        if entry["error"] is None:
            if is_call:
                check = (run.get("checks") or [{}])[0]
                entry["actual"] = check.get("actual")
                entry["error"] = check.get("error")
                entry["stdout"] += check.get("stdout", "")  # 関数の中で print したもの
                entry["passed"] = bool(check.get("passed")) and entry["error"] is None
            else:
                entry["actual"] = run.get("stdout", "")
                entry["passed"] = normalize_output(entry["actual"]) == normalize_output(case["stdout"])
        results.append(entry)
    return {
        "protocol": 1,
        "mode": "grade",
        "ok": True,
        "passed": all(entry["passed"] for entry in results),
        "passed_count": sum(entry["passed"] for entry in results),
        "total": len(results),
        "cases": results,
        "error": None,
    }
