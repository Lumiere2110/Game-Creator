def next_position(x, y, direction):
    if direction == "up":
        print((x, y - 1))
    elif direction == "down":
        print((x, y + 1))
    elif direction == "left":
        print((x - 1, y))
    else:
        print((x + 1, y))
