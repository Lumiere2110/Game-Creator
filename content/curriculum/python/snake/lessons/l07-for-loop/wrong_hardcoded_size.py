def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def safe_directions(x, y, width, height, blocked):
    result = []
    for d in ["up", "down", "left", "right"]:
        nx, ny = next_position(x, y, d)
        if 0 <= nx < 20 and 0 <= ny < 15 and (nx, ny) not in blocked:
            result.append(d)
    return result
