DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def drone_visible_cells(drone, terrain):
    if drone["state"] == "stunned":
        return set()
    x, y = drone["pos"]
    cells = set()

    for dx, dy in DIR_VECTORS.values():
        nx, ny = x + dx, y + dy
        if terrain[ny][nx] != "#":
            cells.add((nx, ny))

    dx, dy = DIR_VECTORS[drone["dir"]]
    for step in range(1, drone["vision_range"] + 1):
        nx, ny = x + dx * step, y + dy * step
        if terrain[ny][nx] == "#":
            break
        cells.add((nx, ny))

    return cells
