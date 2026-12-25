"""スネーク系ゲームの盤面シミュレータ（Python 採点・教材検証の共通実装）。

client/scripts/snake_game.gd とルールを完全にそろえ、
tests/fixtures/snake_rules_golden.json の共有ゴールデンテストで一致を保つ。
"""

import json
import random
from pathlib import Path

DIRECTIONS = ("up", "down", "left", "right")
DIR_VECTORS = {
    "up": (0, -1),
    "down": (0, 1),
    "left": (-1, 0),
    "right": (1, 0),
}
OPPOSITE_DIRS = {
    "up": "down",
    "down": "up",
    "left": "right",
    "right": "left",
}
COLLISION_REASONS = frozenset({"wall", "obstacle", "self"})
FINISHED_STATUSES = frozenset({"gameover", "clear", "stopped", "error"})

DEFAULT_GENRE_CONFIG = {
    "version": 1,
    "id": "snake",
    "entry_function": "update",
    "actions": list(DIRECTIONS),
    "board": {
        "width": 20,
        "height": 15,
        "initial_head": [10, 7],
        "initial_direction": "right",
        "initial_length": 3,
    },
    "rules": {
        "allow_reverse": False,
        "points_per_target": 10,
        "max_ticks": 2000,
    },
    "timing": {
        "default_tick_ms": 180,
        "min_tick_ms": 60,
        "max_tick_ms": 600,
        "init_timeout_sec": 2.0,
        "tick_timeout_sec": 0.2,
        "session_timeout_sec": 300.0,
        "cpu_limit_sec": 30.0,
        "memory_limit_mb": 256,
    },
    "default_seed": 42,
}


def default_config_path() -> Path:
    """content/genres/snake/config.json の既定パス（開発中も配布 zip 内も runners/ の2つ上がルート）。"""
    return Path(__file__).resolve().parents[2] / "content" / "genres" / "snake" / "config.json"


def load_genre_config(path: Path | str | None = None) -> dict:
    """ジャンル設定 JSON を読み込む。見つからない場合は既定設定のコピーを返す。"""
    target = Path(path) if path is not None else default_config_path()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        pass
    return json.loads(json.dumps(DEFAULT_GENRE_CONFIG))


def _to_cell(raw: object) -> tuple[int, int]:
    return (int(raw[0]), int(raw[1]))


class SnakeSim:
    """スネーク系ゲームの盤面とルール。client/scripts/snake_game.gd と同じ規則で1ティック進める。"""

    def __init__(
        self,
        config: dict | None = None,
        *,
        board: dict | None = None,
        rules: dict | None = None,
        initial_body: list | None = None,
        initial_direction: str | None = None,
        targets: list | None = None,
        seed: int | None = None,
    ) -> None:
        base = config if isinstance(config, dict) else load_genre_config()
        base_board = base.get("board") if isinstance(base.get("board"), dict) else {}
        base_rules = base.get("rules") if isinstance(base.get("rules"), dict) else {}

        merged_board = dict(DEFAULT_GENRE_CONFIG["board"])
        merged_board.update(base_board)
        if isinstance(board, dict):
            merged_board.update(board)

        merged_rules = dict(DEFAULT_GENRE_CONFIG["rules"])
        merged_rules.update(base_rules)
        if isinstance(rules, dict):
            merged_rules.update(rules)

        self.width: int = max(2, int(merged_board.get("width", 20)))
        self.height: int = max(2, int(merged_board.get("height", 15)))
        raw_head = merged_board.get("initial_head", [10, 7])
        self.initial_head: tuple[int, int] = _to_cell(raw_head)
        init_dir = str(initial_direction if initial_direction is not None
                       else merged_board.get("initial_direction", "right"))
        self.initial_direction: str = init_dir if init_dir in DIRECTIONS else "right"
        self.initial_length: int = max(1, int(merged_board.get("initial_length", 3)))
        raw_obs = merged_board.get("obstacles", [])
        self.initial_obstacles: list[tuple[int, int]] = [_to_cell(cell) for cell in raw_obs]
        self._explicit_body: list[tuple[int, int]] | None = (
            [_to_cell(cell) for cell in initial_body] if initial_body is not None else None
        )

        self.allow_reverse: bool = bool(merged_rules.get("allow_reverse", False))
        self.points_per_target: int = int(merged_rules.get("points_per_target", 10))
        self.max_ticks: int = max(1, int(merged_rules.get("max_ticks", 2000)))
        self.default_seed: int = int(base.get("default_seed", 42))

        self._scripted_targets: list[tuple[int, int]] | None = (
            [_to_cell(t) for t in targets] if targets is not None else None
        )
        self._target_index: int = 0
        self.current_seed: int = self.default_seed
        self._rng: random.Random = random.Random(self.default_seed)

        self.tick: int = 0
        self.score: int = 0
        self.targets_collected: int = 0
        self.direction: str = self.initial_direction
        self.body: list[tuple[int, int]] = []
        self.target: tuple[int, int] | None = None
        self.has_target: bool = False
        self.obstacles: list[tuple[int, int]] = []
        self._obstacle_set: set[tuple[int, int]] = set()
        self.status: str = "ready"
        self.end_reason: str = ""
        self.collision_pos: tuple[int, int] | None = None
        self.has_collision: bool = False

        self.reset(seed)

    @classmethod
    def from_golden_scenario(cls, scenario: dict) -> "SnakeSim":
        """tests/fixtures/snake_rules_golden.json の 1 シナリオからシミュレータを作る。"""
        initial = scenario["initial"]
        return cls(
            config=DEFAULT_GENRE_CONFIG,
            board=scenario.get("board"),
            rules=scenario.get("rules"),
            initial_body=initial["body"],
            initial_direction=initial["direction"],
            targets=scenario.get("targets", []),
        )

    def reset(self, seed_value: int | None = None) -> None:
        self.current_seed = int(seed_value) if seed_value is not None else self.default_seed
        self._rng = random.Random(self.current_seed)
        self._target_index = 0

        self.tick = 0
        self.score = 0
        self.targets_collected = 0
        self.direction = self.initial_direction
        self.status = "ready"
        self.end_reason = ""
        self.collision_pos = None
        self.has_collision = False
        self.obstacles = list(self.initial_obstacles)
        self._obstacle_set = set(self.obstacles)

        if self._explicit_body is not None:
            self.body = list(self._explicit_body)
        else:
            dx, dy = DIR_VECTORS.get(self.initial_direction, (1, 0))
            hx, hy = self.initial_head
            self.body = [(hx - dx * i, hy - dy * i) for i in range(self.initial_length)]

        if not self._spawn_target():
            self.status = "clear"
            self.end_reason = "clear"

    def _empty_cells(self) -> list[tuple[int, int]]:
        occupied = set(self.body) | self._obstacle_set
        return [
            (x, y)
            for y in range(self.height)
            for x in range(self.width)
            if (x, y) not in occupied
        ]

    def _spawn_target(self) -> bool:
        """次のターゲットを配置する。盤面に空きマスがなければ False（クリア）を返す。"""
        empty = self._empty_cells()
        if not empty:
            self.has_target = False
            self.target = None
            return False

        if self._scripted_targets is not None:
            # 体や障害物と重なる固定ターゲットは飛ばす（snake_game.gd と同じ）
            while self._target_index < len(self._scripted_targets):
                candidate = self._scripted_targets[self._target_index]
                self._target_index += 1
                if candidate in empty:
                    self.target = candidate
                    self.has_target = True
                    return True
            # 固定ターゲットを使い切った後は盤面に目標なし（null）で続行する
            self.has_target = False
            self.target = None
            return True

        self.target = empty[self._rng.randrange(len(empty))]
        self.has_target = True
        return True

    def is_finished(self) -> bool:
        return self.status in FINISHED_STATUSES

    def get_head(self) -> tuple[int, int]:
        return self.body[0] if self.body else (0, 0)

    def build_state(self, input_value: str | None = None) -> dict:
        """ランナー（worker.py --session）へ渡す JSON 形式の state 辞書を作る。"""
        hx, hy = self.get_head()
        target_list = [self.target[0], self.target[1]] if self.has_target and self.target is not None else [0, 0]
        return {
            "width": self.width,
            "height": self.height,
            "tick": self.tick,
            "score": self.score,
            "direction": self.direction,
            "head": [hx, hy],
            "body": [[x, y] for x, y in self.body],
            "target": target_list,
            "obstacles": [[x, y] for x, y in self.obstacles],
            "input": input_value,
        }

    def snapshot(self) -> dict:
        """ゴールデンテスト比較用の現在状態スナップショットを返す。"""
        hx, hy = self.get_head()
        return {
            "head": [hx, hy],
            "body": [[x, y] for x, y in self.body],
            "direction": self.direction,
            "score": self.score,
            "tick": self.tick,
            "target": [self.target[0], self.target[1]] if self.has_target and self.target is not None else None,
            "status": self.status,
            "end_reason": self.end_reason,
        }

    def step(self, action: str) -> dict:
        """1 ティック進める。戻り値: {ok, status, end_reason, grew}"""
        if self.is_finished():
            return {"ok": False, "status": self.status, "end_reason": self.end_reason, "grew": False}
        if action not in DIRECTIONS:
            return {"ok": False, "status": self.status, "end_reason": "invalid_action", "grew": False}

        self.status = "running"

        # 1. 逆走判定
        next_dir = action
        if not self.allow_reverse and len(self.body) >= 2 and OPPOSITE_DIRS.get(self.direction) == action:
            next_dir = self.direction

        # 2. 移動先計算
        dx, dy = DIR_VECTORS[next_dir]
        hx, hy = self.body[0]
        next_head = (hx + dx, hy + dy)

        # 3. ターゲット獲得判定
        will_grow = self.has_target and next_head == self.target

        # 4. 衝突判定（壁 → 障害物 → 自己衝突）
        if next_head[0] < 0 or next_head[0] >= self.width or next_head[1] < 0 or next_head[1] >= self.height:
            self.status = "gameover"
            self.end_reason = "wall"
            self.collision_pos = next_head
            self.has_collision = True
            return {"ok": True, "status": self.status, "end_reason": self.end_reason, "grew": False}

        if next_head in self._obstacle_set:
            self.status = "gameover"
            self.end_reason = "obstacle"
            self.collision_pos = next_head
            self.has_collision = True
            return {"ok": True, "status": self.status, "end_reason": self.end_reason, "grew": False}

        check_end = len(self.body) if will_grow else max(len(self.body) - 1, 0)
        for i in range(check_end):
            if self.body[i] == next_head:
                self.status = "gameover"
                self.end_reason = "self"
                self.collision_pos = next_head
                self.has_collision = True
                return {"ok": True, "status": self.status, "end_reason": self.end_reason, "grew": False}

        # 5. 状態更新
        self.direction = next_dir
        self.body.insert(0, next_head)
        if will_grow:
            self.score += self.points_per_target
            self.targets_collected += 1
            if not self._spawn_target():
                self.tick += 1
                self.status = "clear"
                self.end_reason = "clear"
                return {"ok": True, "status": self.status, "end_reason": self.end_reason, "grew": True}
        else:
            self.body.pop()

        self.tick += 1
        if self.tick >= self.max_ticks:
            self.status = "gameover"
            self.end_reason = "max_ticks"

        return {"ok": True, "status": self.status, "end_reason": self.end_reason, "grew": will_grow}
