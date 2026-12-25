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
        if 0 <= nx < width and 0 <= ny < height and (nx, ny) not in blocked:
            result = result.append(d)
    return result
