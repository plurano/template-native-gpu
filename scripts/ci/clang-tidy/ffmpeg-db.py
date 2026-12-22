#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2
"""Point an intercepted FFmpeg filter compilation at its canonical source."""

import json
import pathlib
import shlex
import sys

database = pathlib.Path(sys.argv[1])
root = pathlib.Path(__file__).resolve().parents[3]
source = root / "ffmpeg-patches/files/vf_project_vulkan.c"
entries = json.loads(database.read_text(encoding="utf-8"))
if len(entries) != 1 or pathlib.Path(entries[0]["file"]).name != source.name:
    raise SystemExit("expected exactly one FFmpeg filter compilation")
entry = entries[0]
directory = pathlib.Path(entry["directory"])
old_file = (directory / entry["file"]).resolve()
# The build compiled the patch stack's copy; tidy checks the canonical copy, so they must match.
if old_file.read_bytes() != source.read_bytes():
    raise SystemExit(
        f"{old_file} differs from {source}; run ffmpeg-patches/generate.sh"
    )
arguments = entry.get("arguments") or shlex.split(entry.pop("command"))
matches = [
    i for i, arg in enumerate(arguments) if (directory / arg).resolve() == old_file
]
if len(matches) != 1:
    raise SystemExit("expected exactly one source argument")
arguments[matches[0]] = str(source)
entry["arguments"] = arguments
entry["file"] = str(source)
database.write_text(json.dumps(entries, indent=2) + "\n", encoding="utf-8")
