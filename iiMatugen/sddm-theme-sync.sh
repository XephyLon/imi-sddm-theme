#!/usr/bin/env bash
# Sync the greeter with the desktop - generate, diff, and only then escalate.
#
# This is the single entry point every trigger calls: matugen's post_hook
# (colors changed) and the shell's GreeterSync service (a greeter-relevant
# config leaf changed, or the full-resolution still finished writing). It
# exists so that observation can be generous: a trigger that turns out to be
# spurious costs a hash comparison here, not a root copy onto /usr/share.
#
# Runs entirely as the user. The apply it calls no longer escalates: the
# greeter's mutable files live in a staging directory the user owns and the
# sddm group reads, so publishing is a few renames rather than a root copy
# onto /usr/share.
#
# The gate survives the root hop's removal. Its consequence shrank - a
# spurious apply now costs renames rather than a privileged copy - but it is
# still what stops every matugen run and every observed config leaf from
# re-cutting video frames and rewriting multi-megabyte backgrounds on no
# change. Cheap write-avoidance, which is what made generous observation
# affordable in the first place.
#
# `set -e` is what keeps a failed apply from being recorded: the stamp write
# below is simply the last statement, so it is never reached unless the apply
# returned 0. No separate stamp-after-success bookkeeping is needed now that
# the failure modes have collapsed to disk-full-class errors.
set -euo pipefail

SRC="${IMI_SDDM_SRC:-$HOME/.config/imi-sddm-theme}"
# Alongside this wrapper in the user's config dir. The apply script used to
# live root-owned under /usr/local/lib because a sudoers rule named it by
# path; with the rule gone there is no reason for it to sit outside $HOME.
APPLY="${IMI_SDDM_APPLY:-$SRC/sddm-theme-apply.sh}"
STILLS="${IMI_SDDM_STILLS:-$HOME/.cache/quickshell/wallpaperengine-stills}"
STAMP="$SRC/.last-applied"

# Two triggers can land together (matugen fires on a wallpaper switch and the
# shell's observer debounce follows it). Serialize rather than stack.
exec 9>"$SRC/.sync-lock"
flock 9

python3 "$SRC/generate_settings.py"

# Fingerprint of what the greeter consumes:
#  - the generated QML (Settings.qml carries every flattened config key, so
#    any greeter-relevant config change lands here; Colors.qml carries the
#    palette),
#  - the derived still's identity. Content changes without a Settings change
#    when the shell re-grabs at a new size (monitor change) or a settled
#    frame replaces a warmup one - identity by mtime+size, because hashing a
#    ~13 MiB PNG per trigger is the kind of cost this gate exists to avoid.
fingerprint() {
    sha256sum "$SRC/Settings.qml" "$SRC/Colors.qml" 2>/dev/null || true
    local proj still
    proj="$(grep -m1 'wallpaperSelector_wallpaperEngine_activeProject:' "$SRC/Settings.qml" 2>/dev/null | cut -d '"' -f 2 || true)"
    if [ -n "$proj" ]; then
        still="$STILLS/$proj.png"
        if [ -f "$still" ]; then
            stat -c '%n %Y %s' "$still"
        else
            echo "no-still:$proj"
        fi
    fi
}

new="$(fingerprint | sha256sum | cut -d ' ' -f 1)"
old="$(cat "$STAMP" 2>/dev/null || true)"
if [ "$new" = "$old" ]; then
    exit 0
fi

bash "$APPLY"
printf '%s\n' "$new" > "$STAMP"
