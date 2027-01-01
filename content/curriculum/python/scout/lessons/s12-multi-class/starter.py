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
        # 盤面外または壁 "#" なら None、通行できるなら terrain_costs からコストを返す
        return None

    def neighbors(self, pos):
        # 上・下・左・右の順で、通れる隣接マスの座標リストを返す
        return []


@dataclass(frozen=True)
class ThreatMap:
    sector_map: SectorMap
    drones: list
    danger_penalty: int = 10

    def danger_set(self):
        # 動けるドローン自身のマスと視界のマスを合わせた集合を返す
        return set()

    def cell_cost(self, pos):
        # self.sector_map.step_cost(pos) を使い、壁なら None、
        # 危険マスなら danger_penalty を足したコストを返す
        return None


def build_danger_set(terrain, terrain_costs, drones):
    sector = SectorMap(terrain, terrain_costs)
    threat = ThreatMap(sector, drones)
    return threat.danger_set()


def evaluate_cell_cost(terrain, terrain_costs, drones, pos, danger_penalty=10):
    sector = SectorMap(terrain, terrain_costs)
    threat = ThreatMap(sector, drones, danger_penalty)
    return threat.cell_cost(pos)
