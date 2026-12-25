"""セクター探索のルール（scout_sim.py）と、常駐セッションで動かしたときのテスト。"""

import copy
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "runners" / "python"))

import runner  # noqa: E402
import scout_sim  # noqa: E402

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
        return scout_sim.check_board(config["board"], config["rules"])


class GradeTest(unittest.TestCase):
    """採点の sim テストに "genre": "scout" と書いたとき。"""

    def _grade(self, code: str, **sim) -> dict:
        case = {"name": "通し", "sim": {"genre": "scout", "ticks": 60, **sim}}
        return runner.handle_request({"code": code, "cases": [case]})

    def test_sample_passes_and_waiting_fails(self):
        sample = (GENRE_DIR / "templates" / "python" / "sample_ai.py").read_text(encoding="utf-8")
        require = {"escaped": True, "no_capture": True, "min_cores": 3, "min_energy_left": 5}
        good = self._grade(sample, require=require)["cases"][0]
        self.assertTrue(good["passed"], good)
        self.assertEqual(good["actual"]["end_reason"], "escaped")
        self.assertFalse(self._grade("def update(state):\n    return 'wait'\n", require=require)["passed"])

    def test_inputs_and_small_board(self):
        code = "def update(state):\n    return state['input'] or 'wait'\n"
        board = {"terrain": ["#####", "#...#", "#####"], "initial_pos": [1, 1], "exit": [1, 1], "cores": [[3, 1]],
                 "caches": [], "drones": []}
        inputs = {"0": "right", "1": "right", "2": "left", "3": "left"}
        result = self._grade(code, board=board, inputs=inputs, require={"escaped": True})
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["cases"][0]["actual"]["ticks"], 4)

    def test_bad_specs_are_rejected(self):
        for spec, message in [({"require": {"no_collision": True}}, "require"), ({"require": {"escaped": False}}, "escaped"),
                              ({"require": {"escaped": True}, "targets": [[1, 1]]}, "targets"),
                              ({"require": {"escaped": True}, "inputs": {"0": "jump"}}, "inputs"),
                              ({"require": {"escaped": True}, "board": {"exit": [0, 0]}}, "壁の中"),
                              ({"require": {"escaped": True}, "rolls": [1.5]}, "rolls")]:
            with self.subTest(message=message):
                error = self._grade("", **spec)["error"]
                self.assertEqual(error["name"], "BadRequest")
                self.assertIn(message, error["message"])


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
