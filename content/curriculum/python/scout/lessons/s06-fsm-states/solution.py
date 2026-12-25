MODE_PULSE = "pulse"
MODE_RECHARGE = "recharge"
MODE_EXTRACT = "extract"
MODE_COLLECT = "collect"

RECHARGE_ENERGY = 15


def manhattan(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def can_pulse(state):
    player = state["player"]
    rules = state["rules"]
    if player["pulse_cooldown"] != 0:
        return False
    if player["energy"] < rules["pulse_cost"]:
        return False
    pos = player["pos"]
    for drone in state["drones"]:
        if drone["state"] != "stunned" and manhattan(pos, drone["pos"]) <= rules["pulse_radius"]:
            return True
    return False


def decide_mode(state, danger_cells):
    if can_pulse(state):
        return MODE_PULSE

    player = state["player"]
    pos = player["pos"]
    x, y = pos
    tile = state["terrain"][y][x]
    if pos not in danger_cells and tile == "." and player["energy"] <= RECHARGE_ENERGY:
        return MODE_RECHARGE

    if not state["cores"]:
        return MODE_EXTRACT

    return MODE_COLLECT
