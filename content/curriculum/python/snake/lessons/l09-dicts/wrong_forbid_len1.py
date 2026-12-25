OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def resolve_direction(state):
    current = state["direction"]
    key_input = state["input"]
    if key_input is None:
        return current
    if key_input == OPPOSITE[current]:
        return current
    return key_input
