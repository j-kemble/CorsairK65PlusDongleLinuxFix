# Corsair K65 Plus Wireless dongle fix for Linux

The K65 Plus Wireless can stop typing over its 2.4 GHz USB receiver (`1b1c:2b07`) on Linux. The keyboard stays lit, the receiver stays listed, and nothing appears in the kernel log. The same keyboard and receiver work on Windows.

This fix makes Linux read all of the receiver's USB interfaces all the time. It uses a setting already in the kernel, `HID_QUIRK_ALWAYS_POLL`, applied to this one USB ID. Nothing runs in the background and nothing resets the receiver.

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

You should see `Setting: active` and all three endpoints (`0x81`, `0x82`, `0x83`) listed as `polling`.

To undo it, run this and reboot:

```bash
sudo sh corsair-k65-plus-fix.sh uninstall
```

## What the script changes

The right place for the setting depends on how your kernel was built. The script checks and picks one.

| System | Where the setting goes |
| --- | --- |
| `usbhid` is a module (Ubuntu, Zorin, openSUSE) | `/etc/modprobe.d/corsair-k65-plus.conf`, then the initramfs is rebuilt |
| `usbhid` is built in, with `grubby` (Fedora) | Kernel option added with `grubby` |
| `rpm-ostree` systems (Silverblue, Kinoite) | Kernel option added with `rpm-ostree kargs` |
| `usbhid` is built in, with Limine and `limine-update` (Omarchy) | One marked line in `/etc/default/limine` |
| `usbhid` is built in, with GRUB (Arch) | One marked line in `/etc/default/grub` |
| NixOS, systemd-boot and anything else with `usbhid` built in | Nothing is changed. The script prints the option to add yourself |

On kernels with `usbhid` built in, a file in `/etc/modprobe.d` is silently ignored. The script stops without changing anything if you already have other `usbhid` quirks, because a second list would override the first.

### Manual setup

If `usbhid` is a module, put this in `/etc/modprobe.d/corsair-k65-plus.conf` and rebuild your initramfs:

```text
options usbhid quirks=0x1b1c:0x2b07:0x0400
```

If it is built in, add this kernel option:

```text
usbhid.quirks=0x1b1c:0x2b07:0x0400
```

## Why this should work

The receiver has three USB interfaces:

| Interface | Input endpoint | Purpose |
| --- | --- | --- |
| 0 | `0x81` | Keyboard, media keys and mouse |
| 1 | `0x82` | Corsair-specific |
| 2 | `0x83` | Corsair-specific |

Linux normally reads a HID interface only while something has it open. The desktop opens interface 0, and usually nothing opens the other two. The likely cause of the freeze is that the receiver queues data on one of those unread interfaces and then stops sending keystrokes.

Related evidence:

- A [2015 kernel commit](https://github.com/torvalds/linux/commit/282bf1fe6dca) describes this failure on the Corsair K95 RGB, where unread data on endpoints `0x82` and `0x83` stops the keyboard responding. It uses the same setting. Several other Corsair devices have it in the kernel today, but `1b1c:2b07` does not.
- A [Keychron 2.4 GHz receiver](https://github.com/Keychron/qmk_firmware/issues/532) has a similar Linux-only failure, and its reporter confirmed that the same setting fixes it.
- Other K65 Plus owners report [dongle dropouts on Linux but not Windows](https://github.com/ckb-next/ckb-next/issues/1060).

USB autosuspend does not explain the freezes seen here. The receiver had never been suspended when they happened.

## Test status

| Check | Result |
| --- | --- |
| Setting loads on Zorin OS 18.2, kernel `7.0.0-44-generic`, receiver version `1.68` | Confirmed |
| Survives a night idle with the keyboard off, then back on | In progress |
| Script on other distros | Tested with simulated systems only, not real installs |

The cause is still an inference: nobody has captured the receiver jamming on an unread interface. Reports from other machines are welcome. Please include your distro and the output of `status`.

If typing still freezes with the setting active, run `status` before resetting or replugging the receiver. `sudo usbreset 1b1c:2b07` has brought typing back without unplugging it.
