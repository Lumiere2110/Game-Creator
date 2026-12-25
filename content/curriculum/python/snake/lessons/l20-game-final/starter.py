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

    def explore(self, start, blocked):
        """start から行けるマスと、そこまでの手数を辞書で返す。"""
        distances = {start: 0}
        # BFS で広げよう
        return distances


def update(state):
    board = Board(state["width"], state["height"], state["obstacles"])
    # 1. 逆走と、すぐにぶつかる向きを除く
    # 2. 進んだ後の体を作り、board.explore で行けるマスを調べる
    # 3. 優先順位のタプルを作り、min() で選ぶ
    return state["direction"]
