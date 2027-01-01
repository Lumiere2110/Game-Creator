import heapq

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def min_energy_cost(start, goal, terrain, terrain_costs, blocked):
    height = len(terrain)
    width = len(terrain[0])
    blocked_set = set(blocked)
    init_cost = terrain_costs[terrain[start[1]][start[0]]]
    best_cost = {start: init_cost}
    heap = [(init_cost, start)]

    while heap:
        cost, pos = heapq.heappop(heap)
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
                heapq.heappush(heap, (new_cost, nxt))

    return -1
