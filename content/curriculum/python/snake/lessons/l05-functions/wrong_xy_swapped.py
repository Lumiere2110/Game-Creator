def next_position(x, y, direction):
    if direction == "up":
        return (y, x - 1)
    elif direction == "down":
        return (y, x + 1)
    elif direction == "left":
        return (y - 1, x)
    else:
        return (y + 1, x)
