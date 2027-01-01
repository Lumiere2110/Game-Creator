# セクター探索の初期コード
# update(state) は 1 ティックごとに呼ばれ、次の行動を返します。
# コアを全部集めてから出口へ行くと、脱出成功です。
#
# state に入っている値：
#   state["width"], state["height"] : 盤面の幅と高さ（左上は (0, 0)）
#   state["tick"], state["score"]   : 現在のティック番号とスコア
#   state["phase"]                  : "collect"（コアが残っている）か "extract"（出口へ行ける）
#   state["player"]                 : {"pos": (x, y), "energy": 残り, "max_energy": 上限, "pulse_cooldown": 待ち時間}
#   state["terrain"]                : 地形。state["terrain"][y][x] の順で調べる
#                                     "." 床　"#" 壁　"=" 高重力帯　"!" 高負荷帯
#   state["terrain_costs"]          : 地形ごとに、入るとき減るエネルギー
#   state["cores"], state["exit"]   : 残りのコアの座標一覧と、出口の座標
#   state["caches"]                 : 補給キャッシュの一覧（"pos"・"kind"・"energy"・"penalty"・"success_prob"）
#   state["drones"]                 : 監視ドローンの一覧（"pos"・"dir"・"state"・"vision_range" など）
#   state["rules"]                  : パルスや待機の数値（"pulse_cost"・"pulse_radius" など）
#   state["input"]                  : 押されたキーの行動（押されていなければ None）
#
# 返す値："up"・"down"・"left"・"right"・"wait"（待つ）・"pulse"（電磁パルス）のどれかの文字列


def update(state):
    if state["input"] is not None:
        return state["input"]
    return "wait"
