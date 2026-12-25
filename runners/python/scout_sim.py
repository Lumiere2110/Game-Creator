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
