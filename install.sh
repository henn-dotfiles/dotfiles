#!/usr/bin/env bash
# Install the dotfiles. Run henn-dotfiles/desktop's install.sh first.
#   home/          linked into $HOME with stow
#   seed/          copied to $HOME if missing: files their app rewrites
#   system/        copied to /
#   greeter/       copied to / when greetd and dms-greeter are set up
#   hosts/<name>/  copied to / when its product_version file holds this
#                  machine's /sys/class/dmi/id/product_version
#
# Usage: ./install.sh [home|system|collect]   (default: home and system)
#   collect  copy changed seed and system files back into this repo
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

dmi=${DMI_FILE:-/sys/class/dmi/id/product_version}
dest=${DESTDIR:-}
SUDO=
[ -n "$dest" ] || [ "$(id -u)" -eq 0 ] || SUDO=sudo

trees=(system)
id greeter >/dev/null 2>&1 && [ -x "$dest/usr/local/bin/dms-greeter" ] && trees+=(greeter)
for match in hosts/*/product_version; do
    [ "$(cat "$match")" = "$(cat "$dmi" 2>/dev/null)" ] && trees+=("${match%/*}")
done

# each_changed <function>: call it with the tree and path of every file that differs.
each_changed() {
    local tree path
    for tree in "${trees[@]}"; do
        while IFS= read -r -d '' path; do
            [ "$path" = product_version ] && continue
            cmp -s "$tree/$path" "$dest/$path" || "$1" "$tree" "$path"
        done < <(cd "$tree" && find . -type f -printf '%P\0')
    done
}

install_file() {
    local mode=644
    [ -x "$1/$2" ] && mode=755
    if [ -e "$dest/$2" ]; then
        $SUDO mkdir -p "$backup/$(dirname "$2")"
        $SUDO cp -a "$dest/$2" "$backup/$2"
        echo "/$2 (old one in $backup)"
    else
        echo "/$2"
    fi
    $SUDO install -Dm"$mode" "$1/$2" "$dest/$2"
}

collect_file() {
    [ -r "$dest/$2" ] || { echo "missing: /$2" >&2; return 0; }
    cat "$dest/$2" >"$1/$2"
    echo "$1/$2"
}

install_home() {
    local path kept=$HOME/.local/state/henn-dotfiles/backup/$(date +%Y%m%d-%H%M%S)
    command -v stow >/dev/null || { echo "stow is missing: sudo apt install stow" >&2; exit 1; }
    # stow refuses to replace files it did not link.
    while IFS= read -r -d '' path; do
        [ -e "$HOME/$path" ] || [ -L "$HOME/$path" ] || continue
        [ "$(readlink -f "$HOME/$path")" = "$PWD/home/$path" ] && continue
        mkdir -p "$kept/$(dirname "$path")"
        mv "$HOME/$path" "$kept/$path"
        echo "~/$path (old one in $kept)"
    done < <(cd home && find . -type f ! -name .stow-local-ignore ! -path '*/__pycache__/*' -printf '%P\0')
    stow --no-folding --restow --target="$HOME" home
    while IFS= read -r -d '' path; do
        [ -e "$HOME/$path" ] || install -Dm644 "seed/$path" "$HOME/$path"
    done < <(cd seed && find . -type f -printf '%P\0')
    build_helper
}

# Lists which screen each window is on, for the screen sharing picker.
build_helper() {
    local out=$HOME/.local/bin/wlr-toplevel-outputs src=src/wlr-toplevel-outputs tmp
    [ ! -x "$out" ] && command -v cc wayland-scanner >/dev/null || return 0
    tmp=$(mktemp -d)
    local xml=$src/wlr-foreign-toplevel-management-unstable-v1.xml
    wayland-scanner client-header "$xml" "$tmp/wlr-foreign-toplevel-management-unstable-v1-client-protocol.h"
    wayland-scanner private-code "$xml" "$tmp/protocol.c"
    cc -O2 -I"$tmp" "$src/main.c" "$tmp/protocol.c" -lwayland-client -o "$tmp/out"
    install -Dm755 "$tmp/out" "$out"
    rm -rf "$tmp"
}

collect_seed() {
    local path
    while IFS= read -r -d '' path; do
        [ -r "$HOME/$path" ] || continue
        cmp -s "seed/$path" "$HOME/$path" || { cat "$HOME/$path" >"seed/$path"; echo "seed/$path"; }
    done < <(cd seed && find . -type f -printf '%P\0')
}

install_system() {
    [ -x "$dest/opt/henn/bin/labwc" ] || { echo "/opt/henn/bin/labwc is missing: run henn-dotfiles/desktop's install.sh first" >&2; exit 1; }
    backup=$dest/var/backups/henn-dotfiles/$(date +%Y%m%d-%H%M%S)
    each_changed install_file
    [ -z "$dest" ] || return 0
    local tree unit
    $SUDO systemctl daemon-reload
    for tree in "${trees[@]}"; do
        for unit in "$tree"/etc/systemd/system/*; do
            # Starts at the next boot.
            grep -qs '^\[Install\]' "$unit" && $SUDO systemctl enable --quiet "${unit##*/}"
        done
    done
    return 0
}

case "${1:-all}" in
home) install_home ;;
system) install_system ;;
collect) collect_seed; each_changed collect_file ;;
all) install_home; install_system ;;
*) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
