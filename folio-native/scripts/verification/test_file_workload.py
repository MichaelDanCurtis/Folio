"""Checks for the headless file run reader. No third-party readers needed."""
import tempfile
import unittest
from pathlib import Path

from create_file_workload import budget, report
from verify_file_workload import FILES, OPS, summarize


class FileWorkloadTest(unittest.TestCase):
    def setUp(self):
        digest = "a" * 64
        self.saved = {kind: (5000, digest) for kind in FILES}
        self.rows = [
            dict(schema=1, inputs={}, pairs=20, warmupPairs=3, blankRss=10,
                 engineSha256=digest, systemSha256=digest, sansSha256=digest)
        ]
        for i in range(-2, 21):
            for kind in FILES:
                row = dict(kind=kind, cycle=i, startRss=100, closedRss=105, maxRss=155,
                           savedBytes=5000, savedSha256=digest)
                for op in OPS:
                    row[op + "Rss"] = 120
                    row[op + "Ms"] = i if i > 0 else 999
                self.rows.append(row)
            self.rows.append(dict(afterPair=i, rss=100 + i, peak=190))
        self.rows.append(dict(verified=True, pairs=20))

    def test_warmup_is_excluded_and_growth_starts_at_last_warm_close(self):
        result = summarize(self.rows, {}, self.saved)
        self.assertTrue(result["standardSampleCount"])
        self.assertFalse(result["referenceAcceptance"])
        self.assertEqual(result["elapsedMs"]["docx"]["open"], {"p50": 10, "p95": 19, "max": 20})
        self.assertEqual(result["retainedChangePercent"], 20)

    def test_missing_mixed_or_invalid_samples_are_not_a_success(self):
        for index, patch in [
            (0, {"pairs": 1}), (1, {"cycle": 1}), (2, {"kind": "docx"}),
            (3, {"afterPair": 5}), (4, {"savedSha256": "b" * 64}),
            (5, {"saveMs": float("nan")}), (6, {"rss": 0}), (9, {"peak": True}),
            (-1, {"verified": False})
        ]:
            rows = self.rows.copy()
            rows[index] = dict(rows[index], **patch)
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                summarize(rows, {}, self.saved)
        with self.assertRaises(ValueError):
            summarize(self.rows[:-1], {}, self.saved)

    def test_input_archives_are_repeatable_and_never_overwrite(self):
        with tempfile.TemporaryDirectory() as folder:
            sub = Path(folder) / "other"
            sub.mkdir()
            for create in (report, budget):
                expected = create(Path(folder))
                self.assertEqual(create(sub), expected)
                with self.assertRaises(FileExistsError):
                    create(sub)


if __name__ == "__main__":
    unittest.main()
