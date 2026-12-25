def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


def free_steps(x, y, direction, width, height, blocked):
    steps = 0
    cx, cy = x, y
    while 0 <= cx < width and 0 <= cy < height and (cx, cy) not in blocked:
        nx, ny = next_position(cx, cy, direction)
        if not (0 <= nx < width and 0 <= ny < height) or (nx, ny) in blocked:
            break
        steps += 1
        cx, cy = nx, ny
    return steps
