MODE_PULSE = "pulse"
MODE_RECHARGE = "recharge"
MODE_EXTRACT = "extract"
MODE_COLLECT = "collect"

RECHARGE_ENERGY = 15


def manhattan(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def decide_mode(state, danger_cells):
    player = state["player"]
    rules = state["rules"]
    pos = player["pos"]
    x, y = pos
    # 1. "pulse" の条件を調べよう
    # 2. "recharge" の条件を調べよう（安全マス・通常床 "."・エネルギー 15 以下）
    # 3. "extract" の条件を調べよう（残りのコアがない）
    # 4. どれにも当てはまらなければ "collect"
    pass
