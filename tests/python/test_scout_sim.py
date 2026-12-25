"""セクター探索のルール（scout_sim.py）と、常駐セッションで動かしたときのテスト。"""

import copy
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "runners" / "python"), str(ROOT / "tools" / "validate")]

import runner  # noqa: E402
import scout_sim  # noqa: E402
import validate_content  # noqa: E402

GOLDEN = json.loads((ROOT / "tests" / "fixtures" / "scout_rules_golden.json").read_text(encoding="utf-8"))
GENRE_DIR = ROOT / "content" / "genres" / "scout"


class GoldenRulesTest(unittest.TestCase):
    def test_scenarios(self):
        self.assertGreaterEqual(len(GOLDEN["scenarios"]), 18)
        for scenario in GOLDEN["scenarios"]:
            sim = scout_sim.ScoutSim(GOLDEN["config"], board=scenario["board"], rules=scenario["rules"], rolls=scenario["rolls"])
            for number, step in enumerate(scenario["steps"], 1):
                with self.subTest(scenario=scenario["name"], step=number):
                    self.assertTrue(sim.step(step["action"])["ok"])
                    now = sim.snapshot()
                    self.assertEqual({key: now[key] for key in step["expect"]}, step["expect"])


class ScoutSimTest(unittest.TestCase):
    def test_bad_action_and_finished_game_do_not_advance(self):
        sim = scout_sim.ScoutSim(rules={"max_ticks": 1})
        self.assertFalse(sim.step("jump")["ok"])
        self.assertEqual(sim.tick, 0)
        self.assertTrue(sim.step("wait")["ok"])
        self.assertFalse(sim.step("wait")["ok"])
        self.assertEqual(sim.tick, 1)

    def test_reset_restores_the_board(self):
        sim = scout_sim.ScoutSim()
        first = sim.build_state()
        for action in ("right", "down", "pulse", "down"):
            sim.step(action)
        sim.reset()
        self.assertEqual(sim.build_state(), first)


class ConfigCheckTest(unittest.TestCase):
    def test_broken_configs_are_found(self):
        good = scout_sim.load_genre_config()
        self.assertEqual(self._errors(good), [])
        for part, key, value, message in [
            ("board", "cores", [[13, 2]], "壁の中"), ("board", "exit", [16, 0], "壁の中"),
            ("board", "terrain", good["board"]["terrain"][:-1], "height 行"),
            ("board", "terrain", ["." * 16] * 12, "外側"),
            ("board", "drones", [{"id": "d", "vision_range": 4, "dir": "up", "route": [[1, 1], [3, 1]]}], "隣り合って"),
            ("rules", "terrain_costs", {".": 1}, "terrain_costs"), ("rules", "max_ticks", 0, "max_ticks"),
        ]:
            with self.subTest(key=key, message=message):
                config = copy.deepcopy(good)
                config[part][key] = value
                self.assertIn(message, " ".join(self._errors(config)))

    def _errors(self, config: dict) -> list:
        report = validate_content.Report()
        validate_content._check_scout_rules(config, report, "scout")
        return report.errors


class SessionTest(unittest.TestCase):
    def _play(self, code: str, sim: scout_sim.ScoutSim, ticks: int) -> list:
        """code を常駐セッションで動かし、各ティックの結果を返す。"""
        config = scout_sim.load_genre_config()
        results = []
        with runner.GameSession(entry="update", init_timeout=2.0, tick_timeout=config["timing"]["tick_timeout_sec"],
                                actions=config["actions"]) as session:
            self.assertTrue(session.start(code=code)["ok"])
            for tick in range(ticks):
                if sim.is_finished():
                    break
                results.append(session.tick(tick, sim.build_state(None)))
                if not results[-1]["ok"]:
                    break
                sim.step(results[-1]["action"])
        return results

    def test_positions_are_tuples(self):
        code = (
            "def update(state):\n"
            "    cells = [state['player']['pos'], state['exit'], *state['cores']]\n"
            "    cells += [one['pos'] for one in state['caches'] + state['drones']]\n"
            "    assert len(cells) == 9 and all(type(one) is tuple for one in cells), cells\n"
            "    return 'pulse' if state['tick'] == 0 else 'wait'\n"
        )
        results = self._play(code, scout_sim.ScoutSim(), 2)
        self.assertEqual([one.get("action") for one in results], ["pulse", "wait"], results)

    def test_unknown_action_is_explained(self):
        error = self._play("def update(state):\n    return 'jump'\n", scout_sim.ScoutSim(), 1)[0]["error"]
        self.assertEqual(error["name"], "InvalidAction")
        self.assertIn("pulse", error["message"])

    def test_sample_ai_escapes(self):
        code = (GENRE_DIR / "templates" / "python" / "sample_ai.py").read_text(encoding="utf-8")
        sim = scout_sim.ScoutSim()
        results = self._play(code, sim, 300)
        self.assertEqual((sim.status, sim.end_reason), ("clear", "escaped"), (sim.snapshot(), results[-1]))

    def test_path_search_on_a_large_board_is_fast_enough(self):
        code = (GENRE_DIR / "templates" / "python" / "sample_ai.py").read_text(encoding="utf-8")
        terrain = ["#" * 24, *["#" + "." * 22 + "#"] * 16, "#" * 24]
        # 行き止まりのない広い盤面で、行けない目標を探させる（盤面全体を調べる一番重い場合）
        terrain[16] = "#" + "." * 20 + "#.#"
        terrain[15] = "#" + "." * 20 + "###"
        board = {"terrain": terrain, "cores": [[22, 16]], "caches": [], "drones": []}
        results = self._play(code, scout_sim.ScoutSim(board=board), 50)
        self.assertEqual(len(results), 50, results[-1])
        self.assertLess(max(one["elapsed_ms"] for one in results), 200)


if __name__ == "__main__":
    unittest.main()
