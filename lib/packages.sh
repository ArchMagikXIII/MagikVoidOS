#!/usr/bin/env bash
# Void base package set for the MagikOS port.
#
# The upstream repo ships install/magikos-base.packages, which is a CachyOS
# package list (206 entries) and does not resolve on Void. This is the
# replacement: a curated, Void-native set covering the compositor, the
# Quickshell shell, MagikOS' bound keybindings, and the auth/portal stack.

VOID_BASE_PACKAGES=(
    # Compositor + session
    sway
    seatd
    wayland
    xorg-server-xwayland

    # Quickshell shell. quickshell pulls qt6-declarative/wayland-client itself,
    # but we pin them explicitly so a shell QML import error is never mistaken
    # for a missing package. Void does NOT ship per-QML-module packages
    # (no qml6-module-*): the imports live inside qt{5,6}-declarative.
    quickshell
    qt6-declarative
    qt6-wayland
    qt6-multimedia
    qt6-tools
    qt5-declarative
    qt5-quickcontrols2
    qt5-wayland
    # Every MagikOS theme background is .webp, and Qt6 has no WebP decoder
    # without this: Background.qml logs "Error decoding: ... Unsupported image
    # format" and the wallpaper picker shows nothing. Void's qt6-base ships only
    # gif/ico/jpeg/svg; this provides plugins/imageformats/libqwebp.so.
    qt6-imageformats

    # Terminal + bar/system helpers referenced by bindings & shell
    foot
    brightnessctl
    playerctl
    grim
    slurp
    swappy
    mako
    wofi
    dmenu
    wlr-randr
    wlrctl
    xkbutils
    inotify-tools
    wl-clipboard
    swaybg
    swayidle
    swaylock
    Waybar
    jq

    # Decompressors. NOT optional: the Brave builder unpacks a .deb whose data
    # member is xz- or zstd-compressed, and GNU tar shells out to the `xz` /
    # `zstd` binaries rather than linking them. Without these, extraction dies
    # with "xz: Cannot exec" and the build reports a missing payload dir.
    # xbps .xbps files are zstd too, so tools that inspect them need it.
    xz
    zstd

    # Fonts + icons for the shell. fontconfig is not optional: fc-cache
    # registers the Nerd Font and fc-match verifies it, and the bar's glyphs
    # only work if "monospace" resolves to it.
    fontconfig
    liberation-fonts-ttf
    dejavu-fonts-ttf
    noto-fonts-ttf

    # Thumbnail backend for every image picker (theme switcher, wallpaper
    # picker, clipboard images). magikos-menu-images drives vipsthumbnail; on
    # Void that is libvips, a separate package. Without it the picker script
    # falls back to ffmpeg, so this is speed rather than correctness.
    libvips

    # Portal / session plumbing
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    polkit
    accountsservice
    gsettings-desktop-schemas
    gnome-keyring
    pipewire
    wireplumber

    # Shell/browser integration used by the menu
    gtk+
    libcups

    # --- Mirrors the maintainer's reference host -----------------------------
    # Everything from here down was diffed out of the live system with
    # `xbps-query -m` and each name verified with `xbps-query -R -S` before
    # being added (rule 4). The hardware-specific half -- kernel flavour, EFI
    # bootloader, NVIDIA stack, 32-bit graphics, disk stack, XFCE -- lives in
    # VOID_REFERENCE_PACKAGES below instead, because a name that only the
    # reference host carries must never abort this transaction (rule 5).

    # Image tooling. Six MagikOS scripts shell out to `magick`: without it they
    # fail *soft*, which is why the gap went unnoticed -- magikos-bar-text-color
    # falls back to a fixed colour, magikos-capture-color cannot sample the
    # screen, and magikos-transcode / -transcode-ascii / plymouth-set /
    # plymouth-preview silently do nothing. Void's package is `ImageMagick`
    # (capital I and M) and it ships the ImageMagick 7 `magick` CLI.
    ImageMagick

    # Tools the script layer invokes directly. Counts are references in the
    # staged runtime tree, not guesses: gum 39, mise 14, kitty 13, tmux 11,
    # fastfetch 7, flatpak 3, fish-shell 2, topgrade 2, neovim 1.
    gum
    mise
    kitty
    tmux
    fastfetch
    flatpak
    fish-shell
    topgrade
    neovim

    # Bootstrap and download tools. git is not optional: the runtime is a real
    # clone, which is what makes magikos-update-available work. curl/wget fetch
    # the Nerd Font and Brave's .deb; xdg-utils provides the xdg-open/gio
    # handlers the menu falls back to.
    git
    curl
    wget
    xdg-utils

    # Session entry point. The user picks Sway at the greeter, so LightDM and
    # its greeter are part of the install rather than an assumption about the
    # host. The X packages keep the XFCE session that a Void live install
    # already provides usable while the user is still in it.
    lightdm
    lightdm-gtk-greeter
    xorg-minimal
    xorg-input-drivers
    xorg-video-drivers
    setxkbmap
    xauth

    # Storage and tray plumbing behind the file pickers and the bar.
    udisks2
    gvfs-afc
    gvfs-mtp
    gvfs-smb
    network-manager-applet

    # Repositories the gaming stack and the 32-bit userspace need. The NVIDIA
    # step enables nonfree lazily; having these from the start means a later
    # `xbps-install -S` resolves the names instead of failing.
    void-repo-nonfree
    void-repo-multilib
    void-repo-multilib-nonfree

    # Audio, time, power, OOM guard, console + GTK theming, a11y.
    # alsa-utils is not cosmetic: /etc/sv/alsa (the mixer-state restore service
    # that lib/services.sh enables) ships in it, and here it only arrived as a
    # dependency of something else.
    alsa-utils
    alsa-pipewire
    chrony
    cpupower
    earlyoom
    dialog
    font-misc-misc
    terminus-font
    gnome-themes-standard
    orca
    brltty
    acpica-utils
    libxkbcommon-tools

    # Void extras present on the reference host.
    void-docs-browse
    void-live-audio

    # GPU diagnostics. `vulkaninfo` is what makes the graphics checks
    # answerable at all; detect_no_gpu deliberately refuses to infer a missing
    # GPU from a missing tool, so having this is what lets it speak.
    Vulkan-Tools
)

# Host-specific half of the reference mirror.
#
# Installed best-effort, unlike VOID_BASE_PACKAGES: a name the enabled
# repositories do not carry is skipped with a warning instead of being handed
# to `xbps-install`. That matters because `xbps-install -y a b c` is ONE
# transaction (rule 5) -- a third-party kernel that only exists on the
# maintainer's host would otherwise abort the install of sway, quickshell and
# every other base package while the installer still reported a tidy failure.
#
# What is here, and why it is not base: the kernel flavour and its headers, the
# EFI bootloader, the NVIDIA driver stack, 32-bit graphics/userspace for Steam,
# the LVM/MD/crypt disk stack, XFCE (the session that exists before Sway), and
# the DKMS/ACPI helpers.
#
# Deliberately NOT listed: `steam`, `gamemode`, `libgamemode` and
# `libgamemode-32bit` are owned by lib/gaming.sh so that `--skip-gaming` keeps
# meaning what it says, and `base-system` is the Void base meta that any install
# already has.
VOID_REFERENCE_PACKAGES=(
    linux
    linux6.19-cachyos-bore-v3
    linux6.19-cachyos-bore-v3-headers
    grub-x86_64-efi
    grub-i386-efi
    lvm2
    mdadm
    cryptsetup
    dkms
    acpi_call-dkms
    nvidia580
    nvidia580-dkms
    nvidia580-firmware
    nvidia580-gtklibs
    nvidia580-libs
    nvidia580-libs-32bit
    mesa-vulkan-radeon
    mesa-vulkan-radeon-32bit
    mesa-32bit
    libdrm-32bit
    libgcc-32bit
    libglvnd-32bit
    libstdc++-32bit
    vulkan-loader-32bit
    xfce4
    xfce4-pulseaudio-plugin
)

# Packages the user must review before install (license / extra footprint).
VOID_OPTIONAL_PACKAGES=(
    flameshot
    fprintd
    power-profiles-daemon
    tailscale
    upower
)

# --- Third-party repository -------------------------------------------------
#
# The reference host runs a kernel that Void does not ship:
#
#     uname -r   6.19.10_1-cachyos-bore-v3
#     provides   https://repository.brgv-os.ro/repository-test
#
# and takes its NVIDIA stack from there too (`nvidia580*` instead of the stock
# `nvidia`). That repository is configured by /etc/xbps.d/99-brgv-os.conf,
# which is host state: nothing in this repo wrote it, so a wiped drive silently
# loses the kernel, falls back to Void's stock 6.18, and has lib/gaming.sh
# install the stock driver. The machine still boots -- it just is not this
# build, which is the kind of difference nobody notices for months.
#
# Opt-in, because pointing an installer at a third-party package index is a
# trust decision that belongs to whoever owns the machine.
BRGV_REPO="${BRGV_REPO:-0}"
BRGV_REPO_URL="${BRGV_REPO_URL:-https://repository.brgv-os.ro/repository-test}"
BRGV_REPO_CONF="${BRGV_REPO_CONF:-/etc/xbps.d/99-brgv-os.conf}"

# ensure_reference_repo
#
# Write the repo config when BRGV_REPO=1, then resync the index -- without the
# sync, pkg_available still cannot see linux6.19-cachyos-bore-v3 and
# install_reference_packages would skip the very packages this exists for.
ensure_reference_repo() {
    [[ $BRGV_REPO == 1 ]] || return 0

    local want="repository=$BRGV_REPO_URL"

    if [[ -f $BRGV_REPO_CONF ]]; then
        if grep -qxF "$want" "$BRGV_REPO_CONF"; then
            ok "reference repository already configured ($BRGV_REPO_CONF)"
            return 0
        fi
        # Never overwrite: the file may carry extra repositories or a pin.
        warn "$BRGV_REPO_CONF exists but does not point at $BRGV_REPO_URL"
        warn "  leaving it alone; add this line by hand if you want the BORE kernel:"
        warn "  $want"
        return 1
    fi

    log "Configuring reference repository"
    printf '      %s\n' "$want"

    if [[ $DRY_RUN -eq 1 ]]; then
        printf '  \033[2mplan\033[0m  would write %s and resync the index\n' "$BRGV_REPO_CONF"
        return 0
    fi

    ensure_sudo || return 1
    if ! printf '%s\n' "$want" | sudo tee "$BRGV_REPO_CONF" >/dev/null; then
        err "could not write $BRGV_REPO_CONF"
        err "     fix with: echo '$want' | sudo tee $BRGV_REPO_CONF"
        return 1
    fi

    if ! sudo xbps-install -S; then
        err "repository added but the index did not sync"
        err "     fix with: sudo xbps-install -S"
        return 1
    fi
    ok "reference repository configured and index synced"
}

# Is a package name resolvable in the enabled repositories?
#
# Use `-R -S` (repository + show), which is an *exact* pkgname lookup.
# Do NOT use `-Rs` ("search"): that also matches the description, so asking
# for `qt6` matches `AppStream-qt` and asking for a bad name like
# `qt6-qtdeclarative` can still return rows. Exact mode is the only
# trustworthy existence test.
pkg_available() {
    xbps-query -R -S "$1" >/dev/null 2>&1
}

# Check every requested name BEFORE handing anything to xbps-install.
#
# `xbps-install -y a b c` is one transaction: a single unresolvable name aborts
# the whole thing, so a typo in one entry silently installs *nothing*. That is
# exactly how quickshell went missing while the installer still said packages
# were installed. Verify names first and report every bad one at once.
verify_package_names() {
    local -a bad=()
    local p
    for p in "$@"; do
        pkg_available "$p" || bad+=("$p")
    done
    if ((${#bad[@]} == 0)); then
        return 0
    fi
    err "these package names do not exist in your Void repositories:"
    printf '        %s\n' "${bad[@]}"
    err "fix lib/packages.sh, or run: sudo xbps-install -S   # refresh the index"
    return 1
}

install_base_packages() {
    local missing=() p rc=0

    # Must run before the reference filter below, and before anything is
    # installed: without the repo config + index sync, the BORE kernel and
    # nvidia580* are simply "not in the repositories" and get skipped.
    ensure_reference_repo || rc=1

    for p in "${VOID_BASE_PACKAGES[@]}"; do
        pkg_installed "$p" || missing+=("$p")
    done
    if ((${#missing[@]} == 0)); then
        ok "all base packages already installed"
    else
        log "Installing ${#missing[@]} base package(s) via xbps"
        printf '      %s\n' "${missing[@]}"

        # Guard the transaction: never ask xbps to install a name it cannot find.
        verify_package_names "${missing[@]}" || return 1

        ensure_sudo || return 1
        if [[ $DRY_RUN -eq 1 ]]; then
            _c sudo xbps-install -yS "${missing[@]}"
        else
            if ! sudo xbps-install -yS "${missing[@]}"; then
                err "xbps-install failed for: ${missing[*]}"
                err "check network/repo and try: sudo xbps-install -Syu"
                rc=1
            fi
        fi
    fi

    install_reference_packages || rc=1
    return $rc
}

# Install the host-specific reference mirror.
#
# Unlike install_base_packages this filters on availability first and skips what
# the repositories do not carry. The set exists precisely because it mirrors one
# machine, so a name that is missing there is expected rather than a typo -- and
# it must not take the base transaction down with it (rule 5).
install_reference_packages() {
    local -a want=() absent=() p
    for p in "${VOID_REFERENCE_PACKAGES[@]}"; do
        pkg_installed "$p" && continue
        if pkg_available "$p"; then
            want+=("$p")
        else
            absent+=("$p")
        fi
    done

    if ((${#absent[@]})); then
        warn "${#absent[@]} reference-host package(s) not in your repositories, skipping:"
        printf '        %s\n' "${absent[@]}"
        warn "  these mirror the maintainer's host; add their repository if you"
        warn "  want them (a CachyOS kernel build lives outside Void's index)"
    fi

    if ((${#want[@]} == 0)); then
        ok "no reference-host packages left to add"
        return 0
    fi

    log "Installing ${#want[@]} reference-host package(s) via xbps"
    printf '      %s\n' "${want[@]}"

    # --dry-run must not validate sudo: asking for a password to plan an action
    # that will not run reads as a failure (same rule as the gaming steps).
    if [[ $DRY_RUN -eq 1 ]]; then
        _c sudo xbps-install -yS "${want[@]}"
        return 0
    fi

    ensure_sudo || return 1
    if ! sudo xbps-install -yS "${want[@]}"; then
        err "xbps-install failed for: ${want[*]}"
        err "fix manually: sudo xbps-install -Syu ${want[*]}"
        return 1
    fi
}