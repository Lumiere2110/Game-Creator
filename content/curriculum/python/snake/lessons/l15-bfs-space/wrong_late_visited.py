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
    blocked = set(blocked)
    if not (0 <= start[0] < width and 0 <= start[1] < height) or start in blocked:
        return 0
    queue = deque([start])
    visited = set()
    count = 0
    while queue:
        pos = queue.popleft()
        visited.add(pos)
        count += 1
        for d in DIRECTIONS:
            nxt = next_position(pos[0], pos[1], d)
            if not (0 <= nxt[0] < width and 0 <= nxt[1] < height):
                continue
            if nxt in blocked or nxt in visited:
                continue
            queue.append(nxt)
    return count
