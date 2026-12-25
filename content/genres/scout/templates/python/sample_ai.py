# セクター探索の見本コード
# エネルギーの減り方が一番少ない道を探し、ドローンに近いマスは「高いマス」として避けます。
import heapq

MOVES = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}


def danger_costs(state):
    """ドローンに見つかるマスと、すぐ隣のマスに、余分なコストを付ける。

    見つかるマスのコストを大きくしすぎると、ドローンの前で行ったり来たりしてエネルギーが切れる。
    """
    costs = {}
    for drone in state["drones"]:
        if drone["state"] == "stunned":
            continue
        x, y = drone["pos"]
        dx, dy = MOVES[drone["dir"]]
        for step in range(1, drone["vision_range"] + 1):
            cell = (x + dx * step, y + dy * step)
            if state["terrain"][cell[1]][cell[0]] == "#":
                break  # 壁の向こうは見えない
            costs[cell] = costs.get(cell, 0) + 3
        for dx, dy in MOVES.values():
            costs[(x + dx, y + dy)] = costs.get((x + dx, y + dy), 0) + 30
        costs[(x, y)] = 1000  # ドローンのいるマスには入らない
    return costs


def find_path(state, goals):
    """今いるマスから、goals のどれかへの一番安い道を、行動のリストで返す。"""
    danger = danger_costs(state)
    start = state["player"]["pos"]
    best = {start: 0}
    came_from = {}
    queue = [(0, start)]
    while queue:
        cost, cell = heapq.heappop(queue)
        if cell in goals:
            path = []
            while cell != start:
                cell, action = came_from[cell]
                path.append(action)
            return path[::-1]
        if cost > best[cell]:
            continue  # もっと安い道が見つかったあとの、古い予定
        for action, (dx, dy) in MOVES.items():
            near = (cell[0] + dx, cell[1] + dy)
            tile = state["terrain"][near[1]][near[0]]
            if tile == "#":
                continue
            new_cost = cost + state["terrain_costs"][tile] + danger.get(near, 0)
            if new_cost < best.get(near, float("inf")):
                best[near] = new_cost
                came_from[near] = (cell, action)
                heapq.heappush(queue, (new_cost, near))
    return []


def update(state):
    player = state["player"]
    rules = state["rules"]
    x, y = player["pos"]

    near_drones = [
        drone for drone in state["drones"]
        if drone["state"] != "stunned"
        and abs(drone["pos"][0] - x) + abs(drone["pos"][1] - y) <= rules["pulse_radius"]
    ]
    if near_drones and player["pulse_cooldown"] == 0 and player["energy"] > rules["pulse_cost"] + 5:
        return "pulse"

    goals = state["cores"] if state["phase"] == "collect" else [state["exit"]]
    path = find_path(state, goals)
    return path[0] if path else "wait"
