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
    # for action in actions: で行動を順に適用しよう
    # 1回の行動のあとに energy <= 0 なら、((x, y), 0) を return して終了
    return ((x, y), energy)
