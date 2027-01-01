DIRECTIONS = ["up", "down", "left", "right"]
MOVES = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def is_open(pos, terrain):
    x, y = pos
    if not (0 <= y < len(terrain) and 0 <= x < len(terrain[0])):
        return False
    return terrain[y][x] != "#"


def collect_danger_cells(state):
    terrain = state["terrain"]
    danger = set()
    for drone in state["drones"]:
        if drone["state"] == "stunned":
            continue
        x, y = drone["pos"]
        danger.add((x, y))
        for dx, dy in MOVES.values():
            near = (x + dx, y + dy)
            if is_open(near, terrain):
                danger.add(near)
        dx, dy = MOVES[drone["dir"]]
        for step in range(1, drone["vision_range"] + 1):
            cell = (x + dx * step, y + dy * step)
            if not is_open(cell, terrain):
                continue
            danger.add(cell)
    return danger


def can_pulse(state):
    player = state["player"]
    rules = state["rules"]
    if player["pulse_cooldown"] > 0 or player["energy"] < rules["pulse_cost"]:
        return False
    px, py = player["pos"]
    for drone in state["drones"]:
        if drone["state"] == "stunned":
            continue
        dx, dy = drone["pos"]
        if abs(px - dx) + abs(py - dy) <= rules["pulse_radius"]:
            return True
    return False


def choose_goal(state):
    if state["phase"] == "extract" or not state["cores"]:
        return state["exit"]
    px, py = state["player"]["pos"]
    best_goal = None
    best_dist = None
    for core in state["cores"]:
        dist = abs(px - core[0]) + abs(py - core[1])
        if best_dist is None or dist < best_dist:
            best_dist = dist
            best_goal = core
    return best_goal


def update(state):
    if can_pulse(state):
        return "pulse"

    player = state["player"]
    px, py = player["pos"]
    terrain = state["terrain"]
    danger = collect_danger_cells(state)

    if terrain[py][px] == "." and (px, py) not in danger and player["energy"] <= 8:
        return "wait"

    gx, gy = choose_goal(state)
    safe_candidates = []
    for direction in DIRECTIONS:
        dx, dy = MOVES[direction]
        nxt = (px + dx, py + dy)
        if is_open(nxt, terrain) and nxt not in danger:
            dist = abs(nxt[0] - gx) + abs(nxt[1] - gy)
            safe_candidates.append((dist, direction))

    if safe_candidates:
        return min(safe_candidates)[1]

    if (px, py) not in danger:
        return "wait"

    drone_positions = set()
    for drone in state["drones"]:
        if drone["state"] != "stunned":
            drone_positions.add(drone["pos"])

    fallback = []
    for direction in DIRECTIONS:
        dx, dy = MOVES[direction]
        nxt = (px + dx, py + dy)
        if is_open(nxt, terrain) and nxt not in drone_positions:
            dist = abs(nxt[0] - gx) + abs(nxt[1] - gy)
            fallback.append((dist, direction))
    if fallback:
        return min(fallback)[1]
    return "wait"
