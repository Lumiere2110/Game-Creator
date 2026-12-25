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
    nx, ny = next_position(x, y, direction)
    while 0 <= nx <= width and 0 <= ny <= height and (nx, ny) not in blocked:
        steps += 1
        nx, ny = next_position(nx, ny, direction)
    return steps
