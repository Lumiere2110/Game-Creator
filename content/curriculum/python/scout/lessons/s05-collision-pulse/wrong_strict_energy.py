def evaluate_pulse(player, drones, pulse_cost, pulse_radius):
    if player["pulse_cooldown"] > 0 or player["energy"] <= pulse_cost:
        return (False, 0)
    px, py = player["pos"]
    count = 0
    for drone in drones:
        if drone["state"] == "stunned":
            continue
        dx, dy = drone["pos"]
        if abs(dx - px) + abs(dy - py) <= pulse_radius:
            count += 1
    return (True, count)
