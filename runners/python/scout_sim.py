"""セクター探索（scout）の盤面シミュレータ（Python 採点・教材検証の共通実装）。

client/scripts/scout_game.gd とルールを完全にそろえ、
tests/fixtures/scout_rules_golden.json の共有ゴールデンテストで一致を保つ。

1ティックの処理順：
1. スカウトの行動（移動・待機・電磁パルス）
2. 動ける（スタンしていない）ドローンのいるマスへ入っていれば捕獲。正面のすれ違いもここで捕まる
3. コアの回収、補給キャッシュ、脱出の判定
4. ドローンを配列順に1体ずつ：移動 → 捕獲の判定 → 視界の判定
5. パルスの待ち時間とスタンの残りを減らし、エネルギー切れと最大ティックを調べる
どの終わり方でも、最後のティックを数える（tick は必ず 1 増える）。
"""

import json
import random
from collections import deque
from pathlib import Path

DIRECTIONS = ("up", "down", "left", "right")
ACTIONS = DIRECTIONS + ("wait", "pulse")
DIR_VECTORS = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}
WALL = "#"
BOARD_KEYS = {"width", "height", "terrain", "initial_pos", "exit", "cores", "caches", "drones"}
POSITIVE_RULES = {"initial_energy", "max_energy", "pulse_cooldown_ticks", "pulse_stun_ticks", "alert_duration", "max_ticks"}
RULES_KEYS = POSITIVE_RULES | {
    "terrain_costs", "bump_cost", "wait_recover", "hazard_wait_cost", "failed_pulse_cost", "pulse_cost", "pulse_radius",
    "points_per_core", "energy_bonus_per_point",
}
REQUIRE_KEYS = {"escaped", "no_capture", "min_cores", "min_energy_left", "min_score", "min_ticks_survived"}
FINISHED_STATUSES = frozenset({"gameover", "clear", "stopped", "error"})


def default_config_path() -> Path:
    return Path(__file__).resolve().parents[2] / "content" / "genres" / "scout" / "config.json"


def load_genre_config(path: Path | str | None = None) -> dict:
    """ルールの数値の正本は config.json だけなので、読めないときは代わりを使わずに失敗させる。"""
    return json.loads(Path(path or default_config_path()).read_text(encoding="utf-8"))


def _cell(raw) -> tuple[int, int]:
    return (int(raw[0]), int(raw[1]))


def _distance(a: tuple[int, int], b: tuple[int, int]) -> int:
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def _is_int(value) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def check_board(board: object, rules: object) -> list[str]:
    """board と rules の誤りを返す。置いた物が壁の中や行けない場所にないことも確かめる。"""
    for part, value, keys in (("board", board, BOARD_KEYS), ("rules", rules, RULES_KEYS)):
        if not isinstance(value, dict):
            return [f"{part} が辞書ではありません"]
        if set(value) != keys:
            return [f"{part} の項目が違います（足りない: {sorted(keys - set(value))} / 知らない: {sorted(set(value) - keys)}）"]
    problems = []
    costs = rules["terrain_costs"]
    if not isinstance(costs, dict) or set(costs) != {".", "=", "!"} or not all(_is_int(one) and one >= 1 for one in costs.values()):
        problems.append("terrain_costs は . と = と ! の3つに 1 以上の整数を付けてください")
    for key in sorted(RULES_KEYS - {"terrain_costs"}):
        if not _is_int(rules[key]) or rules[key] < (1 if key in POSITIVE_RULES else 0):
            problems.append(f"{key} の値が正しくありません（{rules[key]!r}）")
    terrain = board["terrain"]
    if (not isinstance(terrain, list) or len(terrain) != board["height"] or len(terrain) < 3
            or not all(isinstance(row, str) and len(row) == board["width"] and len(row) >= 3 and set(row) <= set(".#=!")
                       for row in terrain)):
        return [*problems, "terrain は height 行・width 文字で、. # = ! だけを使ってください"]
    if {*terrain[0], *terrain[-1], *(row[0] for row in terrain), *(row[-1] for row in terrain)} != {WALL}:
        return [*problems, "terrain の外側は全部 # にしてください"]
    if not all(isinstance(board[key], list) for key in ("cores", "caches", "drones")):
        return [*problems, "cores・caches・drones はリストにしてください"]

    def is_open(cell) -> bool:
        return (isinstance(cell, list) and len(cell) == 2 and all(map(_is_int, cell))
                and 0 <= cell[0] < board["width"] and 0 <= cell[1] < board["height"] and terrain[cell[1]][cell[0]] != WALL)

    placed = [("initial_pos", board["initial_pos"]), ("exit", board["exit"]), *(("cores", cell) for cell in board["cores"])]
    for cache in board["caches"]:
        if (not isinstance(cache, dict) or set(cache) != {"pos", "kind", "energy", "penalty", "success_prob"}
                or cache["kind"] not in ("stable", "unstable") or not _is_int(cache["energy"]) or not _is_int(cache["penalty"])
                or not isinstance(cache["success_prob"], (int, float)) or not 0 <= cache["success_prob"] <= 1):
            problems.append(f"caches の書き方が正しくありません: {cache!r}")
            continue
        placed.append(("caches", cache["pos"]))
    problems += [f"{name} の {cell!r} が壁の中か盤面の外です" for name, cell in placed if not is_open(cell)]
    for drone in board["drones"]:
        if (not isinstance(drone, dict) or set(drone) != {"id", "vision_range", "dir", "route"} or not isinstance(drone["id"], str)
                or not _is_int(drone["vision_range"]) or drone["dir"] not in DIRECTIONS
                or not isinstance(drone["route"], list) or not drone["route"]):
            problems.append(f"drones の書き方が正しくありません: {drone!r}")
            continue
        for number, cell in enumerate(drone["route"]):
            near = drone["route"][number - 1]
            if not is_open(cell):
                problems.append(f"{drone['id']} の巡回路の {cell!r} が壁の中か盤面の外です")
            elif len(drone["route"]) > 1 and is_open(near) and _distance(near, cell) != 1:
                problems.append(f"{drone['id']} の巡回路の {near} と {cell} が隣り合っていません")
    if problems:
        return problems
    sim = ScoutSim({"board": board, "rules": rules})
    return [f"{name} の {cell} へ行ける道がありません" for name, cell in placed
            if tuple(cell) != sim.pos and not sim.first_step(sim.pos, tuple(cell))]


def check_spec(spec: dict) -> list[str]:
    """採点の sim テストのうち、このジャンルだけの項目の誤りを返す。"""
    config = load_genre_config()
    board, rules = spec.get("board", {}), spec.get("rules", {})
    if not isinstance(board, dict) or not isinstance(rules, dict):
        return ["board と rules は辞書にしてください"]
    board = {**config["board"], **board}
    if "terrain" in spec.get("board", {}) and isinstance(board["terrain"], list) and board["terrain"]:
        board.update(height=len(board["terrain"]), width=len(str(board["terrain"][0])))
    problems = check_board(board, {**config["rules"], **rules})
    rolls = spec.get("rolls", [])
    if not isinstance(rolls, list) or not all(isinstance(one, (int, float)) and 0 <= one < 1 for one in rolls):
        problems.append("rolls は 0 以上 1 未満の数のリストにしてください")
    inputs = spec.get("inputs", {})
    if not isinstance(inputs, dict) or not all(key.isdecimal() and value in ACTIONS for key, value in inputs.items()):
        problems.append("inputs は {\"ティック番号\": 行動} の形にしてください")
    require = spec.get("require")
    if not isinstance(require, dict) or not require or not set(require) <= REQUIRE_KEYS:
        return [*problems, f"require に使えるのは {sorted(REQUIRE_KEYS)} です"]
    for key, value in require.items():
        if not (value is True if key in ("escaped", "no_capture") else _is_int(value) and value >= 0):
            problems.append(f"require.{key} の値が正しくありません")
    return problems


class ScoutSim:
    def __init__(self, config: dict | None = None, *, board: dict | None = None, rules: dict | None = None,
                 rolls: list | None = None, seed: int | None = None) -> None:
        """board / rules は config の値を項目ごとに上書きする。rolls は不安定なキャッシュの乱数を固定する。"""
        base = config if config is not None else load_genre_config()
        self.board: dict = {**base["board"], **(board or {})}
        self.rules: dict = {**base["rules"], **(rules or {})}
        self.terrain: list[str] = [str(row) for row in self.board["terrain"]]
        self.height = len(self.terrain)
        self.width = len(self.terrain[0])
        self.exit = _cell(self.board["exit"])
        self.default_seed = int(base.get("default_seed", 42))
        self._scripted_rolls = [float(one) for one in rolls or []]
        self.reset(seed)

    def reset(self, seed: int | None = None) -> None:
        self.current_seed = self.default_seed if seed is None else int(seed)
        self._rng = random.Random(self.current_seed)
        self._rolls = deque(self._scripted_rolls)
        self.tick = 0
        self.score = 0
        self.status = "ready"
        self.end_reason = ""
        self.pos = _cell(self.board["initial_pos"])
        self.max_energy = int(self.rules["max_energy"])
        self.energy = min(self.max_energy, int(self.rules["initial_energy"]))
        self.pulse_cooldown = 0
        self.cores_collected = 0
        self.cores = [_cell(one) for one in self.board.get("cores", [])]
        self.caches = [{"pos": _cell(one["pos"]), "kind": str(one["kind"]), "energy": int(one["energy"]),
                        "penalty": int(one.get("penalty", 0)), "success_prob": float(one.get("success_prob", 1.0))}
                       for one in self.board.get("caches", [])]
        self.drones = [{"id": str(one["id"]), "pos": _cell(one["route"][0]), "dir": str(one["dir"]), "state": "patrol",
                        "stun_ticks": 0, "alert_ticks": 0, "vision_range": int(one["vision_range"]),
                        "route": [_cell(cell) for cell in one["route"]], "route_index": 0}
                       for one in self.board.get("drones", [])]

    @property
    def phase(self) -> str:
        return "collect" if self.cores else "extract"

    def is_finished(self) -> bool:
        return self.status in FINISHED_STATUSES

    def is_open(self, cell: tuple[int, int]) -> bool:
        x, y = cell
        return 0 <= x < self.width and 0 <= y < self.height and self.terrain[y][x] != WALL

    def vision_cells(self, drone: dict) -> set[tuple[int, int]]:
        """スタンしていないドローンが見つけられるマス（隣の4マスと、正面の壁までのマス）。"""
        x, y = drone["pos"]
        cells = {(x + dx, y + dy) for dx, dy in DIR_VECTORS.values() if self.is_open((x + dx, y + dy))}
        dx, dy = DIR_VECTORS[drone["dir"]]
        for step in range(1, drone["vision_range"] + 1):
            cell = (x + dx * step, y + dy * step)
            if not self.is_open(cell):
                break
            cells.add(cell)
        return cells

    def build_state(self, input_value: str | None = None) -> dict:
        """ランナー（worker.py --session）へ渡す JSON 形式の state 辞書を作る。"""
        return {
            "width": self.width,
            "height": self.height,
            "tick": self.tick,
            "score": self.score,
            "phase": self.phase,
            "player": {"pos": list(self.pos), "energy": self.energy, "max_energy": self.max_energy,
                       "pulse_cooldown": self.pulse_cooldown},
            "terrain": list(self.terrain),
            "terrain_costs": dict(self.rules["terrain_costs"]),
            "cores": [list(one) for one in self.cores],
            "exit": list(self.exit),
            "caches": [{**one, "pos": list(one["pos"])} for one in self.caches],
            "drones": [{key: list(one[key]) if key == "pos" else one[key]
                        for key in ("id", "pos", "dir", "state", "stun_ticks", "alert_ticks", "vision_range")}
                       for one in self.drones],
            "rules": {key: self.rules[key] for key in ("pulse_cost", "pulse_radius", "pulse_cooldown_ticks", "pulse_stun_ticks",
                                                       "wait_recover", "bump_cost", "hazard_wait_cost")},
            "input": input_value,
        }

    def snapshot(self) -> dict:
        """ゴールデンテストで比べる現在の状態。"""
        return {
            "pos": list(self.pos), "energy": self.energy, "cooldown": self.pulse_cooldown, "score": self.score,
            "tick": self.tick, "phase": self.phase, "status": self.status, "end_reason": self.end_reason,
            "cores": len(self.cores), "caches": len(self.caches),
            "drones": [[*one["pos"], one["dir"], one["state"], one["stun_ticks"], one["alert_ticks"]] for one in self.drones],
        }

    def step(self, action: str) -> dict:
        """1ティック進める。戻り値: {ok, status, end_reason}"""
        if self.is_finished():
            return {"ok": False, "status": self.status, "end_reason": self.end_reason}
        if action not in ACTIONS:
            return {"ok": False, "status": self.status, "end_reason": "invalid_action"}
        self.status = "running"
        pulsed = self._act(action)
        if any(one["state"] != "stunned" and one["pos"] == self.pos for one in self.drones):
            return self._finish("gameover", "captured")
        self._collect()
        if not self.cores and self.pos == self.exit:
            self.energy = max(0, self.energy)
            self.score += self.energy * int(self.rules["energy_bonus_per_point"])
            return self._finish("clear", "escaped")
        for drone in self.drones:
            if drone["state"] == "stunned":
                continue
            self._move_drone(drone)
            if drone["pos"] == self.pos:
                return self._finish("gameover", "captured")
            self._look(drone)
        if not pulsed:
            self.pulse_cooldown = max(0, self.pulse_cooldown - 1)
        for drone in self.drones:
            if drone["state"] == "stunned" and not (pulsed and drone["stun_ticks"] == int(self.rules["pulse_stun_ticks"])):
                drone["stun_ticks"] -= 1
                if drone["stun_ticks"] <= 0:
                    drone["stun_ticks"] = 0
                    drone["state"] = "patrol"
        if self.energy <= 0:
            return self._finish("gameover", "energy_empty")
        if self.tick + 1 >= int(self.rules["max_ticks"]):
            return self._finish("gameover", "max_ticks")
        self.tick += 1
        return {"ok": True, "status": self.status, "end_reason": self.end_reason}

    def _finish(self, status: str, reason: str) -> dict:
        self.tick += 1
        self.energy = max(0, self.energy)
        self.status = status
        self.end_reason = reason
        return {"ok": True, "status": status, "end_reason": reason}

    def _act(self, action: str) -> bool:
        """スカウトを動かす。パルスを発動したら True。"""
        rules = self.rules
        if action == "wait":
            tile = self.terrain[self.pos[1]][self.pos[0]]
            if tile == ".":
                self.energy = min(self.max_energy, self.energy + int(rules["wait_recover"]))
            elif tile == "!":
                self.energy -= int(rules["hazard_wait_cost"])
            return False
        if action == "pulse":
            if self.pulse_cooldown > 0 or self.energy < int(rules["pulse_cost"]):
                self.energy -= int(rules["failed_pulse_cost"])
                return False
            self.energy -= int(rules["pulse_cost"])
            self.pulse_cooldown = int(rules["pulse_cooldown_ticks"])
            for drone in self.drones:
                if _distance(drone["pos"], self.pos) <= int(rules["pulse_radius"]):
                    drone.update(state="stunned", stun_ticks=int(rules["pulse_stun_ticks"]), alert_ticks=0)
            return True
        dx, dy = DIR_VECTORS[action]
        cell = (self.pos[0] + dx, self.pos[1] + dy)
        if self.is_open(cell):
            self.pos = cell
            self.energy -= int(rules["terrain_costs"][self.terrain[cell[1]][cell[0]]])
        else:
            self.energy -= int(rules["bump_cost"])
        return False

    def _collect(self) -> None:
        if self.pos in self.cores:
            self.cores.remove(self.pos)
            self.cores_collected += 1
            self.score += int(self.rules["points_per_core"])
        for cache in self.caches:
            if cache["pos"] != self.pos:
                continue
            self.caches.remove(cache)
            if cache["kind"] == "unstable" and self._roll() >= cache["success_prob"]:
                self.energy -= cache["penalty"]
            else:
                self.energy = min(self.max_energy, self.energy + cache["energy"])
            break

    def _roll(self) -> float:
        return self._rolls.popleft() if self._rolls else self._rng.random()

    def _move_drone(self, drone: dict) -> None:
        if drone["state"] == "alert":
            direction = next((one for one in DIRECTIONS if self.is_open(self._next(drone["pos"], one))
                              and _distance(self._next(drone["pos"], one), self.pos) < _distance(drone["pos"], self.pos)
                              and not self._occupied(self._next(drone["pos"], one), drone)), "")
            if direction:
                drone["pos"], drone["dir"] = self._next(drone["pos"], direction), direction
            return
        route = drone["route"]
        goal_index = (drone["route_index"] + 1) % len(route)
        # 巡回路から離れていても（追跡のあとなど）、次の地点へ1マスずつ歩いて戻る
        direction = self.first_step(drone["pos"], route[goal_index])
        if direction and not self._occupied(self._next(drone["pos"], direction), drone):
            drone["pos"], drone["dir"] = self._next(drone["pos"], direction), direction
        if drone["pos"] == route[goal_index]:
            drone["route_index"] = goal_index

    @staticmethod
    def _next(cell: tuple[int, int], direction: str) -> tuple[int, int]:
        dx, dy = DIR_VECTORS[direction]
        return (cell[0] + dx, cell[1] + dy)

    def _occupied(self, cell: tuple[int, int], drone: dict) -> bool:
        return any(one is not drone and one["pos"] == cell for one in self.drones)

    def first_step(self, start: tuple[int, int], goal: tuple[int, int]) -> str:
        """start から goal への最短路の最初の向き。同じ長さなら上・下・左・右の順。同じマスか、行けなければ ""。"""
        distance = {goal: 0}
        queue = deque([goal])
        while queue and start not in distance:
            cell = queue.popleft()
            for one in DIRECTIONS:
                near = self._next(cell, one)
                if self.is_open(near) and near not in distance:
                    distance[near] = distance[cell] + 1
                    queue.append(near)
        if start not in distance or start == goal:
            return ""
        return next(one for one in DIRECTIONS if distance.get(self._next(start, one)) == distance[start] - 1)

    def _look(self, drone: dict) -> None:
        if self.pos in self.vision_cells(drone):
            drone["state"] = "alert"
            drone["alert_ticks"] = int(self.rules["alert_duration"])
        elif drone["state"] == "alert":
            drone["alert_ticks"] -= 1
            if drone["alert_ticks"] <= 0:
                drone["alert_ticks"] = 0
                drone["state"] = "patrol"

    def result(self) -> dict:
        """採点で見せる結果。"""
        return {"ticks": self.tick, "score": self.score, "cores": self.cores_collected, "energy": self.energy,
                "end_reason": self.end_reason}


def meets(actual: dict, require: dict) -> bool:
    """結果が合格の条件をすべて満たすか。"""
    return (not (require.get("escaped") and actual["end_reason"] != "escaped")
            and not (require.get("no_capture") and actual["end_reason"] == "captured")
            and actual["cores"] >= require.get("min_cores", 0)
            and actual["energy"] >= require.get("min_energy_left", 0)
            and actual["score"] >= require.get("min_score", 0)
            and actual["ticks"] >= require.get("min_ticks_survived", 0))
