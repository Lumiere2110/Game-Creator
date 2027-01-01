def evaluate_pulse(player, drones, pulse_cost, pulse_radius):
    # 1. pulse_cooldown > 0 または energy < pulse_cost なら (False, 0) を返す
    # 2. 発動できるときは、マンハッタン距離 <= pulse_radius で
    #    state が "stunned" でないドローンの数を数え、(True, 数) を返す
    return (False, 0)
