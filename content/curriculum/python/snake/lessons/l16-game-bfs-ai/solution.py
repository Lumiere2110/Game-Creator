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
    blocked = set(state["obstacles"]) | set(state["body"][:-1])
    distances = {start: 0}
    queue = deque([start])
    while queue:
        pos = queue.popleft()
        for d in DIRECTIONS:
            nxt = next_position(pos[0], pos[1], d)
            if not (0 <= nxt[0] < state["width"] and 0 <= nxt[1] < state["height"]):
                continue
            if nxt in blocked or nxt in distances:
                continue
            distances[nxt] = distances[pos] + 1
            queue.append(nxt)
    return distances


def update(state):
    x, y = state["head"]
    candidates = []
    for d in DIRECTIONS:
        if len(state["body"]) >= 2 and d == OPPOSITE[state["direction"]]:
            continue
        pos = next_position(x, y, d)
        if not is_safe(pos, state):
            continue
        distances = explore(pos, state)
        too_small = len(distances) < len(state["body"])
        distance = distances.get(state["target"], 9999)
        candidates.append((too_small, distance, -len(distances), d))
    if not candidates:
        return state["direction"]
    return min(candidates)[-1]
