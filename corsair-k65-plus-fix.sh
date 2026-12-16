#!/bin/sh
# Keep the Corsair K65 Plus Wireless receiver (1b1c:2b07) fully polled on Linux.
#
#   sudo sh corsair-k65-plus-fix.sh install      apply the setting, then reboot
#   sudo sh corsair-k65-plus-fix.sh status       check it (read-only)
#   sudo sh corsair-k65-plus-fix.sh uninstall    remove it, then reboot
#
# The setting is usbhid's HID_QUIRK_ALWAYS_POLL (0x0400) for this one USB ID.
# Where usbhid is a module it goes in /etc/modprobe.d. Where usbhid is built into
# the kernel, modprobe.d is ignored, so it goes on the kernel command line.

set -u

QUIRK=0x1b1c:0x2b07:0x0400
ARG=usbhid.quirks=$QUIRK
MODPROBE_FILE=/etc/modprobe.d/corsair-k65-plus.conf
GRUB_FILE=/etc/default/grub
LIMINE_FILE=/etc/default/limine
MARK='# corsair-k65-plus-fix'

die() { echo "Error: $*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
run() { echo "+ $*"; "$@" || die "'$1' failed. The setting may not be active after a reboot."; }
need_root() { [ "$(id -u)" = 0 ] || die "run this with sudo or as root."; }

# Print "module" or "builtin".
usbhid_kind() {
    if [ -e /sys/module/usbhid/initstate ]; then
        echo module      # only loadable modules have initstate
    elif [ -d /sys/module/usbhid ]; then
        echo builtin
    elif grep -qs '/usbhid\.ko' "/lib/modules/$(uname -r)/modules.builtin"; then
        echo builtin
    else
        echo module
    fi
}

grub_cfg() {
    for f in /boot/grub/grub.cfg /boot/grub2/grub.cfg; do
        [ -f "$f" ] && { echo "$f"; return 0; }
    done
    return 1
}

# Print how this system takes kernel command line options.
boot_method() {
    if [ -e /etc/NIXOS ]; then echo nixos
    elif have rpm-ostree && [ -e /run/ostree-booted ]; then echo rpm-ostree
    elif have grubby; then echo grubby
    elif [ -f "$LIMINE_FILE" ] && have limine-update; then echo limine
    elif [ -f "$GRUB_FILE" ] && grub_cfg >/dev/null; then echo grub
    else echo manual
    fi
}

rebuild_initramfs() {
    if have update-initramfs; then run update-initramfs -u -k all
    elif have mkinitcpio; then run mkinitcpio -P
    elif have dracut; then run dracut --force --regenerate-all
    elif have mkinitfs; then run mkinitfs
    else
        echo "No known initramfs tool found. If your initramfs contains usbhid, rebuild it yourself."
    fi
}

rebuild_grub() {
    cfg=$(grub_cfg) || die "could not find grub.cfg."
    if have update-grub; then run update-grub
    elif have grub-mkconfig; then run grub-mkconfig -o "$cfg"
    elif have grub2-mkconfig; then run grub2-mkconfig -o "$cfg"
    else die "no grub-mkconfig found. Regenerate $cfg yourself."
    fi
}

# usbhid keeps one quirks list and the last one given wins, so never add a second.
check_conflicts() {
    other=$(grep -sE '^[[:space:]]*options[[:space:]]+usbhid[[:space:]].*quirks=' \
        /etc/modprobe.d/*.conf /usr/lib/modprobe.d/*.conf /lib/modprobe.d/*.conf |
        grep -v "^$MODPROBE_FILE:")
    cmdline=$(tr ' ' '\n' </proc/cmdline | grep '^usbhid\.quirks=' | grep -vxF "$ARG")
    [ -z "$other$cmdline" ] && return
    echo "usbhid quirks are already set on this system:" >&2
    [ -n "$other" ] && echo "  $other" >&2
    [ -n "$cmdline" ] && echo "  kernel command line: $cmdline" >&2
    die "a second list would override the first. Add ,$QUIRK to the existing one instead."
}

manual_help() {
    cat <<HELP
Could not tell how to change this system's boot options, so nothing was changed.
This kernel has usbhid built in. $1 this kernel option yourself, then reboot:

    $ARG

Common places: the "options" line in /boot/loader/entries/*.conf (systemd-boot),
/etc/kernel/cmdline (unified kernel images; rebuild the image afterwards), or
your bootloader's own configuration.
HELP
    exit 2
}

nixos_help() {
    cat <<HELP
NixOS manages boot options declaratively, so nothing was changed. $1 this in your
configuration, run "nixos-rebuild boot", then reboot:

    boot.kernelParams = [ "$ARG" ];
HELP
    exit 2
}

# Append a marked line to a file unless it is already there.
add_marked() {
    grep -qF "$MARK" "$1" && return
    cp -p "$1" "$1.k65-backup" || die "could not back up $1."
    printf '\n%s %s\n' "$2" "$MARK" >>"$1" || die "could not write $1."
    echo "Added the option to $1 (backup: $1.k65-backup)"
}

# Remove the marked line. Returns 1 if there was none.
drop_marked() {
    grep -qsF "$MARK" "$1" || return 1
    sed -i "/$MARK\$/d" "$1" || die "could not edit $1."
    echo "Removed the option from $1"
}

install_fix() {
    need_root
    method=$(boot_method)
    kind=$(usbhid_kind)
    [ "$method" = nixos ] && nixos_help Add
    check_conflicts
    echo "usbhid is $kind; boot options are handled by: $method"

    if [ "$kind" = module ] && [ "$method" != rpm-ostree ]; then
        mkdir -p /etc/modprobe.d || die "could not create /etc/modprobe.d."
        echo "options usbhid quirks=$QUIRK" >"$MODPROBE_FILE" || die "could not write $MODPROBE_FILE."
        echo "Wrote $MODPROBE_FILE"
        rebuild_initramfs
    else
        case $method in
            rpm-ostree) run rpm-ostree kargs --append-if-missing="$ARG" ;;
            grubby) run grubby --update-kernel=ALL --args="$ARG" ;;
            limine)
                add_marked "$LIMINE_FILE" "KERNEL_CMDLINE[default]+=\" $ARG\""
                run limine-update ;;
            grub)
                add_marked "$GRUB_FILE" "GRUB_CMDLINE_LINUX=\"\${GRUB_CMDLINE_LINUX:-} $ARG\""
                rebuild_grub ;;
            *) manual_help Add ;;
        esac
    fi
    echo "Done. Reboot, then run: sudo sh $0 status"
}

uninstall_fix() {
    need_root
    method=$(boot_method)
    [ "$method" = nixos ] && nixos_help Remove
    removed=
    if [ -e "$MODPROBE_FILE" ]; then
        rm "$MODPROBE_FILE" || die "could not remove $MODPROBE_FILE."
        echo "Removed $MODPROBE_FILE"
        rebuild_initramfs
        removed=1
    fi
    if drop_marked "$LIMINE_FILE"; then run limine-update; removed=1; fi
    if drop_marked "$GRUB_FILE"; then rebuild_grub; removed=1; fi
    case $method in
        rpm-ostree) run rpm-ostree kargs --delete-if-present="$ARG"; removed=1 ;;
        grubby) run grubby --update-kernel=ALL --remove-args="$ARG"; removed=1 ;;
    esac
    if [ -z "$removed" ]; then
        grep -qF "$ARG" /proc/cmdline && manual_help Remove
        echo "Nothing to remove."
        return
    fi
    echo "Done. Reboot to finish."
}

# The host is polling an endpoint when its transfer ring has something queued.
show_polling() {
    if [ "$(id -u)" != 0 ]; then
        echo "Polling:  run with sudo to check"
        return
    fi
    for name in /sys/kernel/debug/usb/xhci/*/devices/*/name; do
        [ -r "$name" ] && [ "$(cat "$name")" = "$1" ] || continue
        slot=${name%/name}
        for pair in 0x81:ep02 0x82:ep04 0x83:ep06; do
            ring=$slot/${pair#*:}
            [ -r "$ring/enqueue" ] || continue
            if [ "$(cat "$ring/enqueue")" != "$(cat "$ring/dequeue")" ]; then
                echo "Endpoint ${pair%:*}: polling"
            else
                echo "Endpoint ${pair%:*}: NOT polling"
            fi
        done
        return
    done
    echo "Polling:  unavailable (needs debugfs and an xHCI USB controller)"
}

status() {
    rc=1
    echo "usbhid:   $(usbhid_kind)"
    if grep -qsiE '0x1b1c:0x2b07:0x0*400(,|$)' /sys/module/usbhid/parameters/quirks; then
        echo "Setting:  active"
        rc=0
    else
        echo "Setting:  NOT active (install it, then reboot)"
    fi
    for dev in /sys/bus/usb/devices/*; do
        [ "$(cat "$dev/idVendor" 2>/dev/null):$(cat "$dev/idProduct" 2>/dev/null)" = 1b1c:2b07 ] || continue
        echo "Receiver: found on USB port ${dev##*/}"
        show_polling "${dev##*/}"
        return $rc
    done
    echo "Receiver: not plugged in"
    return $rc
}

case ${1:-} in
    install) install_fix ;;
    uninstall) uninstall_fix ;;
    status) status ;;
    *) echo "Usage: sudo sh $0 install|status|uninstall" >&2; exit 64 ;;
esac
