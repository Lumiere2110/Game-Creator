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


def update(state):
    x, y = state["head"]
    tx, ty = state["target"]
    # DIRECTIONS の向きを1つずつ調べ、逆走と盤面の外を除いて、
    # 目標までの abs(nx - tx) + abs(ny - ty) が最も小さい向きを return しよう
    return state["direction"]
