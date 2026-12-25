def resolve_direction(state):
    if state["input"] is None:
        return state["direction"]
    return state["input"]
