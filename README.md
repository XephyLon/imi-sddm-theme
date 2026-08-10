# imi-sddm-theme

An [SDDM](https://github.com/sddm/sddm/) theme that renders the login screen with your own colours
and wallpaper, so the greeter matches the desktop instead of interrupting it.

<p align="left">
  <img src="Previews/iiMatugen-preview.png" width="60%" alt="The greeter, with colours and wallpaper synced from the shell" />
</p>

**Supports:** Arch Linux + Hyprland.

---

## Why this fork exists

This is a fork of [3d3f/ii-sddm-theme](https://github.com/3d3f/ii-sddm-theme), which targets
[illogical impulse](https://github.com/end-4/dots-hyprland). This one targets
[Immaterial Impulse](https://github.com/XephyLon/immaterial-impulse).

Retargeting is the obvious part. These are the reasons it could not stay a patch set.

### The theme had to be forked, not just the installer

Upstream's `setup.sh` does not install the checkout it is running from — it clones the theme content
from its own repository. So pointing the *installer* at a fork changed nothing on disk: every fork
edit to the theme itself was cloned straight back over from upstream on the next install.

That is the structural reason. Anything this project wanted to change about the greeter required
owning the repository the installer clones from.

### Standing root, for a login screen

The matugen integration installed a `NOPASSWD` sudoers rule for an apply script that lived **inside
the user's home directory**. `sudo` matches a rule by path, not by owner or content, so anything
running as that user could rewrite that script and have it run as root without a password —
functionally `NOPASSWD: ALL`. It also survived uninstalling everything else.

Worse than the rule was what it was used for: refreshing the login screen ran a root script that
grepped user-controlled QML, ran Python over a user-controlled `project.json`, and ran **ffmpeg as
root over a user-controlled video** on every wallpaper switch.

There is no sudoers rule now. Publishing is a few `rename(2)` calls as you, into a staging directory
you own and the `sddm` group can read; the installed theme reaches it through symlinks. The
generated `Settings.qml` — which carries every flattened config key, including anything you consider
private — went from world-readable under `/usr/share` to `0640` inside a `2750` directory.

One thing this did not change, and it is worth saying plainly: the greeter still executes QML derived
from one user's config, pre-authentication, as the `sddm` user. Staging moved who carries the bytes,
not what the greeter runs. Neither arrangement suits a machine with mutually-untrusting users.

### The installer has to run unattended

This is a satellite. The hub's own installer fetches `setup.sh` at a pinned commit and runs it, with
no one watching.

Upstream's installer was written for a person at a terminal — every confirmation was an
unconditional `read`. Driven by another script, the first prompt hit EOF, fell through to the default
case, and **exited 0 having installed nothing**. Silent success is the worst possible outcome for a
component nobody looks at until they cannot log in.

It is now driveable: `IMI_SDDM_ASSUME_YES`, `IMI_SDDM_MODE`, and `IMI_SDDM_THEME_REF` make a full
run scriptable, and unset they behave exactly as before. `IMI_SDDM_THEME_REF` also makes the hub's
pin real — pinning `setup.sh` at a ref used to pin only the installer, while the theme it cloned came
from whatever the default branch was that moment.

### Wallpaper Engine

Immaterial Impulse can drive a Wallpaper Engine wallpaper. The greeter has no Wallpaper Engine
runtime, so it cannot play a scene or sample one — it needs a still, and getting a *good* one is
entirely this fork's problem.

The only source upstream had was the Steam Workshop thumbnail: often square, often around 1000px.
Measured here, a 910×910 image stretched across 5120×1440. Now an oversized video has a frame cut
from it — the video *is* the wallpaper at its real resolution — and a shell-rendered still is
preferred whenever one exists, with the thumbnail kept as a last resort rather than the plan.

The still's path is also *derived* from the project the config currently names, rather than read from
a stored field. The stored field had no writer for months, so the greeter served a wallpaper from
whenever that writer disappeared, and applying a preset restored the stale value instead of
correcting it.

Scaling is part of it too: the greeter hardcoded crop, so any wallpaper whose resolution differed
from the screen simply looked different at login than on the desktop. It follows the shell's
fill / fit / stretch choice now.

### A login theme fails where nobody can see it

It runs once per boot, before you are logged in, with no terminal to print to. Every defect worth
listing here reported success while doing nothing, or reported nothing at all — the sharpest being
that after the rename, all three apply scripts still carried the pre-fork theme name, so **no install
copied anyone's wallpaper or colours for months** while the installer printed `Theme applied.` every
time, because `|| true` had made the failure branch unreachable.

So this fork carries things upstream had no need for: a `check.sh` that verifies the *installed
state* rather than the install *run*, a test suite, tagged releases the hub pins by commit SHA, and
agent-facing docs where every rule cites the commit that motivated it.

`CHANGELOG.md` is the actual record. This section is the argument, not the history.

---

## Features

### Three installation modes

| Mode | Wallpaper & colours | Settings |
| --- | --- | --- |
| **imi + Matugen** | synced from your Immaterial Impulse config | synced |
| **Matugen only** | generated by [Matugen](https://github.com/InioX/matugen) | manual |
| **No Matugen** | manual | manual |

<p align="left">
  <img src="Previews/Matugen-preview.png" width="45%" alt="Matugen only" />
  <img src="Previews/noMatugen-preview.png" width="45%" alt="Manual configuration" />
</p>

### Greeter

Digital and cookie clocks, session and layout switchers, avatar, system buttons, and a custom virtual
keyboard. Screen corners, drop shadow, background dimming, animated and video backgrounds with speed
and pause control. Locale, session-locked text, empty-password and uppercase-username policies.

These live in `Themes/ii-sddm.conf`, and in the copy in your config directory once installed; your
mode's `GUIDE.TXT` documents them.

### Staying in sync

Every trigger — matugen's `post_hook`, and the shell's `GreeterSync` observer
(immaterial-impulse ≥ 0.17.2) — goes through one entry point. It generates, fingerprints what the
greeter actually consumes, and republishes only when that changed, so a spurious trigger costs a hash
instead of a copy. A failed publish is retried by the next trigger rather than recorded as done.

Staging is self-healing: a root-owned factory copy plus a `tmpfiles.d` rule restores it when missing,
and `systemd-tmpfiles-setup` runs before display managers — so a wiped `/var` yields a
wrong-coloured but **working** login rather than dangling symlinks and no greeter.

---

## Installation

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/XephyLon/imi-sddm-theme/main/setup.sh)"
```

Detects your configuration and guides you through it. The same command updates an existing install,
and migrates one made under the old `ii-sddm-theme` name.

> Only Arch Linux + Hyprland is supported. Non-standard folder structures need manual installation.

If you run Immaterial Impulse you do not need this — its installer hands off to this one at a pinned
revision.

### Non-interactive use

| Variable | Effect |
| --- | --- |
| `IMI_SDDM_ASSUME_YES=1` | answer every confirmation with yes |
| `IMI_SDDM_MODE=` | `ii-matugen`, `matugen-only`, or `no-matugen` |
| `IMI_SDDM_THEME_REF=` | install this revision of the theme, not the default branch |

### After installing

Read `GUIDE.TXT` in `~/.config/imi-sddm-theme/`, and run `./check.sh` to verify the installed state.

### Uninstalling

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/XephyLon/imi-sddm-theme/main/uninstall.sh)"
```

Removes the theme, configuration, scripts, fonts, staging, the matugen block, the tmpfiles rule, and
any legacy sudoers rule. Reboot to apply fully.

---

## Cursor theme

The previews use [Bibata Modern Classic](https://github.com/ful1e5/Bibata_Cursor), but any cursor
theme works. SDDM does not always pick up the configured cursor; this does it by inheritance. Back up
`/usr/share/icons/default/index.theme`, then set:

```ini
[Icon Theme]
Inherits=Bibata-Modern-Classic
```

---

## Acknowledgements

- **[ii-sddm-theme](https://github.com/3d3f/ii-sddm-theme)** — the project this is forked from
- **[illogical impulse](https://github.com/end-4/dots-hyprland)** — the widget code and design the
  aesthetic comes from
- **[sddm-astronaut-theme](https://github.com/Keyitdev/sddm-astronaut-theme)** — upstream's starting
  point
- **[win11-sddm-theme](https://github.com/syrupderg/win11-sddm-theme)** — the waffle implementation
- **[SilentSDDM](https://github.com/uiriansan/SilentSDDM)** — the custom virtual keyboard and various
  improvements
- **[matugen](https://github.com/InioX/matugen)** — Material You colour generation
- **[qt/qtvirtualkeyboard](https://github.com/qt/qtvirtualkeyboard)** — the keyboard style template

---

## Issues & questions

[Open an issue](https://github.com/XephyLon/imi-sddm-theme/issues/new/choose).
