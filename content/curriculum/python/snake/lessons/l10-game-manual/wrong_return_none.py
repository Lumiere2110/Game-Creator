OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def update(state):
    key_input = state["input"]
    if key_input is not None:
        if len(state["body"]) >= 2 and key_input == OPPOSITE[state["direction"]]:
            return state["direction"]
        return key_input
