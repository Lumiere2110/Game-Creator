def move_cost(pos, terrain, terrain_costs):
    x, y = pos
    height = len(terrain)
    width = len(terrain[0])
    if not (0 <= x < width and 0 <= y < height):
        return None
    tile = terrain[y][x]
    if tile == ".":
        return 1
    elif tile == "=":
        return 2
    elif tile == "!":
        return 3
    return None
