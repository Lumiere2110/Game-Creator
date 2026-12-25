# お題「ドローン AI を自作する」の見本コード

MOVES = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}


def is_open(pos, state, blocked):
    x, y = pos
    return 0 <= x < state["width"] and 0 <= y < state["height"] and pos not in blocked


def first_step(state, goals, blocked):
    """goals のうち一番近いマスへ行く道順の、最初の向きを返す。道がなければ None。"""
    start = state["head"]
    visited = {start}
    queue = []
    for name, (dx, dy) in MOVES.items():
        pos = (start[0] + dx, start[1] + dy)
        if is_open(pos, state, blocked):
            visited.add(pos)
            queue.append((pos, name))
    index = 0
    while index < len(queue):
        pos, first = queue[index]
        index += 1
        if pos in goals:
            return first
        for dx, dy in MOVES.values():
            nxt = (pos[0] + dx, pos[1] + dy)
            if nxt not in visited and is_open(nxt, state, blocked):
                visited.add(nxt)
                queue.append((nxt, first))
    return None


def any_safe_step(state, blocked):
    """道がないときは、となりに空きマスが一番多い安全な向きを選ぶ。"""
    x, y = state["head"]
    best = state["direction"]
    best_count = -1
    for name, (dx, dy) in MOVES.items():
        pos = (x + dx, y + dy)
        if not is_open(pos, state, blocked):
            continue
        count = 0
        for ax, ay in MOVES.values():
            if is_open((pos[0] + ax, pos[1] + ay), state, blocked):
                count += 1
        if count > best_count:
            best = name
            best_count = count
    return best


PATROL = ["right", "down", "left", "up"]


def update_drone(state, drone):
    """5 ティックごとに向きを変えて、四角く見回る"""
    return PATROL[state["tick"] // 5 % 4]


def update(state):
    blocked = set(state["obstacles"]) | set(state["body"])
    for drone in state["drones"]:
        x, y = drone["pos"]
        blocked.add((x, y))
        for dx, dy in MOVES.values():
            blocked.add((x + dx, y + dy))
    step = first_step(state, {state["target"]}, blocked)
    if step is not None:
        return step
    return any_safe_step(state, blocked)
