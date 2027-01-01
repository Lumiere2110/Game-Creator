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
    # goals のうち一番よい目標までの (使うエネルギー, 着いた目標, 最初の一歩) を返そう
    # heap には (点, エネルギー, 座標, 最初の一歩) を入れる。点 = エネルギー + penalties の合計
    return None


def update(state):
    player = state["player"]
    penalties = danger_penalties(state)
    # 1. パルスを使えて、drone_is_near(state) が True なら "pulse"
    # 2. find_path でコア（なければ出口）への道を探す。None なら "wait"
    # 3. 目標から出口までの分と RESERVE も足して、足りなければ "stable" のキャッシュへ向かう
    # 4. 最初の一歩を return する
    return "wait"
