#!/bin/bash

set -euo pipefail

# This script lives in the user's config dir alongside its data and runs as the
# user. It used to be installed root-owned outside $HOME because a NOPASSWD
# sudoers rule named it and sudo matches by path - a rule pointing anywhere the
# user could write is functionally NOPASSWD: ALL. Nothing escalates now, so that
# arrangement, and the rule, are gone. Inputs are still read from $SRC rather
# than from alongside the script; do not reintroduce a SCRIPT_DIR-relative read.

# === The invoking user, not root ===
# Runs as the human now. SUDO_USER is still honoured so an install-time run
# under sudo resolves the right home rather than root's.
REAL_USER="${SUDO_USER:-$USER}"
USER_HOME="${IMI_SDDM_USER_HOME:-$(eval echo "~$REAL_USER")}"
if [ -z "$USER_HOME" ] || [ ! -d "$USER_HOME" ]; then
    echo "❌ Error: invalid user home directory for '$REAL_USER'" >&2
    exit 1
fi

# === SDDM install destination ===
# Must match THEME_NAME in setup.sh. Left at the pre-fork name through the
# becaa77 rename, this wrote into the legacy directory that the same install run
# then deleted, so the background never reached the installed theme.
THEME_NAME="${THEME_NAME:-imi-sddm-theme}"
SRC="$USER_HOME/.config/$THEME_NAME"
# The greeter reads these through symlinks from the installed theme.
STAGING="${IMI_SDDM_STAGING:-/var/lib/$THEME_NAME}"
if [ ! -d "$STAGING" ]; then
    echo "Error: staging directory not found: $STAGING" >&2
    echo "Re-run the theme's setup.sh to recreate it." >&2
    exit 2
fi

if [ ! -d "$SRC" ]; then
    echo "❌ Error: source directory not found: $SRC" >&2
    exit 1
fi

# === Validate function ===
validate_path() {
    local path="$1"
    local type_name="$2"
    
    if [ ! -e "$path" ]; then
        echo "❌ Error: $type_name not found: $path" >&2
        return 1
    fi
    if [ -L "$path" ]; then
        echo "❌ Error: $type_name is a symbolic link (not allowed): $path" >&2
        return 1
    fi
    echo "$path"
    return 0
}

echo "🔍 Searching for background file in $SRC ..."

# === Locate wallpaper in the user's config directory ===
shopt -s nullglob
wallpapers=( "$SRC"/background.* )
shopt -u nullglob

if [ ${#wallpapers[@]} -eq 0 ]; then
    echo "❌ No 'background.*' file found in $SRC."
    echo "➡️ Please place an image or video named **background** in that directory."
    echo "   Example: background.png, background.jpg, background.mp4"
    exit 3
fi

WALLPAPER_PATH="${wallpapers[0]}"
WALLPAPER_PATH=$(validate_path "$WALLPAPER_PATH" "Wallpaper") || exit 5

echo "✅ Found wallpaper: $WALLPAPER_PATH"

# === Determine extension ===
WALLPAPER_EXT="${WALLPAPER_PATH##*.}"
WALLPAPER_EXT_LOWER=$(echo "$WALLPAPER_EXT" | tr '[:upper:]' '[:lower:]')

IMAGE_EXTS=("png" "jpg" "jpeg" "webp" "gif")
VIDEO_EXTS=("mp4" "mov" "mkv" "webm" "m4v")

IS_IMAGE=false
IS_VIDEO=false

for ext in "${IMAGE_EXTS[@]}"; do [[ "$WALLPAPER_EXT_LOWER" == "$ext" ]] && IS_IMAGE=true; done
for ext in "${VIDEO_EXTS[@]}"; do [[ "$WALLPAPER_EXT_LOWER" == "$ext" ]] && IS_VIDEO=true; done

if ! $IS_IMAGE && ! $IS_VIDEO; then
    echo "❌ Unsupported wallpaper format: .$WALLPAPER_EXT_LOWER"
    exit 6
fi

BACKGROUND_FILENAME="background.${WALLPAPER_EXT_LOWER}"
BACKGROUND_SOURCE="$WALLPAPER_PATH"

# === Validate config file ===
CONF_FILE="$SRC/ii-sddm.conf"
CONF_FILE=$(validate_path "$CONF_FILE" "Configuration file") || exit 9

# === Modify config depending on image or video ===
if $IS_IMAGE; then
    echo "🖼️ Detected wallpaper type: image"
    sed -i -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"\"|" \
        -e "s|^Background=\"Backgrounds/[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE"
else
    echo "🎥 Detected wallpaper type: video (thumbnail will be generated)"
    PLACEHOLDER="$SRC/placeholder.png"

    if ! command -v ffmpeg &> /dev/null; then
        echo "❌ ffmpeg not installed. Please install ffmpeg to use video wallpapers."
        exit 13
    fi

    ffmpeg -y -i "$WALLPAPER_PATH" -ss 00:00:01 -vframes 1 "$PLACEHOLDER" >/dev/null 2>&1

    sed -i -E \
        -e "s|^BackgroundPlaceholder=\"[^\"]*\"|BackgroundPlaceholder=\"Backgrounds/placeholder.png\"|" \
        -e "s|^Background=\"Backgrounds/[^\"]+\"|Background=\"Backgrounds/${BACKGROUND_FILENAME}\"|" \
        "$CONF_FILE"
fi

echo "📦 Installing theme files to SDDM..."

# Create destination directories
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
publish "$BACKGROUND_SOURCE" "$BACKGROUND_FILENAME" "$STAGING/Backgrounds"
if [ "$IS_VIDEO" = true ]; then
    publish "$PLACEHOLDER" "placeholder.png" "$STAGING/Backgrounds"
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

echo "✅ SDDM theme applied successfully!"
echo "🖼️ Background: $BACKGROUND_FILENAME"
echo "🎉 Done!"
exit 0
