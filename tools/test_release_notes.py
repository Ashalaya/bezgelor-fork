#!/usr/bin/env python3
"""
Tests for release_notes.py: the Markdown page shows a release's point releases (hotfixes) under its
heading, before its sections, and leaves an entry without them as it was. Run:

    python3 -I tools/test_release_notes.py
"""
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import release_notes as gen  # noqa: E402


def entry(**extra):
    return {"date": "2026-12-18", "version": "1.2.5", "title": "A release", "fixed": ["A fix."], **extra}


def hotfix(version="1.2.5.1", date="2026-12-18", *lines):
    return {"version": version, "date": date, "fixed": list(lines) or ["Hotfix line."]}


class PointReleaseTests(unittest.TestCase):
    def test_a_point_release_is_a_quote_under_the_heading_before_the_sections(self):
        page = gen.render([entry(point_releases=[hotfix("1.2.5.1", "2026-12-18", "Challenges no longer raise add-on errors.")])])
        heading = page.index("## 2026-12-18: 1.2.5: A release")
        quote = page.index("> \U0001f527 **Hotfix 1.2.5.1** (2026-12-18)")
        section = page.index("### \U0001f527 Fixes")
        self.assertLess(heading, quote)
        self.assertLess(quote, section)
        self.assertIn("\n> - Challenges no longer raise add-on errors.\n", page)

    def test_every_line_of_every_point_release_is_listed_newest_first_and_credits_follow_the_line(self):
        page = gen.render(
            [
                entry(
                    point_releases=[
                        hotfix("1.2.5.2", "2026-12-19", "Second.", {"text": "Third.", "credit": "Reported by players"}),
                        hotfix("1.2.5.1", "2026-12-18", "First."),
                    ]
                )
            ]
        )
        self.assertLess(page.index("**Hotfix 1.2.5.2**"), page.index("**Hotfix 1.2.5.1**"))
        self.assertIn("> - Second.\n> - Third. (Reported by players)\n", page)
        self.assertIn("> - First.\n", page)

    def test_an_entry_without_point_releases_is_unchanged(self):
        page = gen.render([entry()])
        self.assertNotIn("Hotfix", page)
        self.assertNotIn(">", page.replace("<!--", "").replace("-->", ""))

    def test_a_point_release_without_lines_or_with_a_long_line_is_refused(self):
        import json
        import tempfile

        def load(point_releases):
            with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
                json.dump([entry(point_releases=point_releases)], f)
            return gen.load(f.name)

        self.assertEqual(len(load([hotfix()])), 1)
        with self.assertRaises(SystemExit):
            load([{"version": "1.2.5.1", "date": "2026-12-18", "fixed": []}])
        with self.assertRaises(SystemExit):
            load([hotfix("1.2.5.1", "2026-12-18", "x" * (gen.MAX_TEXT + 1))])


if __name__ == "__main__":
    unittest.main()
