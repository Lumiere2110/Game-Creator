OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def update(state):
    current = state["direction"]
    key_input = state["input"]
    if key_input is None or (len(state["body"]) >= 2 and key_input == OPPOSITE[current]):
        return current.upper()
    return key_input.upper()
