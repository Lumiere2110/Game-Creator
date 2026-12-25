def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def safe_directions(x, y, width, height, blocked):
    # "up", "down", "left", "right" の順に1マス進んだ先を調べ、
    # 盤面の中かつ blocked に含まれない向きをリストに集めて return しよう
    pass
