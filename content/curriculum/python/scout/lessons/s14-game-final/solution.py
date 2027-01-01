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
        best = {start: 0}
        heap = [(0, 0, start, "wait")]
        while heap:
            score, energy, pos, first = heapq.heappop(heap)
            if score > best[pos]:
                continue
            if pos in goals:
                return energy, pos, first
            for direction, (dx, dy) in MOVES.items():
                nxt = (pos[0] + dx, pos[1] + dy)
                cost = self.step_cost(nxt)
                if cost is None:
                    continue
                new_score = score + cost + penalties.get(nxt, 0)
                if nxt not in best or new_score < best[nxt]:
                    best[nxt] = new_score
                    next_first = direction if pos == start else first
                    heapq.heappush(heap, (new_score, energy + cost, nxt, next_first))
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
    after_move = energy - cost
    if after_move <= 0:
        return False
    prob = 1.0 if cache["kind"] == "stable" else cache["success_prob"]
    penalty = 0 if cache["kind"] == "stable" else cache["penalty"]
    if prob < 1.0 and after_move - penalty <= 0:
        return False
    gain = min(max_energy, after_move + cache["energy"]) - after_move
    return prob * gain - (1 - prob) * penalty - cost > 0


def choose_supply(state, sector, penalties):
    # 取ってよいキャッシュのうち、一番近いものへの最初の一歩を返す
    player = state["player"]
    candidates = []
    for cache in state["caches"]:
        path = sector.find_path(player["pos"], [cache["pos"]], penalties)
        if path and is_good_cache(cache, player["energy"], player["max_energy"], path[0]):
            candidates.append((path[0], path[2]))
    if candidates:
        return min(candidates)[1]
    return None


def update(state):
    player = state["player"]
    rules = state["rules"]
    pos = player["pos"]
    sector = SectorMap(state["terrain"], state["terrain_costs"])
    threat = ThreatMap(sector, state["drones"])

    # 1. 緊急：近くのドローンを止める
    can_pulse = player["pulse_cooldown"] == 0 and player["energy"] >= rules["pulse_cost"] + RESERVE
    if can_pulse and threat.is_near(pos, rules["pulse_radius"]):
        return "pulse"

    # 2. 目標を決める
    penalties = threat.penalties()
    path = sector.find_path(pos, state["cores"] or [state["exit"]], penalties)
    if path is None:
        return "wait"
    cost, goal, step = path
    need = cost + RESERVE
    if state["cores"]:
        way_out = sector.find_path(goal, [state["exit"]], {})
        if way_out is not None:
            need += way_out[0]

    # 3. 帰りまでもたないなら、先に補給する
    if player["energy"] < need:
        supply = choose_supply(state, sector, penalties)
        if supply is not None:
            return supply
        if state["terrain"][pos[1]][pos[0]] == "." and pos not in penalties:
            return "wait"
    return step
