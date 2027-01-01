from collections import deque

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def first_step_astar(start, goal, terrain, terrain_costs, blocked):
    if start == goal:
        return "wait"
    height = len(terrain)
    width = len(terrain[0])
    blocked_set = set(blocked)
    queue = deque([start])
    parent = {start: None}

    while queue:
        pos = queue.popleft()
        if pos == goal:
            cur = goal
            while parent[cur] != start:
                cur = parent[cur]
            step = (cur[0] - start[0], cur[1] - start[1])
            for name, vec in DIR_VECTORS.items():
                if vec == step:
                    return name
        x, y = pos
        for dx, dy in DIR_VECTORS.values():
            nx, ny = x + dx, y + dy
            if not (0 <= nx < width and 0 <= ny < height):
                continue
            if terrain[ny][nx] == "#":
                continue
            nxt = (nx, ny)
            if nxt in blocked_set or nxt in parent:
                continue
            parent[nxt] = pos
            queue.append(nxt)

    return None
