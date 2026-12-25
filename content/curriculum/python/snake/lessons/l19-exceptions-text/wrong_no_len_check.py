def parse_coord(text, width, height):
    parts = text.split(",")
    try:
        x = int(parts[0])
        y = int(parts[1])
    except ValueError:
        return None
    if not (0 <= x < width and 0 <= y < height):
        return None
    return (x, y)
