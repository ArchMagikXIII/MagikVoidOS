#!/usr/bin/env bash
# Runit service enablement for the MagikOS port.
# shellcheck shell=bash
#
# Void has no systemd and no "enable" database: a service runs when its
# definition in /etc/sv is symlinked into /var/service, and nothing else.
# Installing a package is not the same as enabling it -- `xbps-install lightdm`
# leaves the machine at a text login until /var/service/lightdm exists.
#
# That gap is invisible on a host built from the Void ISO's XFCE option, which
# enables these for you, and fatal on a minimal install -- which is exactly what
# "wipe the drive and start over" produces. It was found by listing /var/service
# on the reference host and comparing it with what this installer creates: one
# service (zramswap, from lib/gaming.sh) against fourteen running there.
#
# sshd is deliberately NOT in this list. Enabling it opens port 22 with whatever
# password the account has; that is the owner's decision, not an installer's.

VOID_SERVICES=(
    dbus            # almost always already enabled; cheap to assert
    udevd           # ditto
    NetworkManager  # without it a minimal install has no network after reboot
    polkitd         # the Quickshell polkit agent needs the daemon behind it
    lightdm         # the greeter -- the whole point of this file
    alsa            # restores the mixer state at boot (ships in alsa-utils)
    chronyd         # clock drift breaks TLS and the Steam client
    earlyoom        # without it an 8 GiB machine OOM-kills the session
)

# ensure_services
#
# Enable every service in VOID_SERVICES that has a definition and is not
# already linked. Missing definitions are reported as a skip rather than a
# failure: a service whose package is not installed is a package question, and
# install_reference_packages already warned about whatever it could not get.
ensure_services() {
    local -a todo=() absent=()
    local s link rc=0

    for s in "${VOID_SERVICES[@]}"; do
        link="/var/service/$s"
        # -L as well as -e: a dangling symlink is still "enabled" in the sense
        # that runit will try it, and re-linking would hide the breakage.
        [[ -e $link || -L $link ]] && continue
        if [[ -d /etc/sv/$s ]]; then
            todo+=("$s")
        else
            absent+=("$s")
        fi
    done

    if ((${#absent[@]})); then
        warn "no service definition for: ${absent[*]}"
        warn "  /etc/sv/<name> is missing, so the package that ships it is not installed"
    fi

    if ((${#todo[@]} == 0)); then
        # Only claim the all-clear when nothing was skipped; a missing
        # definition is not "already enabled" (rule 8).
        ((${#absent[@]} == 0)) && ok "desktop services already enabled"
        return 0
    fi

    log "Enabling ${#todo[@]} runit service(s)"
    printf '      %s\n' "${todo[@]}"

    # Nothing below may write in --dry-run (rule 7), and sudo must not be
    # validated for work that will not happen.
    if [[ $DRY_RUN -eq 1 ]]; then
        for s in "${todo[@]}"; do
            printf '  \033[2mplan\033[0m  would link /etc/sv/%s -> /var/service/%s\n' "$s" "$s"
        done
        return 0
    fi

    ensure_sudo || return 1

    for s in "${todo[@]}"; do
        # -sfn, not -s: runit picks the service up as soon as the link appears,
        # and a stale link pointing at a removed definition would otherwise be
        # left in place.
        if sudo ln -sfn "/etc/sv/$s" "/var/service/$s"; then
            ok "enabled $s"
        else
            err "could not enable $s"
            err "     fix with: sudo ln -sfn /etc/sv/$s /var/service/$s"
            rc=1
        fi
    done

    return $rc
}
