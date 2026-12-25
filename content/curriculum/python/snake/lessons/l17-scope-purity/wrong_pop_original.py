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
    x, y = body[0]
    tail = body.pop()
    for d in directions:
        pos = next_position(x, y, d)
        if pos == target:
            result[d] = [pos] + body + [tail]
        else:
            result[d] = [pos] + body
    return result
