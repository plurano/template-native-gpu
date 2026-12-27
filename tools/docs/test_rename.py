# SPDX-FileCopyrightText: 2026 lusoris <lusoris@pm.me>
# SPDX-License-Identifier: EUPL-1.2
"""Check that the example moves cover paths renamed by the content sweep."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class RenameGuideTest(unittest.TestCase):
    def test_library_paths(self):
        """Apply the guide moves in order and compare every path with the content substitution."""
        guide = (ROOT / "docs/use-the-template.md").read_text(encoding="utf-8")
        moves = [line.split()[2:] for line in guide.splitlines() if line.strip().startswith("git mv ")]
        paths = [path for path in (ROOT / "libproject").rglob("*") if path.is_file()]
        self.assertTrue(paths)
        for path in paths:
            original = path.relative_to(ROOT)
            current = original
            for source, target in moves:
                if current.is_relative_to(source):
                    current = Path(target) / current.relative_to(source)
            with self.subTest(path=original):
                self.assertEqual(current.as_posix(), original.as_posix().replace("project", "pelorus"))
