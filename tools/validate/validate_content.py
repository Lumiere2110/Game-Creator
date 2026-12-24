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
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import grader  # noqa: E402
import runner  # noqa: E402

EXAMPLE_TIMEOUT = 5
LESSON_KEYS = {"id", "title", "concepts", "review", "sections", "task", "quiz"}
TEXT_SECTION_KEYS = {"type", "body"}
CODE_SECTION_KEYS = {"type", "code", "stdin", "output", "error", "error_line"}
TASK_KEYS = {"prompt", "starter", "solution", "tests", "wrong_solutions"}
QUIZ_KEYS = {"type", "question", "code", "stdin", "answer", "choices", "explanation", "verify_code"}
REVIEW_STATUSES = {"unreviewed", "reviewed"}
ERROR_KEYS = {"name", "kind", "python_error", "title", "meaning", "concepts", "hints", "cause", "fix",
              "patterns", "examples", "practice"}
ERROR_KINDS = {"syntax", "runtime", "limit", "sandbox", "grading"}
PATTERN_KEYS = {"id", "match", "cause", "fix", "hints"}
PRACTICE_KEYS = {"code", "fix_line", "choices", "answer", "expect_output", "explanation",
                 "error_line", "stdin", "timeout", "check"}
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

def check_quiz(item: dict, report: Report, where: str) -> None:
    if not isinstance(item, dict):
        report.error(where, "辞書ではありません")
        return
    warn_unknown(item, QUIZ_KEYS, report, where)
    kind = item.get("type")
    if not is_text(item.get("question")):
        report.error(where, "question（問題文）がありません")
    if not is_text(item.get("explanation")):
        report.error(where, "explanation（答えの解説）がありません")
    if kind == "predict_output":
        if not require(item, ["code", "answer"], report, where):
            return
        result = runner.run_code(item["code"], EXAMPLE_TIMEOUT, stdin=item.get("stdin", ""))
        report.verified += 1
        if result.get("error"):
            report.error(where, f"コードがエラーになります: {result['error'].get('name')}")
        elif result["stdout"] != item["answer"]:
            report.error(where, f"答えが違います。書いてある答え {item['answer']!r} / 実際の出力 {result['stdout']!r}")
    elif kind == "choice":
        if not require(item, ["choices", "answer"], report, where):
            return
        choices = item["choices"]
        if not isinstance(choices, list) or len(choices) < 2 or not all(is_text(c) for c in choices):
            report.error(where, "choices は2つ以上の文字列にしてください")
            return
        if len(set(choices)) != len(choices):
            report.error(where, "同じ選択肢があります")
        answer = item["answer"]
        if isinstance(answer, bool) or not isinstance(answer, int) or not 0 <= answer < len(choices):
            report.error(where, f"answer は 0〜{len(choices) - 1} の番号にしてください")
            return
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
    else:
        report.error(where, f"type は predict_output か choice にしてください（{kind!r}）")


# --- レッスンとコース -------------------------------------------------------------

def check_lesson(lesson_dir: Path, lesson_id: str, report: Report, where: str) -> None:
    lesson = load_json(lesson_dir / "lesson.json", report, where)
    if not isinstance(lesson, dict):
        return
    warn_unknown(lesson, LESSON_KEYS, report, where)
    if not require(lesson, sorted(LESSON_KEYS), report, where):
        return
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
        for i, item in enumerate(quiz):
            check_quiz(item, report, f"{where} クイズ{i + 1}")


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
            check_lesson(lesson_dir, lesson_id, report, f"{language}/{genre}/{lesson_id}")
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
    if "check" in item:
        return runner.run_code(code, item.get("timeout", EXAMPLE_TIMEOUT),
                               stdin=item.get("stdin", ""), checks=[item["check"]], grading=True)
    return runner.run_code(code, item.get("timeout", EXAMPLE_TIMEOUT), stdin=item.get("stdin", ""))


def check_practice(item: dict, entry: dict, report: Report, where: str) -> None:
    if not isinstance(item, dict):
        report.error(where, "辞書ではありません")
        return
    warn_unknown(item, PRACTICE_KEYS, report, where)
    if not require(item, ["code", "fix_line", "choices", "answer", "expect_output", "explanation"], report, where):
        return
    if not is_text(item["code"]):
        report.error(where, "code が空です")
        return
    if not is_text(item["explanation"]):
        report.error(where, "explanation が空です")
    if not isinstance(item["expect_output"], str):
        report.error(where, "expect_output は文字列にしてください")
        return
    if "check" in item:
        if not isinstance(item["check"], dict):
            report.error(where, "check は辞書にしてください")
            return
        problems = grader.check_cases([dict(item["check"], name="practice")])
        if problems:
            for problem in problems:
                report.error(where, f"check が正しくありません: {problem}")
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
        warn_unknown(example, {"code", "line", "pattern", "stdin", "timeout"}, report, ewhere)
        if not require(example, ["code", "line"], report, ewhere):
            continue
        result = run_for_error(example["code"], example)
        report.verified += 1
        error = result.get("error") or {}
        if error.get("name") != entry["name"]:
            report.error(ewhere, f"{entry['name']} のはずが {error.get('name') or 'エラーなし'} になりました")
            continue
        if error.get("kind") != entry["kind"]:
            report.error(ewhere, f"kind が違います。書いてある {entry['kind']} / 実際 {error.get('kind')}")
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
    for i, item in enumerate(practice):
        check_practice(item, entry, report, f"{where} 類似問題{i + 1}")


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
