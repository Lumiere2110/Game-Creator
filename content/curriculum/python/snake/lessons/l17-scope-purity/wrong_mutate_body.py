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


def simulate_candidates(body, directions, target):
    result = {}
    for d in directions:
        x, y = body[0]
        pos = next_position(x, y, d)
        new_body = body
        new_body.insert(0, pos)
        if pos != target:
            new_body.pop()
        result[d] = new_body
    return result
