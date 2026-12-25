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
    blocked = set(blocked)
    queue = deque([(start, 0)])
    visited = {start}
    while queue:
        pos, distance = queue.popleft()
        if pos == goal:
            return distance
        for d in DIRECTIONS:
            nxt = next_position(pos[0], pos[1], d)
            if not (0 <= nxt[0] < width and 0 <= nxt[1] < height):
                continue
            if nxt in blocked or nxt in visited:
                continue
            visited.add(nxt)
            queue.append((nxt, distance + 1))
    return None
