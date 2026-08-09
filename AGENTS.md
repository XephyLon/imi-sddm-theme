# AGENTS.md

Reference for coding agents (and humans) working in this repository.

> **Read this file sequentially, in full, top to bottom, before any work — and again after a
> context compaction.** Grep hits and section jumps are not reading: the rules that get broken are
> the ones adjacent to the section someone jumped to.

## Read this first

**This code runs as root and can lock the user out of their machine.** It installs an SDDM theme into
`/usr/share/sddm/themes`, writes `/etc/sddm.conf.d/`, edits `/etc/sddm.conf`, and installs a sudoers
rule. If SDDM cannot load its greeter, there is no graphical login — no desktop, no terminal emulator,
just a black screen and a TTY if the user knows to find one.

Weight everything accordingly. A wrong colour is cosmetic. Anything that can leave SDDM pointing at a
theme that does not exist, or a config it cannot parse, is critical.

**Do not run `setup.sh`, `uninstall.sh`, or `check.sh` while developing.** Not "carefully", not "with
a backup" — they modify the real system as root. Static review only, unless the user has explicitly
asked you to install.

## Doc discipline

**Every point added to this file must cite the commit that motivated it** — the change it
documents, or the mistake it guards against — kernel `Fixes:` style:

```
bf34d6c ("fix(apply): prefer the shell's full-resolution still over the preview")
```

A point with no commit behind it is unverifiable folklore; the citation is what lets the next agent
judge whether the reasoning still applies. `tests/lint_doc_citations.py` (run by
`.github/workflows/docs.yml` — this repo's first CI) fails on any citation that resolves to nothing
— by SHA **or** by exact subject line, the fallback existing because rebase merges rewrite SHAs and
the subject is the half that survives.

The worked motivation: bf34d6c ("fix(apply): prefer the shell's full-resolution still over the
preview") taught this theme to read a stored `activeStill` path — the very field
[immaterial-impulse#103](https://github.com/XephyLon/immaterial-impulse/issues/103) was filed
about, restored hub-side without that issue ever being read. A citation on the hub's doc entry
would have put the issue one click from the person about to repeat it.

**Every PR body must carry a `Docs:` receipt line**, enforced by
`.github/workflows/docs-receipt.yml`: either `Docs: updated AGENTS.md §<section>` or
`Docs: not needed — <reason>`. It converts "did you consider the docs" (unverifiable) into a line
a reviewer checks in seconds.

## What this is

An SDDM theme, forked from upstream and adapted for
[`XephyLon/immaterial-impulse`](https://github.com/XephyLon/immaterial-impulse) (the shell, "the hub").
It renders the login greeter with the user's own colours and wallpaper, so the login screen matches
the desktop.

It is a **satellite**: the hub fetches `setup.sh` from a pinned commit and executes it. The pin lives
in the hub at `sdata/subcmd-install/5.sddm-theme.sh` as `SDDM_REF`, and is duplicated in the hub's
`sdata/subcmd-uninstall/0.run.sh`. **Those two have silently disagreed before while a comment claimed
they matched** — if you change one, change both, and the hub has a test pinning them
(`dots/.config/quickshell/imi/tests/test_sddm_theme_source.py`).

Releases are tagged (`v0.2.0` onwards), but the hub pins **the SHA of the release commit**, not the
tag: its `test_sddm_theme_source.py` requires a 40-char SHA so no moving ref can change the theme
under a pinned release. **Read that SHA off `main` after merging, never off the branch you merged**
— this repo merges with rebase, so the head you tested is rewritten and survives only on the branch
ref, which is a pin that works until someone deletes the branch. The hub's
`test_sddm_pin_reachable.py` fails on a pin that is not an ancestor of `main`.

### Theme name

The installed theme is `imi-sddm-theme`. It used to be `ii-sddm-theme`, and `setup.sh` carries a
migration that renames an existing install and repoints every `Current=` at it. Anything that
hardcodes a theme name or a `~/.config/<name>` path must agree with that migration — several files
were missed by the original rename, and three more were still wrong months later, so
`tests/lint_theme_name_paths.py` now fails on any *shipped* file naming the old directory
(`setup.sh`, `uninstall.sh` and `check.sh` are exempt: naming it is their job).

The three it caught are worth knowing, because the worst of them was invisible: **line 5 of
`Colors.qml` is the apply script's last-resort wallpaper path** (read by its own `sed -n '5p'`),
and it named the pre-rename directory. In the ii-matugen mode that only surfaces once every other
source has failed — but **matugen-only ships no `generate_settings.py`**, so before matugen has
ever substituted `{{image}}` into `SddmColors.qml`, that line is the only wallpaper source that
mode has, and it resolved to nothing. The lint also asserts the path names a file this repo
actually ships, since a correctly-spelled path to a missing file fails just as quietly.
(fix(theme): point the default wallpaper fallback at the current config dir.)

## The things that actually bite

### `/etc/sddm.conf.d` precedence

SDDM reads the system directory, then `/etc/sddm.conf.d/*.conf` in lexical order, then `/etc/sddm.conf`
— **`/etc/sddm.conf` has the highest precedence**, per `man 5 sddm.conf`. Within the drop-in directory,
later filenames win.

`kde_settings.conf` is written by KDE's settings module, is not ours, and sorts after most names. A
drop-in that sorts before it **loses silently** — the install reports success and the theme never
applies. If you are reasoning about which config wins, check the manual; comments in these scripts have
been wrong about this.

### Root file edits

Every `sed -i`, `mv`, `rm` and redirect that touches `/etc` or `/usr/share` needs:

- quoting that survives paths with spaces (the user's wallpaper path is
  `/mnt/p2/Program Files (x86)/Steam/...` — this is not theoretical);
- a check that it *worked*. A `sed` that fails on a read-only or immutable file, under a script that
  carries on, produces a "success" message and a broken login;
- an ordering where an interruption leaves a **working** install, not a half-migrated one. The rule the
  migration follows: put the replacement in place first, repoint config second, delete last.

### Sandboxing

`SDDM_MAIN_CONF`, `SDDM_CONF_DIR` and `SDDM_THEMES_DIR` are overridable in `setup.sh`,
`uninstall.sh` and `check.sh`; `check.sh` additionally takes `PRIV_SCRIPT_DIR`. Point them at a
tempdir, put a `sudo` stub that refuses everything on `PATH`, and the logic can be exercised without
reaching the real system. `uninstall.sh` and `check.sh` only run `main` when executed, not when
sourced, so individual functions can be driven directly.

That is a sandbox for *reading and reasoning*, not a licence to run the installers: a stub can only
block what the script routes through `sudo`, and one missed path is a root write to `/etc`. A
previous session's sandbox test leaked onto the real `/etc/sddm.conf` and was saved only by a
permissions error.

If you do any work near these paths, verify afterwards that `/etc/sddm.conf` and every file in
`/etc/sddm.conf.d/` is byte-identical to how you found it, and say so explicitly in your report.

### Wallpaper resolution

The greeter shows the active Wallpaper Engine wallpaper, falling back to the static one. That
precedence must mirror the shell's `weActive` — a WE project is used when its path is non-empty and its
type is not `web`. Keys come from the shell's `config.json`
(`wallpaperSelector.wallpaperEngine.{activePath,activeType,activeProject,activePreview}`).

**The full-resolution still's path is DERIVED, never read from a field.** It is
`~/.cache/quickshell/wallpaperengine-stills/<activeProject>.png`, computed from the project the config
currently names (1f50967 ("fix(apply): derive the still's path instead of reading a stored one")).
Do not "simplify" this by reading a stored path back — that is
[immaterial-impulse#103](https://github.com/XephyLon/immaterial-impulse/issues/103) exactly, and
bf34d6c ("fix(apply): prefer the shell's full-resolution still over the preview") is this repo
committing it: a stored `activeStill` had no writer once the renderer moved in-process, so it froze
at whatever project was active that day and this script served that wallpaper for months. Those stale
values are still sitting in every saved preset. A path derived from `activeProject` cannot disagree
with `activeProject`.

Absent is normal and must stay non-fatal: no still exists until a wallpaper has been applied since the
shell gained the grab, and a stock Quickshell build has no Wallpaper Engine module at all. Fall back to
`activePreview` — a login screen must not fail to apply over a missing thumbnail.

The greeter runs as the `sddm` user, not the human — a wallpaper on a path only the user can read is a
greeter that fails to draw its background. Treat that as a login-path failure, not a cosmetic one.

**The user's scaling choice (`wallpaperSelector_wallpaperEngine_scaling`: fill/fit/stretch) must be
respected by every path that scales the source itself** — the video, the cut frame, the preview
fallback (1793562 ("fix(theme): respect the shell's Wallpaper Engine scaling choice")). Scenes are
immune: their still is grabbed at screen size with scaling baked in. Two traps found fixing this: a
QML `Image` with no `fillMode` is **Stretch**, not crop — the video poster frame shipped distorted
that way — and the mapping must gate on the same weActive mirror as everything else, or it silently
changes how static wallpapers render.

**The generated `Settings.qml` installs to `Components/Settings.qml`, not the theme root** — that is
the registered singleton (`Components/qmldir`), and a copy placed at the root is silently ignored
while every `Settings.*` read falls back to the shipped defaults (1793562 ("fix(theme): respect the
shell's Wallpaper Engine scaling choice") — its first verification run hit exactly this). Any new
`Settings.*` consumer needs the property declared in **both** default copies
(`Components/Settings.qml` and `noMatugen/Settings.qml`); a missing declaration reads `undefined`
with nothing logged.

### The greeter staging directory

**The greeter's mutable files live in `/var/lib/imi-sddm-theme`, owned by the user and group
`sddm` at mode `2750`, and the installed theme reaches them through four symlinks**
(`Components/Settings.qml`, `Components/Colors.qml`, `Themes/ii-sddm.conf`, `Backgrounds`). The
apply scripts run **as the user** and publish with temp-file-then-`rename(2)`; nothing in the hot
path escalates, and there is no sudoers rule any more. (feat(apply): publish to user-owned staging
instead of copying as root.)

**The setgid bit is load-bearing, not decoration.** The user is not a member of the `sddm` group
and cannot `chgrp` into it, so without `2750` every file the hot path writes carries the user's
primary group and the greeter cannot read it — a staging directory that looks correct and a login
screen with no background. `check.sh` asserts the mode explicitly for this reason.

**Severity is not uniform across the four links, and the install ordering depends on that.**
`Components/Settings.qml` and `Components/Colors.qml` are registered singletons: dangling means the
greeter's QML fails to import, which is no graphical login. `Themes/ii-sddm.conf` is
potentially login-breaking. `Backgrounds` dangling is cosmetic — `Image.Error` and the fallback
colour, which is what a missing background has always done. So the three *files* are swapped with
`rename(2)` (atomic: a file is replaced by a symlink with no instant where the name fails to
resolve), while the *directory* swap, which cannot be atomic because `rename` refuses to clobber a
non-empty directory, is confined to the one link whose failure is cosmetic. **Never put the
critical pair behind a directory swap.** (feat(setup): create the staging dir and link the theme
into it.)

Ordering is the same rule the legacy-name migration follows — replacement first, repoint second,
delete last. `setup.sh` populates staging from the *currently installed* theme (captured before
`install_theme` wipes it) so migrating is pixel-identical rather than a revert to factory colours;
`uninstall.sh` refuses to remove staging while the theme directory survives, because `remove_theme`
deliberately keeps the theme when a config still names it, and deleting staging underneath it would
turn that cosmetic outcome into a dangling critical symlink. (feat(uninstall): remove staging, but
only once nothing links into it.)

**A wiped staging is the one new login-breaking state this design introduces**, so it is engineered
against: a root-owned `factory/` copy in the theme plus a `tmpfiles.d` snippet whose `C` entries
restore it only when missing. `systemd-tmpfiles-setup` runs before display managers.

**All three modes publish to staging.** matugen-only could not keep calling the root apply directly
— the sudoers rule cannot retire while any mode escalates — so it grew the same gated sync wrapper,
minus `generate_settings.py`. (feat(modes): convert matugen-only and no-matugen to staging too.)

`tests/test_staging_publish.py` drives all three real apply scripts against a scratch staging dir
via `IMI_SDDM_STAGING` / `IMI_SDDM_USER_HOME`, pinning: no escalation anywhere, `0640` on published
files, the background published before the conf that names it, and stale backgrounds pruned.

### The sync pipeline

**`sddm-theme-sync.sh` is the single entry point for refreshing the greeter, and every trigger goes
through it** — matugen's post_hook and the hub's `GreeterSync` observer alike (see the hub spec
`docs/superpowers/specs/2026-08-05-reactive-greeter-sync-design.md`). It generates, fingerprints
what the greeter consumes (the generated QML plus the derived still's mtime+size identity), and
runs the apply **only on a real change**. The gate outlived the root hop it was built around: a
spurious apply now costs renames into staging rather than a privileged copy, but it is still what
keeps every matugen run and every observed config leaf from re-cutting video frames on no change
(see the introducing commit, subject "feat(sync): one gated entry point for every greeter
trigger"). Retry-on-failure needs no bookkeeping now — `set -e` plus the stamp as the last
statement is the whole story, and `tests/test_sync_gate.py` pins that ordering so the
simplification cannot rot into recording failures as done. Do not add a new trigger that calls
`generate_settings.py` or the apply script directly: bypassing the wrapper forks the fingerprint
state. The gate is what makes
generous observation affordable — hub-side rule: observe the input that changed, never borrow an
unrelated trigger.

### Uninstall

`uninstall.sh` must remove installs under **both** the old and new theme names, must not delete a theme
it did not install, and must **revert every config change it made** — including `Current=` in
`kde_settings.conf` and any rewrite of `/etc/sddm.conf`. Removing the theme directory while leaving
config pointing at it is exactly the login-blocking failure this file opens with.

## Working on someone's live machine

- **Never `pkill -f <pattern>`** where the pattern could match your own command line — it kills the
  shell running it. This has happened.
- Do not restart the user's shell, and do not `git push` or open PRs unless asked.
- Inspecting the *installed* theme under `/usr/share/sddm/themes/` read-only is fine and often the
  fastest way to tell whether an install actually did what it claimed.
