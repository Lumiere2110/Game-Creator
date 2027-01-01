import heapq

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


def manhattan(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def first_step_astar(start, goal, terrain, terrain_costs, blocked):
    # 1. start == goal なら "wait" を返す
    # 2. min_cost = min(terrain_costs.values()) を使い、f = g + manhattan * min_cost で A* 探索する
    # 3. best_g を更新するたびに parent[nxt] = pos を記録する
    # 4. pos == goal になったら parent を start の1つ先までさかのぼり、その向き文字列を返す
    # 5. たどり着けなければ None を返す
    return None
