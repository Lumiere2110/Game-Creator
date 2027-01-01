def update(state):
    key_input = state["input"]
    if key_input is None:
        return "wait"
    if key_input == "pulse" and state["player"]["pulse_cooldown"] > 0:
        return "wait"
    return key_input
