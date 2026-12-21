#!/usr/bin/env python3
"""Positive/negative/boundary/recovery tests for the regression receipt tool."""
from __future__ import annotations

import copy
import hashlib
import importlib.util
import os
from pathlib import Path
import stat
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
PATH = ROOT / "Tools" / "CI" / "v15-release-equivalent-regression.py"
spec = importlib.util.spec_from_file_location("v15_release_equivalent_regression", PATH)
reg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reg)


class RegressionReceiptTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="nyc-regression-tool-test-")
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo"
        self.source = self.repo / "Tests" / "Native" / "Fixture" / "main.swift"
        self.source.parent.mkdir(parents=True)
        self.source.write_text("print(\"fixture\")\n", encoding="utf-8")
        self.scratch = self.root / "scratch"
        self.scratch.mkdir()
        self.outputs = self.root / "outputs"
        self.outputs.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        fake = self.bin / "swiftc"
        fake.write_text('''#!/bin/sh
if [ "${FAKE_COMPILE_FAIL:-}" = "1" ]; then
  echo "fake compile failure" >&2
  exit 7
fi
out=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then out="$a"; fi
  prev="$a"
done
[ -n "$out" ] || exit 8
cat > "$out" <<'EOS'
#!/bin/sh
if [ "${FAKE_RUN_FAIL:-}" = "1" ]; then exit 9; fi
printf 'fixture line\\nPASS fixture marker\\n'
EOS
chmod +x "$out"
''', encoding="utf-8")
        fake.chmod(fake.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        self.old_path = os.environ.get("PATH", "")
        self.old_env = {key: os.environ.get(key) for key in
                        ("FAKE_COMPILE_FAIL", "FAKE_RUN_FAIL")}
        os.environ["PATH"] = str(self.bin) + os.pathsep + self.old_path
        for key in ("FAKE_COMPILE_FAIL", "FAKE_RUN_FAIL"):
            os.environ.pop(key, None)

    def tearDown(self):
        os.environ["PATH"] = self.old_path
        for key, value in self.old_env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value
        self.tmp.cleanup()

    def run_one(self, markers=("PASS fixture marker",)):
        (self.outputs / "pedestrian.stdout").unlink(missing_ok=True)
        return reg.run_suite(self.repo, self.scratch, "pedestrian", "swift",
                             ["Tests/Native/Fixture/main.swift"], list(markers),
                             "1" * 64, self.outputs)

    def test_success_captures_real_output_and_digest_binds_evidence(self):
        row, raw = self.run_one()
        self.assertEqual(row["status"], "passed")
        self.assertEqual(raw, b"fixture line\nPASS fixture marker\n")
        captured = self.outputs / "pedestrian.stdout"
        self.assertTrue(captured.is_file())
        self.assertEqual(captured.read_bytes(), raw)
        self.assertEqual(row["outputBytes"], len(raw))
        self.assertEqual(row["outputSHA256"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(row["markersMissing"], [])
        self.assertEqual(row["lastLine"], "PASS fixture marker")
        self.assertEqual(row["optimization"], "-O")
        self.assertEqual(len(row["instanceID"]), 32)
        self.assertEqual(row["sourceHashes"],
                         {"Tests/Native/Fixture/main.swift": hashlib.sha256(
                             self.source.read_bytes()).hexdigest()})
        material = row["_evidenceMaterial"]
        self.assertEqual(material["sourceCommit"], None)
        self.assertEqual(len(reg.evidence_digest(material)), 64)

        base = reg.build_evidence_material(
            source_commit="1" * 40, execution_id="2" * 64,
            instance_id=row["instanceID"], name="pedestrian", kind="swift",
            sources=row["sources"], source_hashes=row["sourceHashes"],
            compiler=row["compiler"], optimization="-O", compile_exit=0,
            run_exit=0, output_file="pedestrian.stdout", output_bytes=len(raw),
            output_sha256=row["outputSHA256"], markers=["PASS fixture marker"],
            markers_missing=[], last_line="PASS fixture marker",
            duration_ms=row["durationMS"], status="passed")
        digest = reg.evidence_digest(base)
        self.assertEqual(len(digest), 64)
        for key, value in (("instanceID", "3" * 32), ("name", "mobility"),
                           ("outputSHA256", "4" * 64), ("markersMissing", ["x"]),
                           ("durationMS", row["durationMS"] + 1)):
            changed = copy.deepcopy(base)
            changed[key] = value
            self.assertNotEqual(reg.evidence_digest(changed), digest, key)
        self.assertEqual(reg.evidence_digest(copy.deepcopy(base)), digest)

    def test_missing_marker_and_nonzero_exit_fail_but_keep_evidence(self):
        row, _ = self.run_one(markers=("ABSENT_MARKER",))
        self.assertEqual(row["status"], "failed")
        self.assertEqual(row["markersMissing"], ["ABSENT_MARKER"])
        self.assertTrue((self.outputs / "pedestrian.stdout").is_file())
        os.environ["FAKE_RUN_FAIL"] = "1"
        failed, raw = self.run_one()
        self.assertEqual(failed["status"], "failed")
        self.assertEqual(failed["runExit"], 9)
        self.assertEqual(failed["markersMissing"], ["PASS fixture marker"])
        self.assertEqual(raw, b"")
        os.environ.pop("FAKE_RUN_FAIL", None)

    def test_compile_failure_is_failed_without_output_file(self):
        os.environ["FAKE_COMPILE_FAIL"] = "1"
        row, raw = self.run_one()
        self.assertEqual(row["status"], "failed")
        self.assertEqual(row["compileExit"], 7)
        self.assertEqual(raw, b"")
        self.assertFalse((self.outputs / "pedestrian.stdout").exists())
        self.assertIn("compile failed", row["detail"])
        os.environ.pop("FAKE_COMPILE_FAIL", None)
        recovered, _ = self.run_one()
        self.assertEqual(recovered["status"], "passed")
        self.assertTrue((self.outputs / "pedestrian.stdout").is_file())

    def test_source_hash_tamper_changes_digest_and_detects_byte_change(self):
        before = self.source.read_bytes()
        first = reg.file_sha256(self.source)
        self.source.write_bytes(b"X" + before[1:])  # same byte length
        second = reg.file_sha256(self.source)
        self.assertNotEqual(first, second)
        self.assertEqual(len(first), 64)
        self.assertEqual(reg.canonical_sha256({"b": 1, "a": 2}),
                         reg.canonical_sha256({"a": 2, "b": 1}))


if __name__ == "__main__":
    unittest.main(verbosity=2)
