DIRECTIONS = ["up", "down", "left", "right"]
OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def update(state):
    x, y = state["head"]
    tx, ty = state["target"]
    best_distance = None
    best_direction = state["direction"]
    for d in DIRECTIONS:
        if len(state["body"]) >= 2 and d == OPPOSITE[state["direction"]]:
            continue
        nx, ny = next_position(x, y, d)
        if not (0 <= nx < state["width"] and 0 <= ny < state["height"]):
            continue
        distance = abs(nx - tx) + abs(ny - ty)
        if best_distance is None or distance < best_distance:
            best_distance = distance
            best_direction = d
    return best_direction
