"""課題の採点。

プレイヤーのコードをテストケースごとに実行し、結果を比べる。
Godot（RunnerClient）も教材の検証ツール（tools/validate）もこの処理を使う。
そのため「検証ツールで確かめた採点」と「プレイヤーが受ける採点」は同じものになる。

テストケースの種類：

    出力を比べる  ：{"name": "...", "stdin": "20\\n15\\n", "stdout": "マスの数: 300\\n"}
    関数を呼ぶ    ：{"name": "...", "call": "next_position", "args": "5, 5, 'up'", "expect": "(5, 4)"}
    引数の保護  ：call か class に "keep_args": true を足すと、渡した引数を書き換えたら不正解にする
    候補のいずれか：{"name": "...", "call": "update", "args": "...", "expect_in": "('up', 'left')"}
    クラスを呼ぶ  ：{"name": "...", "class": "Board", "init_args": "10, 8, []",
                     "method": "is_inside", "args": "(9, 7)", "expect": "True"}
    通し実行(sim) ：{"name": "...", "sim": {"seed": 7, "ticks": 180, "require": {"no_collision": true, "min_targets": 4}}}
                    sim に "genre": "scout" を書くとセクター探索で動かす（書かなければスネーク系）

- 採点では input() のメッセージと入力した文字は出力に含めない。
- 出力は、各行の末尾の空白と、最後の空行を無視して比べる。
- 関数の結果は、タプル・リスト・辞書・集合の中身も含めて再帰的に型が同じで値が一致すれば合格
  （3 と 3.0、(1, 2) と [1, 2]、(3, 4) と (3.0, 4.0) や (True, 4) は別物）。
- "hidden": true のケースは、期待した値をプレイヤーに見せない。
"""

import ast
import sys
import time
from pathlib import Path

_THIS_DIR = str(Path(__file__).resolve().parent)
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

import scout_sim  # noqa: E402
import snake_sim  # noqa: E402

CASE_KEYS = {
    "name", "stdin", "stdout", "call", "class", "init_args", "method",
    "args", "expect", "expect_in", "keep_args", "sim", "hidden",
}
SIM_KEYS = {
    "seed", "ticks", "board", "rules", "targets", "inputs", "require",
    "init_timeout", "tick_timeout", "timeout",
}
SIM_BOARD_KEYS = {"width", "height", "initial_head", "initial_direction", "initial_length", "obstacles"}
SIM_RULES_KEYS = {"allow_reverse", "points_per_target", "max_ticks"}
SIM_REQUIRE_KEYS = {"no_collision", "min_ticks_survived", "min_targets", "min_score"}

SIM_MAX_TICKS = 10_000
SIM_DEFAULT_CASE_TIMEOUT = 10.0
SIM_DEFAULT_TOTAL_TIMEOUT = 20.0
SIM_MAX_TOTAL_TIMEOUT = 30.0
SIM_MAX_STDOUT_CHARS = 4_000
SIM_CPU_GRACE_SECONDS = 2.0


def normalize_output(text: str) -> str:
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").split("\n")]
    while lines and lines[-1] == "":
        lines.pop()
    return "\n".join(lines)


def _is_int(value: object) -> bool:
    return not isinstance(value, bool) and isinstance(value, int)


def _is_number(value: object) -> bool:
    return not isinstance(value, bool) and isinstance(value, (int, float))


def _is_cell(value: object) -> bool:
    return isinstance(value, list) and len(value) == 2 and all(_is_int(c) for c in value)


def _is_literal(text: object) -> bool:
    if not isinstance(text, str):
        return False
    try:
        ast.literal_eval(text)
        return True
    except (ValueError, SyntaxError, TypeError, MemoryError, RecursionError):
        return False


def _is_expect_in_literal(text: object) -> bool:
    if not isinstance(text, str):
        return False
    try:
        value = ast.literal_eval(text)
    except (ValueError, SyntaxError, TypeError, MemoryError, RecursionError):
        return False
    return type(value) in (tuple, list, set, frozenset) and len(value) >= 1


def _check_sim_spec(sim: object, where: str, problems: list) -> None:
    if not isinstance(sim, dict):
        problems.append(f"{where} の sim が辞書ではありません")
        return
    genre = sim.get("genre", "snake")
    if genre not in ("snake", "scout"):
        problems.append(f"{where} の sim.genre が正しくありません: {genre!r}")
        return
    allowed = SIM_KEYS | {"genre"} if genre == "snake" else (SIM_KEYS - {"targets"}) | {"genre", "rolls"}
    unknown = sorted(set(sim) - allowed)
    if unknown:
        problems.append(f"{where} の sim に知らない項目があります: {unknown}")

    ticks = sim.get("ticks")
    if not _is_int(ticks) or not 1 <= ticks <= SIM_MAX_TICKS:
        problems.append(f"{where} の sim.ticks は 1〜{SIM_MAX_TICKS} の整数にしてください")

    if "seed" in sim and not _is_int(sim["seed"]):
        problems.append(f"{where} の sim.seed は整数にしてください")

    if "init_timeout" in sim and (not _is_number(sim["init_timeout"]) or not 0 < sim["init_timeout"] <= 5.0):
        problems.append(f"{where} の sim.init_timeout は 0 より大きく 5 秒以下にしてください")
    if "tick_timeout" in sim and (not _is_number(sim["tick_timeout"]) or not 0 < sim["tick_timeout"] <= 1.0):
        problems.append(f"{where} の sim.tick_timeout は 0 より大きく 1 秒以下にしてください")
    if "timeout" in sim and (not _is_number(sim["timeout"]) or not 0 < sim["timeout"] <= SIM_MAX_TOTAL_TIMEOUT):
        problems.append(f"{where} の sim.timeout は 0 より大きく {SIM_MAX_TOTAL_TIMEOUT:g} 秒以下にしてください")

    if genre == "scout":
        problems += [f"{where} の sim：{problem}" for problem in scout_sim.check_spec(sim)]
        return

    if "board" in sim:
        board = sim["board"]
        if not isinstance(board, dict):
            problems.append(f"{where} の sim.board が辞書ではありません")
        else:
            b_unknown = sorted(set(board) - SIM_BOARD_KEYS)
            if b_unknown:
                problems.append(f"{where} の sim.board に知らない項目があります: {b_unknown}")
            board_valid = True
            for dim in ("width", "height"):
                if dim in board and (not _is_int(board[dim]) or board[dim] < 2):
                    problems.append(f"{where} の sim.board.{dim} は 2 以上の整数にしてください")
                    board_valid = False
            if "initial_head" in board and not _is_cell(board["initial_head"]):
                problems.append(f"{where} の sim.board.initial_head は [x, y] の整数2要素にしてください")
                board_valid = False
            if "initial_direction" in board and board["initial_direction"] not in snake_sim.DIRECTIONS:
                problems.append(f"{where} の sim.board.initial_direction が不正です")
                board_valid = False
            if "initial_length" in board and (not _is_int(board["initial_length"]) or board["initial_length"] < 1):
                problems.append(f"{where} の sim.board.initial_length は 1 以上の整数にしてください")
                board_valid = False
            if "obstacles" in board:
                obs = board["obstacles"]
                if not isinstance(obs, list) or not all(_is_cell(cell) for cell in obs):
                    problems.append(f"{where} の sim.board.obstacles は [x, y] のリストにしてください")
                    board_valid = False
            if board_valid and not b_unknown:
                base_board = dict(snake_sim.DEFAULT_GENRE_CONFIG["board"])
                base_board.update(board)
                bw, bh = int(base_board["width"]), int(base_board["height"])
                hx, hy = int(base_board["initial_head"][0]), int(base_board["initial_head"][1])
                dx, dy = snake_sim.DIR_VECTORS[base_board["initial_direction"]]
                for seg in range(int(base_board["initial_length"])):
                    cx, cy = hx - dx * seg, hy - dy * seg
                    if not (0 <= cx < bw and 0 <= cy < bh):
                        problems.append(f"{where} の sim.board の初期の体 ({cx}, {cy}) が盤面の外です")
                        break

    if "rules" in sim:
        rules = sim["rules"]
        if not isinstance(rules, dict):
            problems.append(f"{where} の sim.rules が辞書ではありません")
        else:
            r_unknown = sorted(set(rules) - SIM_RULES_KEYS)
            if r_unknown:
                problems.append(f"{where} の sim.rules に知らない項目があります: {r_unknown}")
            if "allow_reverse" in rules and not isinstance(rules["allow_reverse"], bool):
                problems.append(f"{where} の sim.rules.allow_reverse は true か false にしてください")
            if "points_per_target" in rules and (not _is_int(rules["points_per_target"]) or rules["points_per_target"] < 0):
                problems.append(f"{where} の sim.rules.points_per_target は 0 以上の整数にしてください")
            if "max_ticks" in rules and (not _is_int(rules["max_ticks"]) or rules["max_ticks"] < 1):
                problems.append(f"{where} の sim.rules.max_ticks は 1 以上の整数にしてください")

    if "targets" in sim:
        targets = sim["targets"]
        if not isinstance(targets, list) or not all(_is_cell(cell) for cell in targets):
            problems.append(f"{where} の sim.targets は [x, y] のリストにしてください")

    if "inputs" in sim:
        inputs = sim["inputs"]
        if not isinstance(inputs, dict):
            problems.append(f"{where} の sim.inputs は辞書にしてください")
        else:
            for k, v in inputs.items():
                if not isinstance(k, str) or not (k.isascii() and k.isdigit()):
                    problems.append(f"{where} の sim.inputs のキー {k!r} は 0 以上の整数文字列にしてください")
                    break
                if v not in snake_sim.DIRECTIONS:
                    problems.append(f"{where} の sim.inputs[{k!r}] が不正な向きです: {v!r}")
                    break

    req = sim.get("require")
    if not isinstance(req, dict) or not req:
        problems.append(f"{where} の sim.require に1つ以上の合格条件を書いてください")
    else:
        q_unknown = sorted(set(req) - SIM_REQUIRE_KEYS)
        if q_unknown:
            problems.append(f"{where} の sim.require に知らない項目があります: {q_unknown}")
        if "no_collision" in req and not isinstance(req["no_collision"], bool):
            problems.append(f"{where} の sim.require.no_collision は true か false にしてください")
        for key in ("min_ticks_survived", "min_targets", "min_score"):
            if key in req and (not _is_int(req[key]) or req[key] < 0):
                problems.append(f"{where} の sim.require.{key} は 0 以上の整数にしてください")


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
        if "hidden" in case and not isinstance(case["hidden"], bool):
            problems.append(f"{where} の hidden は true か false にしてください")
        if not isinstance(case.get("stdin", ""), str):
            problems.append(f"{where} の stdin が文字列ではありません")

        has_stdout = "stdout" in case
        has_call = "call" in case
        has_class = "class" in case
        has_sim = "sim" in case
        kind_count = sum((has_stdout, has_call, has_class, has_sim))
        if kind_count != 1:
            problems.append(f"{where} は stdout・call・class・sim のどれか1つを書いてください")
            continue

        if has_stdout:
            if not isinstance(case["stdout"], str):
                problems.append(f"{where} の stdout が文字列ではありません")
            extra = sorted(set(case) & {"args", "init_args", "method", "expect", "expect_in", "keep_args"})
            if extra:
                problems.append(f"{where} の stdout テストには使えない項目があります: {extra}")
            continue

        if has_sim:
            extra = sorted(set(case) & {"stdin", "args", "init_args", "method", "expect", "expect_in", "keep_args"})
            if extra:
                problems.append(f"{where} の sim テストには使えない項目があります: {extra}")
            _check_sim_spec(case["sim"], where, problems)
            continue

        if has_call:
            if not isinstance(case["call"], str) or not case["call"].isidentifier():
                problems.append(f"{where} の call が関数名になっていません")
            extra = sorted(set(case) & {"init_args", "method"})
            if extra:
                problems.append(f"{where} の call テストには使えない項目があります: {extra}")
        else:  # has_class
            if not isinstance(case["class"], str) or not case["class"].isidentifier():
                problems.append(f"{where} の class がクラス名になっていません")
            if not isinstance(case.get("method"), str) or not case["method"].isidentifier():
                problems.append(f"{where} の method がメソッド名になっていません")
            init_args = case.get("init_args", "")
            if not isinstance(init_args, str) or (init_args.strip() and not _is_literal(f"({init_args},)")):
                problems.append(f"{where} の init_args を Python の値として読めません")

        args = case.get("args", "")
        if not isinstance(args, str) or (args.strip() and not _is_literal(f"({args},)")):
            problems.append(f"{where} の args を Python の値として読めません")
        if not isinstance(case.get("keep_args", False), bool):
            problems.append(f"{where} の keep_args は true か false にしてください")
        has_expect = "expect" in case
        has_expect_in = "expect_in" in case
        if has_expect == has_expect_in:
            problems.append(f"{where} は expect か expect_in のどちらか一方を書いてください")
        elif has_expect and not _is_literal(case.get("expect")):
            problems.append(f"{where} の expect を Python の値として読めません")
        elif has_expect_in and not _is_expect_in_literal(case.get("expect_in")):
            problems.append(f"{where} の expect_in は1つ以上の候補（タプル・リスト・集合のリテラル）にしてください")
    return problems


def _meets_sim_require(actual: dict, require: dict) -> bool:
    if require.get("no_collision") and actual["end_reason"] in snake_sim.COLLISION_REASONS:
        return False
    if "min_ticks_survived" in require and actual["ticks"] < require["min_ticks_survived"]:
        return False
    if "min_targets" in require and actual["targets"] < require["min_targets"]:
        return False
    if "min_score" in require and actual["score"] < require["min_score"]:
        return False
    return True


def _sim_timeout_error(message: str) -> dict:
    return {
        "kind": "limit",
        "name": "Timeout",
        "message": message,
        "file": None,
        "line": None,
        "column": None,
        "traceback": [],
    }


def sim_case_steps(
    code: str,
    case: dict,
    *,
    genre_config: dict | None,
    sim_deadline: float,
    total_budget: float,
):
    """盤面を使うテスト1件を進めるジェネレーター。戻り値が採点結果になる。

    最初にセッションの設定（辞書）を yield し、start() の結果を受け取る。そのあとは (ティック番号, state) を
    yield し、tick() の結果を受け取る。セッションの動かし方が違うブラウザー版（runners/browser/bridge.py）と共用する。
    """
    hidden = bool(case.get("hidden", False))
    sim_spec = case["sim"]
    require_spec = sim_spec["require"]
    is_scout = sim_spec.get("genre") == "scout"
    if is_scout:
        cfg = scout_sim.load_genre_config()
    else:
        cfg = genre_config if isinstance(genre_config, dict) else snake_sim.load_genre_config()
    timing = cfg.get("timing") if isinstance(cfg.get("timing"), dict) else {}
    entry_name = str(cfg.get("entry_function", "update"))
    raw_actions = cfg.get("actions")
    actions = list(raw_actions) if isinstance(raw_actions, list) and raw_actions else list(snake_sim.DIRECTIONS)

    if is_scout:
        sim = scout_sim.ScoutSim(cfg, board=sim_spec.get("board"), rules=sim_spec.get("rules"),
                                 rolls=sim_spec.get("rolls"), seed=sim_spec.get("seed"))
    else:
        sim = snake_sim.SnakeSim(
            config=cfg,
            board=sim_spec.get("board"),
            rules=sim_spec.get("rules"),
            targets=sim_spec.get("targets"),
            seed=sim_spec.get("seed"),
        )

    def make_entry(error: dict | None, stdout_text: str) -> dict:
        actual = sim.result() if is_scout else {
            "ticks": sim.tick,
            "score": sim.score,
            "targets": sim.targets_collected,
            "end_reason": sim.end_reason,
        }
        return {
            "name": case["name"],
            "hidden": hidden,
            "kind": "sim",
            "passed": error is None and (scout_sim.meets if is_scout else _meets_sim_require)(actual, require_spec),
            "error": error,
            "require": {} if hidden else dict(require_spec),
            "actual": actual,
            "stdout": stdout_text,
        }

    remaining = sim_deadline - time.monotonic()
    if remaining <= 0:
        sim.status = "error"
        sim.end_reason = "error"
        return make_entry(
            _sim_timeout_error(f"採点全体の制限時間（{total_budget:g} 秒）を超えました。"),
            "",
        )

    case_timeout = min(float(sim_spec.get("timeout", SIM_DEFAULT_CASE_TIMEOUT)), remaining)
    init_timeout = min(float(sim_spec.get("init_timeout", timing.get("init_timeout_sec", 2.0))), case_timeout)
    tick_timeout = min(float(sim_spec.get("tick_timeout", timing.get("tick_timeout_sec", 0.2))), case_timeout)
    cpu_limit = min(float(timing.get("cpu_limit_sec", 30.0)), case_timeout + SIM_CPU_GRACE_SECONDS)
    memory_bytes = int(timing.get("memory_limit_mb", 256)) * 1024 * 1024

    raw_inputs = sim_spec.get("inputs") or {}
    inputs_map = {int(k): v for k, v in raw_inputs.items()}
    stdout_parts: list[str] = []
    stdout_len = 0

    def append_stdout(chunk: str) -> None:
        nonlocal stdout_len
        if not chunk or stdout_len >= SIM_MAX_STDOUT_CHARS:
            return
        piece = chunk[: SIM_MAX_STDOUT_CHARS - stdout_len]
        stdout_parts.append(piece)
        stdout_len += len(piece)

    error = None
    init_res = yield {
        "entry": entry_name,
        "init_timeout": init_timeout,
        "tick_timeout": tick_timeout,
        "session_timeout": case_timeout,
        "cpu_limit": cpu_limit,
        "memory_bytes": memory_bytes,
        "actions": actions,
    }
    if init_res is None:
        sim.status = "error"
        sim.end_reason = "error"
        return make_entry(
            {
                "kind": "crash",
                "name": "RunnerCrash",
                "message": "シミュレーション採点用のセッション機能が利用できません。",
                "file": None,
                "line": None,
                "column": None,
                "traceback": [],
            },
            "",
        )

    append_stdout(init_res.get("stdout", ""))
    if not init_res.get("ok"):
        error = init_res.get("error")
        sim.status = "error"
        sim.end_reason = "error"
    else:
        for tick_idx in range(sim_spec["ticks"]):
            if sim.is_finished():
                break
            if (
                sim_spec.get("targets") and not sim.has_target
                and sim.tick >= require_spec.get("min_ticks_survived", 0)
            ):
                break  # 固定の目標をすべて取り、必要なティック数も過ぎたら、通しテストを終える
            if time.monotonic() >= sim_deadline:
                error = _sim_timeout_error(f"採点全体の制限時間（{total_budget:g} 秒）を超えました。")
                sim.status = "error"
                sim.end_reason = "error"
                break
            inp = inputs_map.get(tick_idx)
            tick_res = yield tick_idx, sim.build_state(inp)
            append_stdout(tick_res.get("stdout", ""))
            if not tick_res.get("ok"):
                error = tick_res.get("error")
                sim.status = "error"
                sim.end_reason = "error"
                break
            step_res = sim.step(tick_res.get("action"))
            if not step_res.get("ok"):
                error = {
                    "kind": "game",
                    "name": "InvalidAction",
                    "message": f"使えない向きが返されました: {tick_res.get('action')!r}",
                    "file": "main.py",
                    "line": None,
                    "column": None,
                    "traceback": [],
                }
                sim.status = "error"
                sim.end_reason = "error"
                break

    return make_entry(error, "".join(stdout_parts))


def _grade_sim_case(code: str, case: dict, *, session_cls, **options) -> dict:
    """盤面を使うテスト1件を、runner.py の GameSession で動かして採点する。"""
    steps = sim_case_steps(code, case, **options)
    try:
        session_options = next(steps)
        if session_cls is None:
            steps.send(None)
        with session_cls(**session_options) as session:
            seq, state = steps.send(session.start(code=code))
            while True:
                seq, state = steps.send(session.tick(seq, state))
    except StopIteration as done:
        return done.value


def grade(
    code: str,
    cases: list,
    timeout: float,
    run_code,
    *,
    session_cls=None,
    genre_config: dict | None = None,
    sim_total_timeout: float | None = None,
) -> dict:
    """run_code / session_cls は runner から受け取る（循環 import を避けるため）。"""
    results = []
    total_budget = (
        SIM_DEFAULT_TOTAL_TIMEOUT
        if sim_total_timeout is None
        else max(0.1, min(float(sim_total_timeout), SIM_MAX_TOTAL_TIMEOUT))
    )
    sim_deadline: float | None = None

    for case in cases:
        if "sim" in case:
            if sim_deadline is None:
                sim_deadline = time.monotonic() + total_budget
            results.append(_grade_sim_case(
                code,
                case,
                session_cls=session_cls,
                genre_config=genre_config,
                sim_deadline=sim_deadline,
                total_budget=total_budget,
            ))
            continue

        is_class = "class" in case
        is_call = ("call" in case) or is_class
        if is_class:
            check_keys = ("class", "init_args", "method", "args", "expect", "expect_in", "keep_args")
            checks = [{k: case[k] for k in check_keys if k in case}]
            call_label = f"{case['class']}({case.get('init_args', '')}).{case['method']}({case.get('args', '')})"
        elif is_call:
            check_keys = ("call", "args", "expect", "expect_in", "keep_args")
            checks = [{k: case[k] for k in check_keys if k in case}]
            call_label = f"{case['call']}({case.get('args', '')})"
        else:
            checks = None
            call_label = None

        run = run_code(code, timeout, stdin=case.get("stdin", ""), checks=checks, grading=True)
        hidden = bool(case.get("hidden", False))
        expected_text = None
        if not hidden:
            if is_call:
                expected_text = case["expect"] if "expect" in case else case["expect_in"]
            else:
                expected_text = case["stdout"]
        entry = {
            "name": case["name"],
            "hidden": hidden,
            "kind": "call" if is_call else "stdout",
            "passed": False,
            "expected": expected_text,
            "actual": None,
            "stdout": run.get("stdout", ""),
            "error": run.get("error"),
        }
        if is_call:
            entry["call"] = call_label
            if "expect_in" in case:
                entry["expect_in"] = None if hidden else case["expect_in"]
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
