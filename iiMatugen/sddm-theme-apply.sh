#!/usr/bin/env bash
# Resolve the greeter's wallpaper and publish it, with the palette and the
# generated settings, into the staging directory the greeter reads.
#
# Runs entirely AS THE USER. This script used to be installed root-owned under
# /usr/local/lib and invoked through a NOPASSWD sudoers rule, because its job
# was copying onto /usr/share. It no longer copies anywhere privileged: the
# installed theme's four mutable names are symlinks into a staging directory
# owned by the user and group-readable by sddm, so publishing a new wallpaper
# is a few renames in a directory the user already owns.
#
# What that bought, and why the shape below still matters:
#   - ffmpeg no longer parses a user-controlled video AS ROOT on every
#     wallpaper switch, and neither does the python that reads project.json;
#   - the standing NOPASSWD grant is gone, along with the path-ownership walks
#     setup.sh and check.sh needed to keep it from becoming NOPASSWD: ALL;
#   - the old "reject symlinked sources" rule is gone with the threat it
#     guarded. It defended the ROOT copier against being steered through a
#     link. The copier is now the user writing into their own directory, and
#     the installed theme deliberately contains symlinks.
#
# Every write into staging is atomic: a temp file in the same directory, then
# rename(2) over the real name. The greeter can start at any moment, including
# mid-sync, and must see either the whole old file or the whole new one.
set -euo pipefail

# --- Local user name ---
REAL_USER="${SUDO_USER:-$USER}"
# Overridable for the same reason SDDM_THEMES_DIR and friends are in setup.sh:
# `eval echo ~$REAL_USER` reads /etc/passwd and ignores $HOME, so without a
# seam the tests below cannot drive this script without pointing it at the
# developer's real config directory.
USER_HOME="${IMI_SDDM_USER_HOME:-$(eval echo "~$REAL_USER")}"

if [ -z "$USER_HOME" ] || [ ! -d "$USER_HOME" ]; then
    echo "Error: invalid user home directory" >&2
    exit 1
fi

# --- Directories ---
# Must match THEME_NAME in setup.sh. A stale name here is a successful-looking
# install that never applies anything (it was left at the pre-fork name through
# the becaa77 rename).
THEME_NAME="${THEME_NAME:-imi-sddm-theme}"
SRC="$USER_HOME/.config/$THEME_NAME"
# The staging directory: owner <user>, group sddm, mode 2750. The setgid bit is
# load-bearing - the user is not a member of the sddm group and cannot chgrp
# into it, so without it every file written here would carry the user's primary
# group and be unreadable by the greeter. Overridable so the tests can drive
# the real script against a tempdir.
STAGING="${IMI_SDDM_STAGING:-/var/lib/$THEME_NAME}"

# --- QML Sources ---
COLORS_QML_SOURCE="$SRC/Colors.qml"
SETTINGS_QML_SOURCE="$SRC/Settings.qml"

if [ ! -d "$SRC" ]; then
    echo "Error: source directory not found: $SRC" >&2
    exit 1
fi

# Staging is created by setup.sh as root, once. Its absence is not something
# this script can fix (it cannot chgrp into the sddm group), and writing the
# files somewhere else would leave the greeter reading dangling symlinks, so
# fail loudly rather than half-publishing.
if [ ! -d "$STAGING" ]; then
    echo "Error: staging directory not found: $STAGING" >&2
    echo "Re-run the theme's setup.sh to recreate it." >&2
    exit 2
fi
if [ ! -w "$STAGING" ]; then
    echo "Error: staging directory is not writable by $REAL_USER: $STAGING" >&2
    exit 2
fi

# --- Extract wallpaper path ---
WALLPAPER_PATH=""

# Wallpaper Engine is resolved FIRST, not as a fallback.
#
# The earlier version of this only looked at Wallpaper Engine when
# background.wallpaperPath was empty, on the assumption that the shell clears
# that key while a WE wallpaper is active. It does not: WallpaperEngine.qml's
# apply() records the project and leaves background.wallpaperPath exactly as it
# was, so on any install that used a static wallpaper before switching to WE,
# both are set and the stale static path won. The greeter then showed whatever
# picture the user had chosen before, which reads as "the login screen ignores
# my wallpaper".
#
# The shell's own precedence is in modules/imi/background/Background.qml:
#   weActive: activePath !== "" && activeType.toLowerCase() !== "web"
# i.e. Wallpaper Engine wins whenever a project is set and it is not a "web"
# one, regardless of background.wallpaperPath. Mirror that here so the greeter
# and the desktop agree on which wallpaper is current.
#
# A "video" project is a plain video file, which this script already handles -
# it copies it in and has ffmpeg cut a poster frame for BackgroundPlaceholder.
# "scene" needs the Wallpaper Engine runtime, which the greeter does not have,
# so it gets the still the shell already renders. "web" needs CEF/Chromium and
# the shell itself falls back to the static wallpaper for it, so this does too.
if [ -f "$SETTINGS_QML_SOURCE" ]; then
    we_field() {
        grep -m1 "wallpaperSelector_wallpaperEngine_$1:" "$SETTINGS_QML_SOURCE" \
            | cut -d '"' -f 2 || true
    }
    we_type="$(we_field activeType | tr '[:upper:]' '[:lower:]')"
    we_dir="$(we_field activePath)"
    # The fallback. activePreview is written by WallpaperEngine.apply() on every
    # switch and always names the active project, at the cost of being a
    # preview-sized thumbnail rather than a full-resolution image.
    we_still="$(we_field activePreview)"
    # The shell caches a full-resolution still of the active project - it grabs
    # it off the live Wallpaper Engine surface, which it can do because the
    # renderer is embedded in the shell process.
    #
    # DERIVED from activeProject, deliberately not read from a field. A stored
    # path is what immaterial-impulse#103 was about: nothing rewrote it, so it
    # froze at whatever project was active that day and the greeter served that
    # wallpaper for months. The stale values are still sitting in every saved
    # preset. A path computed from the project the config *currently* names
    # cannot disagree with that project - there is nothing to go stale.
    #
    # Absent is normal, not an error: no still exists until the wallpaper has
    # been applied at least once since the shell gained this, and a stock
    # Quickshell build has no Wallpaper Engine module and never grabs one.
    #
    # Now that this runs as the user, XDG_CACHE_HOME is actually visible - the
    # old sudo env_reset meant a custom cache dir simply missed and fell back
    # to the preview.
    we_project="$(we_field activeProject)"
    we_native=""
    if [ -n "$we_project" ]; then
        we_native="${XDG_CACHE_HOME:-$USER_HOME/.cache}/quickshell/wallpaperengine-stills/$we_project.png"
    fi
    we_dir="${we_dir/#\~/$USER_HOME}"
    we_still="${we_still/#\~/$USER_HOME}"

    # No project, or a "web" one: leave WALLPAPER_PATH empty so the static
    # wallpaper below is used, exactly as the shell does.
    if [ -z "$we_dir" ] || [ "$we_type" = "web" ]; then
        we_type=""
        we_still=""
    fi

    if [ "$we_type" = "video" ] && [ -f "$we_dir/project.json" ]; then
        # WE names the asset in project.json rather than by a fixed filename.
        we_file="$(python3 -c 'import json,sys
try:
    print(json.load(open(sys.argv[1])).get("file") or "")
except Exception:
    pass' "$we_dir/project.json" 2>/dev/null || true)"
        if [ -n "$we_file" ] && [ -f "$we_dir/$we_file" ]; then
            # Staging lives on the root filesystem, so the cap still applies. A
            # multi-hundred-megabyte login background is a bad trade when a
            # still of the same wallpaper costs a few hundred kilobytes.
            we_size="$(stat -c%s "$we_dir/$we_file" 2>/dev/null || echo 0)"
            if [ "$we_size" -le "${IMI_SDDM_MAX_VIDEO_BYTES:-104857600}" ]; then
                WALLPAPER_PATH="$we_dir/$we_file"
                echo "Using Wallpaper Engine video: $WALLPAPER_PATH" >&2
            else
                echo "Wallpaper Engine video is $((we_size / 1048576)) MiB, over the $((${IMI_SDDM_MAX_VIDEO_BYTES:-104857600} / 1048576)) MiB cap." >&2
                # Cut the still out of the video rather than falling back to
                # activePreview. The preview is a Workshop thumbnail - often
                # square and around 1024px - so on a wide display it was cropped
                # to a narrow band and upscaled several times over
                # (immaterial-impulse#113). The video is the wallpaper at its
                # real resolution, so a frame from it matches the display
                # exactly, for the same few hundred kilobytes on disk.
                #
                # No -vf scale: whatever the video's resolution is, that is the
                # wallpaper's own resolution, and the greeter scales to fit.
                # JPEG, not PNG: at 5120x1440 a lossless frame is ~6.4 MiB
                # against ~1 MiB at -q:v 2, and the source is a photographic
                # render where the difference is not visible.
                WE_FRAME_TEMP="$(mktemp -t sddm_we_frame_XXXXXX.jpg)"
                if ffmpeg -y -i "$we_dir/$we_file" -ss 00:00:01.000 -vframes 1 \
                        -q:v 2 "$WE_FRAME_TEMP" >/dev/null 2>&1 && [ -s "$WE_FRAME_TEMP" ]; then
                    WALLPAPER_PATH="$WE_FRAME_TEMP"
                    echo "Using a native-resolution frame cut from the video." >&2
                else
                    # Not fatal: the preview below is still better than nothing,
                    # and a login screen must not fail to apply over a thumbnail.
                    echo "Could not cut a frame from the video; falling back to the preview." >&2
                    rm -f "$WE_FRAME_TEMP"
                    WE_FRAME_TEMP=""
                fi
            fi
        fi
    fi

    # A scene cannot be played or sampled here - the greeter has no Wallpaper
    # Engine runtime - so the shell's render is the only full-resolution source
    # there is. Preferred over the preview for every project type.
    if [ -z "$WALLPAPER_PATH" ] && [ -n "$we_native" ] && [ -f "$we_native" ]; then
        WALLPAPER_PATH="$we_native"
        echo "Using the shell's full-resolution Wallpaper Engine still: $WALLPAPER_PATH" >&2
    fi

    if [ -z "$WALLPAPER_PATH" ] && [ -n "$we_still" ] && [ -f "$we_still" ]; then
        WALLPAPER_PATH="$we_still"
        echo "Using Wallpaper Engine preview: $WALLPAPER_PATH" >&2
    fi
fi

# The static wallpaper: used when no Wallpaper Engine project is active, when
# it is a "web" one, or when its asset could not be resolved (missing still,
# oversized video).
if [ -z "$WALLPAPER_PATH" ] && [ -f "$SETTINGS_QML_SOURCE" ]; then
    WALLPAPER_PATH=$(grep "background_wallpaperPath:" "$SETTINGS_QML_SOURCE" | cut -d '"' -f 2 || true)
fi

# Fallback from Colors.qml
if [ -z "$WALLPAPER_PATH" ]; then
    if [ -f "$COLORS_QML_SOURCE" ]; then
        echo "Warning: wallpaper path not found in Settings.qml, using fallback from Colors.qml" >&2
        WALLPAPER_PATH=$(sed -n '5p' "$COLORS_QML_SOURCE" | sed 's/^\/\/\s*//' | xargs || true)
    fi
fi

if [ -z "$WALLPAPER_PATH" ]; then
    echo "Error: Could not extract wallpaper path from Settings.qml or Colors.qml." >&2
    exit 4
fi

WALLPAPER_PATH="${WALLPAPER_PATH/#\~/$USER_HOME}"

if [[ "$WALLPAPER_PATH" != /* ]]; then
    WALLPAPER_PATH="$SRC/$WALLPAPER_PATH"
fi

# Resolve, but no longer reject symlinks: the link-following threat belonged to
# the root copier that no longer exists. A user pointing their own wallpaper at
# their own symlink is not an attack on anything.
if [ ! -e "$WALLPAPER_PATH" ]; then
    echo "Error: wallpaper not found: $WALLPAPER_PATH" >&2
    exit 5
fi
WALLPAPER_PATH="$(realpath "$WALLPAPER_PATH")"

if [ ! -f "$WALLPAPER_PATH" ]; then
    echo "Error: wallpaper is not a regular file: $WALLPAPER_PATH" >&2
    exit 5
fi

# --- Determine type and extension ---
WALLPAPER_BASENAME="$(basename "$WALLPAPER_PATH")"
WALLPAPER_EXT="${WALLPAPER_BASENAME##*.}"
WALLPAPER_EXT_LOWER=$(echo "$WALLPAPER_EXT" | tr '[:upper:]' '[:lower:]')
BACKGROUND_FILENAME="background.${WALLPAPER_EXT_LOWER}"

IMAGE_EXTS=("png" "jpg" "jpeg" "webp" "gif")
VIDEO_EXTS=("avi" "mp4" "mov" "mkv" "m4v" "webm")

IS_IMAGE=false
IS_VIDEO=false
for ext in "${IMAGE_EXTS[@]}"; do
    [[ "$WALLPAPER_EXT_LOWER" == "$ext" ]] && IS_IMAGE=true
done
for ext in "${VIDEO_EXTS[@]}"; do
    [[ "$WALLPAPER_EXT_LOWER" == "$ext" ]] && IS_VIDEO=true
done

if [ "$IS_IMAGE" = false ] && [ "$IS_VIDEO" = false ]; then
    echo "Error: unsupported wallpaper type: .$WALLPAPER_EXT_LOWER" >&2
    exit 6
fi

CONF_FILE="$SRC/ii-sddm.conf"
if [ ! -f "$CONF_FILE" ]; then
    echo "Error: ii-sddm.conf not found in $SRC" >&2
    exit 9
fi

for file in "$COLORS_QML_SOURCE" "$SETTINGS_QML_SOURCE" "$CONF_FILE"; do
    if [ ! -f "$file" ]; then
        echo "Error: required file not found: $file" >&2
        exit 7
    fi
done

PLACEHOLDER_FILENAME="placeholder.png"
PLACEHOLDER_TEMP=""
if [ "$IS_VIDEO" = true ]; then
    PLACEHOLDER_TEMP="$(mktemp -t sddm_placeholder_XXXXXX.png)"
    ffmpeg -y -i "$WALLPAPER_PATH" -ss 00:00:01.000 -vframes 1 "$PLACEHOLDER_TEMP" >/dev/null 2>&1 || {
        echo "Error: failed to generate thumbnail with ffmpeg" >&2
        exit 10
    }
fi

# --- Publish into staging, atomically ---
#
# Each file is written beside its destination and renamed over it. Same
# directory means the same filesystem, which is what makes rename(2) atomic;
# a greeter starting mid-sync sees the old file or the new one, never a
# half-copied background. 0640 rather than 0644: the 2750 directory already
# blocks others, and Settings.qml carries every flattened config key.
publish() {
    local source="$1" name="$2" dir="${3:-$STAGING}"
    local tmp="$dir/.$name.tmp.$$"
    cp --no-dereference --preserve=timestamps "$source" "$tmp"
    chmod 640 "$tmp"
    mv -f "$tmp" "$dir/$name"
}

mkdir -p "$STAGING/Backgrounds"

# The conf is generated and renamed rather than edited in place: a `sed -i` on
# the published file is a window where the greeter can read a conf that names a
# background not yet written.
CONF_TEMP="$(mktemp -t sddm_conf_XXXXXX.conf)"
if [ "$IS_IMAGE" = true ]; then
    sed -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"\"|" \
        -e "s|^Background=\"Backgrounds/background\.[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE" > "$CONF_TEMP"
else
    sed -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"Backgrounds/${PLACEHOLDER_FILENAME}\"|" \
        -e "s|^Background=\"Backgrounds/background\.[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE" > "$CONF_TEMP"
fi

# Background first, conf last: the conf is what names the background, so
# publishing it before its target exists is the one ordering that can show the
# greeter a name that resolves to nothing.
publish "$WALLPAPER_PATH" "$BACKGROUND_FILENAME" "$STAGING/Backgrounds"
if [ "$IS_VIDEO" = true ]; then
    publish "$PLACEHOLDER_TEMP" "$PLACEHOLDER_FILENAME" "$STAGING/Backgrounds"
fi
publish "$COLORS_QML_SOURCE" "Colors.qml"
publish "$SETTINGS_QML_SOURCE" "Settings.qml"
publish "$CONF_TEMP" "ii-sddm.conf"

# Backgrounds accumulate: a switch from a .png wallpaper to a .jpg one leaves
# background.png behind, and the conf now names neither it nor anything else
# stale. Prune every background that is not the one just published, so staging
# does not grow a copy of every wallpaper the user has ever set.
for old in "$STAGING/Backgrounds"/background.*; do
    [ -e "$old" ] || continue
    [ "$(basename "$old")" = "$BACKGROUND_FILENAME" ] && continue
    rm -f "$old"
done
if [ "$IS_VIDEO" = false ]; then
    rm -f "$STAGING/Backgrounds/$PLACEHOLDER_FILENAME"
fi

rm -f "$CONF_TEMP"
[ -n "$PLACEHOLDER_TEMP" ] && rm -f "$PLACEHOLDER_TEMP"
[ -n "${WE_FRAME_TEMP:-}" ] && rm -f "$WE_FRAME_TEMP"

exit 0
