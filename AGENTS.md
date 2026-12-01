# AGENTS.md

Working notes for this repo. Read this before changing anything.

## What this repo is

An unofficial port of [MagikOS](https://github.com/ArchMagikXIII/MagikOS)
from Arch/CachyOS to Void Linux. MagikOS ships a Sway + Quickshell desktop
with a large shell-script layer (`magikos-*`) that assumes pacman and a
`/usr/share/magikos` install prefix. This repo installs the upstream runtime
on Void with xbps and an unprivileged prefix.

## Layout

```
install.sh                  entry point (idempotent, sudo-aware, --dry-run/--status)
lib/common.sh               logging, Void detection, sudo, ensure_dir/ensure_paths
lib/packages.sh             curated Void package set + reference-host mirror
lib/services.sh             runit service enablement (greeter, NM, polkitd, ...)
lib/fonts.sh                Nerd Font install + fontconfig alias for bar glyphs
lib/shims.sh                uwsm-app/systemd-run substitutes + default theme
lib/stage-magikos.sh        clone upstream, apply port patch, patch sway, set env
lib/status.sh               the checks behind `install.sh --status`
lib/brave-origin.sh         build Brave Origin as a native Void package
scripts/build-brave-origin  CLI wrapper for the above
lib/tuning.sh               preload + vm sysctl + noatime launch-latency tuning
scripts/apply-launch-tuning  apply the tuning on its own (sudo)
share/void-port.patch       the 25-file Void port, as a git patch
docs/PORTING-NOTES.md       what was changed upstream and why
```

The MagikOS runtime itself is **not** vendored here. It is cloned at install
time to `$MAGIKOS_HOME` (default `~/.local/share/magikos`) so upstream updates
flow through normally.

## Target environment

Void Linux, x86_64. Verified on Void with sway + quickshell 0.3.1.

**Bare metal is the reference host.** The earlier work in this repo was done on
a QXL paravirtual VM with no usable 3D; this is an Inspiron 5559 with Intel HD
Graphics 520, a real `/dev/dri/card0`, and hardware rendering. Treat what is
observed here as truth and re-check anything that came from the VM before
relying on it -- the VM-only notes are marked below and are the ones most likely
to mislead.

## Git access (SSH)

`origin` is `git@github.com:ArchMagikXIII/MagikVoidOS.git`, i.e. push/fetch
over SSH. Agents working this repo may use the maintainer's dedicated deploy
key instead of prompting for credentials:

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDCzrSNvMnFrDbEf3SeY7BAj+lK5enoJtUlbS+9+d1uP magikxiii@void-magikos-void
```

The private half is **never** in this repo. It lives only on the maintainer's
machine at `~/.ssh/id_ed25519_github`, mode `0600`, with a matching
`~/.ssh/config` entry:

```sshconfig
Host github.com
    IdentityFile ~/.ssh/id_ed25519_github
    IdentitiesOnly yes
    AddKeysToAgent yes
```

If that file is missing, generate a fresh ed25519 pair locally and have the
maintainer add only its **public** half as a deploy key with write access. Never
paste private key material into the repo or into chat; there is nothing to
recover from a lost private key, so rotate instead. Rotate the deploy key by
editing `Settings > Deploy keys` on the repo, not by committing a new one here.

## Rules for changing this repo

1. **Never require root for the MagikOS runtime.** It stages to
   `$MAGIKOS_HOME` under `$HOME`. Root is only for xbps and `/opt`.
2. **Patch the staged source, not just the user copy.**
   `magikos-refresh-sway` copies `$MAGIKOS_HOME/config/sway` over
   `~/.config/sway`. If only `~/.config/sway` is patched, the next refresh
   silently reverts the port. `apply_sway_overrides` always runs on both.
3. **`is_void()` must not check `/etc/xbps`.** Void has `/etc/xbps.d` and
   `/var/db/xbps`. The `/etc/xbps` check looks plausible and is always false.
4. **Guard every Void package-name assumption, and never guess a name.** Use
   `xbps-query -R -S <pkg>` for existence: `-R -S` is an exact pkgname lookup.
   Do **not** use `-Rs`, which searches name *and description*, so `qt6` matches
   `AppStream-qt` and a bogus name can still return rows. Name mapping that
   matters: `cups-libs`->`libcups`, `gtk3`->`gtk+`,
   `font-liberation-ttf`->`liberation-fonts-ttf`, `dejavu-ttf`->`dejavu-fonts-ttf`,
   `waybar`->`Waybar`, `qt6-qtdeclarative`->`qt6-declarative`,
   `qt6-qtwayland`->`qt6-wayland`, `qt6-qtmultimedia`->`qt6-multimedia`.
   Void ships **no per-QML-module packages** (`qml6-module-*` does not exist);
   QML imports live inside `qt5-declarative` / `qt6-declarative`.
   `verify_package_names()` in `lib/packages.sh` enforces this before any
   install.
5. **`xbps-install -y a b c` is one transaction.** One unresolvable name
   aborts the whole thing, so a single typo silently installs *nothing* while
   the installer still reports success. This is exactly how `quickshell` went
   missing on a fresh machine. Always `verify_package_names` first.
   The one deliberate exception is `VOID_REFERENCE_PACKAGES`, which mirrors
   the maintainer's host: `install_reference_packages` filters it through
   `pkg_available` and warns about what it skips, because a CachyOS kernel that
   only exists on that host must not abort the base transaction.
6. **Test without root.** `--destdir` for the Brave builder and `--dry-run`
   for the installer exist so changes can be validated unprivileged.
7. **`--dry-run` must not touch the filesystem.** Every mutation goes through
   `_c` or an explicit `((DRY_RUN))` branch. A `mkdir` that is not guarded is
   a bug: it creates directories for real while claiming nothing changed.
8. **Never claim success the installer did not achieve.** Step failures set a
   nonzero `rc`, and `status_report` runs at the end of every install so the
   user gets a PASS/FAIL verdict rather than a cheerful "Done". A check that
   cannot run should `echo "skip <reason>"`, not silently pass.
10. **Every failing check must name its fix.** Set `CHECK_HINT` with the exact
   command. A FAIL that does not say what to do is worse than no check.
   `check()` must therefore run the check function **in the current shell**;
   `out="$("$@" 2>&1)"` runs it in a subshell and silently discards
   `CHECK_HINT`, so every FAIL renders with an empty fix. Capture stdout to a
   temp file instead.

## Verification commands

```sh
bash -n install.sh lib/*.sh scripts/build-brave-origin   # syntax
./install.sh --status                                    # every check
./install.sh --dry-run --no-packages                     # preflight + staging plan
./scripts/build-brave-origin --destdir /tmp/bs           # brave packaging, no root
WLR_BACKENDS=headless WLR_RENDERER=pixman \
    sway --validate -c ~/.config/sway/config             # sway config
```

After any change to the Sway overrides, re-run `./install.sh --no-packages`
so both the user copy and the staged source stay in sync (see rule 2).

`--status` groups checks as System / MagikOS runtime / Sway session /
Quickshell+env / Brave Origin. Brave checks only appear once brave-origin
exists, so an optional component never reads as a failure.

Full session smoke test:

```sh
sway --validate -c ~/.config/sway/config     # must exit 0
# log out, choose Sway, then:
magikos-version
magikos-toggle-bar
grep ERROR ~/.local/state/magikos/quickshell.log
```

A clean shell log has **no ERROR lines**. A `pipewire` ERROR is no longer
"expected no-audio noise" here: since the session-audio block this host has
working audio, so a pipewire ERROR means the daemons failed to start or
connect and is a real failure (the `chk_shell_log` exemption was removed
accordingly; `MESA` errors still belong to the graphics check).

## Gotchas discovered the hard way

- **`ls dir/*.ttf dir/*.otf` exits non-zero when either glob matches
  nothing.** The Nerd Font zip ships TTF only, so 96 files extracted correctly
  and the step then reported "no font files extracted" and failed. Count with
  `find ... \( -name '*.ttf' -o -name '*.otf' \) | wc -l`.
- **An ignored `_c` return value reports success that did not happen.** The
  Brave install did `_c sudo cp ...` and `_c sudo xbps-install ...`, checked
  neither, then printed "installed". Check the status, and verify the artefact
  on disk (`[[ -x $BRAVE_PREFIX/brave ]]`) rather than trusting the exit code.
- **`grep -c` prints 0 and exits 1 when there are no matches**, so
  `n="$(grep -c x f || echo 0)"` yields the two-line string `0\n0` and blows
  up arithmetic expansion. Use `n="$(grep -c x f)" || n=0`.
- **`sway --validate` needs `WLR_BACKENDS=headless`** — VM ONLY. On the VM the
  paravirtual adapter could not be opened, so plain invocation failed with
  `Unable to create backend`. On bare metal plain `sway --validate -c
  ~/.config/sway/config` exits 0 with no output, so the workaround is not only
  unnecessary there, it actively hides real errors. Try plain first everywhere.
- **The sway entry point is `config`, not `config.conf`.** Copying only
  `*.conf` yields an unusable config dir that fails validation with
  "config not found".
- **`xbps-create` has no `-o` flag.** The output path is derived from `-n` and
  written to the current directory, so run it from the workdir.
- **`xbps-create -D` is dependencies, not version.**
- **`xbps-create -q`** suppresses a per-file `adding ...` line for every
  locale; use it or the output is unusable.
- **`.deb` files are `ar` archives.** Void ships neither `ar` nor `dpkg-deb`,
  and `zstd` may be absent. `lib/brave-origin.sh` parses the ar format in
  Python and extracts `data.tar.xz` with GNU tar.
- **The extracted tar members cannot be listed with `tar -tf`** because the
  `.xbps` is zstd-compressed and `zstd` is missing. Use Python's `tarfile`.
- **GNU tar does not link xz/zstd, it `exec`s them.** A missing decompressor
  gives `tar (child): xz: Cannot exec`, and with tar's status ignored that
  surfaced as the completely unrelated "payload dir not found". So `xz` and
  `zstd` are real package dependencies, not nice-to-haves, and
  `brave_build` now checks for the specific one the member needs and names the
  package to install. Also never force a compressor: let GNU tar auto-detect
  with a plain `tar -xf`, since forcing `--zst` dies without zstd and forcing
  `--xz` dies if the format changes.
- **`zstd` is absent even on a working Void desktop.** Do not assume any
  decompressor is present; verify before depending on it.
- **`sway --validate` exits 0 even when the config failed to load.** It prints
  `[ERROR] ... Error(s) loading config!` and returns success. An exit-code-only
  check reports a broken config as healthy -- this is why a config that
  discarded every keybind went unreported. `chk_sway_validate` greps the output
  for `Error(s) loading config!` as well as checking the exit status.
- **Do not force `WLR_BACKENDS=headless` when validating.** `--validate` only
  parses config, so plain `sway --validate` works even without a usable DRM
  device; forcing a backend that this wlroots lacks fails with
  `Unable to create backend` and no `Error on line`, i.e. no diagnosis. Plain
  first, headless only as a fallback.
- **`xbps-create -D` accepts any dependency string.** A Debian name ships
  silently and only fails at `xbps-install` time. `brave_void_depends` is run
  through `verify_package_names` before packaging.
- **The xbps package index is stale** and `pkg_list_available` under-reports.
- **Installing a package is not enabling its service.** Void has no systemd and
  no enable database: a service runs only when `/etc/sv/<name>` is symlinked
  into `/var/service`. The installer created exactly one (`zramswap`, from
  `lib/gaming.sh`) while the reference host runs fourteen, so a minimal rebuild
  came up at a **text login** with no greeter -- and nothing in `--status`
  said so. `lib/services.sh` now enables the desktop set and `chk_greeter`
  fails loudly when no display manager is linked. This gap is invisible on a
  host built from the Void ISO's XFCE option, which enables them for you.
- **`ImageMagick` is capitalised, and its absence fails soft.** Void's package
  is `ImageMagick` (not `imagemagick`) and provides the v7 `magick` CLI. Six
  scripts drive it -- `magikos-bar-text-color` (samples the wallpaper to pick
  a legible bar colour), `magikos-capture-color`, `magikos-transcode`,
  `magikos-transcode-ascii`, `magikos-plymouth-set`, `magikos-plymouth-preview`
  -- and all of them degrade quietly: `bar-text-color` falls back to a fixed
  colour, the rest do nothing at all. So a host can pass every package and
  status check and still have no image conversion, which is how it went missing
  until a user typed `magick` and got "not found".
- **`libvips` does not ship `vipsthumbnail`.** Void's `libvips` package is the
  shared library only, so a host can have `libvips` installed, pass every
  package check, and still have no `vipsthumbnail`. That matters because
  `magikos-menu-images` drives it to build picker thumbnails, and its row prune
  used to **delete every image whose thumbnail it could not generate** -- so a
  missing thumbnailer did not degrade the pickers, it emptied them. It now falls
  back to ffmpeg then gdk-pixbuf-thumbnailer, and degrades to the unscaled
  original rather than dropping the row. `chk_thumbnail_backend` covers it.
- **`ln` will not create an intermediate path.** `magikos-theme-bg-set` writes
  `current/background` under a `current/` directory nothing creates on a fresh
  install, so the wallpaper silently failed to change *and the script exited 0*.
  Any `ln -nsf` into a state dir needs `mkdir -p` first and a non-zero exit on
  failure.
- **`fastfetch` above the interactive guard runs on every `bash -lc`.**
  `.bash_profile` sources `.bashrc`, and every app launch, theme hook and menu
  action is `bash -lc`, so one misplaced line printed a full banner before each
  of them.
- **A readiness poll must outlast the slowest host.** `magikos-restart-shell`
  allowed 20 x 0.1s = 2s *after* it had already killed the shell, so on a slow
  host a timeout left the session with no shell at all while reporting a tidy
  failure. It now waits on a deadline (`MAGIKOS_SHELL_READY_TIMEOUT`, default
  60s).
- **A config-loss report that says "after a restart" may not be about the
  restart.** The user had to re-fix `~/.config/sway/bindings.conf` after every
  reboot; the reboot was innocent. `install.sh` had run right before it, and
  `stage_sway_user_config` copied all eight templates over the user config
  wholesale (every file in `~/.config/sway` shared one install-second
  timestamp; the user's edit was the newest line). Fixed structurally:
  staging now records a post-override sha256 of each staged file in
  `$MAGIKOS_USER_SWAY/.stage-manifest`; on re-run, files whose current hash
  does not match the record (including files with no record -- pre-existing
  user config from before this change) are skipped, never adopted, and a
  warn names the `diff` when the template has also moved. Template updates
  still propagate to untouched files, and `apply_sway_overrides` still runs
  on both copies (rule 2). Upstream `magikos-refresh-sway` remains a
  documented wholesale overwrite and still will clobber a hand-edit if
  invoked; that would need a port-patch change to soften.
- **Void's installer leaves a getty on the tty LightDM wants.** runsv restarts it
  the moment it is exited, so the user types `exit` two or three times before
  the greeter appears, which reads as "the desktop started late, with errors
  before it". `reconcile_desktop_gettys` (and `scripts/fix-desktop-gettys`)
  disables `agetty-tty1` and cleans the live-image autologin keys, which name a
  user that does not exist and autologin into xfce rather than sway.
- **There is no systemd at all, so all 101 `systemctl` calls fail.** Void runs
  runit as PID 1 and does not even install the `systemctl` binary. The MagikOS
  tree makes 101 calls across 42 files, 46 of them `--user`. Nearly every one
  is `2>/dev/null`-guarded, so nothing is reported and the affected feature
  silently does nothing. `lib/shims.sh` shims `systemctl` rather than editing
  42 files, and the shim holds two rules: it execs the *real* systemctl whenever
  `/run/systemd/system` exists (it sits first on PATH, so otherwise it would
  shadow systemd forever on a host that installs it later), and it never invents
  success. `--user` has no runit equivalent, so those calls keep failing with a
  stated reason instead of silence.
- **runit state is root-only, so an unprivileged `is-active` must say unknown.**
  Void keeps per-service state in `/run/runit/supervise.<name>`, mode 0700
  root, so `sv status` fails for *every* service when called as the user --
  including running ones. The shim reports systemd's exit 4 (unknown) rather
  than 3 (inactive); collapsing them would report a live service as stopped.
  `/var/service` *is* world-readable, so `is-enabled` stays genuinely answerable
  without privilege.
- **A Quickshell agent's own "registered" log line proves nothing.** polkit
  reported no available agent while Quickshell cheerfully logged
  `polkit agent registered`. Before blaming the agent, check the session the
  *requesting* process is in: an agent is registered for one logind session, and
  a request from outside it finds none. `loginctl list-sessions` and
  `awk -F: '/^0::/{print $3}' /proc/$$/cgroup` settle it in one step.

## GPU-less machines

**The original VM had this; the bare-metal host does not.** Bare metal reports
`Intel Corporation Skylake-U GT2 [HD Graphics 520]` from `lspci`, opens
`/dev/dri/card0`, has no ZINK/Vulkan failure in the Quickshell log, and does not
pin software rendering. `detect_no_gpu` correctly returns false there, so the
pinned-renderer path below is now dormant and should stay dormant -- it costs
real performance when it misfires.

The VM that started this had a QXL paravirtual adapter: no usable 3D, so Mesa
selects the ZINK driver, Vulkan init fails with
`VK_ERROR_INITIALIZATION_FAILED`, and Quickshell ends up with no GL context. The
symptom is Sway coming up with no bar and a black screen, which is very hard to
diagnose from the inside.

`detect_no_gpu` (in `lib/status.sh`) detects this two ways: a paravirtual
adapter reported by `lspci` (QXL/bochs/vmware/Cirrus), or a ZINK failure
already present in the Quickshell log. On a match, `apply_sway_overrides`
appends to `environment.conf`:

```
set $WLR_RENDERER pixman
set $LIBGL_ALWAYS_SOFTWARE 1
```

Keep this conservative. A false positive forces software rendering and costs
performance, so require positive evidence rather than inferring from missing
tools (`glxinfo`/`vulkaninfo` are often just not installed). Disable with
`AUTO_SOFTWARE_RENDER=0`.

Verified: with these set, the ZINK errors disappear and the log contains only
the expected no-audio pipewire error.

## Brave Origin

MagikOS binds `brave-origin` and expects a package named `brave-origin-bin`.
That name comes from AUR/CachyOS.

Void ships **no Brave at all** (`void-linux/void-packages` has no
`brave`/`brave-bin` template; Brave's licence is not accepted by Void). Brave
does publish official x86_64 `.deb` and `.rpm` builds on GitHub releases,
including a first-party `brave-origin` build.

So we repackage that prebuilt binary instead of compiling:

- payload relocated `/opt/brave.com/brave-origin` -> `/opt/brave-origin`
- `/usr/bin/brave-origin` (the name MagikOS resolves) plus `-stable`
- icon installed to `hicolor/256x256/apps/brave-origin.png` (the deb ships
  none, though the desktop entry references one)
- real `.xbps` via `xbps-create`, with Void-named deps

Version selection: with no pin, `brave_build` resolves the newest GitHub
release. A `BRAVE_VERSION` in the environment or a `--version X.Y.Z` flag
overrides that, and an old usage example with a concrete version used to make
people rebuild 1.96.60 forever -- always check
`./scripts/build-brave-origin --print-version` on a new checkout before building.

`xbps-create -D` accepts *any* dependency string without complaint, so Debian
names survive into the package and only explode later at `xbps-install` time,
long after the build was reported successful. `brave_void_depends` therefore
runs through `verify_package_names` before packaging. The Debian->Void
mappings it needed: `cups-libs`->`libcups`, `gtk3`->`gtk+`,
`font-liberation-ttf`->`liberation-fonts-ttf`.

Compiling Chromium from source is not viable here (6 cores / 7.8 GiB / 33 GiB;
a Chromium build wants far more). Repackaging needs only curl + python3.

The sandbox works via unprivileged user namespaces on this host
(`max_user_namespaces = 31630`), so `chrome-sandbox` does not need setuid.

## App launching: uwsm-app and systemd-run do not exist on Void

**This is the "apps are launching but nothing happened" bug.** 26 `magikos-*`
scripts launch apps through `uwsm-app -- <cmd>`, and 6 more use `systemd-run
--user ... --scope`. Void uses runit: no `systemd-run`, and no `uwsm` package.
Every one of those call sites is backgrounded with `>/dev/null 2>&1 &`, so the
failure is discarded and the shell just reports "launching X".

Confirmed on the default line of `magikos-launch-or-focus` (`bin/magikos-launch-or-focus:20`):

```
setsid: failed to execute uwsm-app: No such file or directory
```

Upstream is not at fault and there is no file to copy. `uwsm-app` comes from
Arch's `uwsm` package and `systemd-run` from systemd itself; neither is in the
MagikOS git tree:

```
git ls-files -s | awk '$1=="100755"' | grep -E 'uwsm|systemd-run'   # empty
```

Upstream *does* ship `default/uwsm/`, but that is session config: a shell
snippet `default/uwsm/env.d/10-magikos` that the uwsm daemon sources when it
starts apps. Without uwsm nothing sources it. `default/systemd/user/*.service`
is dead for the same reason -- 8 units never run, including
`magikos-fcitx5.service`, so **fcitx5 never starts** and XCompose CapsLock
sequences do nothing. Those units are still unported.

`lib/shims.sh` installs `uwsm-app` and `systemd-run` into `$MAGIKOS_HOME/bin`,
which `environment.conf` already puts on PATH, so all 32 call sites are fixed
without touching upstream. What those tools provide is process *scoping*; with
no user systemd there is no unit to join, so `setsid` is a faithful substitute
rather than a stub. Both the immediate (`--scope`) and `--on-active=N` timer
forms are handled. `chk_launch_shims` verifies they exist **and** that PATH
resolves to ours -- a shim shadowed further down PATH fails exactly as badly as
no shim.

Note `jq` is bundled at `$MAGIKOS_HOME/bin/jq`, not system-wide, so do not
"clean up" PATH by removing that directory while testing: `jq`-based scripts
fail first and mask the thing being tested.

## Pickers need a theme

The wallpaper and theme pickers were never broken. Both read from theme state:

- `shell/plugins/background/Background.qml:113` runs `magikos-theme-bg-switcher`
- `shell/plugins/background/Background.qml:119` runs `magikos-theme-switcher`
- both shell out to `magikos-menu-images`, which drives the picker over
  `magikos-shell image-selector` IPC (that IPC works fine)

MagikOS ships 22 themes but installs **none**. With `theme.name` missing,
`~/.local/state/magikos/current/theme/backgrounds` does not exist, so the
wallpaper picker opens with 0 rows and the theme picker looks inert. The
symptom reads as "broken picker" rather than "no theme chosen yet".
`ensure_default_theme` applies `catppuccin` (overridable with
`MAGIKOS_DEFAULT_THEME`) and never overrides an existing choice; `chk_theme`
detects the empty case.

Verify with `cat ~/.local/state/magikos/current/theme.name` and
`ls ~/.local/state/magikos/current/theme/backgrounds | wc -l` (expect > 0).

### Qt6 cannot decode the .webp backgrounds without a plugin

All 22 themes ship their backgrounds as `.webp`, and Qt6 decodes WebP through a
*plugin*. Void's `qt6-base` installs only gif/ico/jpeg/svg:

```
ls /usr/lib/qt6/plugins/imageformats/   # libqgif libqico libqjpeg libqsvg
```

so `Background.qml` logs, repeatedly and then around a crash:

```
WARN scene: QML QQuickImage at .../plugins/background/Background.qml[263:9]:
     Error decoding: file:///.../background-transitions/next-*.webp:
     Unsupported image format
```

The picker lists the images and selection appears to succeed, but nothing ever
paints -- so a second, independent reason the wallpaper picker looks broken.
`qt6-imageformats` provides `imageformats/libqwebp.so` and is now in
`lib/packages.sh`. `chk_qt_webp` checks for the plugin rather than decoding a
file, because a broken or missing plugin still *lists* the file fine.

Note `chk_shell_log` counts the single `Quickshell has crashed` line as a FAIL
even though the shell auto-restarts; that is intentional. One crash was seen
while switching themes with the WebP plugin missing, but it has not reproduced
in a loop, so treat it as a lead, not an established cause.

- **`quickshell.log` is append-only, so a whole-file grep never clears.**
  `chk_shell_log` originally counted every `ERROR` ever written, so one crash
  made it FAIL permanently -- after the cause was fixed and the shell was
  healthy -- which reads as "I fixed it and it still says broken". It now
  scans only from the last `Launching config:` line, i.e. the current run.
  Keep any check over an append-only log scoped to the current run.

## Shell fonts

The bar draws Nerd Font codepoints using the *default* Qt family:
`Style.qml:227` sets `fontFamily: "monospace"`. Upstream Arch/CachyOS ships
Nerd Fonts so `monospace` happens to resolve to one; on Void it resolves to
DejaVu Sans Mono, which has no private-use glyphs, and every icon becomes a
tofu box.

So installing a Nerd Font is necessary but **not sufficient** -- `lib/fonts.sh`
also writes `~/.config/fontconfig/conf.d/99-magikos-nerd.conf` so `monospace`
wins the match. `chk_shell_font` verifies the resolved family.

Void's `nerd-fonts-ttf` is an every-family aggregator: **1517 MB** to download,
**7447 MB** installed, for the one family used. That is also why an earlier
installer "failed to download the fonts". `lib/fonts.sh` instead fetches
`JetBrainsMono.zip` (~128 MB) from nerd-fonts releases, cached under
`$TMPDIR`, unpacked with `python3 -m zipfile` (Void has no `unzip`
dependency; `python3` is already a bootstrap tool).

## Keybinds

Keybinds live in `~/.config/sway/bindings.conf`, which `config` includes --
the `config` file itself has zero `bindsym` lines. When `sway --validate`
fails, sway discards the whole config *including every include*, so the user
loses keybinds, output config and autostart simultaneously. That single
failure presents as "my desktop came up but nothing is bound".

`chk_sway_validate` therefore reports the offending file and line parsed from
sway's `Error on line N ...(file)` output, and `chk_sway_keybinds` counts
`bindsym` lines so a silently-empty bindings file is caught.

## Deliberately not ported

These are left as upstream no-ops or documented gaps, on purpose:

- **AUR** (`magikos-pkg-aur-add`, `-update-aur-pkgs`). No Void equivalent.
  They print an explanation instead of failing silently.
- **`magikos-reinstall-pkgs`**. Upstream `magikos-base.packages` is 206
  CachyOS packages (`cachyos-*`, `brave-origin-bin`) that cannot resolve on
  Void. `lib/packages.sh` is the curated replacement.
- **`magikos-migrate`.** 64 migrations, 10 of which write to `/etc` with
  sudo. Not installed or auto-enabled; audit before running.
- **Adaptive tiling.** Upstream `autostart.conf:6` execs
  `~/.venvs/autotiling/bin/autotiling`, which ships nowhere. Commented out;
  default Sway tiling is used.
- **`magikos-dev-pkg-test`.** Still has a local `pacman -U` branch.

## Known pre-existing upstream bugs

Five scripts fail `bash -n` in unmodified upstream. Not our regressions, not
fixed here:

```
bin/magikos-agent-usage-claude
bin/magikos-agent-usage-codex
bin/magikos-agent-usage-fireworks
bin/magikos-dev-font
bin/magikos-file-select
```

## Git remotes and credentials

Two repos, deliberately on different transports:

| repo | remote | why |
| --- | --- | --- |
| this port (`~/magikos-void`) | `git@github.com:ArchMagikXIII/MagikVoidOS.git` (SSH) | we push to it |
| MagikOS runtime (`$MAGIKOS_HOME`) | `https://github.com/ArchMagikXIII/MagikOS` (HTTPS) | we only fetch; keeps GitHub auth from ever blocking `magikos-update` |

### SSH key

Auth to GitHub uses an ed25519 key, **not** a token.

```
private key  ~/.ssh/id_ed25519_github    (mode 600)
public key   ~/.ssh/id_ed25519_github.pub (mode 644)
config      ~/.ssh/config -> Host github.com pins this key, IdentitiesOnly yes
fingerprint SHA256:zcOocN8ytLuOw+E7XVYQpWKoduLQviimYfKi2bDunW4
comment     magikxiii@void-magikos-void
```

The public key starts `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDCzrSN...` and is
registered as the repo's **deploy key** on `ArchMagikXIII/MagikVoidOS` (write
access enabled). Verified with `ssh -T git@github.com` -> `Hi ArchMagikXIII!`.
GitHub's ED25519 host key fingerprint is
`SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`; `known_hosts` was seeded
with `ssh-keyscan -t ed25519 github.com`.

The key was regenerated on this host (Dec 1 2026) because `~/.ssh` was absent —
the older deploy key described in previous notes no longer exists anywhere on
this machine, and `origin` had drifted to HTTPS. A fingerprint mismatch means
the running key is not the one GitHub knows: check
`ssh-keygen -lf ~/.ssh/id_ed25519_github.pub` before concluding auth is broken.
The key carries no passphrase; add one with `ssh-keygen -p -f
~/.ssh/id_ed25519_github` if unattended pushes should stop working unattended.

Rules:

1. **Never commit the private key.** Only `.pub` ever goes into a repo, and
   only if someone wants to publish it. `.gitignore` blocks `*.xbps`/`*.deb`;
   scan with `git grep -InE 'PRIVATE KEY|ssh-ed25519 AAAA'` before pushing.
2. **`IdentitiesOnly yes` in `~/.ssh/config`** means new keys will not silently
   displace this one. If auth breaks, check that file before regenerating.
3. **Verify auth before pushing**, not after a failed push:
   `ssh -T git@github.com`.
4. `known_hosts` already has `github.com` (ED25519), so there is no first-run
   prompt.

### Commit identity

`git config user.email` is `magikxiii@localhost`. **GitHub ignores that
address**, so commits do not link to the account or show on the profile. Set a
real address before expecting attribution:

```sh
git -C ~/magikos-void config user.email "you@example.com"
# retroactively fix existing commits:
git -C ~/magikos-void rebase --root --exec \
  'git commit --amend --no-edit --reset-author'
```

## Plan

### Done

- [x] Stage upstream at an unprivileged prefix; verify no `/usr/share/magikos`
- [x] Dual xbps/pacman `magikos-pkg-backend`; verified all primitives
      (682 installed, 45 explicit, 12 orphan, 14,791 available)
- [x] Port 23 pacman-dependent scripts
- [x] Patch Quickshell `AppLibrary.qml` (UWSM) and Dropbox `Service.qml` (Nautilus)
- [x] Patch Sway `MAGIKOS_PATH` + wallpaper + autotiling
- [x] Convert the staged tree to a real git clone so
      `magikos-update-available` works; port preserved as uncommitted changes
- [x] Verify: sway validates (exit 0), Quickshell loads with 0 QML errors,
      `magikos-toggle-bar` exits 0
- [x] Build Brave Origin as a Void package from Brave's official prebuilt deb
- [x] This installer repo + `--dry-run` / `--destdir` unprivileged test paths
- [x] `ensure_dir`/`ensure_paths`: create every needed directory, create nothing
      in `--dry-run`, report unwritable paths with a `chown` fix
- [x] `install.sh --status`: 18 PASS/FAIL/WARN/SKIP checks, each FAIL naming
      its fix; runs automatically after every install
- [x] Auto-pin software rendering on GPU-less machines (fixes the black screen)
- [x] GitHub SSH auth (ed25519 key, pinned in `~/.ssh/config`) and
      `origin` -> `git@github.com:ArchMagikXIII/MagikVoidOS.git`

### Next

- [ ] Ship the icon fonts so Quickshell glyphs render: the shell resolves its
      icon font through `Style.qml` (`barToken("icon-font")`, `iconFont`), and
      the only `font.family` literal in the whole tree is `Liberation Sans`.
      Nothing nerd/icon font is installed yet, so ~24 `iconFont` sites and the
      Nerd Font codepoints in `magikos-menu.jsonc` will fall back to boxes.
      Needs: a Nerd Font (JetBrainsMono Nerd Font / Iosevka Nerd Font).
      `foot` itself is already installed at `/usr/bin/foot`, and
      `xdg-terminal-exec` turns out to be shipped by upstream
      (`$MAGIKOS_HOME/bin`, tracked in the runtime clone), so nothing extra is
      needed for it -- the "Next" bullet listing it predates the staged clone.
- [ ] Install the Void base package set (needs sudo; index sync first)
- [ ] Log into Sway on real hardware and confirm the bar renders (only
      headless/software rendering has been exercised so far)
- [ ] Consider `--repair` to re-run only the failing checks' fixes
- [ ] Install Brave Origin to `/opt` and confirm it launches under Sway
- [ ] Port `magikos-dev-pkg-test` to `xbps-install`
- [ ] Give `magikos-update-available` real xbps update detection (currently
      git-only; xbps updates are invisible to it)
- [ ] Audit the 64 migrations, or gate them behind an explicit opt-in
- [ ] Fix the five upstream `bash -n` failures (propose upstream)
- [x] Decide on UWSM: shimmed `uwsm-app`/`systemd-run` in `lib/shims.sh` (Void cannot
      run uwsm, which requires systemd); 8 `default/systemd/user/*.service`
      units remain dead, incl. `magikos-fcitx5.service`
- [ ] Ship an ISO image, mirroring upstream `iso/`

### Open questions

- Should the Void package set live in this repo or a separate
  `void-packages` fork? A proper `xbps-src` template would give upgrade
  tracking for free, at the cost of depending on `xbps-src`.
- Should `brave-origin` also register with xbps metadata, or stay a plain
  `/opt` install? Currently both: files go to `/opt`, metadata is a real
  `.xbps`, but registration is best-effort.
- 22 themes ship upstream (not 28 as initially assumed); confirm all are
  wanted or pick a curated default set.

### New (gaming stack)

- **`lspci` puts the bus-class word first**: `01:00.0 VGA compatible
  controller: NVIDIA ...` means `grep -qiE 'nvidia.*vga'` NEVER matches a
  real Nvidia line even though it looks right. `detect_nvidia_gpu` greps
  nvidia first, then vga/3d/display on the survivors.
- **A Proton tool-dir name is not derivable from the tag.** The tag is
  `cachyos-11.0-...` and the tarball top dir is `proton-<tag>-<variant>`, so
  constructing `proton-cachyos-$tag-...` yields a `cachyos-cachyos` path that
  never matches what is installed, and the idempotency check re-downloads
  400 MB every run. Read the top dir from `tar -tf | head -1 | cut -d/ -f1`
  instead. Idempotency for an existing install: complete payload PLUS the
  `version` file containing the tag.
- **`--dry-run` must not validate sudo.** `ensure_sudo` behind a plan step
  makes `--dry-run` demand a password and then report failures for actions it
  is not going to do. Every privileged gaming step checks `DRY_RUN` first:
  plan lines, no sudo.
- **Module "built" status must not hang on `sudo -n dkms status`.** Without
  cached creds that call fails and reads as "not built". The built `.ko`
  exists at `/lib/modules/$(uname -r)/**/nvidia.ko*` and is world-readable;
  check that first.
- **runit, not /etc/rc.local**: grep finds no `rc.local` in `/etc/runit/1` on
  Void, so persistent-host settings must be real `/etc/sv` services. zram is
  `/etc/sv/zramswap` (`run` + `finish`), enabled by symlink into
  `/var/service`.

- **`git rebase --root --exec 'amend --reset-author'` rewrites every hash**,
  including diverging from origin/master silently: the same work becomes
  different hashes and the local branch reads 'ahead 30, behind 24' with no
  missing content (verify with `git diff origin/master master --stat` rather
  than trusting the counts). If such a rewrite is ever needed again, do it
  BEFORE the branch is published, or accept a force-with-lease push.

- **Regenerating `share/void-port.patch` needs `git diff --binary --full-index`,
  and untracked runtime files need `git add -N` first.** Plain `git diff`
  writes binary hunks (theme webp/png assets) with *abbreviated* index hashes,
  which `git apply` rejects with "cannot apply binary patch ... without full
  index line" -- and a patch that fails to apply silently leaves a staged tree
  half-ported. Untracked files (e.g. an added theme background) are never part
  of `git diff` at all; `git add -N <path>` marks them intent-to-add so the
  diff carries their real content. After every regeneration, verify by
  capturing the apply's exit code in a fresh `git worktree` and diffing the
  result against the runtime -- never echo a verdict unconditionally, which
  once printed "PATCH OK" after the apply had actually failed.
- **`sh -c 'pgrep ... || daemon'` can be exec-replaced by the spawn
  machinery**: the daemon's argv0 becomes the resolved absolute path with
  PPID 1 (we watched exactly that for a duplicated wireplumber at boot). a
  `pgrep -x <name>` guard misses it; the bracket pattern (`pgrep -f
  'wireplumbe[r]'`) catches both spellings without matching the `sh -c`
  cmdline that contains the pattern itself.

## Session log

- wipe-safety audit, 2026-10-30: after the package mirror the user said the
  laptop is going to their brother and may be wiped, so "the installer installs
  my packages" had to be checked against "the installer reproduces my machine".
  Three real gaps, all silent:
    1. **The running kernel is not from Void.** `uname -r` is
       `6.19.10_1-cachyos-bore-v3` and `nvidia580*` is the driver, both from
       `https://repository.brgv-os.ro/repository-test` via
       `/etc/xbps.d/99-brgv-os.conf` -- host state that nothing in the repo
       wrote. A wiped drive would have booted stock `6.18` with the stock
       `nvidia` driver and only a warning in the log to show for it.
       `BRGV_REPO=1` now writes the config and **syncs the index** before
       `install_reference_packages` filters (a config without a sync looks
       exactly like a missing package).
    2. **No service was ever enabled except zramswap.** `/var/service` on the
       host holds fourteen entries; the installer created one. On a minimal
       Void install that means no greeter, no NetworkManager, no polkitd.
       `lib/services.sh` now enables dbus, udevd, NetworkManager, polkitd,
       lightdm, alsa, chronyd and earlyoom; `sshd` is deliberately excluded
       (opening port 22 is the owner's call) and `--status` gained
       `chk_greeter` so a missing login screen is a FAIL with a fix.
    3. **`alsa-utils` was missing from the list** -- `/etc/sv/alsa` ships in
       it, and here it only arrived as somebody else's dependency.
  Also added `docs/REINSTALL.md`: the wipe-to-desktop runbook, including the
  things the repo cannot carry (disk/GRUB, user account, `~/.ssh` and with it
  the deploy key, `~/Pictures/Wallpapers`, sshd). Corrected two stale "18
  checks" references on the way -- the report has been well past that for a
  while.

- package set mirror, 2026-10-30: the user installed ImageMagick by hand after
  finding `magick` missing, then asked for the installer to match the host.
  `lib/packages.sh` was diffed against `xbps-query -m` (116 manual packages,
  56 in the list). 72 names were added and every one re-verified with
  `xbps-query -R -S`; all resolve on this host, including
  `linux6.19-cachyos-bore-v3` and `nvidia580*`. Portable additions went into
  `VOID_BASE_PACKAGES` (ImageMagick, gum/mise/kitty/tmux/fastfetch/flatpak/
  fish-shell/topgrade/neovim, git/curl/wget/xdg-utils, lightdm + greeter, the
  X packages, udisks2/gvfs/network-manager-applet, the three `void-repo-*`,
  audio/time/power/a11y extras, `Vulkan-Tools`). Host-specific ones went into
  the new `VOID_REFERENCE_PACKAGES` (kernel + headers, GRUB, `nvidia580*`,
  32-bit graphics, LVM/MD/crypt, XFCE), installed through
  `install_reference_packages`, which filters on `pkg_available` and warns
  instead of aborting -- a mirror set is allowed to contain names a clean
  machine cannot resolve, but `xbps-install` is one transaction (rule 5).
  `steam`/`gamemode` were left in `lib/gaming.sh` so `--skip-gaming` keeps its
  meaning. Also dropped a duplicated `qt6-imageformats` entry.

- kitty launch latency, 2026-10-20: the "apps take 1-3 s to open" report was
  one fixed bug plus normal app cost. Full diagnosis in
  `docs/PORTING-NOTES.md`; short version: kitty launches Python at
  optimization level 2, Void ships no `*.opt-2.pyc`, `/usr/lib/kitty` is not
  user-writable, so every launch recompiled ~180 modules (~0.8 s CPU before
  the first frame). Instrument note for the next person: with no `gdb`/`strace`
  on the host and yama=1, an unprivileged ptrace sampler (fork +
  `PTRACE_ATTACH` + `PTRACE_GETREGS` only when `/proc/<pid>/stat` state is R)
  resolves spinning RIPs, and `PYTHONPROFILEIMPORTTIME=1` also applies to
  kitty's embedded interpreter. Fixes shipped: a `kitty` shim in
  `$MAGIKOS_HOME/bin` plus `ensure_kitty_pycache` in `lib/shims.sh`
  (PYTHONPYCACHEPREFIX user cache, self-healing after kitty updates), and
  `chk_kitty_launch_cache` in `lib/status.sh`. Measured 0.92 s -> 0.14 s.

- prime-run, 2026-10-20: the hand-written `prime-run` wrapper from the gaming
  session was a repo gap -- `share/void-port.patch`'s own environment.conf
  comment advertises `prime-run` as the offload wrapper but nothing installed
  it. `lib/gaming.sh` now stages it (same `_prime_run` payload as
  `magikos-prime-run`, which is stricter: `__NV_PRIME_RENDER_OFFLOAD` +
  `__VK_LAYER_NV_optimus`, not just `DRI_PRIME=1` -- the old hand wrapper
  never touched the Vulkan side). Overwriting the hand file with the repo
  content is a strict upgrade; `magikos-prime-run` remains the long-form name.

- Audio outage, day 2: after the reboot, sound died again while `wpctl` *hung*.
  Two user-owned wireplumbers were alive since boot, one orphaned at PPID 1
  with a `/usr/bin/wireplumber` argv0; the thing could not be traced to any
  magikos script, the shim (its `--user` verbs are pure no-ops), the shell
  tree, fish config, or LightDM session hooks. Fixes chosen make the system
  robust to whatever spawner it was: the autostart guard now uses the bracket
  pgrep pattern that catches both argv0 spellings, and a `Hidden=true`
  override at `~/.config/autostart/pipewire.desktop` locks out XDG autostart
  as a second audio source. Sound restored live (single trio, sink back at
  the saved volume) and the whole story is baked into `apply_sway_overrides`.

- Gaming session (HP Pavilion 15-ec1xxx: Ryzen 5 4600H + GTX 1650 hybrid,
  Void + the CachyOS BORE kernel): diagnosed the whole "Void feels slower
  than Arch" report on bare metal. Root causes: the GTX 1650 bound to
  nouveau with only `nvidia-libs-32bit` installed (no driver package, no
  dkms, nonfree repo never enabled), and 8 GB RAM swapping straight to NVMe
  with no zram. Machine gains: CachyOS Proton 11.0 (x86_64_v3) already in
  Steam; NVIDIA driver + gamemode + zram became installer step 5
  (`lib/gaming.sh`) so future installs apply them automatically. Added six
  "Gaming (optional)" `--status` checks. Real bugs found writing it and
  fixed in-line: the lspci word-order bug, the Proton dir-name double
  prefix, dry-run validating sudo, and `sudo -n dkms status` reading as
  "not built". Key facts: every package name verified `-R -S` first
  (nvidia, nvidia-libs, dkms, gamemode set, void-repo-nonfree all OK);
  kernel/headers pkg derived from uname -r works for flavoured and vanilla
  kernels; runit does not source /etc/rc.local.

- Ported the runtime, verified headless.
- Converted the staged copy to a git clone at commit `50c6c926`; port kept as
  25 uncommitted modified files so upstream pulls stay clean.
- Discovered Brave publishes an official `brave-origin` deb; repackaged it.
- Wrote this repo. Fixed four real bugs found by testing the builder:
  missing parent dirs, `xbps-create -o` (does not exist), `-D` misused as a
  version flag, and `is_void()` checking a nonexistent `/etc/xbps`.
- User asked for two things: create missing paths, and make success legible.
  Both exposed real bugs:
    * an unguarded `mkdir` made `--dry-run` write to disk
    * `--dry-run` exited 0, i.e. it reported success having done nothing
    * `stage_env` used a quoted heredoc, so `$HOME` would have been written
      literally instead of expanded
    * `WALLPAPER` was defined in `stage-magikos.sh` but used by
      `ensure_paths` in `common.sh`, which loads first (load-order trap)
- Built `lib/status.sh`. Its first run immediately caught a live problem:
  a ZINK/Vulkan failure from this host's GPU-less QXL adapter, which is why
  Sway was coming up black. Now auto-fixed via pinned software rendering.
- Found a `grep -c` exit-status trap that produced `0\n0` and crashed
  arithmetic expansion inside a check.

- max-performance audit, 2026-11-24: on this host the performance stack is
  healthy -- CPU governor `performance`, hardware rendering (no software pin),
  zram at priority 100, warm kitty pycache, clean shell log, working audio --
  but Proton-CachyOS had never installed. Two bugs in `lib/gaming.sh`, both
  silent because the gaming step is backgrounded and `--status` only looks at
  the compattools dir: (1) `proton_cachyos_url` passed the full tag twice, so
  the filename became `proton-cachyos-cachyos-<ver>-<variant>.tar.xz` (404);
  the upstream tag is `cachyos-11.0-...` but the asset drops that prefix, so
  strip it with `${tag#cachyos-}` for the filename and keep it in the release
  path. (2) the pinned tag `cachyos-11.0-20261014-slr` was deleted by upstream,
  so default to `latest` (a hard pin always goes stale). Extraction also failed
  with `No space left on device` on this host: `/tmp` is a 1.9G tmpfs and
  Proton unpacks past that. Download and extract in a dot-prefixed staging dir
  under `$STEAM_COMPATTOOLS_DIR` (same filesystem as the final tool, so `mv`
  is a rename) and clean it on every failure path. The dry-run branch used to
  call `mktemp -t` before branching, i.e. it wrote to /tmp while claiming to
  change nothing; the mktemp now only runs on the real path. Verified: install
  succeeds, a second run reports "already installed" without re-downloading,
  and `chk_proton_cachyos` is PASS.

- instant-open audit, 2026-11-24: GTK animations were already off (gsettings and
  gtk-3/4 settings.ini), so the remaining delay was all Quickshell QML: 71
  `duration:` declarations (60-950 ms on popup fades, bar colors, panel
  expands, wallpaper crossfade, spinners) across 27 files, plus 7
  `Animation.Infinite` loops. Added `disable_shell_animations` to
  `lib/stage-magikos.sh` (called from `stage_all` right after the port patch, so
  a re-patch cannot restore them) and `chk_no_animations` to `lib/status.sh`.
  The transform is a Python line pass: `duration:` -> 0 except on `property`
  declarations (OSD lifetime, Tray's `animationDuration`) and `JSON.stringify`
  lines, and `Animation.Infinite` -> `loops: 1` so a 0-duration spinner cannot
  hot-loop. DRY_RUN prints a plan and writes nothing. Applied to 29 files; 0
  non-zero durations / infinite loops remain and the shell log is clean.
  Also found `magikos-restart-shell` is broken on Void: it kills the shell then
  spawns `magikos-launch-shell`, which execs `systemd-cat` (absent on Void), so
  the session is left with no bar -- that is how the first restart above failed
  and had to be recovered by launching quickshell by hand. Added a
  `magikos-launch-shell` shim in `lib/shims.sh` that execs quickshell with the
  state-file log, as autostart does; `magikos-restart-shell` now exits 0 and
  relaunches. The shim overwrites the tracked upstream `bin/magikos-launch-shell`,
  so `chk_port_applied` lists that file in its drift report too; every install
  rewrites it, which is the intended behavior.

- launch-latency audit, 2026-12-01: the "7.8 GiB" RAM figure in this file is
  stale for the current host -- `MemTotal` is 3823544 kB (~3.6 GiB), with
  ~585 MiB available and several hundred MB already in zram. That pressure,
  not keybind overhead, is why new apps feel slow: each launch pages binaries
  back in. Added step 6 / `lib/tuning.sh`: install + enable `preload` (Void has
  `preload-0.6.4_12` with a runit service, so no systemd needed), persist
  `vm.vfs_cache_pressure = 50`, add `noatime` to the `/` fstab entry and remount,
  and switch zram from zstd to lz4 (faster page-in, worse ratio). The zram
  reconfigure is a real cycle -- `sv restart` alone cannot change
  `comp_algorithm` while `disksize` is nonzero, so the code swaps off, resets
  `disksize`, then restarts, and verifies against `/sys`. `scripts/apply-launch-tuning`
  applies everything (including the zram cycle) in one sudo prompt;
  `--dry-run` plans it without root. Four new `--status` checks cover it.
  Brave itself remains the largest consumer (~1.1 GiB across 8 processes); no
  repo change can fix a browser with too many tabs.
