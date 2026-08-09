#!/usr/bin/env python3
"""No shipped file may point at the pre-rename config directory.

The theme was renamed `ii-sddm-theme` -> `imi-sddm-theme`, and `setup.sh`
carries a migration for it. AGENTS.md already warns that anything hardcoding a
theme name or a `~/.config/<name>` path has to agree with that migration
because "several files were missed by the original rename" - this is that
warning made executable, after one more was found.

The one that was missed: line 5 of the shipped `Colors.qml` is the apply
script's last-resort wallpaper path, and it still named
`~/.config/ii-sddm-theme/default-background/background.png`. In the ii-matugen
mode that only shows up if every other source fails, but **matugen-only has no
`generate_settings.py`**, so on a fresh install - before matugen has ever run
and substituted `{{image}}` into the template - that line is the *only*
wallpaper source there is, and it resolves to nothing.

Scope is deliberately the files that get INSTALLED. `setup.sh`, `uninstall.sh`
and `check.sh` reference the legacy name on purpose: that is the migration and
the cleanup, and they must keep doing it.
"""

import re
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
LEGACY = "ii-sddm-theme"

# Everything under these is copied onto the user's machine or into the theme.
SHIPPED_DIRS = ("iiMatugen", "Matugen", "noMatugen", "Components", "Themes")
SHIPPED_FILES = ("Main.qml", "metadata.desktop")

# The migration machinery, which must go on naming the old directory.
ALLOWED = {"setup.sh", "uninstall.sh", "check.sh"}

# `imi-sddm-theme` contains `ii-sddm-theme` as a substring only if you ignore
# the boundary; require a real word boundary so the new name never matches.
PATTERN = re.compile(r"(?<![a-z-])" + re.escape(LEGACY))


def shipped_files():
    for name in SHIPPED_DIRS:
        base = REPO / name
        if not base.is_dir():
            continue
        for path in base.rglob("*"):
            if path.is_file() and path.suffix not in (".png", ".jpg", ".webp", ".ttf", ".otf"):
                yield path
    for name in SHIPPED_FILES:
        path = REPO / name
        if path.is_file():
            yield path


class LegacyThemeNamePathTests(unittest.TestCase):
    def test_no_shipped_file_names_the_legacy_config_directory(self):
        offenders = []
        for path in shipped_files():
            if path.name in ALLOWED:
                continue
            try:
                text = path.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for number, line in enumerate(text.splitlines(), 1):
                # A path reference is the failure. A bare mention in prose
                # (a comment explaining the rename) is fine.
                if PATTERN.search(line) and (".config/" in line or "/usr/share" in line):
                    offenders.append(
                        f"{path.relative_to(REPO)}:{number}: {line.strip()}")
        self.assertEqual(
            offenders, [],
            "shipped files still point at the pre-rename directory:\n  "
            + "\n  ".join(offenders))

    def test_the_last_resort_wallpaper_path_resolves_to_a_shipped_file(self):
        # Line 5 of Colors.qml IS that path, by the apply script's own
        # `sed -n '5p'`. Checking the name is not enough - the file it names
        # has to be one this repo actually ships, or the fallback is decorative.
        for mode in ("iiMatugen", "Matugen"):
            with self.subTest(mode=mode):
                line = (REPO / mode / "Colors.qml").read_text().splitlines()[4]
                path = line.split("//", 1)[1].strip()
                self.assertTrue(path.startswith("~/.config/imi-sddm-theme/"),
                                f"{mode}: unexpected fallback path {path!r}")
                # Same relative location inside the mode directory as it will
                # have inside ~/.config/imi-sddm-theme once setup.sh copies it.
                relative = path.split("~/.config/imi-sddm-theme/", 1)[1]
                self.assertTrue(
                    (REPO / mode / relative).is_file(),
                    f"{mode}: the fallback names {relative}, which this repo does not ship")


if __name__ == "__main__":
    unittest.main()
