# Corsair K65 Plus Wireless dongle on Linux

The K65 Plus can stop sending keystrokes over its 2.4 GHz USB receiver even while the keyboard lights stay on and Linux still lists the receiver. This records a USB power-management workaround tested on Zorin OS 18.2 with Linux `7.0.0-44-generic`. The same keyboard and dongle worked on Windows.

## What the failure looked like

The receiver (`1b1c:2b07`, USB-reported device version `1.68`) stayed registered as a USB keyboard, but its Linux input device produced no data during the freeze. Its own `power/control` was already `on` and its runtime-suspend counter stayed at zero. Replugging the receiver sometimes brought keystrokes back briefly.

## Try keeping both sides of the USB hub awake

This workaround uses an Anker USB-C hub that exposes two devices to Linux, a USB 2 hub (`05e3:0610`) and a USB 3 hub (`05e3:0626`). The receiver used the USB 2 side. The USB 3 side entered runtime suspend with its default power policy.

Use `lsusb` and `lsusb -t` to identify your hub and receiver. Unplugging and reconnecting the hub while watching `journalctl -kf` can show the device paths. In this setup the hub appeared as `1-2` and `2-2`. Substitute the two paths for your hub and confirm they point to the hub before running this command.

```bash
printf 'on\n' | sudo tee /sys/bus/usb/devices/{1-2,2-2}/power/control
```

If the receiver is frozen, unplug only the Corsair dongle for about ten seconds and reconnect it to the hub. Leave the hub connected so the temporary power settings stay in effect. Check the hub state and test typing for at least as long as it usually takes to freeze.

```bash
for hub in 1-2 2-2; do
    cat "/sys/bus/usb/devices/$hub/power/control"
    cat "/sys/bus/usb/devices/$hub/power/runtime_status"
done
```

Each hub device should report `on` and `active`. The temporary setting lasts until the hub is unplugged or the machine reboots. A udev rule can apply it again when the hub reconnects.

## Save the setting on this USB port

If the temporary change helps, save the following example as `/etc/udev/rules.d/99-anker-corsair-usb-power.rules`. It matches the two tested Anker hub IDs on port 2 of controller `0000:00:14.0`. Adjust the hub IDs, USB port suffix, and controller to match your machine. Use `udevadm info -q path -p /sys/bus/usb/devices/1-2` to see the controller and path for a device.

```udev
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", KERNEL=="*-2", KERNELS=="0000:00:14.0", ATTR{idVendor}=="05e3", ATTR{idProduct}=="0610", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", KERNEL=="*-2", KERNELS=="0000:00:14.0", ATTR{idVendor}=="05e3", ATTR{idProduct}=="0626", TEST=="power/control", ATTR{power/control}="on"
```

```bash
sudo udevadm control --reload-rules
```

Reloading applies the rule to future device-add events. To verify it, reconnect the hub to the same port when it is safe to disconnect the devices attached to it, then check that both sides report `on` and `active`.

To undo the persistent setting, delete the rule, reload udev, and reconnect the hub. On the tested machine, both sides originally used `auto`. Writing `auto` to the same two files restores that live setting without reconnecting.

## Test results

| Receiver placement | Anker hub state | Result |
| --- | --- | --- |
| In the Anker hub | Both sides kept awake | Typing still worked after 10 minutes. |
| Directly in motherboard port `1-10` | Connected and kept awake | Typing still worked after 10 minutes. |
| Directly in motherboard port `1-10` | Unplugged | Typing still worked after 15 minutes. The USB 3 root hub was suspended. |

The exact Omarchy fix was unavailable for comparison. The udev rule targets the Anker hub and cannot apply while that hub is unplugged. The specific change responsible for the direct-port recovery remains unconfirmed.

[Linux USB power-management documentation](https://docs.kernel.org/7.0/driver-api/usb/power-management.html)
