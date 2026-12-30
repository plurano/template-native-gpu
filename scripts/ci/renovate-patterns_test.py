#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Exercise Renovate's workflow patterns against real inputs and planted cases."""

from __future__ import annotations

import json
import re
import unittest
from itertools import permutations
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW_PATH = ".github/workflows/docker-build.yml"
WORKFLOW = ROOT / WORKFLOW_PATH
IMAGES = {
    "image": ("", "tonistiigi/binfmt", "qemu-v1.2.3"),
    "driver-opts": ("image=", "moby/buildkit", "v1.2.3"),
    "sbom": ("generator=", "docker/buildkit-syft-scanner", "1.2.3"),
}
DIGEST = "sha256:" + "a" * 64


def selects_workflow(path: str) -> bool:
    """Tell whether a manager's file pattern is a /regex/ for docker-build.yml."""
    is_regex = len(path) > 2 and path.startswith("/") and path.endswith("/")
    return is_regex and "docker-build" in path and bool(re.search(path[1:-1], WORKFLOW_PATH))


def docker_patterns() -> list[re.Pattern[str]]:
    """Return the match patterns of every manager that reads docker-build.yml."""
    config = json.loads((ROOT / "renovate.json").read_text(encoding="utf-8"))
    patterns = [
        re.compile(pattern.replace("(?<", "(?P<"))
        for manager in config["customManagers"]
        if any(selects_workflow(path) for path in manager["managerFilePatterns"])
        for pattern in manager["matchStrings"]
    ]
    if not patterns:
        raise ValueError("No Renovate patterns for docker-build.yml")
    return patterns


class FFmpegPinTest(unittest.TestCase):
    """Track one checkout for both patch generation and replay."""

    def test_ffmpeg_tag_and_commit(self) -> None:
        """Reject foreign checkouts, truncated commits and development tags."""
        config = json.loads((ROOT / "renovate.json").read_text(encoding="utf-8"))
        path = ".github/workflows/ci.yml"
        workflow = (ROOT / path).read_text(encoding="utf-8")
        (manager,) = [
            m for m in config["customManagers"] if m.get("depNameTemplate") == "FFmpeg/FFmpeg"
        ]
        self.assertTrue(any(re.search(p[1:-1], path) for p in manager["managerFilePatterns"]))
        (pattern,) = manager["matchStrings"]
        matcher = re.compile(pattern.replace("(?<", "(?P<"))
        (pin,) = matcher.finditer(workflow)
        self.assertEqual(workflow.count("BASE_TAG: ${{ steps.ffmpeg.outputs.commit }}"), 2)
        for bad in (
            pin[0].replace("FFmpeg/FFmpeg", "other/repo"),
            pin[0].replace(pin["currentDigest"], "a" * 39),
            pin[0] + "-dev",
        ):
            self.assertIsNone(matcher.search(bad))
        for tag in ("n9.1", "n10.2.1"):
            self.assertIsNotNone(matcher.search(pin[0].replace(pin["currentValue"], tag)))


class DockerPatternsTest(unittest.TestCase):
    """Hold each pattern to its own workflow input, image and value boundary."""

    patterns = docker_patterns()

    def pins(self, text: str) -> list[tuple[str, str, str]]:
        """Return the name, version and digest of every pin the patterns find."""
        return [
            match.group("depName", "currentValue", "currentDigest")
            for pattern in self.patterns
            for match in pattern.finditer(text)
        ]

    def test_workflow(self) -> None:
        """Find each image of the real workflow exactly once."""
        workflow = WORKFLOW.read_text(encoding="utf-8")
        pins = self.pins(workflow)
        expected = [name for _, name, _ in IMAGES.values()]
        self.assertCountEqual([name for name, _, _ in pins], expected)
        for name, version, digest in pins:
            self.assertRegex(digest, r"^sha256:[a-f0-9]{64}$")
            self.assertIn(f"docker.io/{name}:{version}@{digest}", workflow)

    def test_value_boundaries(self) -> None:
        """Accept quotes and comments around a pin, refuse text glued to its digest."""
        for key, (prefix, name, version) in IMAGES.items():
            value = f"{prefix}docker.io/{name}:{version}@{DIGEST}"
            for scalar in (f'"{value}"', f"'{value}'", f"{value}  # pinned", f"{value}  "):
                with self.subTest(key=key, scalar=scalar):
                    pins = self.pins(f"with:\n  {key}: {scalar}\n")
                    self.assertEqual(pins, [(name, version, DIGEST)])
            for line in (f"{key}: {value}0", f"{key}: {value}#suffix", f"# {key}: {value}"):
                with self.subTest(line=line):
                    self.assertEqual(self.pins(f"with:\n  {line}\n"), [])

    def test_line_boundaries(self) -> None:
        """Track indented pins with CRLF or tab indentation, skip column-zero keys."""
        for key, (prefix, name, version) in IMAGES.items():
            line = f"{key}: {prefix}docker.io/{name}:{version}@{DIGEST}"
            for indent, ending in (("  ", "\r\n"), ("\t", "\n")):
                with self.subTest(key=key, indent=indent, ending=ending):
                    pins = self.pins(f"with:{ending}{indent}{line}{ending}")
                    self.assertEqual(pins, [(name, version, DIGEST)])
            with self.subTest(key=key, indent=""):
                self.assertEqual(self.pins(f"with:\n{line}\n"), [])

    def test_version_whitespace(self) -> None:
        """Reject versions that span words or lines."""
        for key, (prefix, name, version) in IMAGES.items():
            for separator in (" ", "\n"):
                with self.subTest(key=key, separator=separator):
                    value = f"{prefix}docker.io/{name}:{version}{separator}extra@{DIGEST}"
                    self.assertEqual(self.pins(f"with:\n  {key}: {value}\n"), [])

    def test_comment_stays_out(self) -> None:
        """Keep a comment out of the match, since Renovate replaces every copy in it."""
        for key, (prefix, name, version) in IMAGES.items():
            line = f"  {key}: {prefix}docker.io/{name}:{version}@{DIGEST} # was {version}"
            with self.subTest(key=key):
                matches = [m.group() for p in self.patterns for m in p.finditer(line)]
                self.assertEqual(len(matches), 1)
                self.assertNotIn("#", matches[0])

    def test_wrong_repository(self) -> None:
        """Refuse each image under an input that belongs to another one."""
        for key, other in permutations(IMAGES, 2):
            prefix, _, version = IMAGES[key]
            _, name, _ = IMAGES[other]
            with self.subTest(key=key, name=name):
                value = f"{prefix}docker.io/{name}:{version}@{DIGEST}"
                self.assertEqual(self.pins(f"with:\n  {key}: {value}\n"), [])


if __name__ == "__main__":
    unittest.main()
