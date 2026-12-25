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
    # 盤面の外・障害物・残る体（state["body"][:-1]）なら False を返そう
    return True


def update(state):
    x, y = state["head"]
    tx, ty = state["target"]
    candidates = []
    # 逆走を除いた安全な向きを (距離, 向き) の形で candidates に集めよう
    # 候補が空のときの答えも忘れずに
    return state["direction"]
