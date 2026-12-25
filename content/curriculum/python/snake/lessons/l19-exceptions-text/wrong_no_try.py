def parse_coord(text, width, height):
    parts = text.split(",")
    if len(parts) != 2:
        return None
    x = int(parts[0])
    y = int(parts[1])
    if not (0 <= x < width and 0 <= y < height):
        return None
    return (x, y)
