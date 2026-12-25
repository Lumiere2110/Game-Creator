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
    # 向きごとに新しい体のリストを作り、result[向き] に入れよう
    # body そのものは書き換えないこと
    pass
