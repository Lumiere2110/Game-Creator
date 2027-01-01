import heapq
from dataclasses import dataclass

MOVES = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}
RESERVE = 5  # 計算ちょうどではなく、少し余裕を残す


@dataclass(frozen=True)
class SectorMap:
    """地形を担当する：通れるか、いくらかかるか。"""
    terrain: list
    terrain_costs: dict

    def step_cost(self, pos):
        x, y = pos
        if not (0 <= y < len(self.terrain) and 0 <= x < len(self.terrain[0])):
            return None
        return self.terrain_costs.get(self.terrain[y][x])

    def find_path(self, start, goals, penalties):
        # (エネルギー, 着いた目標, 最初の一歩) を返す。行けなければ None
        # s11 の find_path を、self.step_cost を使って書き直そう
        return None


@dataclass(frozen=True)
class ThreatMap:
    """ドローンを担当する：どこが、どれくらい危ないか。"""
    sector: SectorMap
    drones: list

    def active(self):
        return [drone for drone in self.drones if drone["state"] != "stunned"]

    def penalties(self):
        result = {}
        for drone in self.active():
            x, y = drone["pos"]
            dx, dy = MOVES[drone["dir"]]
            for step in range(1, drone["vision_range"] + 1):
                cell = (x + dx * step, y + dy * step)
                if self.sector.step_cost(cell) is None:
                    break
                result[cell] = result.get(cell, 0) + 3
            for dx, dy in MOVES.values():
                near = (x + dx, y + dy)
                result[near] = result.get(near, 0) + 30
            result[(x, y)] = 1000
        return result

    def is_near(self, pos, radius):
        for drone in self.active():
            x, y = drone["pos"]
            if abs(pos[0] - x) + abs(pos[1] - y) <= radius:
                return True
        return False


def is_good_cache(cache, energy, max_energy, cost):
    # s10 の3条件：着ける・失敗しても尽きない・得をする
    return False


def choose_supply(state, sector, penalties):
    # 取ってよいキャッシュのうち、一番近いものへの最初の一歩を返す
    # state["caches"] のうち、is_good_cache が True で一番近いものを選ぼう
    return None


def update(state):
    sector = SectorMap(state["terrain"], state["terrain_costs"])
    threat = ThreatMap(sector, state["drones"])
    # 1. 緊急：近くのドローンをパルスで止める
    # 2. コア（なければ出口）への道を探し、帰りまでに必要なエネルギーを見積もる
    # 3. 足りなければ補給へ向かう。補給先がなければ、安全な通常床で待つ
    # 4. 目標へ進む
    return "wait"
