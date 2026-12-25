"""ウェブ（HTML・CSS・JavaScript）の教材を動かして確かめる部分。validate_content.py から使う。

教材の項目に "code_lang"（html / css / js）があれば、runners/web で動かす。
ほかに必要なファイル（JavaScript が操作するページなど）は、項目の "files" に書く。
"""

import importlib.util
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CODE_FILES = {"html": "index.html", "css": "style.css", "js": "script.js"}
TASK_KEYS = {"prompt", "files", "tests", "wrong_solutions"}
# 教材のページは、外のサーバーのものを読み込まない（SVG の名前空間は通信しないので除く）
EXTERNAL_URL = re.compile(r"""https?://(?!www\.w3\.org/2000/svg)|(?:src|href|action)\s*=\s*["']?\s*//|url\(\s*["']?//""", re.IGNORECASE)


def _load_runner():
    # Python 用と同じ名前（runner.py）なので、別の名前で読み込む
    spec = importlib.util.spec_from_file_location("gc_web_runner", ROOT / "runners" / "web" / "runner.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


runner = _load_runner()


def files_of(code: str, item: dict) -> dict:
    return {**item.get("files", {}), CODE_FILES[item["code_lang"]]: code}


def run_item(code: str, item: dict, check: dict | None = None) -> dict:
    """Python の runner.run_code と同じ形の結果を返す。"""
    request = {"files": files_of(code, item)}
    if "timeout" in item:
        request["timeout"] = item["timeout"]
    if check is None:
        return runner.handle_request(request)
    result = runner.handle_request({**request, "cases": [{**check, "name": "check"}]})
    if "cases" not in result:
        return result
    return {"error": None, "stdout": result["cases"][0]["stdout"], "checks": result["cases"]}


def check_code_item(item: dict) -> str:
    """code_lang と files の書き方の誤り。なければ空文字。"""
    if item["code_lang"] not in CODE_FILES:
        return f"code_lang は {'、'.join(CODE_FILES)} のどれかにしてください（{item['code_lang']!r}）"
    if "stdin" in item:
        return "ウェブの項目に stdin は使えません"
    texts = [item.get(key, "") for key in ("code", "verify_code", "verify_fix")]
    if "files" in item:
        if problem := runner.check_files(item["files"]):
            return problem
        texts += item["files"].values()
    return "外のサーバーの URL があります" if any(EXTERNAL_URL.search(str(text)) for text in texts) else ""


def check_choices(item: dict, choices: list, answer: int, report, where: str) -> None:
    """選択問題の choice_checks：選択肢ごとの確認のうち、正解のものだけが成り立つことを確かめる。"""
    checks = item["choice_checks"]
    if not isinstance(checks, list) or len(checks) != len(choices):
        report.error(where, "choice_checks は選択肢と同じ数だけ書いてください")
        return
    for i, check in enumerate(checks):
        case = check if isinstance(check, dict) and {"steps", "checks", "call", "console"} & set(check) else {"checks": [check]}
        result = run_item(item.get("code", ""), item, case)
        report.verified += 1
        entry = (result.get("checks") or [{}])[0]
        if error := result.get("error") or entry.get("error"):
            report.error(where, f"choice_checks {i + 1} がエラーになります: {error['name']} {error['message']}")
        elif entry.get("passed") != (i == answer):
            report.error(where, f"選択肢 {choices[i]!r} が{'正しくありません' if i == answer else '正しくなってしまいます'}: {entry.get('actual')}")


def _read_folder(folder: Path, names: list, report, where: str) -> dict:
    files = {}
    for path in sorted(folder.iterdir()) if folder.is_dir() else []:
        if path.name not in names:
            report.error(where, f"{folder.name}/{path.name} が files に書いてありません")
            continue
        files[path.name] = path.read_text(encoding="utf-8")
        if EXTERNAL_URL.search(files[path.name]):
            report.error(where, f"{folder.name}/{path.name} に外のサーバーの URL があります")
    if not files:
        report.error(where, f"{folder.name} フォルダにファイルがありません")
    return files


def check_task(task: dict, lesson_dir: Path, report, where: str) -> None:
    """課題。starter/ と solution/ に全ファイル、間違い例のフォルダには正解と違うファイルだけを置く。"""
    if unknown := sorted(set(task) - TASK_KEYS):
        report.warn(where, f"知らない項目があります: {unknown}")
    if missing := sorted(TASK_KEYS - set(task)):
        report.error(where, f"{', '.join(missing)} がありません")
        return
    if not isinstance(task["prompt"], str) or not task["prompt"].strip():
        report.error(where, "prompt（課題文）が空です")
    names = task["files"]
    if not isinstance(names, list) or not names or not all(isinstance(one, str) and runner.FILE_NAME.fullmatch(one) for one in names):
        report.error(where, "files（ファイル名のリスト）が正しくありません")
        return
    if problems := runner.check_cases(task["tests"]):
        for problem in problems:
            report.error(where, problem)
        return
    test_names = [case["name"] for case in task["tests"]]
    if len(set(test_names)) != len(test_names):
        report.error(where, "同じ名前のテストがあります")

    def grade(files: dict, at: str) -> dict | None:
        result = runner.handle_request({"files": files, "cases": task["tests"]})
        report.verified += 1
        if "cases" not in result:
            report.error(at, f"採点できません: {(result.get('error') or {}).get('message')}")
            return None
        return result

    solution = _read_folder(lesson_dir / "solution", names, report, f"{where} 正解コード")
    starter = _read_folder(lesson_dir / "starter", names, report, f"{where} 最初のコード")
    for label, files in (("正解コード", solution), ("最初のコード", starter)):
        if files and set(files) != set(names):
            report.error(f"{where} {label}", f"足りないファイルがあります: {sorted(set(names) - set(files))}")
    if not solution or not starter:
        return
    if result := grade(solution, f"{where} 正解コード"):
        for case in result["cases"]:
            if not case["passed"]:
                error = case["error"] or {}
                detail = f"{error.get('file')} {error.get('line')} 行目 {error.get('message')}" if error else f"実際の結果 {case['actual']!r}"
                report.error(f"{where} 正解コード", f"テスト「{case['name']}」に通りません: {detail}")
    if (result := grade(starter, f"{where} 最初のコード")) and result["passed"]:
        report.error(f"{where} 最初のコード", "何も書かなくても全テストに通ってしまいます")

    wrongs = task["wrong_solutions"]
    if not isinstance(wrongs, list) or not wrongs:
        report.error(where, "wrong_solutions（わざと間違えたコード）を1つ以上書いてください。テストが甘くないかを確かめます")
        return
    for number, wrong in enumerate(wrongs, 1):
        at = f"{where} 間違い例{number}"
        if not isinstance(wrong, dict) or set(wrong) != {"folder", "why", "fails"} or not wrong["why"] or not wrong["fails"]:
            report.error(at, "folder（フォルダ名）、why（間違いの理由）、fails（落ちるはずのテスト名）を書いてください")
            continue
        if not re.fullmatch(r"wrong_[a-z0-9_]+", str(wrong["folder"])):
            report.error(at, "folder は wrong_ で始まる英数字の名前にしてください")
            continue
        if unknown := sorted(set(wrong["fails"]) - set(test_names)):
            report.error(at, f"知らないテスト名があります: {unknown}")
            continue
        changed = _read_folder(lesson_dir / wrong["folder"], names, report, at)
        if not changed or not (result := grade({**solution, **changed}, at)):
            continue
        failed = {case["name"] for case in result["cases"] if not case["passed"]}
        if failed != set(wrong["fails"]):
            report.error(at, f"落ちるテストが違います。書いてある {sorted(wrong['fails'])} / 実際 {sorted(failed)}")
