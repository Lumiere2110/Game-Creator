import heapq

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def manhattan(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def first_step_astar(start, goal, terrain, terrain_costs, blocked):
    if start == goal:
        return "wait"
    height = len(terrain)
    width = len(terrain[0])
    blocked_set = set(blocked)
    min_cost = min(terrain_costs.values())

    best_g = {start: 0}
    parent = {}
    heap = [(manhattan(start, goal) * min_cost, 0, start)]

    while heap:
        f_score, g_score, pos = heapq.heappop(heap)
        if g_score > best_g[pos]:
            continue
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
            tile = terrain[ny][nx]
            if tile == "#":
                continue
            nxt = (nx, ny)
            if nxt in blocked_set:
                continue
            new_g = g_score + terrain_costs[tile]
            if nxt not in best_g or new_g < best_g[nxt]:
                best_g[nxt] = new_g
                parent[nxt] = pos
                new_f = new_g + manhattan(nxt, goal) * min_cost
                heapq.heappush(heap, (new_f, new_g, nxt))

    return None
