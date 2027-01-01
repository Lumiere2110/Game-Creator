def should_take_cache(current_energy, max_energy, detour_cost, cache):
    after_move = current_energy - detour_cost
    if after_move <= 0:
        return False

    prob = 1.0 if cache["kind"] == "stable" else cache["success_prob"]
    penalty = 0 if cache["kind"] == "stable" else cache["penalty"]

    if prob < 1.0 and after_move - penalty <= 0:
        return False

    expected_gain = prob * cache["energy"] - (1.0 - prob) * penalty
    return expected_gain - detour_cost > 0
