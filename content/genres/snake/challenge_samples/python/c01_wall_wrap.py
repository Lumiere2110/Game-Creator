# お題「ワープ盤面の近道」の見本コード

MOVES = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}


def wrap_distance(a, b, size):
    """端がつながった盤面での、a から b までの近いほうの歩数"""
    return min((a - b) % size, (b - a) % size)


def update(state):
    width, height = state["width"], state["height"]
    hx, hy = state["head"]
    tx, ty = state["target"]
    best = state["direction"]
    best_distance = width + height
    for name, (dx, dy) in MOVES.items():
        pos = ((hx + dx) % width, (hy + dy) % height)
        if pos in state["body"]:
            continue
        distance = wrap_distance(pos[0], tx, width) + wrap_distance(pos[1], ty, height)
        if distance < best_distance:
            best = name
            best_distance = distance
    return best
