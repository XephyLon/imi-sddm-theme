#!/usr/bin/env bash
# Publishes into the greeter's staging directory, as the user. This script used
# to copy onto /usr/share as root through a NOPASSWD sudoers rule; the theme's
# mutable names are symlinks into staging now, so nothing here escalates.
# See iiMatugen/sddm-theme-apply.sh for the full reasoning - this mode differs
# only in what generates its inputs.

## TODO: Video wallpaper support

set -euo pipefail

# --- Security: Validate and sanitize paths ---
validate_path() {
    local path="$1"
    local description="$2"

    # Check if path exists
    if [ ! -e "$path" ]; then
        echo "Error: $description not found: $path" >&2
        return 1
    fi

    # Check if it's a symbolic link (security risk)
    if [ -L "$path" ]; then
        echo "Error: $description is a symbolic link (not allowed): $path" >&2
        return 1
    fi

    # Resolve to absolute path
    realpath "$path"
}

# --- Local user name ---
REAL_USER="${SUDO_USER:-$USER}"
USER_HOME="${IMI_SDDM_USER_HOME:-$(eval echo "~$REAL_USER")}"

# Validate USER_HOME
if [ -z "$USER_HOME" ] || [ ! -d "$USER_HOME" ]; then
    echo "Error: invalid user home directory" >&2
    exit 1
fi

# --- Directories ---
# This script lives in the user's config dir alongside its data and runs as the
# user. It used to be installed root-owned outside $HOME because a NOPASSWD
# sudoers rule named it and sudo matches by path - a rule pointing anywhere the
# user could write is functionally NOPASSWD: ALL. Nothing escalates now, so that
# arrangement, and the rule, are gone. Inputs are still read from $SRC rather
# than from alongside the script; do not reintroduce a SCRIPT_DIR-relative read.
# Must match THEME_NAME in setup.sh - see the note in iiMatugen's copy. Stale
# here means the matugen post_hook fails on every wallpaper change, because SRC
# no longer exists once the install migrates the config directory.
THEME_NAME="${THEME_NAME:-imi-sddm-theme}"
SRC="$USER_HOME/.config/$THEME_NAME"
# The greeter reads these through symlinks from the installed theme.
STAGING="${IMI_SDDM_STAGING:-/var/lib/$THEME_NAME}"
if [ ! -d "$STAGING" ]; then
    echo "Error: staging directory not found: $STAGING" >&2
    echo "Re-run the theme's setup.sh to recreate it." >&2
    exit 2
fi

# --- Colors.qml source ---
COLORS_QML_SOURCE="$SRC/Colors.qml"

# Validate source directory
if [ ! -d "$SRC" ]; then
    echo "Error: source directory not found: $SRC" >&2
    exit 1
fi


# --- Extract wallpaper path (line 5) ---
if [ ! -f "$COLORS_QML_SOURCE" ]; then
    echo "Error: Colors.qml not found at: $COLORS_QML_SOURCE" >&2
    exit 3
fi

WALLPAPER_PATH=$(sed -n '5p' "$COLORS_QML_SOURCE" | sed 's/^\/\/\s*//' | xargs)

if [ -z "$WALLPAPER_PATH" ]; then
    echo "Error: Could not extract wallpaper path from line 5 of $COLORS_QML_SOURCE." >&2
    exit 4
fi

# Expand ~ to home dir
WALLPAPER_PATH="${WALLPAPER_PATH/#\~/$USER_HOME}"

# Convert relative to absolute if needed
if [[ "$WALLPAPER_PATH" != /* ]]; then
    WALLPAPER_PATH="$SRC/$WALLPAPER_PATH"
fi

# Validate wallpaper file
if ! WALLPAPER_PATH=$(validate_path "$WALLPAPER_PATH" "wallpaper"); then
    exit 5
fi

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

# --- Modify ii-sddm.conf dynamically ---
CONF_FILE="$SRC/ii-sddm.conf"
if [ ! -f "$CONF_FILE" ]; then
    echo "Error: ii-sddm.conf not found in $SRC" >&2
    exit 9
fi

if [ "$IS_IMAGE" = true ]; then
    sed -i -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"\"|" \
        -e "s|^Background=\"Backgrounds/background\.[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE"
else
    PLACEHOLDER_FILENAME="placeholder.png"
    PLACEHOLDER_TEMP="/tmp/sddm_placeholder_$$.png"
    echo "Generating thumbnail for video wallpaper..."
    ffmpeg -y -i "$WALLPAPER_PATH" -ss 00:00:01.000 -vframes 1 "$PLACEHOLDER_TEMP" >/dev/null 2>&1 || {
        echo "Error: failed to generate thumbnail with ffmpeg" >&2
        exit 10
    }
    sed -i -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"Backgrounds/${PLACEHOLDER_FILENAME}\"|" \
        -e "s|^Background=\"Backgrounds/background\.[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE"
fi

# --- Validate required files ---
REQUIRED_FILES=(
    "$SRC/Colors.qml"
    "$SRC/Settings.qml"
    "$CONF_FILE"
)

for file in "${REQUIRED_FILES[@]}"; do
    if [ ! -f "$file" ]; then
        echo "Error: required file not found: $file" >&2
        exit 7
    fi
    if [ -L "$file" ]; then
        echo "Error: required file is a symbolic link (not allowed): $file" >&2
        exit 8
    fi
done

# --- Copy to destination ---
echo "Copying necessary files to SDDM..."

# --- Publish into staging, atomically ---
# Temp file beside the destination, then rename: same directory means same
# filesystem, which is what makes rename(2) atomic. A greeter starting
# mid-sync sees the whole old file or the whole new one, never a partial copy.
publish() {
    local source="$1" name="$2" dir="${3:-$STAGING}"
    local tmp="$dir/.$name.tmp.$$"
    cp --no-dereference --preserve=timestamps "$source" "$tmp"
    chmod 640 "$tmp"
    mv -f "$tmp" "$dir/$name"
}

mkdir -p "$STAGING/Backgrounds"

# Background before the conf that names it.
publish "$WALLPAPER_PATH" "$BACKGROUND_FILENAME" "$STAGING/Backgrounds"
if [ "$IS_VIDEO" = true ]; then
    publish "$PLACEHOLDER_TEMP" "placeholder.png" "$STAGING/Backgrounds"
fi
publish "$SRC/Colors.qml" "Colors.qml"
publish "$SRC/Settings.qml" "Settings.qml"
publish "$CONF_FILE" "ii-sddm.conf"

# Prune backgrounds from earlier wallpapers: a .png replaced by a .jpg would
# otherwise leave both, and staging would grow a copy of every wallpaper set.
for old in "$STAGING/Backgrounds"/background.*; do
    [ -e "$old" ] || continue
    [ "$(basename "$old")" = "$BACKGROUND_FILENAME" ] && continue
    rm -f "$old"
done
[ "$IS_VIDEO" = false ] && rm -f "$STAGING/Backgrounds/placeholder.png"

echo "ii-SDDM applied successfully (background: $BACKGROUND_FILENAME)"
exit 0
