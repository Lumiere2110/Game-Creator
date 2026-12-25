DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def drone_visible_cells(drone, terrain):
    # 1. drone["state"] == "stunned" なら空の集合 set() を返す
    # 2. 上下左右の隣4マスのうち、盤面内で壁 "#" でないマスを集合に足す
    # 3. 正面 dir へ 1..vision_range マス先までたどり、盤面外か壁 "#" で break する
    return set()
