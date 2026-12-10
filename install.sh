#!/usr/bin/env bash
# Install the dotfiles. Run henn-dotfiles/desktop's install.sh first.
#   home/          linked into $HOME with stow
#   system/        copied to /
#   hosts/<name>/  copied to / when its product_version file holds this
#                  machine's /sys/class/dmi/id/product_version
#
# Usage: ./install.sh [home|system|collect]   (default: home and system)
#   collect  copy changed system files from / back into this repo
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

dmi=${DMI_FILE:-/sys/class/dmi/id/product_version}
dest=${DESTDIR:-}
SUDO=
[ -n "$dest" ] || [ "$(id -u)" -eq 0 ] || SUDO=sudo

trees=(system)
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
    stow --no-folding --restow --target="$HOME" home
}

install_system() {
    # The greetd config would leave no login screen without these.
    for bin in /opt/henn/bin/labwc /usr/local/bin/dms-greeter; do
        [ -x "$dest$bin" ] || { echo "$bin is missing: run henn-dotfiles/desktop's install.sh first" >&2; exit 1; }
    done
    backup=$dest/var/backups/henn-dotfiles/$(date +%Y%m%d-%H%M%S)
    each_changed install_file
}

case "${1:-all}" in
home) install_home ;;
system) install_system ;;
collect) each_changed collect_file ;;
all) install_home; install_system ;;
*) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
