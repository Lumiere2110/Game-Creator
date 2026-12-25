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


class Board:
    def __init__(self, width, height, obstacles):
        self.width = width
        self.height = height
        self.obstacles = set(obstacles)

    def is_open(self, pos, blocked):
        x, y = pos
        if not (0 <= x < self.width and 0 <= y < self.height):
            return False
        return pos not in self.obstacles and pos not in blocked


def update(state):
    board = Board(state["width"], state["height"], state["obstacles"])
    body = state["body"]
    x, y = state["head"]
    candidates = []
    for d in DIRECTIONS:
        if len(body) >= 2 and d == OPPOSITE[state["direction"]]:
            continue
        pos = next_position(x, y, d)
        if not board.is_open(pos, set(body[:-1])):
            continue
        tx, ty = state["target"]
        candidates.append((abs(pos[0] - tx) + abs(pos[1] - ty), d))
    if not candidates:
        return state["direction"]
    return min(candidates)[-1]
