def update(state):
    key_input = state["input"]
    if key_input is not None:
        if key_input == "pulse":
            player = state["player"]
            rules = state["rules"]
            if player["pulse_cooldown"] > 0 or player["energy"] < rules["pulse_cost"]:
                return "wait"
        return key_input
