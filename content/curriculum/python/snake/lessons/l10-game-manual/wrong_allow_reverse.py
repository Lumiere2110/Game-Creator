def update(state):
    if state["input"] is None:
        return state["direction"]
    return state["input"]
