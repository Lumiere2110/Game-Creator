class ScoutMemory:
    def __init__(self):
        # 移動履歴（リスト）と訪問回数（辞書）を属性として用意しよう
        pass

    def record(self, state):
        # 1. state["tick"] == 0 なら履歴と訪問回数を初期化する
        # 2. state["player"]["pos"] を履歴の末尾に追加し、訪問回数を 1 増やす
        pass

    def visit_count(self, pos):
        # pos を訪れた回数を返す（未訪問なら 0）
        return 0

    def is_looping(self, window):
        # 直近 window 回の履歴で、同じ座標が 3 回以上出ていれば True、そうでなければ False
        return False


def run_memory_trace(states, query_pos, window):
    """採点用の補助関数（そのまま残してください）。"""
    memory = ScoutMemory()
    for state in states:
        memory.record(state)
    return (memory.visit_count(query_pos), memory.is_looping(window))
