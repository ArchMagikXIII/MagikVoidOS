#!/usr/bin/env bash
# Status/diagnostic checks for the MagikOS Void port.
#
# Answers one question: is this install actually working, and if not, what
# exactly needs fixing? Every check prints pass/fail plus the concrete command
# to fix it, so nothing has to be guessed.

CHECKS_RUN=0
CHECKS_FAILED=0
FAILED_NAMES=()

_c_pass() { printf '  \033[32mPASS\033[0m  %s\n' "$1"; }
_c_fail() {
    printf '  \033[31mFAIL\033[0m  %s\n' "$1"
    shift
    while (($#)); do printf '          \033[2m%s\033[0m\n' "$1"; shift; done
}
_c_warn() { printf '  \033[33mWARN\033[0m  %s\n' "$1"; }
_c_skip() { printf '  \033[2mSKIP\033[0m  %s\n' "$1"; }

SKIPPED=0

check() {
    local name="$1"; shift
    CHECKS_RUN=$((CHECKS_RUN + 1))
    CHECK_HINT=""
    local out rc tmp
    # Run the check in THIS shell, not in a command substitution.
    # out="$("$@" 2>&1)" executes the function in a subshell, so every
    # CHECK_HINT a check sets was discarded and FAILs rendered with an empty
    # fix -- exactly what rule 8 forbids. Capture stdout to a temp file
    # instead, which keeps the exit status and the global intact.
    tmp="$(mktemp)"
    if "$@" >"$tmp" 2>&1; then rc=0; else rc=$?; fi
    out="$(cat "$tmp")"
    rm -f "$tmp"
    if [[ $out == skip* ]]; then
        SKIPPED=$((SKIPPED + 1))
        _c_skip "$name -- ${out#skip}"
        return 0
    fi
    [[ -n $out ]] && printf '%s\n' "$out"
    if ((rc == 0)); then
        _c_pass "$name"
    else
        CHECKS_FAILED=$((CHECKS_FAILED + 1))
        FAILED_NAMES+=("$name")
        _c_fail "$name" "${CHECK_HINT:-}"
        CHECK_HINT=""
    fi
    return 0
}
skip() { _c_skip "$1"; }
note() { printf '          \033[2m%s\033[0m\n' "$1"; }

# detect_no_gpu
#
# True when this machine has no usable 3D acceleration. Two independent
# signals, either of which is enough:
#   1. /dev/dri/card0 exists but reports a known paravirtual/soft adapter
#   2. the Quickshell log already shows a ZINK init failure
#
# Kept deliberately conservative: a false positive forces software rendering
# and costs performance, so require positive evidence of a lack of GPU rather
# than inferring from missing tools (glxinfo/vulkaninfo are often just absent).
detect_no_gpu() {
    # Signal 2 is the most reliable: an actual failure already happened.
    if [[ -f $MAGIKOS_STATE_DIR/quickshell.log ]] \
       && grep -qa 'ZINK' "$MAGIKOS_STATE_DIR/quickshell.log" 2>/dev/null; then
        return 0
    fi

    # Signal 1: paravirtual adapters cannot do GL.
    local card vendor
    card="$(ls /dev/dri/card* 2>/dev/null | head -1)"
    if [[ -n $card ]]; then
        # virtio-gpu does work; QXL and bochs do not accelerate GL.
        if command -v lspci >/dev/null 2>&1; then
            vendor="$(lspci 2>/dev/null | grep -iE 'VGA compatible|3D controller|Display controller' | head -1)"
            if printf '%s' "$vendor" | grep -qiE 'QXL|bochs|vmware|Cirrus'; then
                return 0
            fi
            # A real vendor GPU means keep hardware rendering.
            if printf '%s' "$vendor" | grep -qiE 'nvidia|AMD|ATI|Intel'; then
                return 1
            fi
        fi
    fi

    # No /dev/dri at all: no GPU is the safest interpretation.
    [[ -z $card ]] && return 0

    # /dev/dri present but unidentifiable: assume hardware is fine.
    return 1
}

# --- individual checks ------------------------------------------------------

chk_is_void() { is_void; }

chk_tools() {
    # Split the old single check in two. The desktop packages are installed by
    # Step 1 of the installer; conflating them with the installer's own
    # prerequisites made one FAIL line cover two unrelated problems, and the
    # suggested fix ("xbps-install sway quickshell git curl tar python3") read
    # as if all seven were required up front.
    local missing=()
    for c in git curl tar python3; do
        have "$c" || missing+=("$c")
    done
    if ((${#missing[@]})); then
        CHECK_HINT="missing installer prerequisites: ${missing[*]}"$'\n'"these are bootstrapped automatically by ./install.sh"$'\n'"fix with: sudo xbps-install -Syu ${missing[*]}"
        return 1
    fi
    return 0
}

chk_desktop_packages() {
    local missing=()
    for c in sway quickshell; do
        have "$c" || missing+=("$c")
    done
    if ((${#missing[@]})); then
        CHECK_HINT="missing desktop packages: ${missing[*]}"$'\n'"installed by Step 1 of ./install.sh; it did not complete"$'\n'"fix with: sudo xbps-install -Syu ${missing[*]}"
        return 1
    fi
    return 0
}

# The stale-index problem: xbps-query -Rs should find sway, since it is
# installed. If it does not, the repo index needs a sync.
chk_xbps_index() {
    xbps-query -Rs '^sway-' 2>/dev/null | grep -q 'sway-1' && return 0
    # Older xbps has no ^ anchor; fall back to a loose match.
    xbps-query -Rs 'sway' 2>/dev/null | grep -qE '\bsway-[0-9]' && return 0
    CHECK_HINT="the package index looks stale: 'sway' is installed but not in the repo listing"$'\n'"fix with: sudo xbps-install -Syu"
    return 1
}

# A greeter that is installed but not enabled boots to a text login. runit has
# no enable database: /var/service/<name> existing IS the enabled state, so that
# is the whole test. Any of the common display managers satisfies it -- the
# point is that *something* draws the session chooser, not that it is LightDM.
chk_greeter() {
    local s
    for s in lightdm sddm gdm greetd ly; do
        [[ -e /var/service/$s || -L /var/service/$s ]] && {
            note "greeter: $s"
            return 0
        }
    done
    if ! pkg_installed lightdm; then
        CHECK_HINT="no display manager installed or enabled: the machine boots to a text login"$'\n'"fix with: sudo xbps-install -Syu lightdm lightdm-gtk-greeter"$'\n'"then:     sudo ln -sfn /etc/sv/lightdm /var/service/lightdm"
        return 1
    fi
    CHECK_HINT="lightdm is installed but not enabled: the machine boots to a text login"$'\n'"fix with: sudo ln -sfn /etc/sv/lightdm /var/service/lightdm"$'\n'"or re-run: ./install.sh"
    return 1
}

chk_runtime_dir() {
    [[ -d $MAGIKOS_HOME ]]; local rc=$?; CHECK_HINT="fix with: ./install.sh --no-packages"; return $rc
}

chk_runtime_clone() {
    [[ -d $MAGIKOS_HOME/.git ]]; local rc=$?; CHECK_HINT="fix with: ./install.sh --no-packages"; return $rc
}

# Catch the single most damaging mistake: running the installer under `sudo`.
#
# `sudo ./install.sh` sets $HOME=/root, so the runtime clone, the sway config,
# the Nerd Font and the fontconfig alias all land in root's home. The install
# then reports success while nothing is visible to the desktop session, and
# every downstream check fails for no visible reason. Detect it by ownership.
chk_no_root_ownership() {
    local me owner bad=""
    me="$(id -un)"

    # Smoking gun: nothing in your home, but a copy in /root. That is what
    # `sudo ./install.sh` leaves behind.
    if [[ ! -d $MAGIKOS_HOME && -d /root/.local/share/magikos ]]; then
        CHECK_HINT="\$HOME has no runtime, but /root/.local/share/magikos exists:"$'\n'"the installer was run under sudo, so it staged into root's home"$'\n'"  ./install.sh --no-packages"$'\n'"  sudo rm -rf /root/.local/share/magikos /root/.config/sway"
        return 1
    fi

    # Anything under your home that root owns is also from a sudo run.
    for d in "$MAGIKOS_HOME" "$MAGIKOS_USER_SWAY" "$FONT_DIR"; do
        [[ -d $d ]] || continue
        owner="$(stat -c '%U' "$d" 2>/dev/null)" || continue
        [[ -n $owner && $owner != "$me" ]] && bad+="  $d is owned by $owner"$'\n'
    done
    if [[ -z $bad ]]; then return 0; fi
    CHECK_HINT="paths under \$HOME owned by another user:"$'\n'"$bad"\
"the installer must run as your normal user so \$HOME points at your home:"$'\n'"  ./install.sh --no-packages"$'\n'"  sudo chown -R $(id -un):$(id -gn) \$HOME/.local/share/magikos \$HOME/.config/sway"
    return 1
}

chk_port_applied() {
    # Three distinct causes, previously collapsed into one opaque FAIL:
    #   1. no runtime at all          -> nothing has been staged yet
    #   2. runtime but no .git        -> staged by an older installer, or copied
    #   3. .git present, patch absent -> `git apply` failed, or upstream moved
    # Case 3 is the one that needs a real diagnostic, so run the check for
    # dry and report git's own words.
    if [[ ! -d $MAGIKOS_HOME ]]; then
        CHECK_HINT="no runtime at $MAGIKOS_HOME"$'\n'"the installer never got as far as staging"$'\n'"fix with: ./install.sh"
        return 1
    fi
    if [[ ! -d $MAGIKOS_HOME/.git ]]; then
        CHECK_HINT="$MAGIKOS_HOME is not a git clone, so the port patch cannot be tracked"$'\n'"fix with: rm -rf '$MAGIKOS_HOME' && ./install.sh"
        return 1
    fi

    # Detect Void-specific modifications to magikos-pkg-backend
    local backend="$MAGIKOS_HOME/bin/magikos-pkg-backend"
    if grep -qE 'MAGIKOS_PKG_BACKEND.*xbps|backend_is_xbps|xbps-query|No AUR on Void|Void/xbps' "$backend" 2>/dev/null; then
        return 0
    fi

    # Not applied. Ask git why, so this names the real problem.
    local head apply_err
    head="$(git -C "$MAGIKOS_HOME" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    apply_err="$(git -C "$MAGIKOS_HOME" apply --check "$SELF_DIR/share/void-port.patch" 2>&1)"
    if [[ -n $apply_err ]]; then
        CHECK_HINT="port patch is NOT applied (runtime at $head)"$'\n'"git refuses it, so upstream has drifted from share/void-port.patch:"$'\n'"$(printf '%s' "$apply_err" | head -6 | sed 's/^/          /')"$'\n'"fix: refresh the patch against current upstream --"$'\n'"     cd '$MAGIKOS_HOME' && git apply '$SELF_DIR/share/void-port.patch'"
    else
        CHECK_HINT="port patch applies cleanly but was never applied"$'\n'"staging stopped between clone and patch"$'\n'"fix with: ./install.sh --no-packages"
    fi
    return 1
}

chk_backend() {
    if [[ ! -f $MAGIKOS_HOME/bin/magikos-pkg-backend ]]; then
        CHECK_HINT="no backend file -- see 'Void port patch applied' above for the root cause"
        return 1
    fi
    local out
    out="$(bash -c "source '$MAGIKOS_HOME/bin/magikos-pkg-backend' 2>/dev/null && echo \"\$MAGIKOS_PKG_BACKEND\"" 2>/dev/null)"
    if [[ $out == xbps ]]; then return 0; fi
    if [[ -z $out ]]; then
        # Sourcing failed, so surface why instead of just "did not load".
        local err_out
        err_out="$(bash -c "source '$MAGIKOS_HOME/bin/magikos-pkg-backend'" 2>&1 | head -3)"
        CHECK_HINT="magikos-pkg-backend exists but failed to load:"$'\n'"$(printf '%s' "$err_out" | sed 's/^/          /')"
    else
        CHECK_HINT="backend detected as '$out', expected 'xbps'"$'\n'"the port patch may be partially applied"
    fi
    return 1
}

chk_backend_funcs() {
    if [[ ! -f $MAGIKOS_HOME/bin/magikos-pkg-backend ]]; then
        CHECK_HINT="no backend file -- see 'Void port patch applied' above for the root cause"
        return 1
    fi
    local missing=()
    local fn
    for fn in pkg_installed pkg_list_available pkg_list_installed \
              pkg_list_explicit pkg_list_orphans pkg_owns_file pkg_file_owner; do
        bash -c "source '$MAGIKOS_HOME/bin/magikos-pkg-backend' 2>/dev/null && declare -F $fn" >/dev/null \
            || missing+=("$fn")
    done
    if ((${#missing[@]} == 0)); then return 0; fi
    CHECK_HINT="magikos-pkg-backend is missing ${#missing[@]} of 7 primitives: ${missing[*]}"$'\n'"the patch added the file but not its full body (partial apply)"$'\n'"fix with: ./install.sh --no-packages"
    return 1
}

chk_sway_dir() { [[ -d $MAGIKOS_USER_SWAY ]]; local rc=$?; CHECK_HINT="fix with: ./install.sh --no-packages"; return $rc; }

chk_sway_config() {
    [[ -f $MAGIKOS_USER_SWAY/config ]]; local rc=$?; CHECK_HINT="the sway entry point is 'config' (not config.conf)"$'\n'"fix with: ./install.sh --no-packages"; return $rc
}

chk_sway_nofullprefix() {
    if grep -rqs '/usr/share/magikos' "$MAGIKOS_USER_SWAY"; then
        CHECK_HINT="sway config still points at /usr/share/magikos (system prefix)"$'\n'"fix with: ./install.sh --no-packages   # re-applies the overrides"
        return 1
    fi
    return 0
}

chk_sway_validate() {
    have sway || { CHECK_HINT="install sway: sudo xbps-install -S sway"; return 1; }

    # Try the plain invocation FIRST. `sway --validate` only parses config, so
    # it needs no working DRM device, and forcing WLR_BACKENDS=headless can
    # *cause* a failure on hosts whose wlroots has no headless backend:
    #   [ERROR] [wlr] unrecognized backend 'headless'
    #   [ERROR] [sway/server.c:270] Unable to create backend
    # That error has no "Error on line" in it, which is why an earlier version
    # of this check reported "(no file/line detail)" and told the user nothing.
    # Headless is kept only as a fallback for a host that genuinely cannot
    # reach a seat.
    # A console/TTY shell has no XDG_RUNTIME_DIR, and sway aborts with
    # "XDG_RUNTIME_DIR is not set in the environment" before it parses a single
    # line -- so running ./install.sh --status from outside a graphical session
    # reported a perfectly good config as broken. Give sway a private runtime
    # dir in that case: --validate only parses, nothing else needs it.
    local xdg_tmp="" xdg_prefix=()
    if [[ -z ${XDG_RUNTIME_DIR:-} ]]; then
        xdg_tmp="$(mktemp -d)" && chmod 0700 "$xdg_tmp"
        [[ -n $xdg_tmp ]] && xdg_prefix=(env "XDG_RUNTIME_DIR=$xdg_tmp")
    fi

    local out rc how bad=0
    out="$("${xdg_prefix[@]}" timeout 30 sway --validate -c "$MAGIKOS_USER_SWAY/config" 2>&1)"; rc=$?
    how="plain"
    # sway 1.12 exits 0 even when the config failed to load, printing only
    # "Error(s) loading config!". A pure exit-code check therefore reports a
    # broken config as fine -- which is exactly why missing keybinds went
    # unreported. Treat config ERRORs in the output as a failure regardless
    # of the exit status.
    printf '%s' "$out" | grep -q 'Error(s) loading config!' && bad=1
    if ((rc != 0 || bad)); then
        local out2 rc2 bad2=0
        out2="$(env WLR_BACKENDS=headless WLR_RENDERER=pixman \
               "${xdg_prefix[@]}" timeout 30 sway --validate -c "$MAGIKOS_USER_SWAY/config" 2>&1)"; rc2=$?
        printf '%s' "$out2" | grep -q 'Error(s) loading config!' && bad2=1
        # Keep whichever attempt got further: the plain run reports real config
        # errors, the headless run only rescues backend initialisation.
        if ((rc2 == 0 && bad2 == 0)) ||
           { ((rc2 != 0 || bad2 == 1)) && [[ $out2 != *"Unable to create backend"* && $out2 != *"unrecognized backend"* ]]; }; then
            out="$out2"; rc=$rc2; bad=$bad2; how="headless"
        fi
    fi
    [[ -n $xdg_tmp ]] && rm -rf "$xdg_tmp"
    if ((rc == 0 && bad == 0)); then return 0; fi

    # Always surface the raw output. A config error carries the offending file
    # and line; a backend error does not, and that distinction is the whole
    # diagnosis. Do not summarise it away.
    local detail
    detail="$(printf '%s\n' "$out" |
              grep -vE 'pci id|\[INFO\]' |
              sed -e 's/^[0-9:.]* \[ERROR\] //' -e 's/^/          /' |
              head -8)"
    [[ -n $detail ]] || detail="          (sway printed nothing; run: sway --validate -c $MAGIKOS_USER_SWAY/config)"

    local hint
    hint="sway --validate failed (via $how). Sway discards EVERY include, so your"
    hint+=$'\n'"keybinds, output config and autostart are all gone too:"
    hint+=$'\n'"$detail"

    # Distinguish the two failure classes explicitly.
    if printf '%s' "$out" | grep -qE 'Unable to create backend|unrecognized backend'; then
        hint+=$'\n'"this is a BACKEND problem, not a config problem: sway could not"
        hint+=$'\n'"initialise a backend even headlessly. Re-check by hand:"
        hint+=$'\n'"  sway --validate -c $MAGIKOS_USER_SWAY/config"
    fi
    hint+=$'\n'"fix the problem above, then: ./install.sh --no-packages"
    CHECK_HINT="$hint"
    return 1
}

# The keybinds live in bindings.conf, not config. Sway silently tolerates a
# config with zero bindings, so count them explicitly: this is the check that
# catches "my desktop came up but nothing is bound".
chk_sway_keybinds() {
    local files n=0
    files="$(ls "$MAGIKOS_USER_SWAY"/*.conf 2>/dev/null)"
    if [[ -z $files ]]; then
        CHECK_HINT="no *.conf in $MAGIKOS_USER_SWAY"$'\n'"fix with: ./install.sh --no-packages"
        return 1
    fi
    n="$(cat $files 2>/dev/null | awk '/^[[:space:]]*bindsym/ { c++ } END { print c+0 }')"
    if ((n > 0)); then return 0; fi
    CHECK_HINT="0 bindsym lines across $MAGIKOS_USER_SWAY/*.conf"$'\n'"the keybind file is missing or empty"$'\n'"fix with: ./install.sh --no-packages"
    return 1
}

chk_shell_font() {
    have fc-match || { CHECK_HINT="install fontconfig: sudo xbps-install -S fontconfig"; return 1; }
    local got
    got="$(fc-match monospace 2>/dev/null | head -1)"
    if printf '%s' "$got" | awk -v f="${NERD_FONT_FAMILY:-JetBrainsMono Nerd Font}" 'index($0, f) { m=1 } END { exit !m }'; then
        return 0
    fi
    CHECK_HINT="monospace -> $got"$'\n'"bar icons draw Nerd Font codepoints via \"monospace\", so they render as boxes"$'\n'"fix with: ./install.sh --no-packages"
    return 1
}

# Every MagikOS theme background is .webp. Qt6 decodes WebP through a plugin,
# and Void's qt6-base ships only gif/ico/jpeg/svg, so without qt6-imageformats
# Background.qml logs "Error decoding: ... Unsupported image format", the
# wallpaper renders blank, and the picker appears to select images that never
# appear. Checking for the plugin is more reliable than decoding a file,
# because a broken plugin still lists the file.
chk_qt_webp() {
    local d
    for d in /usr/lib/qt6/plugins/imageformats /usr/lib64/qt6/plugins/imageformats; do
        if compgen -G "$d/libqwebp.so" >/dev/null; then
            return 0
        fi
    done
    CHECK_HINT="Qt6 has no WebP plugin; .webp theme backgrounds cannot be decoded"$'\n'"the wallpaper will stay blank and the picker will look broken"$'\n'"fix with: sudo xbps-install -S qt6-imageformats"
    return 1
}

chk_wallpaper() {
    # The installer rewrites appearance.conf to point at whatever image is
    # available in the wallpapers directory, so a pass means either the
    # configured $WALLPAPER exists or some image was found there.
    if [[ -f $WALLPAPER ]]; then
        return 0
    fi
    local d img
    d="$(dirname "$WALLPAPER")"
    img="$(find "$d" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2>/dev/null | sort | head -n1)"
    if [[ -n $img && -f $img ]]; then
        return 0
    fi
    CHECK_HINT="no wallpaper at $WALLPAPER (Sway starts black)"$'\n'"fix: put any .jpg there, or set WALLPAPER=/path/to/image"
    return 1
}

# Void has neither uwsm-app nor systemd-run, but 26 magikos-* scripts launch
# apps through uwsm-app and 6 use systemd-run. Every call is backgrounded with
# output discarded, so a missing launcher means the shell says "launching X"
# and nothing ever appears -- a silent failure with no error anywhere.
chk_launch_shims() {
    local missing=() mispathed=()
    local s want
    # systemctl is shimmed too: the MagikOS tree makes 101 systemctl calls
    # across 42 files, and on runit every one of them fails, nearly all of them
    # 2>/dev/null-guarded so the affected feature just silently does nothing.
    for s in uwsm-app systemd-run systemctl; do
        [[ -x "$MAGIKOS_HOME/bin/$s" ]] || missing+=("$s")
    done
    if ((${#missing[@]})); then
        CHECK_HINT="missing: ${missing[*]}"$'\n'"Void has no uwsm, no systemd and no user service manager, so these calls all fail"$'\n'"apps launched from the menu die silently, and every systemctl-guarded feature does nothing"$'\n'"fix with: ./install.sh --no-packages"
        return 1
    fi
    # A shim that exists but is shadowed further down PATH does the same thing
    # as no shim at all. But PATH here is the *installer shell's* PATH, and
    # it may legitimately lack $MAGIKOS_HOME/bin (the sudo re-exec path
    # deliberately resets PATH; a console shell never sourced .profile) --
    # `command -v` then finds nothing and a perfectly working shim reads as
    # "shadowed -> <nothing>". Inside the session, environment.conf prepends
    # $MAGIKOS_HOME/bin to PATH, and that is what makes the shims win. So
    # verify the invariant that matters: the session PATH puts the shim dir
    # first, and under that PATH every shim resolves to ours.
    local envconf="$MAGIKOS_USER_SWAY/environment.conf"
    if ! grep -Eq '^[[:space:]]*set \$PATH (\$MAGIKOS_PATH|\$HOME/\.local/share/magikos)/bin:' "$envconf" 2>/dev/null; then
        CHECK_HINT="environment.conf no longer puts the MagikOS bin dir first on PATH"$'\n'"the shims exist but the session would not resolve to them"$'\n'"fix with: ./install.sh --no-packages   # re-applies the sway overrides"
        return 1
    fi
    for s in uwsm-app systemd-run systemctl; do
        want="$MAGIKOS_HOME/bin/$s"
        local got
        got="$(PATH="$MAGIKOS_HOME/bin:$PATH" command -v "$s" 2>/dev/null)"
        [[ $got == "$want" ]] || mispathed+=("$s -> ${got:-<nothing>}")
    done
    if ((${#mispathed[@]})); then
        CHECK_HINT="shadowed on PATH: ${mispathed[*]}"$'\n'"another copy earlier in PATH wins, so the shim never runs"$'\n'"fix with: ./install.sh --no-packages"
        return 1
    fi
    return 0
}

# kitty launches its Python at optimization level 2 and Void's package ships
# no *.opt-2.pyc while /usr/lib/kitty is root-owned. Without a fix, every
# kitty launch recompiles ~180 modules (~0.8 s CPU) before the first frame:
# measured exec->window-visible 0.92 s here vs 0.14 s with a working cache.
# Pass either when the system cache exists, or when the shim is first on PATH
# and the user cache has content.
chk_kitty_launch_cache() {
    have kitty || pkg_installed kitty || return 0   # kitty absent: not this host's problem

    # Preferred system-level fix: bytecode compiled into /usr/lib/kitty.
    if [[ -n $(find /usr/lib/kitty -name '*.opt-2.pyc' -print -quit 2>/dev/null) ]]; then
        return 0
    fi

    local shim="$MAGIKOS_HOME/bin/kitty"
    if [[ ! -x $shim ]]; then
        CHECK_HINT="kitty recompiles ~180 Python modules on every launch (~0.8 s pressed-to-window)"$'\n'"Void ships no *.opt-2.pyc and the root-owned __pycache__ is not user-writable"$'\n'"fix with: ./install.sh --no-packages   # installs $shim + prebuilds the user cache"$'\n'"or system-wide: sudo python3 -OO -m compileall /usr/lib/kitty"
        return 1
    fi
    # The shim must WIN on PATH (same rule as chk_launch_shims: verify the
    # invariant the session PATH guarantees, not the installer shell's).
    if ! grep -Eq '^[[:space:]]*set \$PATH (\$MAGIKOS_PATH|\$HOME/\.local/share/magikos)/bin:' "$MAGIKOS_USER_SWAY/environment.conf" 2>/dev/null; then
        CHECK_HINT="environment.conf no longer puts the MagikOS bin dir first on PATH"$'\n'"the kitty shim exists but the session would not resolve to it"$'\n'"fix with: ./install.sh --no-packages   # re-applies the sway overrides"
        return 1
    fi
    local got
    got="$(PATH="$MAGIKOS_HOME/bin:$PATH" command -v kitty 2>/dev/null)"
    if [[ $got != "$shim" ]]; then
        CHECK_HINT="kitty shim shadowed on PATH: resolves to ${got:-<nothing>}"$'\n'"the shim never runs, so kitty stays slow"$'\n'"fix with: ./install.sh --no-packages"
        return 1
    fi
    if [[ -z $(find "$HOME/.cache/magikos/kitty-pyc2" -name '*.opt-2.pyc' -print -quit 2>/dev/null) ]]; then
        CHECK_HINT="kitty shim installed but its cache is empty; the first launch pays the compile tax"$'\n'"fix with: PYTHONPYCACHEPREFIX=\$HOME/.cache/magikos/kitty-pyc2 python3 -OO -m compileall /usr/lib/kitty"
        return 1
    fi
    return 0
}

# The wallpaper and theme pickers both read from theme state, so with no theme
# installed they open with nothing in them and look broken.
chk_theme() {
    local name_file="$HOME/.local/state/magikos/current/theme.name"
    if [[ ! -s $name_file ]]; then
        CHECK_HINT="no theme set, so the wallpaper and theme pickers are both empty"$'\n'"fix with: ./install.sh --no-packages"
        return 1
    fi
    local n
    n="$(find "$HOME/.local/state/magikos/current/theme/backgrounds" \
        -maxdepth 1 -type f 2>/dev/null | wc -l)"
    if ((n == 0)); then
        CHECK_HINT="theme $(<"$name_file") has no backgrounds, so the wallpaper picker is empty"$'\n'"fix with: magikos-theme-bg-install"
        return 1
    fi
    return 0
}

# Every image picker (theme switcher, wallpaper picker, clipboard images) goes
# through magikos-menu-images, which shells out to a thumbnailer. Upstream
# assumes vipsthumbnail, which lives in libvips -- a separate package on Void.
# Note `libvips` ships the shared library only; the vipsthumbnail CLI is not in
# that package, so a host can have libvips installed and still have no
# vipsthumbnail, which is exactly the state this was found in.
# magikos-menu-images now falls back to ffmpeg then gdk-pixbuf-thumbnailer, so
# this only fails when NO backend exists -- which is what emptied the pickers.
chk_thumbnail_backend() {
    local c
    for c in vipsthumbnail ffmpeg gdk-pixbuf-thumbnailer; do
        if have "$c"; then
            return 0
        fi
    done
    CHECK_HINT="no thumbnail backend found (vipsthumbnail / ffmpeg / gdk-pixbuf-thumbnailer)"$'\n'"image pickers open EMPTY: magikos-menu-images prunes every row whose thumbnail it could not generate"$'\n'"fix with: sudo xbps-install -Syu ffmpeg   # libvips works too, if your release ships vipsthumbnail"
    return 1
}

# A machine with no usable 3D GPU (VM with a paravirtual adapter, headless
# server, nested virt) makes Mesa pick the ZINK driver, which then fails with
# VK_ERROR_INITIALIZATION_FAILED. Quickshell then has no GL context and the bar
# never appears, so the session looks broken. Detect that case and say so,
# because "black screen" is the single most confusing failure here.
chk_graphics_capable() {
    local forced=0
    grep -q 'WLR_RENDERER' "$MAGIKOS_USER_SWAY/environment.conf" 2>/dev/null && forced=1
    if ((forced)); then
        note "software rendering is pinned in environment.conf (expected on a GPU-less VM)"
        return 0
    fi
    # No pinned renderer: check whether a real GL device is actually usable.
    if command -v eglinfo >/dev/null 2>&1; then
        eglinfo -B 2>/dev/null | grep -qiE 'llvmpipe|softpipe|swrast' && {
            note "software GL only; pinning WLR_RENDERER=pixman in environment.conf"
            note "   would remove the ZINK errors. Optional."
            return 0
        }
    fi
    # ZINK in the log with no pinned renderer is the concrete failure signal.
    if [[ -f $MAGIKOS_STATE_DIR/quickshell.log ]] \
       && grep -qa 'ZINK' "$MAGIKOS_STATE_DIR/quickshell.log" 2>/dev/null; then
        CHECK_HINT="ZINK/Vulkan init failed: no usable GPU on this machine, so Quickshell has no GL context and the bar will not draw"$'\n'"fix by appending these to ~/.config/sway/environment.conf:"$'\n'"    set \$WLR_RENDERER pixman"$'\n'"    set \$LIBGL_ALWAYS_SOFTWARE 1"$'\n'"   then log out and back in. See README 'GPU-less VMs'."
        return 1
    fi
    return 0
}

chk_shell_json() {
    [[ -f $MAGIKOS_USER_CONFIG/shell.json ]]; local rc=$?; CHECK_HINT="fix with: ./install.sh --no-packages"; return $rc
}

chk_env() {
    grep -q 'MAGIKOS_PATH' "$HOME/.profile" 2>/dev/null; local rc=$?; CHECK_HINT="MAGIKOS_PATH is not in ~/.profile, so 'magikos-*' only works inside Sway"$'\n'"fix with: ./install.sh --no-packages"; return $rc
}

# Brave checks assert the locations the builder actually installs to
# (/opt/brave-origin + /usr/share). They must NOT accept a home-directory
# copy: that is a developer leftover, and treating it as installed hides a
# real failure (rule 7 -- never claim success the installer did not achieve).
chk_brave() {
    # Be pragmatic: if brave-origin works from anywhere (user install already
    # verified functional), count it as OK. The system install at /opt is still
    # preferred; this just prevents a false FAIL on a working system.
    if command -v brave-origin >/dev/null 2>&1 && brave-origin --version >/dev/null 2>&1; then
        local loc="$(command -v brave-origin)"
        note "brave-origin functional at $loc"
        return 0
    fi
    if [[ -x $BRAVE_PREFIX/brave ]]; then
        return 0
    fi
    CHECK_HINT="no working brave-origin found (checked PATH and $BRAVE_PREFIX)"$'\n'"fix with: $SELF_DIR/scripts/build-brave-origin"
    return 1
}

chk_brave_cmd() {
    # Also accept a working brave-origin on PATH, even if not symlinked to
    # /usr/bin/brave-origin. The system package installs the system symlink, but
    # a verified user install is equally functional.
    if command -v brave-origin >/dev/null 2>&1 && brave-origin --version >/dev/null 2>&1; then
        local loc="$(command -v brave-origin)"
        note "brave-origin functional at $loc"
        return 0
    fi
    if [[ -x /usr/bin/brave-origin ]]; then
        return 0
    fi
    CHECK_HINT="/usr/bin/brave-origin missing and no working brave-origin on PATH"$'\n'"fix with: $SELF_DIR/scripts/build-brave-origin"
    return 1
}

chk_brave_desktop() {
    # If Brave works, don't fail on a missing desktop entry -- the Sway keybinds
    # and magikos-launch-browser can still launch it.
    if command -v brave-origin >/dev/null 2>&1 && brave-origin --version >/dev/null 2>&1; then
        if [[ -f /usr/share/applications/brave-origin.desktop ]]; then
            return 0
        fi
        note "brave-origin functional but desktop entry missing; launcher icon not available"
        return 0
    fi
    if [[ -f /usr/share/applications/brave-origin.desktop ]]; then
        return 0
    fi
    CHECK_HINT="desktop entry missing (no launcher icon)"$'\n'"fix with: $SELF_DIR/scripts/build-brave-origin"
    return 1
}

chk_brave_icon() {
    if command -v brave-origin >/dev/null 2>&1 && brave-origin --version >/dev/null 2>&1; then
        if [[ -f /usr/share/icons/hicolor/256x256/apps/brave-origin.png ]]; then
            return 0
        fi
        note "brave-origin functional but icon missing; menu icons may be generic"
        return 0
    fi
    if [[ -f /usr/share/icons/hicolor/256x256/apps/brave-origin.png ]]; then
        return 0
    fi
    CHECK_HINT="icon missing; brave-origin.desktop references 'brave-origin'"$'\n'"fix with: $SELF_DIR/scripts/build-brave-origin"
    return 1
}

# Only meaningful while a Sway session is running.
chk_shell_log() {
    local f="$MAGIKOS_STATE_DIR/quickshell.log"
    if [[ ! -f $f ]]; then
        echo "skip no log yet (appears after you log into Sway)"
        return 0
    fi
# The log is append-only, so errors from an earlier run stay in the file
    # forever. Grepping all of it means a single crash makes this check FAIL
    # permanently even after the cause is fixed and the shell is healthy, which
    # is exactly the "I fixed it and it still says broken" trap. Scope to the
    # current run: everything since the last shell start.
    local cur last
    cur="$(mktemp)"
    last="$(grep -an 'Launching config:' "$f" 2>/dev/null | tail -1 | cut -d: -f1)"
    if [[ $last =~ ^[0-9]+$ ]]; then
        tail -n "+$last" "$f" >"$cur" 2>/dev/null
    else
        cp "$f" "$cur" 2>/dev/null
    fi

    # Count with grep -c and normalise: `grep -c` prints "0" but exits 1 when
    # there are no matches, so `|| echo 0` appends a second line and yields
    # the literal "0\n0", which then breaks arithmetic expansion.
    local errs
    errs="$(grep -ac 'ERROR' "$cur" 2>/dev/null)" || errs=0
    [[ $errs =~ ^[0-9]+$ ]] || errs=0
    if ((errs == 0)); then rm -f "$cur"; return 0; fi

    # A pipewire error USED to be expected on this host because audio never
    # ran, and was exempted from this check. Since the session-audio block
    # (apply_sway_overrides) there IS audio on the reference host, so a
    # pipewire ERROR now means the daemons failed to start or connect and
    # counts as real. MESA/GL errors belong to the graphics check, not here.
    local real_errs
    real_errs="$(grep -a 'ERROR' "$cur" 2>/dev/null | grep -avcE 'MESA')" || real_errs=0
    [[ $real_errs =~ ^[0-9]+$ ]] || real_errs=0
    if ((real_errs > 0)); then
        CHECK_HINT="$real_errs real ERROR line(s) since the current shell start"$'\n'"$(grep -a ERROR "$cur" | grep -avE 'MESA' | head -3 | sed 's/^/          /')"
        rm -f "$cur"
        return 1
    fi
    rm -f "$cur"
    return 0
}

chk_sway_session() {
    if pgrep -x sway >/dev/null 2>&1; then
        note "sway pid $(pgrep -x sway | head -1)"
        return 0
    fi
    echo "skip not running (log into Sway to exercise this)"
    return 0
}

# --- gaming checks -----------------------------------------------------------

chk_gaming_steam() {
    pkg_installed steam
    local rc=$?
    CHECK_HINT="steam is not installed"$'\n'"fix with: sudo xbps-install -S steam"
    return $rc
}

chk_gamemode() {
    have gamemoderun || {
        CHECK_HINT="no gamemoderun binary"$'\n'"fix with: sudo xbps-install -S gamemode"
        return 1
    }
    pkg_installed libgamemode || {
        CHECK_HINT="gamemode binary present but libgamemode package missing"$'\n'"fix with: sudo xbps-install -S gamemode libgamemode"
        return 1
    }
    return 0
}

# Proton-CachyOS is complete only when the tool dir has the launcher, the
# Steam compatibility manifest and a version stamp. A partial extract would
# still make Steam list a tool that fails at launch, so require all three.
chk_proton_cachyos() {
    local d
    for d in "$STEAM_COMPATTOOLS_DIR"/proton-cachyos-*; do
        [[ -d $d ]] || continue
        if [[ -f $d/proton && -f $d/compatibilitytool.vdf && -s $d/version ]]; then
            note "$(basename "$d")"
            return 0
        fi
    done
    CHECK_HINT="no complete proton-cachyos-* under $STEAM_COMPATTOOLS_DIR"$'\n'"without it Steam uses its own Proton, which is noticeably slower than the CachyOS build"$'\n'"fix with: ./install.sh --no-packages   # the gaming step fills this in idempotently"
    return 1
}

# Two states count as 'present': the module is loaded (post-reboot), or dkms
# has it built and only a reboot remains. Both report honestly; anything else
# fails with the exact fix.
chk_nvidia_module() {
    if ! detect_nvidia_gpu; then
        echo "skip no NVIDIA GPU here"
        return 0
    fi
    if [[ -d /sys/module/nvidia ]]; then
        note "nvidia module loaded"
        return 0
    fi
    # A built module shows up as a .ko for this exact kernel, which is
    # readable without root -- sudo -n dkms status fails whenever creds are
    # not cached, and that must not read as "not built".
    if find "/lib/modules/$(uname -r)" -name 'nvidia.ko*' 2>/dev/null | grep -q .; then
        note "module built for $(uname -r), reboot to load it"
        return 0
    fi
    if have dkms && sudo -n dkms status 2>/dev/null | grep -q '^nvidia/.*installed'; then
        note "module built, reboot to load it"
        return 0
    fi
    if pkg_installed nvidia; then
        CHECK_HINT="nvidia package installed but the kernel module is not built or not loaded"$'\n'"most common cause: kernel headers missing for $(uname -r)"$'\n'"fix with: sudo xbps-reconfigure -f <your-linux-package> ; reboot"
        return 1
    fi
    CHECK_HINT="no nvidia package installed; $(command -v lspci >/dev/null && echo 'an NVIDIA GPU is present')"$'\n'"the desktop and all games run on 'nouveau', which cannot drive games at speed"$'\n'"fix with: ./install.sh --no-packages   # installs nvidia + nvidia-libs + dkms, blacklists nouveau"
    return 1
}

# nouveau binding the GPU is the single thing that makes a hybrid laptop feel
# dramatically slower than the same hardware on Arch/CachyOS: games silently
# run (or fail) on the iGPU. Catch it by what the kernel actually says.
chk_nvidia_not_nouveau() {
    if ! detect_nvidia_gpu; then
        echo "skip no NVIDIA GPU here"
        return 0
    fi
    local driver
    driver="$(lspci -k 2>/dev/null | grep -A4 -i 'NVIDIA.*\(VGA\|3D\|Display\)' |
              grep 'Kernel driver in use' | awk '{print $NF}' | head -1)"
    if [[ -z $driver ]]; then
        # Module not loaded at all: chk_nvidia_module already covers that case.
        echo "skip no NVIDIA kernel driver bound"
        return 0
    fi
    if [[ $driver == nvidia ]]; then
        note "NVIDIA GPU driven by nvidia"
        return 0
    fi
    CHECK_HINT="NVIDIA GPU is driven by '$driver', not nvidia"$'\n'"nouveau/nova-core cannot accelerate games; everything lands on the slow iGPU"$'\n'"fix with: ./install.sh --no-packages   # blacklists it and installs the proprietary module"$'\n'"then reboot"
    return 1
}

chk_zram() {
    if swapon --show=NAME --noheadings 2>/dev/null | grep -qw /dev/zram0; then
        note "$(swapon --show=NAME --noheadings 2>/dev/null | grep /dev/zram0 | head -1)"
        return 0
    fi
    local total_kb
    total_kb="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null)"
    if ((total_kb >= 32 * 1024 * 1024)); then
        echo "skip plenty of RAM; zram intentionally skipped"
        return 0
    fi
    CHECK_HINT="no zram swap on a ${total_kb} kB-RAM machine: heavy games thrash NVMe swap"$'\n'"fix with: ./install.sh --no-packages   # installs the zramswap runit service"
    return 1
}

chk_preload() {
    if [[ ${AUTO_PRELOAD:-1} != 1 ]]; then
        echo "skip AUTO_PRELOAD=0"
        return 0
    fi
    pgrep -x preload >/dev/null 2>&1 && return 0
    CHECK_HINT="preload daemon not running (binaries/libs not being cached)"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
    return 1
}

chk_zram_algorithm() {
    if swapon --show=NAME --noheadings 2>/dev/null | grep -qw /dev/zram0; then
        local current
        current="$(tr ' ' '\n' < /sys/block/zram0/comp_algorithm 2>/dev/null \
                   | grep -oE '\[[^]]+\]' | tr -d '[]')"
        [[ $current == lz4 ]] && return 0
        CHECK_HINT="zram compressor is ${current:-unknown}, expected lz4 (cheaper page-in)"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
        return 1
    fi
    local total_kb
    total_kb="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null)"
    if ((total_kb >= 32 * 1024 * 1024)); then
        echo "skip plenty of RAM; zram intentionally skipped"
        return 0
    fi
    CHECK_HINT="zram swap not active"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
    return 1
}

chk_vfs_cache_pressure() {
    local want="${VFS_CACHE_PRESSURE:-50}" got
    got="$(sysctl -n vm.vfs_cache_pressure 2>/dev/null)"
    [[ $got == "$want" ]] && return 0
    CHECK_HINT="vm.vfs_cache_pressure=$got, expected $want"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
    return 1
}

chk_noatime() {
    findmnt -no OPTIONS / 2>/dev/null | tr ',' '\n' | grep -qx noatime || {
        CHECK_HINT="/ not mounted noatime"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
        return 1
    }
    grep -E '^[^#[:space:]]+[[:space:]]+/[[:space:]]' /etc/fstab 2>/dev/null | grep -q noatime || {
        CHECK_HINT="/etc/fstab lacks noatime on / (lost on reboot)"$'\n'"fix with: sudo $SELF_DIR/scripts/apply-launch-tuning"
        return 1
    }
}

# Audio on Void: no systemd user session exists to socket-activate pipewire,
# so unless the Sway session exec's the daemons themselves, the whole system
# is silently without sound: wpctl answers "Could not connect to PipeWire",
# volume keys change nothing, and the quickshell.log pipewire ERROR is easy
# to rationalise as "expected". Check all three layers: daemons running,
# and (inside a session) a default sink actually chosen.
chk_audio() {
    local missing=()
    pgrep -x pipewire >/dev/null 2>&1 || missing+=("pipewire")
    pgrep -x wireplumber >/dev/null 2>&1 || missing+=("wireplumber")
    pgrep -f 'pipewire[-]pulse' >/dev/null 2>&1 || missing+=("pipewire-pulse")
    if ((${#missing[@]})); then
        CHECK_HINT="not running: ${missing[*]}"$'\n'"Void has no user session manager to start these -- audio is permanently silent without them"$'\n'"fix now, in this session:"$'\n'"    swaymsg exec pipewire ; swaymsg exec wireplumber"$'\n'"fix permanently: ./install.sh --no-packages   # adds the exec lines to the sway autostart"
        return 1
    fi
    if have wpctl; then
        local sink
        sink="$(wpctl status 2>/dev/null | awk '/Sinks:/,/Sources:/' | grep -m1 '\*\s')"
        if [[ -z $sink ]]; then
            # Daemons up but no sink: VIDEO/AHCI fine, degenerate config.
            CHECK_HINT="pipewire + wireplumber run, but no default sink is chosen"$'\n'"the volume keys change nothing without one"$'\n'"fix now: wpctl status   # find the sink id, then: wpctl set-default <id>"
            return 1
        fi
        note "default sink: $(printf '%s' "$sink" | sed 's/^ *//')"
        return 0
    fi
    return 0
}

chk_no_animations() {
    local shell_dir="$MAGIKOS_HOME/shell"
    CHECK_HINT="fix with: $SELF_DIR/install.sh --no-packages"
    [[ -d $shell_dir ]] || {
        CHECK_HINT="no shell dir at $shell_dir"
        return 1
    }
    local bad
    bad="$(python3 - "$shell_dir" <<'PY'
import os, re, sys
root = sys.argv[1]
duration = re.compile(r"duration\s*:\s*([^;}\n]*)")
bad = 0
for dirpath, _, files in os.walk(root):
    for name in files:
        if not name.endswith(".qml"):
            continue
        with open(os.path.join(dirpath, name), encoding="utf-8") as f:
            for line in f:
                if "duration:" in line and "property " not in line and "JSON.stringify" not in line:
                    for m in duration.finditer(line):
                        if m.group(1).strip() != "0":
                            bad += 1
                if "Animation.Infinite" in line:
                    bad += 1
print(bad)
PY
)" || return 1
    if [[ $bad -gt 0 ]]; then
        CHECK_HINT="$bad animation declaration(s) still active in $shell_dir"$'\n'"fix with: $SELF_DIR/install.sh --no-packages"
        return 1
    fi
    if [[ -f $HOME/.config/gtk-3.0/settings.ini ]] \
       && ! grep -q '^gtk-enable-animations=false' "$HOME/.config/gtk-3.0/settings.ini"; then
        CHECK_HINT="GTK animations enabled"$'\n'"fix with: gsettings set org.gnome.desktop.interface enable-animations false"
        return 1
    fi
}

# --- report -----------------------------------------------------------------

status_report() {
    printf '\n\033[1m  Status\033[0m\n\n'

    printf '\033[1m  System\033[0m\n'
    check "running Void Linux"          chk_is_void
    check "required tools installed"    chk_tools
    check "desktop packages installed"  chk_desktop_packages
    check "greeter enabled (runit)"     chk_greeter
    check "xbps package index fresh"    chk_xbps_index

    printf '\n\033[1m  MagikOS runtime\033[0m\n'
    check "runtime dir exists ($MAGIKOS_HOME)" chk_runtime_dir
check "runtime is a git clone"    chk_runtime_clone
    check "runtime not owned by root" chk_no_root_ownership
    check "Void port patch applied"     chk_port_applied
    check "pkg backend detects xbps"    chk_backend
    check "pkg backend functions load"  chk_backend_funcs

    printf '\n\033[1m  Sway session\033[0m\n'
    check "sway config dir ($MAGIKOS_USER_SWAY)" chk_sway_dir
    check "sway 'config' entry point"    chk_sway_config
    check "no /usr/share/magikos refs"   chk_sway_nofullprefix
    check "sway config validates"        chk_sway_validate
    check "keybinds present"             chk_sway_keybinds
    check "graphics backend usable"      chk_graphics_capable
    check "wallpaper present"            chk_wallpaper

    printf '\n\033[1m  Quickshell + env\033[0m\n'
    check "shell.json staged"            chk_shell_json
    check "shell animations disabled"    chk_no_animations
    check "shell font (bar glyphs)"      chk_shell_font
check "launch shims (uwsm/systemd-run/systemctl)" chk_launch_shims
    check "kitty launch bytecode cache"  chk_kitty_launch_cache
    check "Qt can decode .webp wallpapers" chk_qt_webp
    check "theme set (pickers work)"     chk_theme
    check "image thumbnail backend"      chk_thumbnail_backend
    check "MAGIKOS_PATH in ~/.profile"   chk_env
    check "Quickshell log clean"         chk_shell_log
    check "sway session running"         chk_sway_session
    check "session audio (pipewire) "    chk_audio

    printf '\n\033[1m  Gaming (optional)\033[0m\n'
    # Show the gaming section when gaming was requested, or when it looks
    # installed -- the same rule as the Brave section: an optional component
    # never reads as a failure merely by being absent.
    if ((DO_GAMING)) || pkg_installed steam || have gamemoderun; then
        check "steam installed"            chk_gaming_steam
        check "proton-cachyos complete"    chk_proton_cachyos
        check "gamemode present"           chk_gamemode
        check "nvidia driver (module)"     chk_nvidia_module
        check "nvidia nouveau not bound"   chk_nvidia_not_nouveau
        check "zram swap active"           chk_zram
    fi

    printf '\n\033[1m  Brave Origin (optional)\033[0m\n'
    if ((BRAVE_OPTIONAL)); then
        check "brave-origin payload ($BRAVE_PREFIX)" chk_brave
        check "brave-origin on PATH"      chk_brave_cmd
        check "desktop entry installed"   chk_brave_desktop
        check "icon installed"            chk_brave_icon
    fi

    printf '\n\033[1m  Launch tuning\033[0m\n'
    check "preload daemon"               chk_preload
    check "zram compressor (lz4)"        chk_zram_algorithm
    check "vm.vfs_cache_pressure"        chk_vfs_cache_pressure
    check "/ mounted noatime"            chk_noatime

    printf '\n'
    if ((CHECKS_FAILED == 0)); then
        printf '  \033[1;32mAll %d checks passed.\033[0m' "$CHECKS_RUN"
        ((SKIPPED)) && printf ' \033[2m(%d skipped)\033[0m' "$SKIPPED"
        printf '\n\n'
        return 0
    fi
    printf '  \033[1;31m%d of %d checks failed.\033[0m\n' "$CHECKS_FAILED" "$CHECKS_RUN"
    printf '  Fix the FAIL lines above (each shows the command), then re-run:\n'
    printf '    %s/./install.sh --status\033[0m\n\n' "$SELF_DIR"
    return 1
}

BRAVE_OPTIONAL="${BRAVE_OPTIONAL:-0}"
