DIRECTIONS = ["up", "down", "left", "right"]


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def safe_neighbors(pos, width, height, body, obstacles, will_grow):
    if will_grow:
        blocked = set(body)
    else:
        blocked = set(body[:-1])
    blocked = blocked | set(obstacles)
    result = set()
    for d in DIRECTIONS:
        nx, ny = next_position(pos[0], pos[1], d)
        if 0 <= nx < width and 0 <= ny < height and (nx, ny) not in blocked:
            result.add((nx, ny))
    return result
