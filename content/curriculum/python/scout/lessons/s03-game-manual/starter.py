def update(state):
    # state["input"] が None なら "wait" を返す
    # "pulse" が押されても、待ち時間が残っているかエネルギーが足りなければ "wait" を返す
    # それ以外は state["input"] をそのまま return しよう
    return "wait"
