# Changelog

imi-sddm-theme follows [Semantic Versioning](https://semver.org/) (currently
pre-1.0: `0.x` may change without notice). The current version is in `VERSION`.

This is a **satellite** of [`XephyLon/immaterial-impulse`](https://github.com/XephyLon/immaterial-impulse),
which pins the revision it installs as `SDDM_REF` (in both
`sdata/subcmd-install/5.sddm-theme.sh` and `sdata/subcmd-uninstall/0.run.sh`).
Nothing here reaches a user until that pin moves.

Releases are tagged (`v0.2.0` onwards), and the hub pins **the SHA of the
release commit** rather than the tag itself — its `test_sddm_theme_source.py`
requires a 40-char SHA so a moving ref can never change the theme under a
pinned release. Before tagging existed, pins went stale invisibly: three
separate defects below shipped behind a pin nobody noticed was old.

## [Unreleased]

## [0.3.1] — 2026-08-09

### Fixed
- **The last-resort wallpaper fallback pointed at a directory that has not
  existed since the rename.** Line 5 of the shipped `Colors.qml` is the path
  the apply script falls back to, and it still named
  `~/.config/ii-sddm-theme/default-background/background.png`. The ii-matugen
  mode reaches it only when everything else has failed, but **matugen-only has
  no `generate_settings.py`** — so on a fresh install, before matugen has
  substituted the real wallpaper into the template, that line was its only
  wallpaper source and the apply failed outright.
- The shipped guides told users to run the apply script **with sudo** at the
  same pre-rename path. It neither needs sudo nor lives there any more.
- `tests/lint_theme_name_paths.py` fails on any shipped file naming the old
  config directory, and checks the fallback names a file this repo actually
  ships — a correctly-spelled path to a missing file fails just as quietly.

## [0.3.0] — 2026-08-09

### Changed
- **Root is out of the greeter's hot path.** Refreshing the login screen used
  to end in `sudo sddm-theme-apply.sh` — a root script that grepped
  user-controlled QML, ran python over a user-controlled `project.json`, and
  ran **ffmpeg as root over a user-controlled video** on every wallpaper
  switch, backed by a standing NOPASSWD sudoers rule. It now writes into
  `/var/lib/imi-sddm-theme`, a staging directory owned by the user and readable
  by the `sddm` group, and the installed theme reaches it through four
  symlinks. Publishing is a few `rename(2)` calls as the user; nothing
  escalates.
- **The NOPASSWD sudoers rule is retired**, along with the root-owned script it
  named and the path-ownership walks that existed to stop it becoming
  `NOPASSWD: ALL`. `setup.sh` removes both on every run, and `uninstall.sh`
  keeps removing them permanently so pre-staging installs are cleaned up.
- All three installation modes moved together. They had to: the rule could not
  retire while matugen-only's `post_hook` still called the root apply directly.
  That mode gains the same gated sync wrapper the others use.

### Added
- **Self-healing staging.** A root-owned `factory/` copy inside the theme plus
  `/usr/lib/tmpfiles.d/imi-sddm-theme.conf`, whose `C` entries restore staging
  only when it is missing. `systemd-tmpfiles-setup` runs before display
  managers, so a wiped staging heals into a wrong-coloured but **working**
  login rather than dangling symlinks and no greeter.
- `check.sh` verifies staging: ownership as a single stat with the setgid bit
  checked explicitly (losing only that bit yields files the greeter silently
  cannot read), and all four links resolved with `readlink -e` — the
  Settings/Colors pair dangling is a FAIL and named as no-graphical-login,
  `Backgrounds` dangling is a WARN because a missing background has always been
  the fallback colour.

### Security
- The generated `Settings.qml` — which carries **every** flattened config key,
  including anything the user considers private — moves from world-readable
  under `/usr/share` to `0640` inside a `2750` directory, readable by the owner
  and the greeter only.
- Unchanged, and stated plainly: the greeter still executes QML derived from
  one user's config, pre-authentication, as the `sddm` user. This change moves
  who carries the bytes, not what the greeter runs. Neither arrangement is
  appropriate on a machine with mutually-untrusting users.

## [0.2.4] — 2026-08-05

### Fixed
- **The greeter now respects the shell's Wallpaper Engine scaling choice** (fill / fit / stretch).
  It hardcoded crop on both the image and the video path, so any wallpaper whose resolution
  differed from the screen looked different at login than on the desktop. Scenes were already
  immune — their still is grabbed at screen size with the scaling baked in — so this covers the
  paths the greeter scales itself: a video wallpaper, the frame cut from an oversized one, and the
  preview fallback. Two adjacent defects went with it: the video's poster frame had no `fillMode`
  at all (which in Qt means *Stretch* — it showed distorted, snapping into shape when playback
  started), and the "fit" letterbox bars now draw on `DimBackgroundColor` (default black, matching
  what Wallpaper Engine clears on the desktop). Applied only to WE-sourced backgrounds; static
  wallpapers render exactly as before.

### Changed
- **Refreshing the greeter is reactive, and root runs only when something changed.** Every trigger
  — matugen's post_hook and the shell's new `GreeterSync` observer (immaterial-impulse ≥ 0.17.2) —
  now goes through one entry point, `sddm-theme-sync.sh`: generate, fingerprint what the greeter
  consumes (the generated QML plus the derived still's identity), and escalate to the privileged
  apply only when the fingerprint changed. A spurious trigger costs a hash instead of a root copy
  onto `/usr/share`, which is what lets the shell observe generously: a scaling change now reaches
  the login screen in seconds without a wallpaper switch, and the still finishing its write is
  itself a trigger — closing the race where the apply copied before the still existed and the
  greeter kept the thumbnail until the next unrelated color event. A failed apply is retried by the
  next trigger rather than recorded as done. No sudoers change: same rule, same root-owned path,
  strictly fewer invocations.

### Added
- A `tests` workflow discovering `tests/test_*.py`: the scaling mapping pins and a behavioural
  drive of the real sync wrapper through the gate's seven cases (sandboxed; `sudo` stubbed).

## [0.2.3] — 2026-08-05

### Changed
- **The full-resolution still's path is derived from `activeProject`, not read from a stored
  field.** v0.2.2 taught the apply script to prefer `activeStill` — the very field
  [immaterial-impulse#103](https://github.com/XephyLon/immaterial-impulse/issues/103) was filed
  about: a stored path with no writer freezes at whatever project was active the day its writer
  disappeared, and this script served that wallpaper for months. The hub has now removed the field
  from its schema entirely; the still is cached at
  `~/.cache/quickshell/wallpaperengine-stills/<activeProject>.png` and this script computes that
  path from the project the config currently names, so it cannot disagree with it and the stale
  values still sitting in saved presets are unreachable. Absent stays non-fatal — the preview
  fallback is unchanged, which also keeps this release compatible with a hub older than 0.17.1
  (nothing produces the derived file there; the greeter just keeps the preview).
  `$HOME/.cache` is assumed rather than `XDG_CACHE_HOME` resolved: `sudo`'s `env_reset` hides the
  user's environment here, so a custom cache location misses and falls back to the preview.

### Added
- **Agent-doc governance, and this repo's first CI.** `AGENTS.md` is read sequentially in full
  before any work (rule mirrored in a repo-root `CLAUDE.md`); every point added to it must cite the
  commit that motivated it (`tests/lint_doc_citations.py`, run by the new `docs` workflow, fails on
  citations resolving to nothing); every PR body must carry a `Docs:` receipt line (new
  `docs-receipt` workflow). The `tests/` directory is the seed of the harness this repo has been
  missing.

## [0.2.2] — 2026-08-05

### Fixed
- **The greeter showed a ~1000px Workshop thumbnail stretched across the whole
  display.** For a Wallpaper Engine wallpaper the theme had one usable source,
  `activePreview` — a Steam Workshop thumbnail, often square and around 1000px.
  On a wide display that is cropped to a narrow band and upscaled several times
  over ([immaterial-impulse#113](https://github.com/XephyLon/immaterial-impulse/issues/113));
  measured here as a 910x910 preview on 5120x1440. Two paths now avoid it:
  - **An oversized video has a frame cut from it** instead of falling back to
    the thumbnail. The video *is* the wallpaper at its real resolution, so a
    frame from it matches the display exactly, costs about a second, and lands
    at roughly the size of the preview it replaces (1.0 MiB at `-q:v 2` against
    678 KiB — for 5120x1440 instead of 1024x1024). The size cap itself is
    unchanged; copying a gigabyte onto `/usr/share` is still a bad trade. What
    changed is what happens when it fires.
  - **A shell-rendered still is preferred when present.** A scene cannot be
    played or sampled here — the greeter has no Wallpaper Engine runtime — so
    the shell renders the project at the display's own size and records the
    path as `activeStill`. Preferred for every project type: a rendered still
    beats a thumbnail regardless, and the video branch already takes precedence
    where a real video is usable. Absent is normal rather than an error —
    rendering is asynchronous, so the first apply after a switch can still see
    the thumbnail, and a machine without the Wallpaper Engine extra never
    produces one.

  Both failures are non-fatal: the preview is still better than nothing, and a
  login screen must not fail to apply over a thumbnail. Requires the shell side
  ([immaterial-impulse#117](https://github.com/XephyLon/immaterial-impulse/pull/117))
  for the `activeStill` path; the video path stands alone.

## [0.2.1] — 2026-08-04

### Fixed
- **A downstream `SDDM_REF` pin did not cover the theme content.** A caller pins
  this repo by fetching `setup.sh` at a ref — but `setup.sh` then cloned the
  theme from the default branch, so the pin held the installer while what
  actually landed in `/usr/share/sddm/themes` was whatever `main` was at that
  moment ([#5](https://github.com/XephyLon/imi-sddm-theme/issues/5)). A pin that
  had not moved in months still installed today's theme, and nothing said so.
  `setup.sh` now honours `IMI_SDDM_THEME_REF` and checks the clone out at it, so
  the installer and the content it installs come from one revision. A ref that
  cannot be fetched is a hard failure — falling back to the default branch would
  install a revision nobody asked for, which is the bug being fixed. Unset (a
  local checkout, or any caller predating this) keeps the old behaviour.

## [0.2.0] — 2026-08-04

### Fixed
- **`check.sh` reported FAIL on a correct install.** It still described the
  pre-rename layout end to end — `ii-sddm-theme` everywhere, the unprefixed
  drop-in, the apply script inside `~/.config` — so on a current install it
  failed the theme directory, the drop-in and the scripts directory, and told
  the user to re-run `setup.sh`, which changed none of them
  ([#4](https://github.com/XephyLon/imi-sddm-theme/issues/4)). It now derives
  every path from the same variables `setup.sh` and `uninstall.sh` use, and
  takes the same `SDDM_THEMES_DIR` / `SDDM_CONF_DIR` / `SDDM_MAIN_CONF`
  overrides (plus `PRIV_SCRIPT_DIR`) so it can be exercised against a tempdir.

### Added
- `check.sh` now detects the failures it previously could not see:
  - **generated colours that never reached the greeter** — the signature of
    [#1](https://github.com/XephyLon/imi-sddm-theme/issues/1), where the apply
    script exited before copying anything and the installer still reported
    success. `Colors.qml`/`Settings.qml` in the config directory are compared
    against the copies inside the installed theme.
  - **a config that outranks ours** — a drop-in sorting after
    `zz-imi-sddm-theme.conf`, or any `Current=` in `/etc/sddm.conf`, decides the
    theme instead of us. This is the failure that reports success and shows the
    wrong greeter anyway.
  - **an apply script that is not root-owned along its whole path**, or a
    sudoers rule naming some other path. A `NOPASSWD` rule on a user-writable
    target is equivalent to `NOPASSWD: ALL`.
  - **a matugen `post_hook` without its `[templates.iisddmtheme]` block**, or
    one sitting outside that block — the half-restored state the hub's dots sync
    used to produce
    ([immaterial-impulse#101](https://github.com/XephyLon/immaterial-impulse/issues/101)).
    The hook fires forever and regenerates nothing.
  - leftovers from the pre-rename install: the old theme directory, the old
    scripts directory, and superseded drop-ins that still set `Current=`.

### Changed
- **`uninstall.sh` exits non-zero when it removes nothing.** Declining the
  confirmation, and EOF on a closed stdin, both exited 0 — indistinguishable
  from a successful uninstall, so the hub's "remove it manually" hint never
  fired for a run that did nothing
  ([immaterial-impulse#100](https://github.com/XephyLon/immaterial-impulse/issues/100)).
- `check.sh` only runs `main` when executed, not when sourced, so its checks can
  be driven individually against a sandbox rather than the real system.

## [0.1.1] — 2026-08-04

### Fixed
- **The greeter showed a wallpaper from months ago.** It read the shell's
  `activeStill`, and nothing has written that field since the shell's
  selector-only refactor removed the code that generated those stills
  ([immaterial-impulse#103](https://github.com/XephyLon/immaterial-impulse/issues/103)).
  It sat frozen at whatever project was active that day, and applying a preset
  restored the stale value rather than correcting it. It now reads
  `activePreview`, which the shell writes on every wallpaper switch and which
  always names the active project.

  The trade-off: `preview.jpg` is preview-sized, so the greeter background is
  lower resolution than a full still. A *scene* wallpaper has no full-resolution
  still at all — the shell used to render one, and that renderer is gone — so
  this is the best available source until still generation is revived.

## [0.1.0] — 2026-08-04

First tagged release. Everything below was already on `main`; this is the point
at which it became referable by a name instead of a hash.

### Security
- **The sudoers rule no longer grants standing root.** The matugen integration
  installs a `NOPASSWD` rule for the apply script, and that script lived inside
  the user's own home directory. `sudo` matches a rule by *path*, not by owner
  or content, so anything running as that user could rewrite the script and run
  it as root without a password — functionally `NOPASSWD: ALL`, and it outlived
  uninstalling everything except the sudoers file. The script is now installed
  root-owned at `/usr/local/lib/imi-sddm-theme/`, and the installer refuses to
  write the rule at all unless the target and every parent directory is
  root-owned and not group- or world-writable — the check `visudo -c` cannot
  perform, since it validates syntax only.

  **Existing installs stay exposed until the installer is re-run**, because the
  old rule and the old script are already on disk. Re-running replaces both.

### Fixed
- **The theme actually applies.** All three `sddm-theme-apply.sh` variants still
  used the pre-fork theme name, so since the rename no install had copied the
  user's wallpaper or colours into the installed theme — the greeter kept the
  stock background, and the matugen hook failed on every wallpaper change, while
  the installer reported success.
- **Uninstalling no longer breaks login.** It removed the theme directory but
  left `Current=` and the greeter's QML import path naming it, so SDDM came up
  pointing at a theme that no longer existed: a login loop after a *correct*
  password. Uninstall now reverts those references first, and refuses to remove
  the directory if any config still names it.
- **The config drop-in wins.** It sorted before KDE's `kde_settings.conf` and
  lost, so on any system where the KDE Login Screen module had been used the
  install silently changed nothing. It is now `zz-`-prefixed. A numeric prefix
  would not have worked — digits sort before letters.
- The installer no longer reports `Theme applied.` unconditionally. `|| true`
  made that branch unreachable and discarded the apply script's stderr, which is
  how a permanently failing apply survived the rename unnoticed.
