DIRECTIONS = ["up", "down", "left", "right"]


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def safe_neighbors(pos, width, height, body, obstacles, will_grow):
    # 1. 入れないマスを集合 blocked にまとめる
    # 2. 空の集合を用意し、上下左右のうち入れるマスを add() する
    pass
