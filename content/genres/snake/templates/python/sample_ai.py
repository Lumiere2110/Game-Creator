# 見本コード：目標（エナジーノード）を追いかけながら壁と体を避ける AI
# 盤面の座標は左上が (0, 0)、右に x、下に y が増えます。

DIRECTIONS = ("up", "down", "left", "right")
OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    if direction == "down":
        return (x, y + 1)
    if direction == "left":
        return (x - 1, y)
    return (x + 1, y)


def is_safe(pos, state):
    x, y = pos
    if x < 0 or x >= state["width"] or y < 0 or y >= state["height"]:
        return False
    if pos in state["obstacles"]:
        return False
    body = state["body"]
    will_grow = pos == state["target"]
    # 成長しないときは末尾（尻尾）のマスが同時に空くため、末尾を除いて判定する
    occupied = body if will_grow else body[:-1]
    return pos not in occupied


def update(state):
    hx, hy = state["head"]
    tx, ty = state["target"]
    current = state["direction"]
    reverse = OPPOSITE.get(current)

    candidates = []
    for d in DIRECTIONS:
        if len(state["body"]) >= 2 and d == reverse:
            continue
        nxt = next_position(hx, hy, d)
        if is_safe(nxt, state):
            dist = abs(nxt[0] - tx) + abs(nxt[1] - ty)
            candidates.append((dist, d))

    if candidates:
        candidates.sort()
        return candidates[0][1]
    return current
