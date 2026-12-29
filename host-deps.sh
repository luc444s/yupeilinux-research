#!/bin/sh
# Install YupeiLinux host-side installer dependencies on Linux/macOS.
# Usage: ./host-deps.sh [--print]
# Note: full --apply needs Linux (iproute2 'ip', e2fsprogs, USB NCM); macOS
# supports dependency install/download-only/offline planning only.
set -eu

PRINT=0
[ "${1:-}" = "--print" ] && PRINT=1

run_cmd() {
    if [ "$PRINT" = 1 ]; then
        printf '%s\n' "$*"
    else
        sh -c "$*"
    fi
}

SUDO=""
[ "$(id -u)" = 0 ] || SUDO="sudo "

case "$(uname -s)" in
    Darwin)
        echo "[host-deps] macOS (Homebrew); note: full --apply requires Linux" >&2
        run_cmd "brew install python e2fsprogs gnu-tar"
        run_cmd "brew install --cask android-platform-tools"
        exit 0
        ;;
    Linux) ;;
    *)
        echo "Unsupported OS: $(uname -s)" >&2
        exit 1
        ;;
esac

if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
else
    echo "Cannot detect Linux distribution (/etc/os-release missing)" >&2
    exit 1
fi

ID=${ID:-}
LIKE=${ID_LIKE:-}
case " $ID $LIKE " in
    *' debian '*|*' ubuntu '*)
        run_cmd "${SUDO}apt-get update"
        run_cmd "${SUDO}apt-get install -y adb fastboot python3 tar e2fsprogs iproute2 sudo gzip ca-certificates"
        ;;
    *' arch '*|*' archlinux '*)
        run_cmd "${SUDO}pacman -S --needed --noconfirm android-tools python tar e2fsprogs iproute2 sudo gzip ca-certificates"
        ;;
    *' gentoo '*)
        run_cmd "${SUDO}emerge --noreplace dev-util/android-tools dev-lang/python app-arch/tar sys-fs/e2fsprogs sys-apps/iproute2 app-admin/sudo app-arch/gzip app-misc/ca-certificates"
        ;;
    *' slackware '*)
        echo "[host-deps] Slackware: installing available base packages via slackpkg." >&2
        echo "[host-deps] adb/fastboot are not in the base set; build/install them from https://slackbuilds.org (android-tools) or use the official Android platform-tools zip." >&2
        run_cmd "${SUDO}slackpkg install python3 tar e2fsprogs iproute2 sudo gzip ca-certificates"
        ;;
    *)
        echo "Unsupported Linux distribution: ID=$ID ID_LIKE=$LIKE" >&2
        echo "Install manually: adb, fastboot, python3, tar, e2fsprogs, iproute2, sudo, gzip, ca-certificates" >&2
        exit 1
        ;;
esac
echo "[host-deps] done" >&2
