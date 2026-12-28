"""Sample-count, p95 and interrupted-run guards for the foreground harness."""
import json
import unittest

from summarize_mac_interaction import metric, summarize


def example():
    return [
        {"format": 1, "launches": 1, "edits": 2, "menus": 1,
         "physicalMemoryBytes": 16 * 1024**3, "os": "test"},
        {"launch": 1, "index": 0, "typeMs": 65, "blankMs": 450,
         "launchToEditMs": 520, "selectMs": 52, "eraseMs": 10},
        {"launch": 1, "index": 1, "typeMs": 9, "selectMs": 20, "eraseMs": 12},
        {"launch": 1, "menuIndex": 0, "menuMs": 12, "allCommandsMs": 31},
        {"launch": 1, "idleAfterEditBytes": 340 * 1024**2, "width": 1440, "height": 832},
        {"cleanQuit": 1},
        {"completed": 1, "componentHashes": ["b" * 64] * 3},
    ]


class MacInteraction(unittest.TestCase):
    def test_separate_first_input_and_warm_edits(self):
        report = summarize(map(json.dumps, example()))
        self.assertEqual(report["warmTypingMs"]["p95"], 9)
        self.assertEqual(report["firstKeystrokeMs"]["p95"], 65)
        self.assertEqual(report["warmSelectionMs"]["p95"], 20)
        self.assertEqual(report["menuAllCommandsMs"]["p95"], 31)
        self.assertEqual(report["postEditIdleMiB"]["p95"], 340)
        self.assertNotIn("withinTimingBudget", report["warmTypingMs"])

    def test_rejects_partial_runs_and_inconsistent_observations(self):
        rows = example()
        for i in range(len(rows)):
            with self.subTest(missing=i), self.assertRaises(ValueError):
                summarize(map(json.dumps, rows[:i] + rows[i+1:]))
        for i, key, value in [
            (0, "format", True), (0, "launches", 2), (0, "menus", 0),
            (1, "typeMs", 71), (1, "selectMs", 0), (2, "index", 0),
            (2, "eraseMs", float("nan")), (2, "typeMs", float("inf")),
            (3, "allCommandsMs", 10), (4, "idleAfterEditBytes", -100),
            (5, "cleanQuit", 2), (6, "componentHashes", []),
        ]:
            invalid = example()
            invalid[i][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                summarize(map(json.dumps, invalid))
        with self.assertRaises(ValueError):
            summarize(map(json.dumps, rows + rows))

    def test_nearest_rank_needs_a_full_sample(self):
        self.assertNotIn("withinTimingBudget", metric([2] * 999, 1000, 50))
        self.assertTrue(metric([100] * 50 + [50] * 950, 1000, 50)["withinTimingBudget"])
        self.assertFalse(metric([100] * 51 + [50] * 949, 1000, 50)["withinTimingBudget"])
        self.assertEqual(metric(list(range(1, 31)), 30)["p95"], 29)


if __name__ == "__main__":
    unittest.main()
