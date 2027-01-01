def should_take_cache(current_energy, max_energy, detour_cost, cache):
    # 1. 移動後の残エネルギー（current_energy - detour_cost）が 0 以下なら False
    # 2. 不安定キャッシュで失敗したときの残エネルギーが 0 以下なら False
    # 3. 上限 max_energy を考えた実効回復量から純期待利得を計算し、
    #    0 より大きければ True
    return False
