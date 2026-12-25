OPPOSITE = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}


def resolve_direction(state):
    # state["input"] が None なら state["direction"] を返す
    # len(state["body"]) >= 2 かつ逆向きの入力なら state["direction"] を返す
    # それ以外は state["input"] を return しよう
    pass
