import heapq

MOVES = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}
RESERVE = 5  # 計算ちょうどではなく、少し余裕を残す


def is_open(pos, terrain):
    x, y = pos
    if not (0 <= y < len(terrain) and 0 <= x < len(terrain[0])):
        return False
    return terrain[y][x] != "#"


def danger_penalties(state):
    terrain = state["terrain"]
    penalties = {}
    for drone in state["drones"]:
        if drone["state"] == "stunned":
            continue
        x, y = drone["pos"]
        dx, dy = MOVES[drone["dir"]]
        for step in range(1, drone["vision_range"] + 1):
            cell = (x + dx * step, y + dy * step)
            if not is_open(cell, terrain):
                break
            penalties[cell] = penalties.get(cell, 0) + 3
        for dx, dy in MOVES.values():
            near = (x + dx, y + dy)
            penalties[near] = penalties.get(near, 0) + 30
        penalties[(x, y)] = 1000
    return penalties


def drone_is_near(state):
    px, py = state["player"]["pos"]
    for drone in state["drones"]:
        x, y = drone["pos"]
        if drone["state"] != "stunned" and abs(px - x) + abs(py - y) <= state["rules"]["pulse_radius"]:
            return True
    return False


def find_path(start, goals, state, penalties):
    terrain = state["terrain"]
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
            if not is_open(nxt, terrain) or nxt in penalties:
                continue
            cost = state["terrain_costs"][terrain[nxt[1]][nxt[0]]]
            new_score = score + cost + penalties.get(nxt, 0)
            if nxt not in best or new_score < best[nxt]:
                best[nxt] = new_score
                next_first = direction if pos == start else first
                heapq.heappush(heap, (new_score, energy + cost, nxt, next_first))
    return None


def update(state):
    player = state["player"]
    pos = player["pos"]
    energy = player["energy"]
    if (drone_is_near(state) and player["pulse_cooldown"] == 0
            and energy >= state["rules"]["pulse_cost"] + RESERVE):
        return "pulse"

    penalties = danger_penalties(state)
    path = find_path(pos, state["cores"] or [state["exit"]], state, penalties)
    if path is None:
        return "wait"
    cost, goal, step = path

    # 目標まで行き、そこから出口へ帰るのに必要なエネルギー
    need = cost + RESERVE
    if state["cores"]:
        way_out = find_path(goal, [state["exit"]], state, {})
        if way_out is not None:
            need += way_out[0]
    if energy < need:
        caches = [cache["pos"] for cache in state["caches"] if cache["kind"] == "stable"]
        supply = find_path(pos, caches, state, penalties)
        if supply is not None and supply[0] < energy:
            step = supply[2]
    return step
