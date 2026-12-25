# お題「複数ノードの優先攻略」の見本コード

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


def distance(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def update(state):
    blocked = set(state["obstacles"]) | set(state["body"])
    bonus = state["bonus"]
    # ボーナスは消える前に届きそうなときだけ狙う
    if bonus is not None and distance(state["head"], bonus) <= 12:
        step = first_step(state, {bonus}, blocked)
        if step is not None:
            return step
    step = first_step(state, set(state["targets"]), blocked)
    if step is not None:
        return step
    return any_safe_step(state, blocked)
