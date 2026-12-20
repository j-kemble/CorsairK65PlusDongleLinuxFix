# Corsair K65 Plus Wireless dongle fix for Linux

> **Experimental.** Tested on one machine (Zorin OS 18.2, kernel 7.0), where it passed an overnight idle test with the keyboard switched off and on. Only use it if your keyboard shows the symptom below.
>
> The install, reboot and uninstall steps were also run in virtual machines on Debian 13, Ubuntu 24.04, openSUSE Tumbleweed, Arch (GRUB) and Fedora CoreOS (`rpm-ostree`), with a real receiver passed through to each. Fedora Workstation (`grubby`) and the other systems in the table below have not been tested.

> **Ran an earlier version on Omarchy or another Limine system? Do not reboot yet.** Earlier versions wrote a line that stops the system from booting. Update this repository and run `sudo sh corsair-k65-plus-fix.sh install` (or `uninstall`), which removes it. If the system already fails to boot, see [Rescuing a system that does not boot](#rescuing-a-system-that-does-not-boot).

**The problem:** over its 2.4 GHz USB receiver (`1b1c:2b07`), the K65 Plus Wireless stops typing on Linux. The keyboard stays lit, the receiver stays listed, and nothing shows in the kernel log. It works fine on Windows, and unplugging the receiver or running `sudo usbreset 1b1c:2b07` brings it back for a while.

**The fix:** the receiver has three USB interfaces, but Linux only reads the keyboard one unless something opens the others. The likely cause is the receiver queuing data on an interface nobody reads, then going quiet. This sets the kernel's `HID_QUIRK_ALWAYS_POLL` for this one USB ID, so all three are always read. Nothing runs in the background and nothing resets the receiver.

It applies to this receiver on any USB port, and doesn't touch other devices.

## Install

```bash
git clone https://github.com/j-kemble/CorsairK65PlusDongleLinuxFix.git
cd CorsairK65PlusDongleLinuxFix
sudo sh corsair-k65-plus-fix.sh install
```

Reboot, then check it:

```bash
sudo sh corsair-k65-plus-fix.sh status
```

`status` should look like this:

```text
usbhid:   builtin
Fix:      on (stays on after restarts)
Receiver: plugged in (USB bus 1, port 10)
Endpoint 0x81: listening
Endpoint 0x82: listening
Endpoint 0x83: listening
```

`Fix: on` means the running kernel has the always-poll quirk for this receiver. Each `listening` line means the computer is waiting for input on that endpoint. On Limine, a `Next boot` line appears only when something is wrong; do not reboot if it says `DANGER` or `WARNING`. The endpoint lines need `sudo`, debugfs and an xHCI USB controller.

## Uninstall

```bash
sudo sh corsair-k65-plus-fix.sh uninstall
```

Then reboot.

Install and uninstall use `flock` to serialize configuration changes. If a rebuild fails, correct the reported rebuild error and rerun the same command before rebooting (on Limine, a failed `install` removes the setting again, so run `uninstall` until it succeeds). The script records the pending rebuild so it can finish even if the configuration file or line was already removed.

## What it changes

The script checks how your kernel handles the USB keyboard driver (`usbhid`) and picks the right place for the setting.

| System | usbhid | Where the setting goes |
| --- | --- | --- |
| Ubuntu, Zorin, Debian, openSUSE | Module | `/etc/modprobe.d/corsair-k65-plus.conf`, then the initramfs is rebuilt |
| Fedora | Built in | Kernel option, added with `grubby` |
| Fedora Silverblue, Kinoite | Built in | Kernel option, added with `rpm-ostree kargs` |
| Arch with GRUB | Built in | One marked line in `/etc/default/grub` |
| Omarchy (Arch with Limine) | Built in | Its own file, `/etc/limine-entry-tool.d/corsair-k65-plus.conf`, then the boot entries are rebuilt |
| NixOS, systemd-boot, anything else | Built in | Nothing changed. The script prints the option to add yourself |

If the script finds another `usbhid` quirks list in the applicable modprobe configuration or boot options, install stops. Add the Corsair quirk to that existing list so the kernel keeps the other devices' quirks.

### Limine safety checks

A wrong kernel command line can leave a system unable to find its root disk, so on Limine the script:

1. Asks `limine-entry-tool` what the next command line would be, with the change applied only inside a private mount namespace.
2. Stops without changing anything unless `root=`, `cryptdevice=` and the other disk options of the running system are all still there, and the new option is the only difference.
3. After the rebuild, reads the command line back from `limine.conf`. If the rebuild or this check fails during `install`, it removes the setting and rebuilds again.

It never adds to `/etc/default/limine`; the only edit it makes there is removing the line written by an earlier version. It stops if the system is booted from a snapshot.

This was tested in a virtual machine booting through Limine, in BIOS and UEFI mode, with an encrypted btrfs root and Omarchy's initramfs. It has also booted on one physical Omarchy 4.6.1 machine (BIOS mode). Unified kernel images and Secure Boot have not been boot tested.

The script recognizes the original one-line modprobe file and the exact marked lines written by earlier versions. If you have customized these entries, review them before removing the Corsair quirk by hand.

### Manual setup

If `usbhid` is a module, put this in `/etc/modprobe.d/corsair-k65-plus.conf` and rebuild your initramfs:

```text
options usbhid quirks=0x1b1c:0x2b07:0x0400
```

If it is built in, add this kernel option instead:

```text
usbhid.quirks=0x1b1c:0x2b07:0x0400
```

With Limine, put these two lines in `/etc/limine-entry-tool.d/corsair-k65-plus.conf` and run `sudo limine-mkinitcpio`. Limine's configuration is not a shell script, so never put a `#` comment after a value: it becomes part of the command line.

```text
# corsair-k65-plus-fix
KERNEL_CMDLINE[default]+=" usbhid.quirks=0x1b1c:0x2b07:0x0400"
```

Then check that `sudo limine-entry-tool --get-cmdline linux-omarchy` still shows your `root=` option (use your kernel's name) before rebooting.

## Rescuing a system that does not boot

An earlier version of this script leaves a Limine system stopped at `mounting '' on real root`. You do not need to reinstall:

1. Restart, and tap an arrow key repeatedly until the Limine menu appears.
2. Highlight your normal entry (`linux-omarchy` on Omarchy) and press `E`.
3. On the `cmdline:` line, delete this text, including both quotes. Leave everything else.

   ```text
   " usbhid.quirks=0x1b1c:0x2b07:0x0400" # corsair-k65-plus-fix
   ```

4. Press `F10` to boot. This edit lasts for that one boot.
5. In the running system, update this repository, run `sudo sh corsair-k65-plus-fix.sh uninstall`, and check that it says `Done` before rebooting.

## If it still freezes

Run `status` before resetting or replugging the receiver, and include the output if you report it. An endpoint showing `not listening` had no read queued when sampled. The `Fix` line reports the loaded quirk separately.
