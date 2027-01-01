def update(state):
    if state["input"] is None:
        return "wait"
    return state["input"]
