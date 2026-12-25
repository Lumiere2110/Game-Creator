from collections import deque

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


def count_reachable(start, width, height, blocked):
    # start に入れないなら 0 を return
    # BFS で行けるマスを visited に集め、その数を return しよう
    pass
