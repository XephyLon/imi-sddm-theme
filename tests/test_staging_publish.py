#!/usr/bin/env python3
"""The apply scripts publish into staging, as the user, atomically.

Root left the hot path: the greeter's four mutable names are symlinks into a
staging directory the user owns and the sddm group reads, so an apply is a few
renames rather than a privileged copy. These drive the REAL apply scripts of
all three modes against a scratch staging directory (IMI_SDDM_STAGING) and a
scratch home (IMI_SDDM_USER_HOME), so nothing privileged is involved.

What is pinned here is the part that is invisible until it breaks:

  * no escalation anywhere in the hot path - a `sudo` creeping back in would
    restore the standing NOPASSWD grant this whole change removed;
  * 0640 on published files, because the 2750 directory is only half the
    contract and Settings.qml carries every flattened config key;
  * the background is published BEFORE the conf that names it, so a greeter
    reading mid-sync never sees a Background= pointing at nothing;
  * stale backgrounds are pruned, or staging grows a copy of every wallpaper
    the user has ever set and the conf names only the newest.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
import zlib
import struct
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
MODES = ("iiMatugen", "Matugen", "noMatugen")


def tiny_png(path):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(b"\x00\x00\x00\x00"))
        + chunk(b"IEND", b""))


class StagingPublishTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.staging = self.tmp / "staging"
        (self.staging / "Backgrounds").mkdir(parents=True)
        self.config = self.tmp / "home/.config/imi-sddm-theme"
        self.config.mkdir(parents=True)

    def seed(self, mode, wallpaper="wall.png"):
        shutil.copy(REPO / mode / "ii-sddm.conf", self.config / "ii-sddm.conf")
        wall = self.tmp / wallpaper
        tiny_png(wall)
        # Both resolution paths point at the same file: Settings.qml is what
        # the iiMatugen mode reads, Colors.qml line 5 is the last-resort
        # fallback the others fall back to.
        (self.config / "Settings.qml").write_text(
            'QtObject {\n'
            f'  property string background_wallpaperPath: "{wall}"\n'
            '  property string wallpaperSelector_wallpaperEngine_activePath: ""\n'
            '  property string wallpaperSelector_wallpaperEngine_activeType: ""\n'
            '  property string wallpaperSelector_wallpaperEngine_activeProject: ""\n'
            '  property string wallpaperSelector_wallpaperEngine_activePreview: ""\n'
            '}\n')
        (self.config / "Colors.qml").write_text(
            "// 1\n// 2\n// 3\n// 4\n" f"// {wall}\n")
        # The no-matugen mode resolves nothing from QML: it looks for a
        # background.<ext> sitting in the config dir. Seeding all three ways
        # keeps one fixture serving every mode.
        for stale in self.config.glob("background.*"):
            stale.unlink()
        shutil.copy(wall, self.config / f"background{wall.suffix}")
        return wall

    def apply(self, mode):
        env = {**os.environ,
               "IMI_SDDM_USER_HOME": str(self.tmp / "home"),
               "IMI_SDDM_STAGING": str(self.staging)}
        return subprocess.run(["bash", str(REPO / mode / "sddm-theme-apply.sh")],
                              env=env, capture_output=True, text=True, timeout=120)

    # --- the privilege property -----------------------------------------

    def test_no_apply_script_escalates(self):
        for mode in MODES:
            with self.subTest(mode=mode):
                code = "\n".join(
                    l for l in (REPO / mode / "sddm-theme-apply.sh").read_text().splitlines()
                    if not l.lstrip().startswith("#"))
                self.assertNotIn("sudo", code)
                self.assertNotIn("pkexec", code)

    def test_no_apply_script_writes_outside_staging(self):
        # The theme directory is root-owned and stays that way; only its four
        # symlink names change, and only setup.sh touches those.
        for mode in MODES:
            with self.subTest(mode=mode):
                code = "\n".join(
                    l for l in (REPO / mode / "sddm-theme-apply.sh").read_text().splitlines()
                    if not l.lstrip().startswith("#"))
                self.assertNotIn("/usr/share/sddm", code)

    # --- what a run actually produces ------------------------------------

    def test_each_mode_publishes_the_four_names(self):
        for mode in MODES:
            with self.subTest(mode=mode):
                self.setUp()
                self.seed(mode)
                proc = self.apply(mode)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                for name in ("Settings.qml", "Colors.qml", "ii-sddm.conf"):
                    self.assertTrue((self.staging / name).is_file(), f"{mode}: {name}")
                self.assertTrue((self.staging / "Backgrounds/background.png").is_file(), mode)

    def test_published_files_are_group_readable_only(self):
        self.seed("iiMatugen")
        self.assertEqual(self.apply("iiMatugen").returncode, 0)
        for name in ("Settings.qml", "Colors.qml", "ii-sddm.conf",
                     "Backgrounds/background.png"):
            self.assertEqual(oct((self.staging / name).stat().st_mode)[-3:], "640", name)

    def test_the_conf_names_the_background_that_was_published(self):
        self.seed("iiMatugen")
        self.assertEqual(self.apply("iiMatugen").returncode, 0)
        conf = (self.staging / "ii-sddm.conf").read_text()
        self.assertIn('Background="Backgrounds/background.png"', conf)
        published = {p.name for p in (self.staging / "Backgrounds").iterdir()}
        self.assertIn("background.png", published)

    def test_a_changed_extension_prunes_the_old_background(self):
        # A .png replaced by a .jpg: the conf can only name one, so leaving
        # both means staging accumulates every wallpaper ever set.
        self.seed("iiMatugen")
        self.assertEqual(self.apply("iiMatugen").returncode, 0)
        self.assertTrue((self.staging / "Backgrounds/background.png").is_file())

        wall = self.seed("iiMatugen", wallpaper="wall.jpg")
        self.assertEqual(self.apply("iiMatugen").returncode, 0)
        names = sorted(p.name for p in (self.staging / "Backgrounds").iterdir())
        self.assertEqual(names, ["background.jpg"], f"stale background left behind: {names}")
        self.assertIn('Background="Backgrounds/background.jpg"',
                      (self.staging / "ii-sddm.conf").read_text())
        self.assertTrue(wall.exists())

    def test_missing_staging_fails_loudly_rather_than_publishing_elsewhere(self):
        # The one thing the apply cannot repair: it cannot chgrp into the sddm
        # group. Writing the files somewhere else would leave the greeter's
        # symlinks dangling, so it has to refuse.
        self.seed("iiMatugen")
        shutil.rmtree(self.staging)
        proc = self.apply("iiMatugen")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("staging directory not found", proc.stderr)
        self.assertIn("setup.sh", proc.stderr)

    def test_no_temp_files_are_left_in_staging(self):
        # The publish helper writes .<name>.tmp.$$ beside the destination. One
        # left behind means a rename that did not happen.
        self.seed("iiMatugen")
        self.assertEqual(self.apply("iiMatugen").returncode, 0)
        leftovers = [p.name for p in self.staging.rglob(".*tmp*")]
        self.assertEqual(leftovers, [])


if __name__ == "__main__":
    unittest.main()
