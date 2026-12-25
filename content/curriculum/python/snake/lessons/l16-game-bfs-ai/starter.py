from collections import deque

DIRECTIONS = ["up", "down", "left", "right"]
OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def is_safe(pos, state):
    x, y = pos
    if not (0 <= x < state["width"] and 0 <= y < state["height"]):
        return False
    if pos in state["obstacles"]:
        return False
    return pos not in state["body"][:-1]


def explore(start, state):
    """start から行けるマスと、そこまでの手数を辞書で返す。"""
    distances = {start: 0}
    # BFS で distances を広げよう
    return distances


def update(state):
    x, y = state["head"]
    candidates = []
    # 安全な向きごとに explore を呼び、
    # (狭すぎるか, 目標までの手数, -行けるマスの数, 向き) を candidates に集めよう
    if not candidates:
        return state["direction"]
    return min(candidates)[-1]
