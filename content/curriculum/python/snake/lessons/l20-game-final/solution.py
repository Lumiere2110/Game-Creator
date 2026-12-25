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
        queue = deque([start])
        while queue:
            pos = queue.popleft()
            for d in DIRECTIONS:
                nxt = next_position(pos[0], pos[1], d)
                if self.is_open(nxt, blocked) and nxt not in distances:
                    distances[nxt] = distances[pos] + 1
                    queue.append(nxt)
        return distances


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
        # この向きに進んだ後の体を作り、尻尾まで行けるかを調べる
        if pos == state["target"]:
            new_body = [pos] + body
        else:
            new_body = [pos] + body[:-1]
        distances = board.explore(pos, set(new_body[:-1]))
        no_escape = new_body[-1] not in distances
        distance = distances.get(state["target"], 9999)
        candidates.append((no_escape, distance, -len(distances), d))
    if not candidates:
        return state["direction"]
    return min(candidates)[-1]
