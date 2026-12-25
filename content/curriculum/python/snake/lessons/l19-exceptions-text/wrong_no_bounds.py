def parse_coord(text, width, height):
    parts = text.split(",")
    if len(parts) != 2:
        return None
    try:
        x = int(parts[0])
        y = int(parts[1])
    except ValueError:
        return None
    return (x, y)
