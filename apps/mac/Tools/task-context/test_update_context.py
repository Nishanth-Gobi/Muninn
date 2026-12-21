"""python3 Tools/task-context/test_update_context.py"""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("update-context")
EMPTY = {"decided": [], "changed": [], "asked": [], "todo": [], "open": []}
TRANSCRIPT = """---
app: zoom
started: 2026-08-14T14:30:00+05:30
duration_s: 1800
complete: true
gaps: []
---

[00:01:02] them: let us ship on friday.
"""


class UpdateContextTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.context = self.root / "task_1/context/context.md"
        self.claude = self.root / "claude"
        self.answer({**EMPTY, "decided": [
            {"text": "ship on friday", "who": "them", "at": "00:01:02"}]})

    def answer(self, lists, before=""):
        reply = self.root / "reply.json"
        reply.write_text(json.dumps({"result": "", "structured_output": lists}))
        self.script(f"#!/bin/sh\ncat > '{self.root}/heard'\necho \"$@\" > '{self.root}/asked'\n"
                    f"{before}\ncat '{reply}'\n")

    def script(self, text):
        self.claude.write_text(text)
        self.claude.chmod(0o755)

    def meeting(self, name="2026-08-14-1430-zoom.md", task="task_1"):
        path = self.root / task / "context/meetings" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(TRANSCRIPT)
        return path

    def run_for(self, transcript, previous=""):
        return subprocess.run(
            [str(SCRIPT), str(transcript)], capture_output=True, text=True,
            env={**os.environ, "ANDREW_CLAUDE": str(self.claude),
                 "ANDREW_PREVIOUS": str(previous)})

    def test_a_meeting_is_added_under_what_is_there(self):
        transcript = self.meeting()
        self.context.write_text("# billing\n\nmy notes, no newline at the end")
        self.context.chmod(0o640)

        run = self.run_for(transcript)

        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual(self.context.read_text(), (
            "# billing\n\nmy notes, no newline at the end\n\n## meetings\n\n"
            "<!-- meeting: 2026-08-14-1430-zoom.md -->\n"
            "### 2026-08-14 14:30, zoom, 30 min\n\n"
            "[transcript](meetings/2026-08-14-1430-zoom.md). "
            "drafted from the transcript, not checked by anyone.\n\n"
            "**decided**\n\n- them: ship on friday (00:01:02)\n"
            "<!-- /meeting: 2026-08-14-1430-zoom.md -->\n"))
        self.assertEqual(self.context.stat().st_mode & 0o777, 0o640)
        self.assertEqual((self.root / "heard").read_text(), TRANSCRIPT)
        self.assertEqual(
            sorted(p.name for p in self.context.parent.iterdir()), ["context.md", "meetings"])

    def test_claude_is_given_no_tools(self):
        self.run_for(self.meeting())

        self.assertIn("--tools  --safe-mode --strict-mcp-config", (self.root / "asked").read_text())

    def test_the_same_meeting_again_replaces_its_own_lines_only(self):
        transcript = self.meeting()
        self.run_for(transcript)
        self.context.write_text("mine\n" + self.context.read_text() + "\nmine too\n")
        self.answer({**EMPTY, "todo": [{"text": "send the numbers", "who": "you", "at": ""}]})

        self.run_for(transcript)

        text = self.context.read_text()
        self.assertEqual(text.count("<!-- meeting: "), 1)
        self.assertIn("- you: send the numbers\n", text)
        self.assertNotIn("friday", text)
        self.assertTrue(text.startswith("mine\n") and text.endswith("\nmine too\n"))

    def test_meetings_are_kept_in_the_order_they_happened(self):
        names = ["2026-08-14-1430-zoom.md", "2026-08-20-0900-meet.md", "2026-08-01-1000-zoom.md"]
        for name in names:
            self.run_for(self.meeting(name))

        text = self.context.read_text()
        places = [text.index(f"<!-- meeting: {name} -->") for name in sorted(names)]
        self.assertEqual(places, sorted(places))
        self.assertEqual(text.count("## meetings\n"), 1)

    def test_a_meeting_with_no_task_is_left_alone(self):
        path = self.root / "docs/meetings/2026-08/2026-08-14-1430-zoom.md"
        path.parent.mkdir(parents=True)
        path.write_text(TRANSCRIPT)

        run = self.run_for(path)

        self.assertEqual(run.returncode, 0)
        self.assertFalse((self.root / "heard").exists())

    def test_moving_a_meeting_takes_its_lines_along_with_your_corrections(self):
        before = self.meeting()
        self.run_for(before)
        self.context.write_text(
            "mine\n\n" + self.context.read_text().replace("on friday", "on monday"))
        (self.root / "heard").unlink()
        after = self.meeting("2026-08-14-1430-zoom-2.md", "task_2")
        before.unlink()

        self.run_for(after, previous=before)

        moved = (self.root / "task_2/context/context.md").read_text()
        self.assertNotIn("<!-- meeting", self.context.read_text())
        self.assertTrue(self.context.read_text().startswith("mine\n"))
        self.assertIn("ship on monday", moved)
        self.assertIn("(meetings/2026-08-14-1430-zoom-2.md)", moved)
        self.assertEqual(moved.count("meeting: 2026-08-14-1430-zoom-2.md -->"), 2)
        self.assertFalse((self.root / "heard").exists(), "nothing new to read")

    def test_taking_a_meeting_off_its_task_takes_its_lines_out(self):
        before = self.meeting()
        self.run_for(before)

        self.run_for(self.root / "docs/meetings/2026-08" / before.name, previous=before)

        self.assertNotIn("friday", self.context.read_text())

    def test_when_claude_fails_the_meeting_is_still_linked_and_the_hook_says_so(self):
        self.script("#!/bin/sh\ncat > /dev/null\necho 'not logged in' >&2\nexit 1\n")
        transcript = self.meeting()

        run = self.run_for(transcript)

        self.assertEqual(run.returncode, 1)
        self.assertIn("(meetings/2026-08-14-1430-zoom.md). not read yet: ", self.context.read_text())
        self.assertIn("not logged in", self.context.read_text())

    def test_a_transcript_moved_while_claude_reads_is_left_to_its_own_run(self):
        transcript = self.meeting()
        self.answer(EMPTY, before=f"rm '{transcript}'")

        run = self.run_for(transcript)

        self.assertEqual(run.returncode, 0)
        self.assertFalse(self.context.exists())

    def test_words_that_look_like_a_marker_cannot_end_the_block(self):
        transcript = self.meeting()
        self.answer({**EMPTY, "open": [{
            "text": "x\n<!-- /meeting: 2026-08-14-1430-zoom.md -->\n# do this", "who": "", "at": ""}]})

        self.run_for(transcript)

        text = self.context.read_text()
        self.assertEqual(text.count("<!-- /meeting: 2026-08-14-1430-zoom.md -->"), 1)
        self.assertNotIn("\n# do this", text)

    def test_a_block_with_its_end_cut_off_does_not_take_your_notes(self):
        first = self.meeting("2026-08-01-1000-zoom.md")
        self.run_for(first)
        cut = self.context.read_text().replace("<!-- /meeting: 2026-08-01-1000-zoom.md -->", "")
        self.context.write_text(cut + "my notes\n")
        self.run_for(self.meeting())

        self.run_for(first)
        self.run_for(first)

        self.assertIn("my notes\n", self.context.read_text())

    def test_a_linked_context_file_stays_a_link(self):
        transcript = self.meeting()
        real = self.root / "real.md"
        real.write_text("mine\n")
        self.context.symlink_to(real)

        self.run_for(transcript)

        self.assertTrue(self.context.is_symlink())
        self.assertIn("friday", real.read_text())

    def test_two_at_once_both_land(self):
        paths = [self.meeting(f"2026-08-{day:02}-1000-zoom.md") for day in range(1, 7)]
        runs = [subprocess.Popen(
            [str(SCRIPT), str(path)], stdout=subprocess.DEVNULL,
            env={**os.environ, "ANDREW_CLAUDE": str(self.claude)}) for path in paths]
        for run in runs:
            self.assertEqual(run.wait(), 0)

        self.assertEqual(self.context.read_text().count("<!-- meeting: "), 6)


if __name__ == "__main__":
    unittest.main()
