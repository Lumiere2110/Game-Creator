from collections import deque

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def min_energy_cost(start, goal, terrain, terrain_costs, blocked):
    if start == goal:
        return 0
    height = len(terrain)
    width = len(terrain[0])
    blocked_set = set(blocked)
    queue = deque([(start, 0)])
    visited = {start}

    while queue:
        pos, steps = queue.popleft()
        if pos == goal:
            return steps
        x, y = pos
        for dx, dy in DIR_VECTORS.values():
            nx, ny = x + dx, y + dy
            if not (0 <= nx < width and 0 <= ny < height):
                continue
            if terrain[ny][nx] == "#":
                continue
            nxt = (nx, ny)
            if nxt in blocked_set or nxt in visited:
                continue
            visited.add(nxt)
            queue.append((nxt, steps + 1))

    return -1
