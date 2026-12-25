"""教材の検証ツール。

    python tools/validate/validate_content.py            # content/ を検証する
    python tools/validate/validate_content.py --content 別のフォルダ

教材に書いたことを、実際にコードを動かして確かめる。採点はゲームと同じランナー（runners/python）で行う。

- 解説のコード例：書いてある出力・エラー名・行番号が、実際に動かした結果と一致する
- 課題：正解コードが全テストに通る／最初のコードは通らない／
         わざと間違えたコードは、書いてあるとおりのテストで落ちる
- 理解度クイズ：出力予想の答えが実際の出力と一致する。選択問題は verify_code があれば答えを確かめる
- エラー解説（content/languages/<言語>/errors.json）：例のコードを動かすと、書いてあるエラー名・行になり、
  書いてあるパターン（メッセージの正規表現）に当たる。類似問題は、正解の選択肢だけで直る
- 書き方：必要な項目がある、id が重複しない、知らない項目がない

人の目での確認（review.status）がまだのレッスンは、エラーではなく一覧として報告する。
問題が1つでもあれば終了コード 1 で終わる（CI で使う）。
"""

import argparse
import itertools
import json
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import grader  # noqa: E402
import runner  # noqa: E402
import scout_sim  # noqa: E402
import snake_sim  # noqa: E402

EXAMPLE_TIMEOUT = 5
REORDER_PERM_TIMEOUT = 2
LESSON_REQUIRED_KEYS = {"id", "title", "concepts", "review", "sections", "task", "quiz"}
LESSON_KEYS = LESSON_REQUIRED_KEYS | {"game_mode"}
TEXT_SECTION_KEYS = {"type", "body"}
CODE_SECTION_KEYS = {"type", "code", "stdin", "output", "error", "error_line"}
TASK_KEYS = {"prompt", "starter", "solution", "tests", "wrong_solutions"}
QUIZ_PREDICT_KEYS = {"id", "type", "question", "code", "stdin", "answer", "explanation"}
QUIZ_CHOICE_KEYS = {"id", "type", "question", "code", "stdin", "choices", "answer", "verify_code", "explanation"}
QUIZ_FILL_BLANK_KEYS = {"id", "type", "question", "code", "blank", "stdin", "choices", "answer",
                        "expect_output", "check", "explanation"}
QUIZ_ERROR_CAUSE_KEYS = {"id", "type", "question", "code", "stdin", "expected_error", "expected_line",
                         "show_error_name", "choices", "answer", "verify_fix", "expect_output",
                         "check", "explanation"}
QUIZ_REORDER_KEYS = {"id", "type", "question", "lines", "prefix", "suffix", "initial_order",
                     "stdin", "expect_output", "check", "explanation"}
QUIZ_TYPES = ("predict_output", "choice", "fill_blank", "error_cause", "reorder")
REVIEW_STATUSES = {"unreviewed", "reviewed"}
ERROR_KEYS = {"name", "kind", "python_error", "title", "meaning", "concepts", "hints", "cause", "fix",
              "patterns", "examples", "practice"}
ERROR_KINDS = {"syntax", "runtime", "limit", "sandbox", "grading", "game"}
PATTERN_KEYS = {"id", "match", "cause", "fix", "hints"}
EXAMPLE_KEYS = {"code", "line", "pattern", "stdin", "timeout", "mode", "kind", "entry",
                "init_timeout", "tick_timeout", "session_timeout"}
PRACTICE_KEYS = {"id", "code", "fix_line", "choices", "answer", "expect_output", "explanation",
                 "error_line", "stdin", "timeout", "check"}
MAX_LESSON_WORKERS = 3
MIN_PARALLEL_LESSONS = 6
ID_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*$")
GENRE_CONFIG_KEYS = {"version", "id", "entry_function", "actions", "board", "rules", "timing",
                     "default_seed", "templates"}
GENRE_BOARD_KEYS = {"width", "height", "initial_head", "initial_direction", "initial_length"}
GENRE_RULES_KEYS = {"allow_reverse", "points_per_target", "max_ticks"}
GENRE_TIMING_KEYS = {"default_tick_ms", "min_tick_ms", "max_tick_ms", "init_timeout_sec",
                     "tick_timeout_sec", "session_timeout_sec", "cpu_limit_sec", "memory_limit_mb"}
GENRE_SAMPLE_TICKS = 30
PLACEHOLDER = re.compile(r"\{(\w+)\}")


class Report:
    def __init__(self) -> None:
        self.errors: list = []
        self.warnings: list = []
        self.unreviewed: list = []
        self.verified = 0  # 実際に動かして確かめた数

    def error(self, where: str, message: str) -> None:
        self.errors.append(f"{where}: {message}")

    def warn(self, where: str, message: str) -> None:
        self.warnings.append(f"{where}: {message}")


def load_json(path: Path, report: Report, where: str):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        report.error(where, f"{path.name} がありません")
    except (json.JSONDecodeError, UnicodeDecodeError) as exc:
        report.error(where, f"{path.name} を読めません: {exc}")
    return None


def require(data: dict, keys: list, report: Report, where: str) -> bool:
    missing = [key for key in keys if key not in data]
    if missing:
        report.error(where, f"必要な項目がありません: {', '.join(missing)}")
    return not missing


def warn_unknown(data: dict, allowed: set, report: Report, where: str) -> None:
    unknown = sorted(set(data) - allowed)
    if unknown:
        report.error(where, f"知らない項目があります（書き間違い？）: {', '.join(unknown)}")


def is_text(value) -> bool:
    return isinstance(value, str) and value.strip() != ""


def is_int(value) -> bool:
    return not isinstance(value, bool) and isinstance(value, int)


def is_number(value) -> bool:
    return not isinstance(value, bool) and isinstance(value, (int, float))


def is_valid_id(value) -> bool:
    return isinstance(value, str) and bool(ID_PATTERN.match(value))


# --- 解説のコード例 -----------------------------------------------------------

def check_section(section: dict, report: Report, where: str) -> None:
    if not isinstance(section, dict):
        report.error(where, "辞書ではありません")
        return
    kind = section.get("type")
    if kind == "text":
        warn_unknown(section, TEXT_SECTION_KEYS, report, where)
        if not is_text(section.get("body")):
            report.error(where, "text には body（文章）が必要です")
        return
    if kind != "code":
        report.error(where, f"type は text か code にしてください（{kind!r}）")
        return
    warn_unknown(section, CODE_SECTION_KEYS, report, where)
    if not is_text(section.get("code")):
        report.error(where, "code がありません")
        return
    if ("output" in section) == ("error" in section):
        report.error(where, "コード例には output か error のどちらか一方を書いてください")
        return
    result = runner.run_code(section["code"], EXAMPLE_TIMEOUT, stdin=section.get("stdin", ""))
    report.verified += 1
    actual_error = (result.get("error") or {}).get("name")
    if "output" in section:
        if actual_error:
            report.error(where, f"出力 {section['output']!r} のはずが {actual_error} になりました: "
                                f"{result['error'].get('message')}")
        elif result["stdout"] != section["output"]:
            report.error(where, f"出力が違います。書いてある出力 {section['output']!r} / 実際 {result['stdout']!r}")
        return
    if actual_error != section["error"]:
        report.error(where, f"エラー {section['error']} のはずが {actual_error or 'エラーなし'} になりました")
    elif "error_line" in section and result["error"].get("line") != section["error_line"]:
        report.error(where, f"エラーの行が違います。書いてある行 {section['error_line']} / "
                            f"実際 {result['error'].get('line')}")


# --- 課題 -----------------------------------------------------------------------

def read_code(lesson_dir: Path, name, report: Report, where: str):
    if not is_text(name):
        report.error(where, "ファイル名がありません")
        return None
    # ゲーム（ContentDB）はフォルダ区切りを含む名前を読まないので、ここでもそろえる
    if name in (".", "..") or any(c in name for c in "/\\:"):
        report.error(where, f"{name}: ファイル名だけを書いてください（レッスンのフォルダの直下に置きます）")
        return None
    path = lesson_dir / name
    if not path.is_file():
        report.error(where, f"{name} がありません（レッスンのフォルダの直下に置いてください）")
        return None
    return path.read_text(encoding="utf-8")


def failed_names(result: dict) -> set:
    return {case["name"] for case in result["cases"] if not case["passed"]}


def check_task(task: dict, lesson_dir: Path, report: Report, where: str) -> None:
    if not isinstance(task, dict):
        report.error(where, "task が辞書ではありません")
        return
    warn_unknown(task, TASK_KEYS, report, where)
    if not require(task, ["prompt", "starter", "solution", "tests"], report, where):
        return
    if not is_text(task["prompt"]):
        report.error(where, "prompt（課題文）が空です")
    problems = grader.check_cases(task["tests"])
    for problem in problems:
        report.error(where, problem)
    if problems:
        return
    test_names = {case["name"] for case in task["tests"]}

    solution = read_code(lesson_dir, task["solution"], report, f"{where} 正解コード")
    if solution is not None:
        result = runner.handle_request({"code": solution, "cases": task["tests"], "timeout": EXAMPLE_TIMEOUT})
        report.verified += 1
        for case in result["cases"]:
            if not case["passed"]:
                detail = (case["error"] or {}).get("message") or f"実際の結果 {case['actual']!r}"
                report.error(f"{where} 正解コード", f"テスト「{case['name']}」に通りません: {detail}")

    starter = read_code(lesson_dir, task["starter"], report, f"{where} 最初のコード")
    if starter is not None:
        try:
            compile(starter, "starter.py", "exec")
        except SyntaxError as exc:
            report.error(f"{where} 最初のコード", f"構文エラーがあります（{exc.lineno} 行目: {exc.msg}）")
        result = runner.handle_request({"code": starter, "cases": task["tests"], "timeout": EXAMPLE_TIMEOUT})
        report.verified += 1
        if result["passed"]:
            report.error(f"{where} 最初のコード", "何も書かなくても全テストに通ってしまいます")

    wrongs = task.get("wrong_solutions", [])
    if not isinstance(wrongs, list) or not wrongs:
        report.error(where, "wrong_solutions（わざと間違えたコード）を1つ以上書いてください。テストが甘くないかを確かめます")
        return
    for i, wrong in enumerate(wrongs):
        wwhere = f"{where} 間違い例{i + 1}"
        if not isinstance(wrong, dict) or not require(wrong, ["file", "why", "fails"], report, wwhere):
            continue
        warn_unknown(wrong, {"file", "why", "fails"}, report, wwhere)
        if not is_text(wrong["why"]):
            report.error(wwhere, "why（間違いの理由）が空です")
        expected = set(wrong["fails"]) if isinstance(wrong["fails"], list) else set()
        if not expected:
            report.error(wwhere, "fails（落ちるはずのテスト名）を1つ以上書いてください")
            continue
        if expected - test_names:
            report.error(wwhere, f"知らないテスト名があります: {sorted(expected - test_names)}")
            continue
        code = read_code(lesson_dir, wrong["file"], report, wwhere)
        if code is None:
            continue
        result = runner.handle_request({"code": code, "cases": task["tests"], "timeout": EXAMPLE_TIMEOUT})
        report.verified += 1
        actual = failed_names(result)
        if actual != expected:
            report.error(wwhere, f"{wrong['file']} が落ちるテストが違います。書いてあるもの {sorted(expected)} / "
                                 f"実際 {sorted(actual)}")


# --- 理解度クイズ -----------------------------------------------------------------

def _validate_check_spec(check: object, report: Report, where: str) -> bool:
    if not isinstance(check, dict):
        report.error(where, "check は辞書にしてください")
        return False
    forbidden = sorted(set(check) & {"stdout", "sim", "name", "hidden"})
    if forbidden:
        report.error(
            where,
            f"check には {', '.join(forbidden)} を書けません（関数採点の call / args / expect を書いてください）",
        )
        return False
    if "call" not in check and "class" not in check:
        report.error(where, "check には関数採点の call または class が必要です")
        return False
    problems = grader.check_cases([dict(check, name="check")])
    if problems:
        for problem in problems:
            report.error(where, f"check が正しくありません: {problem}")
        return False
    return True


def _validate_expect_spec(item: dict, report: Report, where: str) -> bool:
    has_out = "expect_output" in item
    has_check = "check" in item
    if has_out == has_check:
        report.error(where, "expect_output か check のどちらか一方を書いてください")
        return False
    if has_out:
        if not isinstance(item["expect_output"], str):
            report.error(where, "expect_output は文字列にしてください")
            return False
        return True
    return _validate_check_spec(item["check"], report, where)


def _run_expect_code(code: str, item: dict, report: Report, timeout: float = EXAMPLE_TIMEOUT) -> tuple:
    stdin = item.get("stdin", "")
    if "check" in item:
        result = runner.run_code(code, timeout, stdin=stdin, checks=[item["check"]], grading=True)
        report.verified += 1
        check_res = (result.get("checks") or [{}])[0]
        works = result.get("error") is None and check_res.get("error") is None and bool(check_res.get("passed"))
        detail = ((result.get("error") or check_res.get("error") or {}).get("name")
                  or f"結果 {check_res.get('actual')!r}")
        return works, detail
    result = runner.run_code(code, timeout, stdin=stdin)
    report.verified += 1
    works = result.get("error") is None and result.get("stdout") == item["expect_output"]
    detail = (result.get("error") or {}).get("name") or f"出力 {result.get('stdout')!r}"
    return works, detail


def _assemble_reorder_code(perm_lines: list, prefix: str = "", suffix: str = "") -> str:
    parts = []
    if prefix:
        parts.append(prefix.rstrip("\r\n"))
    parts.extend(perm_lines)
    if suffix:
        parts.append(suffix.rstrip("\r\n"))
    return "\n".join(parts) + "\n"


def _validate_choices(item: dict, min_count: int, report: Report, where: str):
    choices = item.get("choices")
    if not isinstance(choices, list) or len(choices) < min_count or not all(is_text(c) for c in choices):
        report.error(where, f"choices は{min_count}つ以上の文字列にしてください")
        return None
    if len(set(choices)) != len(choices):
        report.error(where, "同じ選択肢があります")
        return None
    answer = item.get("answer")
    if not is_int(answer) or not 0 <= answer < len(choices):
        report.error(where, f"answer は 0〜{len(choices) - 1} の番号にしてください")
        return None
    return choices, answer


def check_quiz(item: dict, report: Report, where: str, seen_ids: set = None) -> None:
    if not isinstance(item, dict):
        report.error(where, "辞書ではありません")
        return
    if not require(item, ["id", "type"], report, where):
        return
    quiz_id = item["id"]
    if not is_valid_id(quiz_id):
        report.error(where, f"id は英数字・ハイフン・アンダースコアで書いてください（{quiz_id!r}）")
    elif seen_ids is not None:
        if quiz_id in seen_ids:
            report.error(where, f"クイズの id が重複しています: {quiz_id}")
        seen_ids.add(quiz_id)

    kind = item.get("type")
    if not is_text(item.get("question")):
        report.error(where, "question（問題文）がありません")
    if not is_text(item.get("explanation")):
        report.error(where, "explanation（答えの解説）がありません")
    if "stdin" in item and not isinstance(item["stdin"], str):
        report.error(where, "stdin は文字列にしてください")
        return

    if kind == "predict_output":
        warn_unknown(item, QUIZ_PREDICT_KEYS, report, where)
        if not require(item, ["code", "answer"], report, where):
            return
        if not is_text(item["code"]):
            report.error(where, "code が空です")
            return
        if not isinstance(item["answer"], str):
            report.error(where, "answer は文字列にしてください")
            return
        result = runner.run_code(item["code"], EXAMPLE_TIMEOUT, stdin=item.get("stdin", ""))
        report.verified += 1
        if result.get("error"):
            report.error(where, f"コードがエラーになります: {result['error'].get('name')}")
        elif result["stdout"] != item["answer"]:
            report.error(where, f"答えが違います。書いてある答え {item['answer']!r} / 実際の出力 {result['stdout']!r}")
    elif kind == "choice":
        warn_unknown(item, QUIZ_CHOICE_KEYS, report, where)
        if not require(item, ["choices", "answer"], report, where):
            return
        if "code" in item and not is_text(item["code"]):
            report.error(where, "code が空です")
        checked = _validate_choices(item, 2, report, where)
        if checked is None:
            return
        choices, answer = checked
        if "verify_code" not in item:
            report.warn(where, "選択問題の答えをコードで確かめていません（verify_code がない）。人の目で確認してください")
            return
        result = runner.run_code(item["verify_code"], EXAMPLE_TIMEOUT, stdin=item.get("stdin", ""))
        report.verified += 1
        output = grader.normalize_output(result.get("stdout", ""))
        matches = [i for i, choice in enumerate(choices) if grader.normalize_output(choice) == output]
        if result.get("error"):
            report.error(where, f"verify_code がエラーになります: {result['error'].get('name')}")
        elif matches != [answer]:
            report.error(where, f"verify_code の出力 {output!r} が正解の選択肢 {choices[answer]!r} だけと一致しません")
    elif kind == "fill_blank":
        warn_unknown(item, QUIZ_FILL_BLANK_KEYS, report, where)
        if not require(item, ["code", "choices", "answer"], report, where):
            return
        if not is_text(item["code"]):
            report.error(where, "code が空です")
            return
        blank = item.get("blank", "___")
        if not is_text(blank):
            report.error(where, "blank が空です")
            return
        if item["code"].count(blank) != 1:
            report.error(where, f"code の中に空欄 {blank!r} がちょうど1回入るようにしてください")
            return
        checked = _validate_choices(item, 3, report, where)
        if checked is None:
            return
        choices, answer = checked
        if not _validate_expect_spec(item, report, where):
            return
        for i, choice in enumerate(choices):
            filled = item["code"].replace(blank, choice, 1)
            works, detail = _run_expect_code(filled, item, report)
            if i == answer and not works:
                report.error(where, f"正解の選択肢 {choice!r} で期待どおりになりません（{detail}）")
            elif i != answer and works:
                report.error(where, f"間違いのはずの選択肢 {choice!r} でも期待どおりになってしまいます")
    elif kind == "error_cause":
        warn_unknown(item, QUIZ_ERROR_CAUSE_KEYS, report, where)
        if not require(item, ["code", "expected_error", "choices", "answer", "verify_fix"], report, where):
            return
        if not is_text(item["code"]):
            report.error(where, "code が空です")
            return
        if not is_text(item["expected_error"]):
            report.error(where, "expected_error が空です")
            return
        if not is_text(item["verify_fix"]):
            report.error(where, "verify_fix が空です")
            return
        if "show_error_name" in item and not isinstance(item["show_error_name"], bool):
            report.error(where, "show_error_name は true か false にしてください")
            return
        visible_lines = item["code"].rstrip("\r\n").split("\n")
        if "expected_line" in item:
            exp_line = item["expected_line"]
            if not is_int(exp_line) or not 1 <= exp_line <= len(visible_lines):
                report.error(where, f"expected_line は 1〜{len(visible_lines)} の行番号にしてください")
                return
        checked = _validate_choices(item, 2, report, where)
        if checked is None:
            return
        choices, answer = checked
        if not _validate_expect_spec(item, report, where):
            return
        if "check" in item:
            original = runner.run_code(
                item["code"], EXAMPLE_TIMEOUT,
                stdin=item.get("stdin", ""), checks=[item["check"]], grading=True,
            )
            report.verified += 1
            check_res = (original.get("checks") or [{}])[0]
            err = original.get("error") or check_res.get("error") or {}
        else:
            original = runner.run_code(item["code"], EXAMPLE_TIMEOUT, stdin=item.get("stdin", ""))
            report.verified += 1
            err = original.get("error") or {}
        if err.get("name") != item["expected_error"]:
            report.error(where, f"code が {item['expected_error']} ではなく {err.get('name') or 'エラーなし'} になります")
        elif "expected_line" in item and err.get("line") != item["expected_line"]:
            report.error(where, f"エラーの行が違います。書いてある行 {item['expected_line']} / 実際 {err.get('line')}")
        works, detail = _run_expect_code(item["verify_fix"], item, report)
        if not works:
            report.error(where, f"verify_fix で期待どおりになりません（{detail}）")
        if item["expected_error"] in choices and choices[answer] != item["expected_error"]:
            report.error(where, f"expected_error ({item['expected_error']}) と正解の選択肢 {choices[answer]!r} が一致しません")
    elif kind == "reorder":
        warn_unknown(item, QUIZ_REORDER_KEYS, report, where)
        if not require(item, ["lines"], report, where):
            return
        lines = item["lines"]
        if (not isinstance(lines, list) or not 3 <= len(lines) <= 5
                or not all(is_text(line) and "\n" not in line and "\r" not in line for line in lines)):
            report.error(where, "lines は 3〜5 行の改行を含まない文字列リストにしてください")
            return
        if len(set(lines)) != len(lines):
            report.error(where, "lines に同じ行があります")
            return
        prefix = item.get("prefix", "")
        suffix = item.get("suffix", "")
        if not isinstance(prefix, str) or not isinstance(suffix, str):
            report.error(where, "prefix / suffix は文字列にしてください")
            return
        n = len(lines)
        identity = list(range(n))
        if "initial_order" in item:
            init_order = item["initial_order"]
            if (not isinstance(init_order, list) or len(init_order) != n
                    or not all(is_int(idx) for idx in init_order)
                    or sorted(init_order) != identity):
                report.error(where, f"initial_order は 0〜{n - 1} の並べ替えにしてください")
                return
            if init_order == identity:
                report.error(where, "initial_order が正解の順と同じです")
                return
        if not _validate_expect_spec(item, report, where):
            return
        correct_code = _assemble_reorder_code(lines, prefix, suffix)
        works, detail = _run_expect_code(correct_code, item, report)
        if not works:
            report.error(where, f"正解の順で期待どおりになりません（{detail}）")
            return
        identity_tuple = tuple(identity)
        for perm in itertools.permutations(identity):
            if perm == identity_tuple:
                continue
            perm_code = _assemble_reorder_code([lines[idx] for idx in perm], prefix, suffix)
            try:
                compile(perm_code, "<reorder>", "exec")
            except (SyntaxError, ValueError):
                continue
            perm_works, _ = _run_expect_code(perm_code, item, report, timeout=REORDER_PERM_TIMEOUT)
            if perm_works:
                report.error(where, f"別の並べ順 {list(perm)} でも期待どおりになってしまいます（答えが一意ではありません）")
                break
    else:
        report.error(where, f"type は {', '.join(QUIZ_TYPES)} のどれかにしてください（{kind!r}）")


# --- レッスンとコース -------------------------------------------------------------

def check_lesson(lesson_dir: Path, lesson_id: str, report: Report, where: str) -> None:
    lesson = load_json(lesson_dir / "lesson.json", report, where)
    if not isinstance(lesson, dict):
        return
    warn_unknown(lesson, LESSON_KEYS, report, where)
    if not require(lesson, sorted(LESSON_REQUIRED_KEYS), report, where):
        return
    if "game_mode" in lesson and not isinstance(lesson["game_mode"], bool):
        report.error(where, "game_mode は true か false にしてください")
    if lesson["id"] != lesson_id:
        report.error(where, f"id がフォルダ名と違います（{lesson['id']}）")
    if not is_text(lesson["title"]):
        report.error(where, "title がありません")
    if not isinstance(lesson["concepts"], list) or not lesson["concepts"]:
        report.error(where, "concepts（学ぶこと）を1つ以上書いてください")

    review = lesson["review"]
    if not isinstance(review, dict) or review.get("status") not in REVIEW_STATUSES:
        report.error(where, f"review.status は {sorted(REVIEW_STATUSES)} のどれかにしてください")
    elif review["status"] == "reviewed":
        if not is_text(review.get("reviewer")) or not is_text(review.get("date")):
            report.error(where, "レビュー済みなら reviewer（確認した人）と date（日付）を書いてください")
    else:
        report.unreviewed.append(where)

    sections = lesson["sections"]
    if not isinstance(sections, list) or not sections:
        report.error(where, "sections（解説）がありません")
    else:
        for i, section in enumerate(sections):
            check_section(section, report, f"{where} 解説{i + 1}")

    check_task(lesson["task"], lesson_dir, report, f"{where} 課題")

    quiz = lesson["quiz"]
    if not isinstance(quiz, list) or not quiz:
        report.error(where, "quiz（理解度の確認）を1つ以上書いてください。動いたことと分かったことは別に確かめます")
    else:
        quiz_ids = set()
        for i, item in enumerate(quiz):
            check_quiz(item, report, f"{where} クイズ{i + 1}", seen_ids=quiz_ids)


def _check_lesson_job(job: tuple) -> Report:
    lesson_dir, lesson_id, where = job
    part = Report()
    check_lesson(lesson_dir, lesson_id, part, where)
    return part


def check_lessons(jobs: list, report: Report) -> None:
    """レッスンを確かめる。数が多いときは別々のプロセスで同時に動かす（結果はレッスンの順にまとめる）。

    1ティック 0.2 秒などの制限時間が混雑で誤って切れないよう、CPU を1つ空け、同時に動かすのは最大3つにする。
    """
    workers = min(MAX_LESSON_WORKERS, (os.cpu_count() or 1) - 1)
    if workers < 2 or len(jobs) < MIN_PARALLEL_LESSONS:
        parts = [_check_lesson_job(job) for job in jobs]
    else:
        with ProcessPoolExecutor(max_workers=workers) as pool:
            parts = list(pool.map(_check_lesson_job, jobs))
    for part in parts:
        report.errors.extend(part.errors)
        report.warnings.extend(part.warnings)
        report.unreviewed.extend(part.unreviewed)
        report.verified += part.verified


def check_course(course_path: Path, catalog: dict, report: Report) -> None:
    where = str(course_path.relative_to(course_path.parents[3]))
    course = load_json(course_path, report, where)
    if not isinstance(course, dict):
        return
    warn_unknown(course, {"version", "language", "genre", "title", "description", "python_version", "units"},
                 report, where)
    if not require(course, ["version", "language", "genre", "title", "units"], report, where):
        return
    language, genre = course["language"], course["genre"]
    if (course_path.parent.parent.name, course_path.parent.name) != (language, genre):
        report.error(where, "language / genre がフォルダ名と違います")
    genres = {g["id"]: g for g in catalog.get("genres", [])}
    if language not in {lang["id"] for lang in catalog.get("languages", [])}:
        report.error(where, f"catalog.json にない言語です: {language}")
    if genre not in genres or language not in genres[genre].get("languages", []):
        report.error(where, f"catalog.json に {language} の {genre} がありません")
    if language == "python" and "python_version" in course:
        running = f"{sys.version_info.major}.{sys.version_info.minor}"
        if str(course["python_version"]) != running:
            report.warn(where, f"教材は Python {course['python_version']} 向けですが、検証は {running} で動かしました")

    units = course["units"]
    if not isinstance(units, list) or not units:
        report.error(where, "units がありません")
        return
    unit_ids, lesson_ids = set(), set()
    jobs = []
    for unit in units:
        if not isinstance(unit, dict) or not require(unit, ["id", "title", "lessons"], report, where):
            continue
        if unit["id"] in unit_ids:
            report.error(where, f"ユニットの id が重複しています: {unit['id']}")
        unit_ids.add(unit["id"])
        for lesson_id in unit["lessons"]:
            if lesson_id in lesson_ids:
                report.error(where, f"レッスンの id が重複しています: {lesson_id}")
                continue
            lesson_ids.add(lesson_id)
            lesson_dir = course_path.parent / "lessons" / lesson_id
            if not lesson_dir.is_dir():
                report.error(where, f"レッスンのフォルダがありません: lessons/{lesson_id}")
                continue
            jobs.append((lesson_dir, lesson_id, f"{language}/{genre}/{lesson_id}"))
    check_lessons(jobs, report)
    lessons_dir = course_path.parent / "lessons"
    if lessons_dir.is_dir():
        for orphan in sorted(p.name for p in lessons_dir.iterdir() if p.is_dir() and p.name not in lesson_ids):
            report.warn(where, f"course.json に載っていないレッスンがあります: {orphan}")


# --- エラー解説 -------------------------------------------------------------------

def resolve_pattern(entry: dict, message: str):
    """ゲーム（ErrorHelp）と同じ規則：上から順に、最初にメッセージに当たったパターン。"""
    for pattern in entry.get("patterns", []):
        if not isinstance(pattern, dict) or not isinstance(pattern.get("match"), str):
            continue
        try:
            if re.search(pattern["match"], message):
                return pattern
        except re.error:
            continue
    return None


def check_placeholders(texts: list, allowed: set, report: Report, where: str) -> None:
    for text in texts:
        for name in PLACEHOLDER.findall(text if isinstance(text, str) else ""):
            if name not in allowed:
                report.error(where, f"{{{name}}} に入る値がありません（パターンの名前付きグループにない）")


def run_for_error(code: str, item: dict):
    if item.get("mode") == "session":
        return runner.run_session_sample(
            code,
            entry=item.get("entry", "update"),
            init_timeout=item.get("init_timeout", runner.SESSION_DEFAULT_INIT_TIMEOUT),
            tick_timeout=item.get("tick_timeout", runner.SESSION_DEFAULT_TICK_TIMEOUT),
            session_timeout=item.get("session_timeout", runner.SESSION_DEFAULT_TIMEOUT),
        )
    if "check" in item:
        return runner.run_code(code, item.get("timeout", EXAMPLE_TIMEOUT),
                               stdin=item.get("stdin", ""), checks=[item["check"]], grading=True)
    return runner.run_code(code, item.get("timeout", EXAMPLE_TIMEOUT), stdin=item.get("stdin", ""))


def check_practice(item: dict, entry: dict, report: Report, where: str, seen_ids: set = None) -> None:
    if not isinstance(item, dict):
        report.error(where, "辞書ではありません")
        return
    warn_unknown(item, PRACTICE_KEYS, report, where)
    if not require(item, ["id", "code", "fix_line", "choices", "answer", "expect_output", "explanation"], report, where):
        return
    practice_id = item["id"]
    if not is_valid_id(practice_id):
        report.error(where, f"id は英数字・ハイフン・アンダースコアで書いてください（{practice_id!r}）")
        return
    if seen_ids is not None:
        if practice_id in seen_ids:
            report.error(where, f"類似問題の id が重複しています: {practice_id}")
        seen_ids.add(practice_id)
    if not is_text(item["code"]):
        report.error(where, "code が空です")
        return
    if not is_text(item["explanation"]):
        report.error(where, "explanation が空です")
    if not isinstance(item["expect_output"], str):
        report.error(where, "expect_output は文字列にしてください")
        return
    if "check" in item:
        if not _validate_check_spec(item["check"], report, where):
            return
    lines = item["code"].split("\n")
    visible_lines = item["code"].rstrip("\r\n").split("\n")
    fix_line, choices, answer = item["fix_line"], item["choices"], item["answer"]
    if isinstance(fix_line, bool) or not isinstance(fix_line, int) or not 1 <= fix_line <= len(visible_lines):
        report.error(where, f"fix_line は 1〜{len(visible_lines)} の行番号にしてください")
        return
    if (not isinstance(choices, list) or len(choices) < 2
            or not all(isinstance(c, str) for c in choices) or len(set(choices)) != len(choices)):
        report.error(where, "choices は2つ以上の、違う文字列にしてください")
        return
    if isinstance(answer, bool) or not isinstance(answer, int) or not 0 <= answer < len(choices):
        report.error(where, "answer が選択肢の番号になっていません")
        return
    original = run_for_error(item["code"], item)
    report.verified += 1
    if "check" in item:
        check_res = (original.get("checks") or [{}])[0]
        error = original.get("error") or check_res.get("error") or {}
    else:
        error = original.get("error") or {}
    if error.get("name") != entry["name"]:
        report.error(where, f"直す前のコードが {entry['name']} ではなく {error.get('name') or 'エラーなし'} になります")
    elif "error_line" in item and error.get("line") != item["error_line"]:
        report.error(where, f"エラーの行が違います。書いてある行 {item['error_line']} / 実際 {error.get('line')}")
    for i, choice in enumerate(choices):
        fixed = lines[:fix_line - 1] + [choice] + lines[fix_line:]
        result = run_for_error("\n".join(fixed), item)
        report.verified += 1
        if "check" in item:
            check_res = (result.get("checks") or [{}])[0]
            works = result.get("error") is None and check_res.get("error") is None and bool(check_res.get("passed"))
            detail = (result.get("error") or check_res.get("error") or {}).get("name") or f"結果 {check_res.get('actual')!r}"
        else:
            works = result.get("error") is None and result["stdout"] == item["expect_output"]
            detail = (result.get("error") or {}).get("name") or f"出力 {result['stdout']!r}"
        if i == answer and not works:
            report.error(where, f"正解の選択肢 {choice!r} で直りません（{detail}）")
        elif i != answer and works:
            report.error(where, f"間違いのはずの選択肢 {choice!r} でも直ってしまいます")


def check_error_entry(entry: dict, report: Report, where: str) -> None:
    warn_unknown(entry, ERROR_KEYS, report, where)
    if not require(entry, ["name", "kind", "python_error", "title", "meaning", "concepts", "hints", "cause", "fix"],
                   report, where):
        return
    if entry["kind"] not in ERROR_KINDS:
        report.error(where, f"kind は {sorted(ERROR_KINDS)} のどれかにしてください")
    if not isinstance(entry["python_error"], bool):
        report.error(where, "python_error は true か false にしてください")
    if not isinstance(entry["concepts"], list) or not all(is_text(c) for c in entry["concepts"]):
        report.error(where, "concepts は文字列のリストにしてください")
    for key in ("title", "meaning", "cause", "fix"):
        if not is_text(entry[key]):
            report.error(where, f"{key} が空です")
    if not isinstance(entry["hints"], list) or len(entry["hints"]) < 2 or not all(is_text(h) for h in entry["hints"]):
        report.error(where, "hints（段階的なヒント）を2つ以上書いてください")
    check_placeholders([entry["meaning"], entry["cause"], entry["fix"], *entry["hints"]], set(), report, where)

    pattern_ids = set()
    for pattern in entry.get("patterns", []):
        if not isinstance(pattern, dict):
            report.error(where, "パターンが辞書ではありません")
            continue
        pwhere = f"{where} パターン {pattern.get('id')}"
        warn_unknown(pattern, PATTERN_KEYS, report, pwhere)
        if not require(pattern, ["id", "match", "cause", "fix"], report, pwhere):
            continue
        for key in ("id", "match", "cause", "fix"):
            if not is_text(pattern[key]):
                report.error(pwhere, f"{key} が空です")
        if pattern["id"] in pattern_ids:
            report.error(pwhere, "id が重複しています")
        pattern_ids.add(pattern["id"])
        try:
            groups = set(re.compile(pattern["match"]).groupindex) if isinstance(pattern["match"], str) else set()
        except re.error as exc:
            report.error(pwhere, f"正規表現が正しくありません: {exc}")
            continue
        hints = []
        if "hints" in pattern:
            raw_hints = pattern["hints"]
            if not isinstance(raw_hints, list) or len(raw_hints) < 2 or not all(is_text(h) for h in raw_hints):
                report.error(pwhere, "hints を書くなら2つ以上の文字列にしてください")
            else:
                hints = raw_hints
        check_placeholders([pattern["cause"], pattern["fix"], *hints], groups, report, pwhere)

    examples = entry.get("examples", [])
    tested_patterns = set()
    if not examples and entry["kind"] != "grading" and entry["name"] != "InputLimit":
        report.error(where, "examples（実際にこのエラーになるコード）を1つ以上書いてください")
    for i, example in enumerate(examples):
        ewhere = f"{where} 例{i + 1}"
        if not isinstance(example, dict):
            report.error(ewhere, "辞書ではありません")
            continue
        warn_unknown(example, EXAMPLE_KEYS, report, ewhere)
        if not require(example, ["code", "line"], report, ewhere):
            continue
        mode = example.get("mode", "run")
        if mode not in ("run", "session"):
            report.error(ewhere, f"mode は 'run' か 'session' にしてください（{mode!r}）")
            continue
        expected_kind = example.get("kind", entry["kind"])
        if expected_kind not in ERROR_KINDS:
            report.error(ewhere, f"kind は {sorted(ERROR_KINDS)} のどれかにしてください")
            continue
        result = run_for_error(example["code"], example)
        report.verified += 1
        error = result.get("error") or {}
        if error.get("name") != entry["name"]:
            report.error(ewhere, f"{entry['name']} のはずが {error.get('name') or 'エラーなし'} になりました")
            continue
        if error.get("kind") != expected_kind:
            report.error(ewhere, f"kind が違います。書いてある {expected_kind} / 実際 {error.get('kind')}")
        if error.get("line") != example["line"]:
            report.error(ewhere, f"行が違います。書いてある行 {example['line']} / 実際 {error.get('line')}")
        matched = resolve_pattern(entry, error.get("message", ""))
        matched_id = matched["id"] if matched else None
        if matched_id != example.get("pattern"):
            report.error(ewhere, f"メッセージ {error.get('message')!r} に当たるパターンが違います。"
                                 f"書いてある {example.get('pattern')} / 実際 {matched_id}")
        if matched_id:
            tested_patterns.add(matched_id)
    for untested in sorted(pattern_ids - tested_patterns):
        report.error(where, f"パターン {untested} を確かめる例がありません。実際のメッセージに当たるか確かめられません")

    practice = entry.get("practice", [])
    if entry["python_error"] and not practice:
        report.error(where, "practice（類似問題）を1つ以上書いてください")
    practice_ids = set()
    for i, item in enumerate(practice):
        check_practice(item, entry, report, f"{where} 類似問題{i + 1}", seen_ids=practice_ids)


def check_error_catalog(path: Path, report: Report) -> None:
    where = str(path.relative_to(path.parents[2]))
    catalog = load_json(path, report, where)
    if not isinstance(catalog, dict) or not require(catalog, ["version", "language", "errors"], report, where):
        return
    warn_unknown(catalog, {"version", "language", "python_version", "errors"}, report, where)
    if catalog["language"] != path.parent.name:
        report.error(where, "language がフォルダ名と違います")
    if catalog["language"] == "python" and "python_version" in catalog:
        running = f"{sys.version_info.major}.{sys.version_info.minor}"
        if str(catalog["python_version"]) != running:
            report.warn(where, f"エラー解説は Python {catalog['python_version']} 向けですが、検証は {running} で動かしました")
    names = set()
    for entry in catalog["errors"]:
        if not isinstance(entry, dict):
            report.error(where, "エラー解説が辞書ではありません")
            continue
        name = entry.get("name")
        if name in names:
            report.error(where, f"{name} が重複しています")
        names.add(name)
        check_error_entry(entry, report, f"{catalog['language']}/errors {name}")


# --- ジャンル設定とテンプレート ---------------------------------------------------

def read_genre_template(genre_dir: Path, rel_path, report: Report, where: str):
    if not is_text(rel_path):
        report.error(where, "テンプレートのパスが空です")
        return None
    if "\\" in rel_path or ":" in rel_path or rel_path.startswith("/"):
        report.error(where, f"{rel_path}: ジャンルフォルダ内の安全な相対パスで書いてください")
        return None
    parts = Path(rel_path).parts
    if not parts or any(part in ("", ".", "..") for part in parts):
        report.error(where, f"{rel_path}: ジャンルフォルダの外を参照できません")
        return None
    base = genre_dir.resolve()
    target = (genre_dir / rel_path).resolve()
    try:
        target.relative_to(base)
    except ValueError:
        report.error(where, f"{rel_path}: ジャンルフォルダの外を参照できません")
        return None
    if not target.is_file():
        report.error(where, f"テンプレートファイルがありません: {rel_path}")
        return None
    try:
        return target.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        report.error(where, f"テンプレートを読めません: {exc}")
        return None


CHALLENGE_SAMPLE_TICKS = 40
SCOUT_BOARD_KEYS = {"width", "height", "terrain", "initial_pos", "exit", "cores", "caches", "drones"}
SCOUT_POSITIVE_RULES = {"initial_energy", "max_energy", "pulse_cooldown_ticks", "pulse_stun_ticks", "alert_duration", "max_ticks"}
SCOUT_RULES_KEYS = SCOUT_POSITIVE_RULES | {
    "terrain_costs", "bump_cost", "wait_recover", "hazard_wait_cost", "failed_pulse_cost", "pulse_cost", "pulse_radius",
    "points_per_core", "energy_bonus_per_point",
}
CHALLENGE_GOAL_KEYS = {"max_ticks", "min_ticks", "min_score", "min_drone_directions"}


def _verify_python_genre_template(code: str, config: dict, template_kind: str,
                                  report: Report, where: str) -> None:
    try:
        compile(code, f"{template_kind}.py", "exec")
    except SyntaxError as exc:
        report.error(where, f"構文エラーがあります（{exc.lineno} 行目: {exc.msg}）")
        return

    timing = config["timing"]
    valid_actions = list(config["actions"])
    simulate_board = template_kind == "sample"
    sim_class = scout_sim.ScoutSim if config["id"] == "scout" else snake_sim.SnakeSim
    sim = sim_class(config=config, seed=config["default_seed"])
    sample_inputs = [None, *valid_actions]

    with runner.GameSession(
        entry=config["entry_function"],
        init_timeout=float(timing["init_timeout_sec"]),
        tick_timeout=max(float(timing["tick_timeout_sec"]), 0.5),
        session_timeout=float(timing["session_timeout_sec"]),
        cpu_limit=float(timing["cpu_limit_sec"]),
        memory_bytes=int(timing["memory_limit_mb"]) * 1024 * 1024,
        actions=valid_actions,
    ) as session:
        init_res = session.start(code=code)
        report.verified += 1
        if not init_res.get("ok"):
            err = init_res.get("error") or {}
            report.error(where, f"初期化に失敗しました（{err.get('name')}: {err.get('message')}）")
            return

        for tick in range(GENRE_SAMPLE_TICKS):
            if sim.is_finished():
                break
            inp = None if simulate_board else sample_inputs[tick % len(sample_inputs)]
            state = sim.build_state(inp)
            if not simulate_board:
                state["tick"] = tick
            tick_res = session.tick(tick, state)
            if not tick_res.get("ok"):
                err = tick_res.get("error") or {}
                report.error(where, f"{tick} ティック目で失敗しました（{err.get('name')}: {err.get('message')}）")
                return
            action = tick_res.get("action")
            if action not in valid_actions:
                report.error(where, f"{tick} ティック目の戻り値が不正です: {action!r}")
                return
            if simulate_board:
                sim.step(action)
                if sim.status == "gameover":
                    report.error(where, f"見本コードが {tick} ティック目で失敗しました（{sim.end_reason}）")
                    return
        report.verified += 1


def _check_snake_rules(config: dict, actions: list, report: Report, where: str) -> tuple[bool, bool]:
    """スネーク系の board と rules を調べ、それぞれ正しいかを返す。"""
    board_ok = False
    board = config["board"]
    if not isinstance(board, dict):
        report.error(where, "board が辞書ではありません")
    else:
        bwhere = f"{where} board"
        warn_unknown(board, GENRE_BOARD_KEYS, report, bwhere)
        if require(board, sorted(GENRE_BOARD_KEYS), report, bwhere):
            w, h = board["width"], board["height"]
            head = board["initial_head"]
            init_dir = board["initial_direction"]
            init_len = board["initial_length"]
            ok = True
            if not is_int(w) or w < 3 or not is_int(h) or h < 3:
                report.error(bwhere, "width と height は 3 以上の整数にしてください")
                ok = False
            if (not isinstance(head, list) or len(head) != 2
                    or not all(is_int(c) for c in head)):
                report.error(bwhere, "initial_head は [x, y] の整数2要素にしてください")
                ok = False
            elif ok and not (0 <= head[0] < w and 0 <= head[1] < h):
                report.error(bwhere, f"initial_head {head} が盤面の外です")
                ok = False
            if actions and init_dir not in actions:
                report.error(bwhere, f"initial_direction {init_dir!r} が actions にありません")
                ok = False
            if not is_int(init_len) or init_len < 1:
                report.error(bwhere, "initial_length は 1 以上の整数にしてください")
                ok = False
            elif ok and init_dir in snake_sim.DIR_VECTORS:
                dx, dy = snake_sim.DIR_VECTORS[init_dir]
                for i in range(init_len):
                    cx, cy = head[0] - dx * i, head[1] - dy * i
                    if not (0 <= cx < w and 0 <= cy < h):
                        report.error(bwhere, f"初期の体 ({cx}, {cy}) が盤面の外にはみ出します")
                        ok = False
                        break
            board_ok = ok

    rules_ok = False
    rules = config["rules"]
    if not isinstance(rules, dict):
        report.error(where, "rules が辞書ではありません")
    else:
        rwhere = f"{where} rules"
        warn_unknown(rules, GENRE_RULES_KEYS, report, rwhere)
        if require(rules, sorted(GENRE_RULES_KEYS), report, rwhere):
            ok = True
            if not isinstance(rules["allow_reverse"], bool):
                report.error(rwhere, "allow_reverse は true か false にしてください")
                ok = False
            if not is_int(rules["points_per_target"]) or rules["points_per_target"] < 0:
                report.error(rwhere, "points_per_target は 0 以上の整数にしてください")
                ok = False
            if not is_int(rules["max_ticks"]) or rules["max_ticks"] < 1:
                report.error(rwhere, "max_ticks は 1 以上の整数にしてください")
                ok = False
            rules_ok = ok
    return board_ok, rules_ok


def _check_scout_rules(config: dict, report: Report, where: str) -> bool:
    """セクター探索の board と rules を調べる。置いた物が壁の中や行けない場所にないことも確かめる。"""
    before = len(report.errors)
    board, rules = config["board"], config["rules"]
    for part, value, keys in (("board", board, SCOUT_BOARD_KEYS), ("rules", rules, SCOUT_RULES_KEYS)):
        if not isinstance(value, dict):
            report.error(where, f"{part} が辞書ではありません")
            return False
        warn_unknown(value, keys, report, f"{where} {part}")
        if not require(value, sorted(keys), report, f"{where} {part}"):
            return False
    rwhere, bwhere = f"{where} rules", f"{where} board"
    costs = rules["terrain_costs"]
    if (not isinstance(costs, dict) or set(costs) != {".", "=", "!"}
            or not all(is_int(cost) and cost >= 1 for cost in costs.values())):
        report.error(rwhere, "terrain_costs は . と = と ! の3つに 1 以上の整数を付けてください")
    for key in sorted(SCOUT_RULES_KEYS - {"terrain_costs"}):
        if not is_int(rules[key]) or rules[key] < (1 if key in SCOUT_POSITIVE_RULES else 0):
            report.error(rwhere, f"{key} の値が正しくありません（{rules[key]!r}）")
    terrain = board["terrain"]
    if (not isinstance(terrain, list) or len(terrain) != board["height"]
            or not all(isinstance(row, str) and len(row) == board["width"] and set(row) <= set(".#=!") for row in terrain)):
        report.error(bwhere, "terrain は height 行・width 文字で、. # = ! だけを使ってください")
        return False
    if {*terrain[0], *terrain[-1], *(row[0] for row in terrain), *(row[-1] for row in terrain)} != {"#"}:
        report.error(bwhere, "terrain の外側は全部 # にしてください")
        return False

    def is_cell(cell) -> bool:
        return (isinstance(cell, list) and len(cell) == 2 and all(map(is_int, cell))
                and 0 <= cell[0] < board["width"] and 0 <= cell[1] < board["height"] and terrain[cell[1]][cell[0]] != "#")

    placed = [("initial_pos", board["initial_pos"]), ("exit", board["exit"]), *(("cores", cell) for cell in board["cores"])]
    for cache in board["caches"]:
        if (not isinstance(cache, dict) or set(cache) != {"pos", "kind", "energy", "penalty", "success_prob"}
                or cache["kind"] not in ("stable", "unstable") or not is_int(cache["energy"]) or not is_int(cache["penalty"])
                or not is_number(cache["success_prob"]) or not 0 <= cache["success_prob"] <= 1):
            report.error(bwhere, f"caches の書き方が正しくありません: {cache!r}")
            continue
        placed.append(("caches", cache["pos"]))
    for name, cell in placed:
        if not is_cell(cell):
            report.error(bwhere, f"{name} の {cell!r} が壁の中か盤面の外です")
    for drone in board["drones"]:
        if (not isinstance(drone, dict) or set(drone) != {"id", "vision_range", "dir", "route"} or not is_text(drone["id"])
                or not is_int(drone["vision_range"]) or drone["dir"] not in scout_sim.DIRECTIONS
                or not isinstance(drone["route"], list) or not drone["route"]):
            report.error(bwhere, f"drones の書き方が正しくありません: {drone!r}")
            continue
        for number, cell in enumerate(drone["route"]):
            if not is_cell(cell):
                report.error(bwhere, f"{drone['id']} の巡回路の {cell!r} が壁の中か盤面の外です")
            elif len(drone["route"]) > 1:
                near = drone["route"][number - 1]
                if is_cell(near) and abs(near[0] - cell[0]) + abs(near[1] - cell[1]) != 1:
                    report.error(bwhere, f"{drone['id']} の巡回路の {near} と {cell} が隣り合っていません")
    if len(report.errors) > before:
        return False
    sim = scout_sim.ScoutSim(config)
    for name, cell in placed:
        if tuple(cell) != sim.pos and not sim.first_step(sim.pos, tuple(cell)):
            report.error(bwhere, f"{name} の {cell} へ行ける道がありません")
    return len(report.errors) == before


def check_genre_config(config_path: Path, catalog: dict, report: Report) -> None:
    where = str(config_path.relative_to(config_path.parents[2]))
    config = load_json(config_path, report, where)
    if not isinstance(config, dict):
        return
    warn_unknown(config, GENRE_CONFIG_KEYS, report, where)
    if not require(config, sorted(GENRE_CONFIG_KEYS), report, where):
        return

    genre_dir = config_path.parent
    if config["version"] != 1 or isinstance(config["version"], bool):
        report.error(where, f"version は 1 にしてください（{config['version']!r}）")
    if config["id"] != genre_dir.name:
        report.error(where, f"id がフォルダ名と違います（{config['id']!r}）")

    catalog_genres = {g["id"]: g for g in catalog.get("genres", [])}
    catalog_languages = {lang["id"] for lang in catalog.get("languages", [])}
    if config["id"] not in catalog_genres:
        report.error(where, f"catalog.json にないジャンルです: {config['id']}")

    if not is_text(config["entry_function"]) or not config["entry_function"].isidentifier():
        report.error(where, f"entry_function が関数名になっていません: {config['entry_function']!r}")

    actions = config["actions"]
    actions_valid = (isinstance(actions, list) and len(actions) >= 1
                     and all(is_text(a) for a in actions) and len(set(actions)) == len(actions))
    if not actions_valid:
        report.error(where, "actions は重複のない1つ以上の文字列リストにしてください")

    if config["id"] == "scout":
        board_ok = rules_ok = _check_scout_rules(config, report, where)
    else:
        board_ok, rules_ok = _check_snake_rules(config, actions if actions_valid else [], report, where)

    timing_ok = False
    timing = config["timing"]
    if not isinstance(timing, dict):
        report.error(where, "timing が辞書ではありません")
    else:
        twhere = f"{where} timing"
        warn_unknown(timing, GENRE_TIMING_KEYS, report, twhere)
        if require(timing, sorted(GENRE_TIMING_KEYS), report, twhere):
            ok = True
            for key in sorted(GENRE_TIMING_KEYS):
                if not is_number(timing[key]) or timing[key] <= 0:
                    report.error(twhere, f"{key} は正の数にしてください")
                    ok = False
            if ok:
                if not (timing["min_tick_ms"] <= timing["default_tick_ms"] <= timing["max_tick_ms"]):
                    report.error(twhere, "min_tick_ms <= default_tick_ms <= max_tick_ms にしてください")
                    ok = False
                if timing["init_timeout_sec"] > runner.SESSION_MAX_INIT_TIMEOUT:
                    report.error(twhere, f"init_timeout_sec は {runner.SESSION_MAX_INIT_TIMEOUT} 秒以下にしてください")
                    ok = False
                if timing["tick_timeout_sec"] > runner.SESSION_MAX_TICK_TIMEOUT:
                    report.error(twhere, f"tick_timeout_sec は {runner.SESSION_MAX_TICK_TIMEOUT} 秒以下にしてください")
                    ok = False
                if timing["memory_limit_mb"] * 1024 * 1024 > runner.MEMORY_LIMIT_BYTES:
                    report.error(twhere, "memory_limit_mb は 256 MB 以下にしてください")
                    ok = False
            timing_ok = ok

    if not is_int(config["default_seed"]):
        report.error(where, "default_seed は整数にしてください")

    templates = config["templates"]
    if not isinstance(templates, dict) or not templates:
        report.error(where, "templates は言語ごとの辞書にしてください")
        return
    genre_languages = set(catalog_genres.get(config["id"], {}).get("languages", []))
    can_run = (actions_valid and board_ok and rules_ok and timing_ok
               and is_text(config["entry_function"]) and config["entry_function"].isidentifier()
               and is_int(config["default_seed"]))

    for lang_id, lang_templates in templates.items():
        lwhere = f"{where} templates.{lang_id}"
        if lang_id not in catalog_languages or (genre_languages and lang_id not in genre_languages):
            report.error(lwhere, f"catalog.json にない言語です: {lang_id}")
        if not isinstance(lang_templates, dict):
            report.error(lwhere, "辞書にしてください")
            continue
        warn_unknown(lang_templates, {"starter", "sample"}, report, lwhere)
        if not require(lang_templates, ["starter", "sample"], report, lwhere):
            continue
        for kind in ("starter", "sample"):
            twhere = f"{lwhere}.{kind}"
            code = read_genre_template(genre_dir, lang_templates[kind], report, twhere)
            if code is not None and lang_id == "python" and can_run:
                _verify_python_genre_template(code, config, kind, report, twhere)


def _check_challenge_sample(code: str, config: dict, challenge: dict, report: Report, where: str) -> None:
    """見本コードが、自由開発モードの state で動くことを確かめる。

    お題を本当に達成できるかは、ゲームと同じ乱数とルールを使う client/tests/test_freedev.gd で確かめる。
    """
    board = {**config["board"], **{k: v for k, v in challenge["config"].get("board", {}).items()
                                  if k in ("width", "height", "initial_length", "obstacles")}}
    drones = [{"id": f"drone_{i + 1}", "pos": d["pos"], "dir": d["dir"], "behavior": d["behavior"]}
              for i, d in enumerate(challenge["config"].get("drones", []))]
    custom_ids = {d["id"] for d in drones if d["behavior"] == "custom"}
    sim = snake_sim.SnakeSim(config=config, board=board, seed=config["default_seed"])
    with runner.GameSession(entry=config["entry_function"], tick_timeout=1.0, actions=config["actions"]) as session:
        result = session.start(code=code)
        for tick in range(CHALLENGE_SAMPLE_TICKS):
            if not result.get("ok") or sim.is_finished():
                break
            state = sim.build_state(None)
            state.update(targets=[state["target"]], bonus=[0, 0] if tick % 2 else None, drones=drones,
                         wall_mode=challenge["config"].get("rules", {}).get("wall_mode", "solid"), growing=0)
            result = session.tick(tick, state)
            if result.get("ok"):
                if set(result.get("drone_actions", {})) != custom_ids:
                    report.error(where, "自作コードのドローンが動いていません")
                    return
                sim.step(result["action"])
    if not result.get("ok"):
        err = result.get("error") or {}
        report.error(where, f"見本コードが動きません（{err.get('name')}: {err.get('message')}）")
        return
    report.verified += 1


def check_challenges(path: Path, report: Report) -> None:
    """自由開発モードのお題（content/genres/<ジャンル>/challenges.json）を確かめる。"""
    genre_dir = path.parent
    where = f"genres/{genre_dir.name}/challenges.json"
    data = load_json(path, report, where)
    config = load_json(genre_dir / "config.json", report, where)
    if not isinstance(data, dict) or not isinstance(config, dict):
        return
    if not require(data, ["version", "genre", "challenges"], report, where):
        return
    if data["genre"] != genre_dir.name or not isinstance(data["challenges"], list) or not data["challenges"]:
        report.error(where, "genre がフォルダ名と違うか、challenges が空です")
        return
    keys = ["id", "title", "summary", "concepts", "hints", "config", "goal", "seeds", "samples"]
    seen: set = set()
    for index, item in enumerate(data["challenges"]):
        item_where = f"{where} の {index + 1} 件目"
        if not isinstance(item, dict) or not require(item, keys, report, item_where):
            continue
        warn_unknown(item, set(keys), report, item_where)
        if not is_valid_id(item["id"]) or item["id"] in seen:
            report.error(item_where, f"id が正しくないか、重複しています: {item['id']!r}")
            continue
        seen.add(item["id"])
        item_where = f"{where} の {item['id']}"
        if not is_text(item["title"]) or not is_text(item["summary"]):
            report.error(item_where, "title と summary に文章が必要です")
        for key in ("concepts", "hints"):
            if not isinstance(item[key], list) or not item[key] or not all(is_text(t) for t in item[key]):
                report.error(item_where, f"{key} は文章のリストにしてください")
        seeds, goal = item["seeds"], item["goal"]
        if not isinstance(seeds, list) or len(seeds) < 2 or not all(is_int(s) for s in seeds) or len(set(seeds)) != len(seeds):
            report.error(item_where, "seeds は重複のない2つ以上の整数にしてください")
        if (not isinstance(goal, dict) or not goal or set(goal) - CHALLENGE_GOAL_KEYS
                or not all(is_int(v) and v >= 0 for v in goal.values()) or goal.get("max_ticks", 0) < 1):
            report.error(item_where, "goal には max_ticks と、0 以上の整数の条件だけを書いてください")
            continue
        if not any(goal.get(key, 0) > 0 for key in CHALLENGE_GOAL_KEYS - {"max_ticks"}):
            report.error(item_where, "goal に達成条件がありません")
        if goal.get("min_ticks", 0) > goal["max_ticks"]:
            report.error(item_where, "goal の min_ticks が max_ticks より大きくなっています")
        if not _check_challenge_config(item["config"], report, item_where):
            continue
        samples = item["samples"]
        if not isinstance(samples, dict) or "python" not in samples:
            report.error(item_where, "samples に python の見本コードが必要です")
            continue
        code = read_genre_template(genre_dir, samples["python"], report, item_where)
        if code is not None:
            _check_challenge_sample(code, config, item, report, item_where)


def _check_challenge_config(config: object, report: Report, where: str) -> bool:
    """画面側の FreeDevConfig.sanitize() で直されてしまう値がないことを確かめる。"""
    if not isinstance(config, dict) or not isinstance(config.get("board"), dict):
        report.error(where, "config.board が必要です")
        return False
    board = config["board"]
    width, height = board.get("width"), board.get("height")
    if not (is_int(width) and is_int(height) and 8 <= width <= 30 and 8 <= height <= 24):
        report.error(where, "盤面は幅 8〜30、高さ 8〜24 にしてください")
        return False
    length = board.get("initial_length", 3)
    if not is_int(length) or not 1 <= length <= min(8, width // 2 + 1):
        report.error(where, "initial_length が範囲の外です")
        return False
    start = {(width // 2 + dx, height // 2) for dx in range(1 - length, 4)}
    obstacles = board.get("obstacles", [])
    drones = config.get("drones", [])
    if not isinstance(obstacles, list) or not isinstance(drones, list) or len(drones) > 3:
        report.error(where, "obstacles と drones はリストに、drones は3体までにしてください")
        return False
    for drone in drones:
        if (not isinstance(drone, dict) or drone.get("behavior") not in ("patrol_h", "patrol_v", "chase", "custom")
                or drone.get("dir") not in snake_sim.DIRECTIONS):
            report.error(where, "ドローンの behavior か dir が正しくありません")
            return False
    used = set(start)
    for cell in obstacles + [d.get("pos") for d in drones]:
        if (not isinstance(cell, list) or len(cell) != 2 or not all(is_int(v) for v in cell)
                or not (0 <= cell[0] < width and 0 <= cell[1] < height) or tuple(cell) in used):
            report.error(where, f"障害物かドローンの位置が盤面の外か、ほかと重なっています: {cell}")
            return False
        used.add(tuple(cell))
    return True


def validate(content_dir: Path) -> Report:
    report = Report()
    catalog = load_json(content_dir / "catalog.json", report, "catalog.json")
    if not isinstance(catalog, dict):
        return report
    courses = sorted((content_dir / "curriculum").glob("*/*/course.json"))
    for course_path in courses:
        check_course(course_path, catalog, report)
    for errors_path in sorted((content_dir / "languages").glob("*/errors.json")):
        check_error_catalog(errors_path, report)
    genres_dir = content_dir / "genres"
    if genres_dir.is_dir():
        for config_path in sorted(genres_dir.glob("*/config.json")):
            check_genre_config(config_path, catalog, report)
        for challenges_path in sorted(genres_dir.glob("*/challenges.json")):
            check_challenges(challenges_path, report)
    for genre in catalog.get("genres", []):
        if genre.get("status") == "planned":
            continue
        for language in genre.get("languages", []):
            if not (content_dir / "curriculum" / language / genre["id"] / "course.json").is_file():
                report.warn("catalog.json", f"{language} の {genre['id']} にコースがまだありません")
    return report


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Game Creator の教材を検証する")
    parser.add_argument("--content", type=Path, default=ROOT / "content")
    args = parser.parse_args(argv)
    sys.stdout.reconfigure(encoding="utf-8")

    report = validate(args.content)
    print(f"実際に動かして確かめた数: {report.verified}")
    for message in report.warnings:
        print(f"注意  {message}")
    if report.unreviewed:
        print(f"人のレビューがまだのレッスン（{len(report.unreviewed)} 本）:")
        for where in report.unreviewed:
            print(f"      {where}")
    for message in report.errors:
        print(f"誤り  {message}")
    if report.errors:
        print(f"検証失敗：誤りが {len(report.errors)} 件あります")
        return 1
    print("検証成功：誤りはありません")
    return 0


if __name__ == "__main__":
    sys.exit(main())
