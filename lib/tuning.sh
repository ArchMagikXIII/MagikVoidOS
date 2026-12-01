#!/usr/bin/env bash
# Launch-latency tuning, applied once and kept in the repo so a rebuild does
# not silently undo it. All writes need root; all dry-run paths go through _c.

SYSCTL_FILE="${SYSCTL_FILE:-/etc/sysctl.d/99-magikos-fast.conf}"
PRELOAD_SERVICE_DIR="${PRELOAD_SERVICE_DIR:-/etc/sv/preload}"

install_preload() {
    if [[ ${AUTO_PRELOAD:-1} != 1 ]]; then
        ok "preload disabled (AUTO_PRELOAD=0)"
        return 0
    fi
    if ((DRY_RUN)); then
        _c bash -c "verify preload; xbps-install -yS preload if missing; link $PRELOAD_SERVICE_DIR into /var/service"
        return 0
    fi
    ensure_sudo || return 1
    # Never guess a package name: xbps-create-style typos only explode later.
    verify_package_names preload || return 1
    if pkg_installed preload; then
        ok "preload already installed"
    else
        log "Installing preload (adaptive readahead)"
        sudo xbps-install -yS preload || {
            err "could not install preload"
            err "     fix manually: sudo xbps-install -S preload"
            return 1
        }
    fi
    if [[ ! -e /var/service/preload ]]; then
        _c sudo ln -sf "$PRELOAD_SERVICE_DIR" /var/service/preload || {
            err "could not enable the preload service"
            err "     fix manually: sudo ln -sf $PRELOAD_SERVICE_DIR /var/service/preload"
            return 1
        }
    else
        ok "preload service already enabled"
    fi
    sleep 1
    if sudo sv status preload 2>/dev/null | grep -q '^run:'; then
        ok "preload service running"
    else
        err "preload was enabled but is not running"
        err "     check: sudo sv status preload ; sudo sv start preload"
        return 1
    fi
}

apply_vm_tuning() {
    local key=vm.vfs_cache_pressure val="${VFS_CACHE_PRESSURE:-50}"
    if ((DRY_RUN)); then
        _c bash -c "write '$key = $val' to $SYSCTL_FILE and apply it live"
        return 0
    fi
    ensure_sudo || return 1
    if [[ -f $SYSCTL_FILE ]] \
       && grep -qE "^[[:space:]]*$key[[:space:]]*=" "$SYSCTL_FILE" \
       && [[ $(sysctl -n "$key" 2>/dev/null) == "$val" ]]; then
        ok "$key already $val"
        return 0
    fi
    local tmp
    tmp="$(mktemp)" || { err "could not make a temp file for $SYSCTL_FILE"; return 1; }
    if [[ -f $SYSCTL_FILE ]]; then
        grep -vE "^[[:space:]]*$key[[:space:]]*=" "$SYSCTL_FILE" > "$tmp" || true
    fi
    printf '%s = %s\n' "$key" "$val" >> "$tmp"
    if ! sudo install -m 0644 "$tmp" "$SYSCTL_FILE"; then
        err "could not write $SYSCTL_FILE"
        err "     fix manually: echo '$key = $val' | sudo tee $SYSCTL_FILE"
        rm -f "$tmp"
        return 1
    fi
    rm -f "$tmp"
    if ! sudo sysctl -p "$SYSCTL_FILE" >/dev/null; then
        err "could not apply $SYSCTL_FILE live"
        err "     fix manually: sudo sysctl -p $SYSCTL_FILE"
        return 1
    fi
    ok "$key = $val"
}

apply_noatime() {
    local fstab=/etc/fstab
    if ((DRY_RUN)); then
        _c bash -c "add noatime to the / entry in $fstab and remount /"
        return 0
    fi
    ensure_sudo || return 1
    local tmp
    tmp="$(mktemp)" || { err "could not make a temp file for $fstab"; return 1; }
    # Replace only the options field of the / line. Keep every other line,
    # comment and trailing inline comment byte-for-byte.
    python3 - "$fstab" "$tmp" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
out = []
for line in open(src, encoding="utf-8"):
    fields = line.split()
    if fields and not fields[0].startswith("#") and len(fields) >= 4 and fields[1] == "/":
        m = re.match(r'^(\s*\S+\s+\S+\s+\S+\s+)(\S+)(.*)$', line.rstrip("\n"))
        if m:
            opts = [o for o in m.group(2).split(",") if o != "relatime"]
            if "noatime" not in opts:
                opts.append("noatime")
            line = m.group(1) + ",".join(opts) + m.group(3) + "\n"
    out.append(line)
open(dst, "w", encoding="utf-8").writelines(out)
PY
    if cmp -s "$tmp" "$fstab"; then
        rm -f "$tmp"
        ok "$fstab already mounts / noatime"
    else
        if ! sudo install -m 0644 "$tmp" "$fstab"; then
            err "could not write $fstab"
            err "     fix manually: add noatime to the / options in $fstab"
            rm -f "$tmp"
            return 1
        fi
        rm -f "$tmp"
        if ! sudo mount -o remount,noatime /; then
            err "fstab updated but the live remount failed"
            err "     fix manually: sudo mount -o remount,noatime /"
            return 1
        fi
        ok "/ remounted noatime"
    fi
    if findmnt -no OPTIONS / 2>/dev/null | tr ',' '\n' | grep -qx noatime; then
        ok "/ is mounted noatime"
    else
        err "/ is not mounted noatime"
        err "     fix manually: sudo mount -o remount,noatime /"
        return 1
    fi
}

apply_launch_tuning() {
    local rc=0
    install_preload || rc=1
    apply_vm_tuning || rc=1
    apply_noatime || rc=1
    return "$rc"
}
