# Corsair K65 Plus Wireless dongle fix for Linux

> **Experimental.** Tested on one machine (Zorin OS 18.2, kernel 7.0), where it passed an overnight idle test with the keyboard switched off and on. Only use it if your keyboard shows the symptom below.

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

`Setting: active` means the running kernel exposes the always-poll quirk for this receiver. When xHCI debugfs is available, the script also shows a snapshot of queued transfers for endpoints `0x81`, `0x82`, and `0x83`.

## Uninstall

```bash
sudo sh corsair-k65-plus-fix.sh uninstall
```

Then reboot.

Install and uninstall use `flock` to serialize configuration changes. If a rebuild fails, correct the reported rebuild error and rerun the same command before rebooting. The script records the pending rebuild so it can finish even if the configuration file or line was already removed.

## What it changes

The script checks how your kernel handles the USB keyboard driver (`usbhid`) and picks the right place for the setting.

| System | usbhid | Where the setting goes |
| --- | --- | --- |
| Ubuntu, Zorin, Debian, openSUSE | Module | `/etc/modprobe.d/corsair-k65-plus.conf`, then the initramfs is rebuilt |
| Fedora | Built in | Kernel option, added with `grubby` |
| Fedora Silverblue, Kinoite | Built in | Kernel option, added with `rpm-ostree kargs` |
| Arch with GRUB | Built in | One marked line in `/etc/default/grub` |
| Omarchy (Arch with Limine) | Built in | One marked line in `/etc/default/limine` when an explicit default command line already exists |
| NixOS, systemd-boot, anything else | Built in | Nothing changed. The script prints the option to add yourself |

If the script finds another `usbhid` quirks list in the applicable modprobe configuration or boot options, install stops. Add the Corsair quirk to that existing list so the kernel keeps the other devices' quirks.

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

## If it still freezes

Run `status` before resetting or replugging the receiver, and include the output if you report it. An endpoint showing `no transfer observed` had equal queue positions when sampled. The `Setting` line reports the loaded quirk separately.
