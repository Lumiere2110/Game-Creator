DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def drone_visible_cells(drone, terrain):
    if drone["state"] == "stunned":
        return set()
    height = len(terrain)
    width = len(terrain[0])
    x, y = drone["pos"]
    cells = set()

    dx, dy = DIR_VECTORS[drone["dir"]]
    for step in range(1, drone["vision_range"] + 1):
        nx, ny = x + dx * step, y + dy * step
        if not (0 <= nx < width and 0 <= ny < height) or terrain[ny][nx] == "#":
            break
        cells.add((nx, ny))

    return cells
