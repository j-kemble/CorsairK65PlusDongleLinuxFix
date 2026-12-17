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

You should see `Setting: active` and all three endpoints (`0x81`, `0x82`, `0x83`) as `polling`.

## Uninstall

```bash
sudo sh corsair-k65-plus-fix.sh uninstall
```

Then reboot.

## What it changes

The script checks how your kernel handles the USB keyboard driver (`usbhid`) and picks the right place for the setting.

| System | usbhid | Where the setting goes |
| --- | --- | --- |
| Ubuntu, Zorin, Debian, openSUSE | Module | `/etc/modprobe.d/corsair-k65-plus.conf`, then the initramfs is rebuilt |
| Fedora | Built in | Kernel option, added with `grubby` |
| Fedora Silverblue, Kinoite | Built in | Kernel option, added with `rpm-ostree kargs` |
| Arch with GRUB | Built in | One marked line in `/etc/default/grub` |
| Omarchy (Arch with Limine) | Built in | One marked line in `/etc/default/limine` |
| NixOS, systemd-boot, anything else | Built in | Nothing changed. The script prints the option to add yourself |

If you already have other `usbhid` quirks set, the script stops without changing anything, because a second list would override the first.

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

Run `status` before resetting or replugging the receiver, and include the output if you report it. If any endpoint says `NOT polling`, the setting isn't active.
