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


def shortest_distance(start, goal, width, height, blocked):
    queue = deque([(start, 0)])
    visited = {start}
    # while queue: で前から取り出し、goal なら手数を return
    # 入れる隣のマスを visited と queue に足していこう
    # 見つからなければ -1 を return
    pass
