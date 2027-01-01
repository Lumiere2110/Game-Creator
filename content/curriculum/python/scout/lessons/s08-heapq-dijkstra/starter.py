import heapq

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def min_energy_cost(start, goal, terrain, terrain_costs, blocked):
    if start == goal:
        return 0
    best_cost = {start: 0}
    heap = [(0, start)]
    # 1. while heap: で最小の (cost, pos) を heapq.heappop(heap) で取り出す
    # 2. cost > best_cost[pos] なら古いエントリなので continue で飛ばす
    # 3. pos == goal なら cost を return する
    # 4. 上下左右の通れる隣マスについて、より安いコストなら best_cost を更新して heappush する
    # 5. たどり着けなければ -1 を return する
    return -1
