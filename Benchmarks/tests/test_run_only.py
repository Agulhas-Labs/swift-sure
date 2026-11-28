"""bench.py's run mode (`--run-only-b`): arm B's validity without a SessionStart hook or an MCP server, the
rewrite check on the run hook's output, and the flag conflicts. Run: python3 -m unittest discover -s Benchmarks/tests"""

import argparse
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import bench  # noqa: E402  (bench.py has no import-time side effects: it only names paths)

# The hook's real output for a `swift build`, as `pre-tool-use --run-only` prints it.
REWRITE_OUTPUT = json.dumps({"hookSpecificOutput": {
    "additionalContext": "swift-sure: the hook rewrote this to `swift-sure run -- …`.",
    "hookEventName": "PreToolUse",
    "updatedInput": {"command": "swift-sure run -- swift build"}}})


def stream_lines(hook_events=()):
    lines = [{"type": "system", "subtype": "init", "mcp_servers": [], "tools": ["Bash", "Read", "Edit"]}]
    lines += [{"type": "system", "subtype": "hook_started", "hook_event": name} for name in hook_events]
    lines.append({"type": "result", "subtype": "success", "result": "done", "num_turns": 1})
    return lines


class ParseRunOnlyTests(unittest.TestCase):
    def setUp(self):
        self.directory = Path(tempfile.mkdtemp())

    def tearDown(self):
        shutil.rmtree(self.directory, ignore_errors=True)

    def parse(self, hook_events=(), run_only=True):
        stream = self.directory / "run.stream.jsonl"
        stream.write_text("\n".join(json.dumps(line) for line in stream_lines(hook_events)) + "\n")
        return bench.parse(stream, "B", sift_on=True, mcp_expected=False, run_only=run_only)

    def test_run_mode_arm_needs_no_session_start(self):
        parsed = self.parse(["PreToolUse", "PostToolUse"])
        self.assertTrue(parsed["valid"], json.dumps(parsed))

    def test_without_run_mode_a_missing_session_start_is_invalid(self):
        parsed = self.parse(["PreToolUse"], run_only=False)
        self.assertEqual(parsed["valid"], False)
        self.assertIn("arm B fired no SessionStart hook", json.dumps(parsed))

    def test_run_mode_arm_that_fired_session_start_is_invalid(self):
        parsed = self.parse(["SessionStart", "PreToolUse"])
        self.assertEqual(parsed["valid"], False)
        self.assertIn("arm B fired a SessionStart hook in run mode", json.dumps(parsed))


class RunHookRewritesTests(unittest.TestCase):
    def test_rewrite_is_recognised(self):
        self.assertTrue(bench.run_hook_rewrites(REWRITE_OUTPUT))

    def test_other_output_is_not_a_rewrite(self):
        allow = json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow"}})
        for output in ("", "{}", "not json", allow, "[]"):
            self.assertEqual(bench.run_hook_rewrites(output), False, output)


class FlagConflictTests(unittest.TestCase):
    def options(self, **given):
        values = dict(rule_a=None, rule_b=None, mod_b=None, plugin_b=None, no_mcp_b=False, index_corpus=False,
                      run_only_b=True)
        values.update(given)
        return argparse.Namespace(**values)

    def test_run_only_b_alone_is_accepted(self):
        bench.check_flag_conflicts(self.options())

    def test_run_only_b_with_no_mcp_b_names_both(self):
        with self.assertRaises(bench.Halt) as caught:
            bench.check_flag_conflicts(self.options(no_mcp_b=True))
        self.assertIn("--run-only-b", str(caught.exception))
        self.assertIn("--no-mcp-b", str(caught.exception))

    def test_run_only_b_is_refused_with_each_arm_changing_flag(self):
        for name, value in (("rule_a", "a.md"), ("rule_b", "b.md"), ("mod_b", "dir"), ("plugin_b", "dir"),
                            ("index_corpus", True)):
            with self.assertRaises(bench.Halt, msg=name):
                bench.check_flag_conflicts(self.options(**{name: value}))


if __name__ == "__main__":
    unittest.main()
