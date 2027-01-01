from dataclasses import dataclass

DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}


@dataclass(frozen=True)
class SectorMap:
    terrain: list
    terrain_costs: dict

    def step_cost(self, pos):
        x, y = pos
        height = len(self.terrain)
        width = len(self.terrain[0])
        if not (0 <= x < width and 0 <= y < height):
            return None
        tile = self.terrain[y][x]
        if tile == "#":
            return None
        return self.terrain_costs.get(tile)

    def neighbors(self, pos):
        x, y = pos
        result = []
        for dx, dy in DIR_VECTORS.values():
            nxt = (x + dx, y + dy)
            if self.step_cost(nxt) is not None:
                result.append(nxt)
        return result


@dataclass(frozen=True)
class ThreatMap:
    sector_map: SectorMap
    drones: list
    danger_penalty: int = 10

    def danger_set(self):
        danger = set()
        for drone in self.drones:
            if drone["state"] == "stunned":
                continue
            pos = drone["pos"]
            if self.sector_map.step_cost(pos) is not None:
                danger.add(pos)
            for nxt in self.sector_map.neighbors(pos):
                danger.add(nxt)
            x, y = pos
            dx, dy = DIR_VECTORS[drone["dir"]]
            for step in range(1, drone["vision_range"] + 1):
                nxt = (x + dx * step, y + dy * step)
                if self.sector_map.step_cost(nxt) is None:
                    break
                danger.add(nxt)
        return danger

    def cell_cost(self, pos):
        base = self.sector_map.step_cost(pos)
        if base is None:
            return None
        cost = base
        for drone in self.drones:
            if drone["state"] == "stunned":
                continue
            single = ThreatMap(self.sector_map, [drone], self.danger_penalty)
            if pos in single.danger_set():
                cost += self.danger_penalty
        return cost


def build_danger_set(terrain, terrain_costs, drones):
    sector = SectorMap(terrain, terrain_costs)
    threat = ThreatMap(sector, drones)
    return threat.danger_set()


def evaluate_cell_cost(terrain, terrain_costs, drones, pos, danger_penalty=10):
    sector = SectorMap(terrain, terrain_costs)
    threat = ThreatMap(sector, drones, danger_penalty)
    return threat.cell_cost(pos)
