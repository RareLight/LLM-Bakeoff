"""Offline checks for the optional scoring-side helper."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class Scorer(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.g = self.root / "grading"
        self.g.mkdir()
        self.results = self.root / "results"
        self.results.mkdir()
        shutil.copyfile(Path(__file__).resolve().parents[1] / "NativeApp/LLMBakeoff/score.py.txt", self.root / "score.py")
        self.bindings = {}
        index = []
        for n, kind in enumerate(["medical", "scoring_note", "medical"], 1):
            key = f"{n:04}"
            name = f"r{key}"
            binding = dict(question_id=n, run_id="run", export_id="export", question_digest="digest", rubric=kind)
            self.bindings[key] = dict(binding=binding, eligible=["a"] if n != 3 else [], skipped={"b": "TIMEOUT"})
            index.append(dict(rubric=name, questions=[key]))
            dims = [dict(name="category_score", maximum=3)] if n == 2 else [
                dict(name=k, maximum=10) for k in ("accuracy", "clarity", "completeness")]
            self.put(name, dict(rubric=kind, dimensions=dims, raw_maximum=3 if n == 2 else 30))
            self.put(key, dict(number=key, answers={"a": "full answer"} if n != 3 else {}))
            raw = (self.g / (name + ".json")).read_bytes() + (self.g / (key + ".json")).read_bytes()
            self.bindings[key]["input_sha256"] = hashlib.sha256(raw).hexdigest()
        self.put("bindings", self.bindings)
        self.put("index", index)
        self.medical = dict(accuracy=9, clarity=10, completeness=10, penalty=-30, notes="Critical failure")
        self.path = self.results / "0001.json"

    def put(self, key, obj):
        (self.g / (key + ".json")).write_text(json.dumps(obj))

    def invoke(self, args, payload="", ok=True):
        r = subprocess.run([sys.executable, "-I", "score.py", *args.split()], cwd=self.root,
                           input=payload if isinstance(payload, str) else json.dumps(payload), text=True, capture_output=True)
        self.assertEqual(r.returncode == 0, ok, r.stderr + r.stdout)
        return r.stdout + r.stderr

    def test_resume(self):
        self.assertIn("0001", self.invoke("status"))
        self.assertIn("full answer", self.invoke("show 1"))
        self.assertEqual(json.loads((self.results / "0003.json").read_text())["scores"], {"b": {"error": "TIMEOUT"}})
        self.invoke("write 0001", {"a": self.medical})
        saved = self.path.read_bytes()
        result = json.loads(saved)
        self.assertEqual(result["scores"]["a"]["composite"], 0)
        self.assertEqual(result["scores"]["b"], {"error": "TIMEOUT"})
        self.assertEqual(result["question_id"], 1)
        self.invoke("write 0001", {"a": self.medical}, False)
        self.assertNotIn("full answer", self.invoke("show 1"))
        self.invoke("write 0002", {"a": {"category_score": 3, "notes": "Good"}})
        self.assertNotIn("composite", (self.results / "0002.json").read_text())
        self.assertIn("3 ready", self.invoke("status"))
        self.assertEqual(saved, self.path.read_bytes())
        result["export_id"] = "foreign"
        self.path.write_text(json.dumps(result))
        self.assertIn("0001", self.invoke("status", ok=False))

    def test_changed_input(self):
        for name in ["0001", "r0001"]:
            path = self.g / (name + ".json")
            original = path.read_bytes()
            path.write_bytes(original + b" ")
            self.invoke("show 1", ok=False)
            self.invoke("write 0001", {"a": self.medical}, ok=False)
            self.invoke("status", ok=False)
            self.assertFalse(self.path.exists())
            path.write_bytes(original)

    def test_references(self):
        ref = dict(criteria="One priority", sources=["https://example.org/guide"],
                   verified="2025-01-01", freshness="recheck")
        for changes in [dict(sources=["file:///etc/hosts"]), dict(freshness="unknown"),
                        dict(verified="2999-01-01"), dict(criteria=" ")]:
            self.invoke("write 0001", {"a": self.medical, "reference": dict(ref, **changes)}, False)
        self.invoke("write 0001", {"a": self.medical, "reference": ref})
        self.invoke("status")
        view = self.invoke("references 0001")
        self.assertIn("One priority", view)
        self.assertNotIn("Critical failure", view)

    def test_boolean_binding(self):
        self.invoke("write 0001", {"a": self.medical})
        result = json.loads(self.path.read_bytes())
        result["question_id"] = True
        self.path.write_text(json.dumps(result))
        self.assertIn("0001", self.invoke("status", ok=False))

    def test_invalid(self):
        for payload in [{}, {"a": self.medical, "b": {}}, *[{"a": dict(self.medical, **changes)}
                        for changes in (dict(notes=" "), dict(accuracy=True), dict(clarity=11),
                                        dict(penalty=1), dict(penalty=-31), dict(composite=9))]]:
            self.invoke("write 0001", payload, False)
            self.assertFalse(self.path.exists())
        duplicate = '{"a":{}, "a":' + json.dumps(self.medical) + '}'
        self.assertIn("uplicate", self.invoke("write 0001", duplicate, False))
        self.invoke("write 0002", {"a": dict(category_score=4, notes="Bad")}, False)
        self.path.symlink_to(self.g / "0001.json")
        self.invoke("status", ok=False)
        self.invoke("write 0001", {"a": self.medical}, False)


if __name__ == "__main__":
    unittest.main()
