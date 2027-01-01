DIRECTIONS = ["up", "down", "left", "right"]
MOVES = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def is_open(pos, terrain):
    x, y = pos
    if not (0 <= y < len(terrain) and 0 <= x < len(terrain[0])):
        return False
    return terrain[y][x] != "#"


def collect_danger_cells(state):
    # スタンしていない全ドローンの位置・隣接4マス・正面の視界（壁で遮断）を set に集めよう
    return set()


def can_pulse(state):
    # pulse_cooldown == 0 かつ energy >= pulse_cost で、
    # pulse_radius 以内にスタンしていないドローンがいるなら True を返そう
    return False


def choose_goal(state):
    if state["phase"] == "extract" or not state["cores"]:
        return state["exit"]
    px, py = state["player"]["pos"]
    best_goal = None
    best_dist = None
    for core in state["cores"]:
        dist = abs(px - core[0]) + abs(py - core[1])
        if best_dist is None or dist < best_dist:
            best_dist = dist
            best_goal = core
    return best_goal


def update(state):
    # 1. can_pulse(state) が True なら "pulse" を返す
    # 2. collect_danger_cells(state) で危険マスを集め、安全な移動先から目標に最も近い向きを選ぶ
    # 3. 安全な移動先が空のときもエラーにせず有効な行動を return しよう
    return "wait"
