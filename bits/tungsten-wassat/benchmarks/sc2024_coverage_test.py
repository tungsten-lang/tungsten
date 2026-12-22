import unittest

import sc2024_coverage as coverage


class CoverageTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = coverage.audit()

    def example(self, kind):
        return next(r for r in self.rows if r["evidence"] == kind)

    def test_rejects_missing_evidence(self):
        for kind, key in (("model", "evidence_sha256"), ("drat", "generator"),
                          ("drat", "checker"), ("exhaustive", "replay_s")):
            with self.subTest(kind=kind, key=key), self.assertRaises(ValueError):
                coverage.validate({**self.example(kind), key: ""})

    def test_disagreement_and_timeouts(self):
        row = self.example("model")
        for change in ({"published": "unsat"}, {"seq15": "timeout", "seq15_s": "0.5"},
                       {"seq15_s": "nan"}, {"selected": ""}, {"verdict": "excluded"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                coverage.validate({**row, **change})

    def test_no_credit_from_published_verdict_alone(self):
        row = next(r for r in self.rows if r["verdict"] == "open" and r["published"] == "unsat")
        with self.assertRaises(ValueError):
            coverage.validate({**row, "verdict": "unsat", "evidence": "published"})

    def test_rejects_unknown_proof_tools(self):
        for key in ("checker", "generator"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                coverage.validate({**self.example("drat"), key: "unknown"})

    def test_retry_requires_an_unresolved_baseline(self):
        row = next(r for r in self.rows if r["seq15"] == "sat")
        with self.assertRaises(ValueError):
            coverage.validate({**row, "seq60": "timeout", "seq60_s": "60.1"})


if __name__ == "__main__":
    unittest.main()
