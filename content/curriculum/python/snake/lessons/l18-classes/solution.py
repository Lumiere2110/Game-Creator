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
        self.width = width
        self.height = height
        self.obstacles = set(obstacles)

    def is_inside(self, pos):
        x, y = pos
        return 0 <= x < self.width and 0 <= y < self.height

    def is_safe(self, pos, body):
        if not self.is_inside(pos) or pos in self.obstacles:
            return False
        return pos not in body[:-1]

    def safe_moves(self, pos, direction, body):
        moves = []
        for d in DIRECTIONS:
            if len(body) >= 2 and d == OPPOSITE[direction]:
                continue
            if self.is_safe(next_position(pos[0], pos[1], d), body):
                moves.append(d)
        return moves
