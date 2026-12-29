#!/bin/sh
# YupeiLinux userspace installer/checker for an ALREADY BOOTED YupeiLinux (Debian/ARM64).
# Does NOT flash partitions, modify the bootloader, or touch Android slots.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

die() { echo "error: $*" >&2; exit 1; }
info() { echo "[yupei-install] $*"; }

require_root() {
    [ "$(id -u)" = 0 ] || die "run as root (sudo ./install.sh ...)"
}

is_yupei() {
    [ "$(uname -m)" = "aarch64" ] || return 1
    [ -f /etc/yupei-profile ] || return 1
    if [ -r /proc/device-tree/model ] && ! grep -qi 'xiaomi\|yupei\|pad 8' /proc/device-tree/model; then
        return 1
    fi
    return 0
}

preflight() {
    info "checking YupeiLinux environment..."
    if is_yupei; then
        info "device: OK ($(tr -d '\0' </proc/device-tree/model 2>/dev/null || echo Xiaomi Pad 8))"
        info "profile: $(cat /etc/yupei-profile 2>/dev/null || echo unknown)"
    else
        info "device: NOT YupeiLinux/Debian ARM64 on Xiaomi Pad 8"
        info "this installer is meant to run on the tablet, not on the host"
        return 1
    fi
    [ -d /run/systemd/system ] || info "warning: systemd does not appear to be running"
    if command -v yupei-boot >/dev/null 2>&1; then
        info "yupei-boot: $(command -v yupei-boot)"
    else
        info "yupei-boot: not installed"
    fi
    for c in brightness session limiter autosuspend zramd boot; do
        info "component available: $c"
    done
}

cmd_check() {
    preflight || exit 1
}

require_target() {
    [ -e "$1" ] || die "prerequisite missing: $1 (this component expects an existing YupeiLinux profile)"
}

cmd_install() {
    require_root
    preflight >/dev/null || die "not running on a YupeiLinux tablet"

    [ "$#" -gt 0 ] || die "usage: install.sh install <boot|brightness|session|limiter|autosuspend|zramd|all>"

    for component in "$@"; do
        case "$component" in
            boot)
                bin="$ROOT_DIR/phases/phase8.7/yupei-boot/target/aarch64-unknown-linux-gnu/release/yupei-boot"
                if [ ! -x "$bin" ]; then
                    die "missing built binary $bin; build it with cargo (see phases/phase8.7/README.md)"
                fi
                info "installing yupei-boot (Debian)"
                bash "$ROOT_DIR/phases/phase8.7/integration/debian/install-debian.sh" / "$bin"
                ;;
            brightness)
                require_target /usr/local/bin/yupei-gnome-shell
                info "installing GNOME brightness fix (phase 9.1)"
                sh "$ROOT_DIR/phases/phase9.1/install-gnome-shell.sh"
                ;;
            session)
                require_target /usr/lib/yupei/yupei-session-manager.js
                info "installing idle screen blanking fix (phase 9.2)"
                sh "$ROOT_DIR/phases/phase9.2/install-session-manager.sh"
                ;;
            limiter)
                require_target /usr/local/bin/yupei-pogo-governor
                command -v upower >/dev/null 2>&1 || die "prerequisite missing: UPower (install upower package)"
                info "installing 80% battery limiter bridge (phase 9.3)"
                sh "$ROOT_DIR/phases/phase9.3/install-battery-limiter.sh" "$ROOT_DIR/phases/phase9.3/artifacts/yupei-pogo-governor-aarch64"
                ;;
            autosuspend)
                require_target /usr/local/sbin/yupei-auto-suspend
                require_target /etc/systemd/system/yupei-auto-suspend.service
                info "installing USB-aware auto-suspend fix (phase 9.4)"
                sh "$ROOT_DIR/phases/phase9.4/install-auto-suspend.sh"
                ;;
            zramd)
                info "installing yupei-zramd (service NOT enabled/started)"
                sh "$ROOT_DIR/phases/phase9.0/yupei-zramd/install-device.sh" \
                    "$ROOT_DIR/phases/phase9.0" \
                    "$ROOT_DIR/phases/phase9.0/artifacts/yupei-zramd-aarch64"
                ;;
            all)
                cmd_install boot brightness session limiter autosuspend zramd
                return 0
                ;;
            *)
                die "unknown component: $component"
                ;;
        esac
    done
    info "done"
}

usage() {
    cat <<EOF
Usage: $0 <command> [component...]

Commands:
  check                      Check device/profile and available components (read-only)
  install <component...>     Install components on a booted YupeiLinux tablet (root)

Components:
  boot         yupei-boot CLI in Debian + mark-boot-successful oneshot
  brightness   gsd-power in the GNOME session (phase 9.1)
  session      GNOME idle-delay screen blanking (phase 9.2)
  limiter      80% battery charge limiter bridge (phase 9.3)
  autosuspend  skip s2idle while USB is attached (phase 9.4)
  zramd        yupei-zramd binary/config/unit, NOT enabled (phase 9.0)
  all          all of the above

This script does not flash partitions or change the bootloader.
EOF
}

case "${1:-}" in
    check) cmd_check ;;
    install) shift; cmd_install "$@" ;;
    -h|--help|"") usage ;;
    *) usage >&2; exit 2 ;;
esac
