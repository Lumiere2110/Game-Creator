# スネーク系ゲームの初期コード
# update(state) は 1 ティックごとに呼ばれ、次に進む向きを返します。
#
# state に入っている値：
#   state["width"], state["height"] : 盤面の幅と高さ（左上は (0, 0)）
#   state["tick"]                   : 現在のティック番号（0 から増える）
#   state["score"]                  : 現在のスコア
#   state["direction"]              : 現在の進行方向（"up" / "down" / "left" / "right"）
#   state["head"]                   : 先頭の座標 (x, y)
#   state["body"]                   : 先頭から末尾までの体マス一覧 [(x, y), ...]
#   state["target"]                 : 目標（エナジーノード）の座標 (x, y)
#   state["obstacles"]              : 障害物マスの座標一覧 [(x, y), ...]
#   state["input"]                  : 押された方向キー（押されていなければ None）
#
# 返す値："up"・"down"・"left"・"right" のどれかの文字列
# ヒント：レッスン 5 で作った next_position(x, y, direction) を足すと、
#         次のマスが壁や体にぶつかるかを先に調べられます。


def update(state):
    if state["input"] is not None:
        return state["input"]
    return state["direction"]
