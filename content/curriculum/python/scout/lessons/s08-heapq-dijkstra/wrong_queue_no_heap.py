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
    best_cost = {start: 0}
    queue = deque([(0, start)])

    while queue:
        cost, pos = queue.popleft()
        if cost > best_cost[pos]:
            continue
        if pos == goal:
            return cost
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
            new_cost = cost + terrain_costs[tile]
            if nxt not in best_cost or new_cost < best_cost[nxt]:
                best_cost[nxt] = new_cost
                queue.append((new_cost, nxt))

    return -1
