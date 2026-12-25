"""スネーク盤面シミュレータ（snake_sim.py）と共有ゴールデンテストの検証。"""

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import snake_sim  # noqa: E402

GOLDEN_PATH = ROOT / "tests" / "fixtures" / "snake_rules_golden.json"


class GoldenRulesTest(unittest.TestCase):
    """Godot（SnakeGame）と Python（SnakeSim）の共通ゴールデンテストをすべて実行する。"""

    def test_golden_fixture_scenarios_match(self):
        data = json.loads(GOLDEN_PATH.read_text(encoding="utf-8"))
        self.assertEqual(data["version"], 1)
        scenarios = data["scenarios"]
        self.assertGreaterEqual(len(scenarios), 10)

        for scenario in scenarios:
            with self.subTest(scenario=scenario["name"]):
                sim = snake_sim.SnakeSim.from_golden_scenario(scenario)
                for idx, step_spec in enumerate(scenario["steps"]):
                    res = sim.step(step_spec["action"])
                    self.assertTrue(res["ok"], f"{scenario['name']} step {idx}: {res}")
                    self.assertEqual(
                        sim.snapshot(),
                        step_spec["expect"],
                        f"{scenario['name']} step {idx} ({step_spec['action']})",
                    )


class SnakeSimBehaviorTest(unittest.TestCase):
    def test_load_genre_config_from_content(self):
        cfg = snake_sim.load_genre_config()
        self.assertEqual(cfg["id"], "snake")
        self.assertEqual(cfg["board"]["width"], 20)
        self.assertEqual(cfg["board"]["height"], 15)

    def test_scripted_targets_exhausted_continues_with_null_target(self):
        sim = snake_sim.SnakeSim(
            board={"width": 6, "height": 4, "obstacles": []},
            initial_body=[[1, 1], [0, 1]],
            initial_direction="right",
            targets=[[2, 1]],
        )
        res1 = sim.step("right")
        self.assertTrue(res1["ok"])
        self.assertTrue(res1["grew"])
        self.assertEqual(sim.score, 10)
        self.assertEqual(sim.targets_collected, 1)
        self.assertIsNone(sim.target)
        self.assertFalse(sim.has_target)
        self.assertEqual(sim.status, "running")
        self.assertEqual(sim.end_reason, "")

        # 目標がない状態で次のティックへ進んでもエラーにならない（build_state の target は [0, 0]）
        state = sim.build_state(None)
        self.assertEqual(state["target"], [0, 0])
        res2 = sim.step("right")
        self.assertTrue(res2["ok"])
        self.assertFalse(res2["grew"])
        self.assertEqual(sim.tick, 2)
        self.assertEqual(sim.status, "running")

    def test_random_seed_is_deterministic(self):
        sim_a = snake_sim.SnakeSim(seed=123)
        sim_b = snake_sim.SnakeSim(seed=123)
        self.assertEqual(sim_a.target, sim_b.target)
        for _ in range(5):
            sim_a.step("right")
            sim_b.step("right")
        self.assertEqual(sim_a.snapshot(), sim_b.snapshot())

    def test_seeded_target_sequence_is_fixed(self):
        # 教材の通しテストの合格ラインは、この乱数列を前提に決めている
        rng = snake_sim.random.Random(42)
        self.assertEqual([rng.randrange(300) for _ in range(5)], [57, 12, 140, 125, 114])

    def test_step_after_finished_returns_ok_false(self):
        sim = snake_sim.SnakeSim(
            board={"width": 3, "height": 3, "obstacles": []},
            initial_body=[[2, 1], [1, 1]],
            initial_direction="right",
            targets=[[0, 0]],
        )
        self.assertTrue(sim.step("right")["ok"])
        self.assertEqual(sim.end_reason, "wall")
        after = sim.step("up")
        self.assertFalse(after["ok"])
        self.assertEqual(after["end_reason"], "wall")

    def test_invalid_action_is_rejected_without_advancing(self):
        sim = snake_sim.SnakeSim(
            board={"width": 5, "height": 5, "obstacles": []},
            initial_body=[[2, 2], [1, 2]],
            initial_direction="right",
            targets=[[4, 4]],
        )
        before = sim.snapshot()
        res = sim.step("north")
        self.assertFalse(res["ok"])
        self.assertEqual(res["end_reason"], "invalid_action")
        self.assertEqual(sim.snapshot(), before)


if __name__ == "__main__":
    unittest.main()
