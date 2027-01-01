def move_cost(pos, terrain, terrain_costs):
    x, y = pos
    tile = terrain[y][x]
    if tile == "#":
        return None
    return terrain_costs.get(tile)
