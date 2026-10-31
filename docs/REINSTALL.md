# Rebuilding this machine from a wiped drive

The installer reproduces the **desktop layer**. It does not reproduce the
machine itself, and pretending otherwise is how a rebuild turns into an
afternoon of "why is this different". This is the runbook, and the list of what
you have to carry over by hand.

## What the installer reproduces

| Layer | Where |
| --- | --- |
| Void packages (base + reference mirror) | `lib/packages.sh` |
| runit services (`lightdm`, `NetworkManager`, `polkitd`, `alsa`, `chronyd`, `earlyoom`, `dbus`, `udevd`) | `lib/services.sh` |
| MagikOS runtime clone, port patch, sway config | `lib/stage-magikos.sh`, `share/void-port.patch` |
| Nerd Font + `monospace` alias for bar glyphs | `lib/fonts.sh` |
| `uwsm-app` / `systemd-run` / `systemctl` shims, default theme | `lib/shims.sh` |
| Brave Origin as a native `.xbps` | `lib/brave-origin.sh` |
| Steam, Proton-CachyOS, NVIDIA driver, zram | `lib/gaming.sh` |
| Console getty vs LightDM reconciliation | `lib/shims.sh` |

All of it is idempotent: re-running fixes a partial install.

## What it does **not** reproduce

- **Partitioning, filesystem, bootloader.** The Void ISO does that. Nothing
  here touches `/etc/fstab` or GRUB.
- **The user account, hostname, passwords.**
- **`~/.ssh`**, including `id_ed25519_github`. Wipe the drive and the deploy
  key is gone; the repo is public, so clone over HTTPS and re-add the key
  later (see *After the install*).
- **`~/Pictures/Wallpapers`.** `WALLPAPER` defaults to
  `~/Pictures/Wallpapers/Osaka.jpg`; the installer accepts any image in that
  directory, and with none it warns and Sway comes up black.
- **The BORE kernel and `nvidia580*`, unless you opt in.** They come from
  `https://repository.brgv-os.ro/repository-test`, which is host state, not
  repo state. `BRGV_REPO=1` writes `/etc/xbps.d/99-brgv-os.conf` and syncs the
  index first. Without it you get Void's stock `6.18` and the stock `nvidia`
  driver — the machine boots, it just is not this build.
- **`sshd`.** Deliberately not enabled by the installer: opening port 22 with
  an unknown password is the owner's decision.
- **LightDM autologin.** `reconcile_desktop_gettys` *removes* the live-image
  autologin keys; it never sets one. You get the greeter, not a bypass.

## Before you wipe

```sh
cp -a ~/Pictures/Wallpapers /run/media/$USER/backup/
cp -a ~/.ssh              /run/media/$USER/backup/
uname -r                                    # what kernel to expect back
xbps-query -m > /run/media/$USER/backup/packages-before.txt
```

That last file is the useful one: after the rebuild, diff it against
`xbps-query -m` to see anything the package set still misses.

## 1. Install Void

Any normal install works. The ISO's XFCE option is convenient because it
enables NetworkManager/LightDM/polkit for you; a minimal install is fine too,
since the installer now enables the services it needs.

Boot it once and confirm you have a network and `sudo`.

## 2. Get the repo

```sh
git clone https://github.com/ArchMagikXIII/MagikVoidOS.git ~/Projects/MagikVoidOS
cd ~/Projects/MagikVoidOS
```

HTTPS, not `git@github.com:` — the deploy key lived on the drive you just
wiped. SSH works again once you restore `~/.ssh`.

## 3. Run the installer

```sh
BRGV_REPO=1 ./install.sh --dry-run     # read the plan, changes nothing
BRGV_REPO=1 ./install.sh               # prompts for sudo
```

`BRGV_REPO=1` is what makes `linux6.19-cachyos-bore-v3` and `nvidia580*`
resolvable. Skip it if you want stock Void packages — the reference set is
best-effort and will warn about what it cannot find rather than fail.

Then log out and choose **Sway** at the greeter.

## 4. Verify

```sh
./install.sh --status                  # expect all PASS, maybe 1 SKIP
```

Things worth checking by hand:

```sh
uname -r                               # 6.19.10_1-cachyos-bore-v3 if BRGV_REPO=1
ls /var/service                        # lightdm, NetworkManager, polkitd, ...
xbps-query -m | diff - <backup>/packages-before.txt
```

If the BORE kernel is missing, check the repo is actually configured and the
index was synced — a config without a sync looks exactly like a missing
package:

```sh
cat /etc/xbps.d/99-brgv-os.conf
sudo xbps-install -S
xbps-query -R -S linux6.19-cachyos-bore-v3
```

## After the install

```sh
cp -a /run/media/$USER/backup/.ssh ~/ && chmod 600 ~/.ssh/id_ed25519_github
ssh -T git@github.com                  # expect "Hi ArchMagikXIII!"
cp -a /run/media/$USER/backup/Wallpapers ~/Pictures/
git -C ~/Projects/MagikVoidOS config user.email "keeperofabaddon@gmail.com"

# only if you want remote login
sudo ln -sfn /etc/sv/sshd /var/service/sshd
```

Then, optionally, move the wallpaper:

```sh
magikos-theme-bg-set ~/Pictures/Wallpapers/whatever.jpg
```
