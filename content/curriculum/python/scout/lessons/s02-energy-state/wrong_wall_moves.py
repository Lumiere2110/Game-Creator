DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def simulate_route_energy(start, actions, energy, max_energy, terrain, terrain_costs, bump_cost):
    x, y = start
    height = len(terrain)
    width = len(terrain[0])
    for action in actions:
        if action == "wait":
            tile = terrain[y][x]
            if tile == ".":
                energy = min(max_energy, energy + 2)
            elif tile == "!":
                energy -= 1
        else:
            dx, dy = DIR_VECTORS[action]
            nx, ny = x + dx, y + dy
            if 0 <= nx < width and 0 <= ny < height and terrain[ny][nx] != "#":
                x, y = nx, ny
                energy -= terrain_costs[terrain[y][x]]
            else:
                x, y = nx, ny
                energy -= bump_cost
        if energy <= 0:
            return ((x, y), 0)
    return ((x, y), energy)
