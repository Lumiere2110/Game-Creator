def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def free_steps(x, y, direction, width, height, blocked):
    # (x, y) の次のマスから direction 方向に1マスずつ進み、
    # 盤面の外または blocked にぶつかるまでに進めたマス数を return しよう
    pass
