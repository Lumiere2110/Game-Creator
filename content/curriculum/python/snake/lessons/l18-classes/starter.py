DIRECTIONS = ["up", "down", "left", "right"]
OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def next_position(x, y, direction):
    if direction == "up":
        return (x, y - 1)
    elif direction == "down":
        return (x, y + 1)
    elif direction == "left":
        return (x - 1, y)
    else:
        return (x + 1, y)


class Board:
    def __init__(self, width, height, obstacles):
        # self.width、self.height、self.obstacles に入れよう
        pass

    def is_inside(self, pos):
        pass

    def is_safe(self, pos, body):
        pass

    def safe_moves(self, pos, direction, body):
        pass
