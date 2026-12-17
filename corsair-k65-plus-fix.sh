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

USB_ID=1b1c:2b07
QUIRK=0x1b1c:0x2b07:0x0400
ARG=usbhid.quirks=$QUIRK
MODPROBE_FILE=/etc/modprobe.d/corsair-k65-plus.conf
GRUB_FILE=/etc/default/grub
LIMINE_FILE=/etc/default/limine
MARK='# corsair-k65-plus-fix'
MODPROBE_LINE="options usbhid quirks=$QUIRK"
GRUB_LINE="GRUB_CMDLINE_LINUX=\"\${GRUB_CMDLINE_LINUX:-} $ARG\" $MARK"
LIMINE_LINE="KERNEL_CMDLINE[default]+=\" $ARG\" $MARK"
LOCK_FILE=/run/corsair-k65-plus-fix.lock
STATE_DIR=/var/lib/corsair-k65-plus-fix
PENDING_FILE=$STATE_DIR/rebuild-pending

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
run() { printf '+ %s\n' "$*"; "$@"; }
need_root() { [ "$(id -u)" = 0 ] || die "run this with sudo or as root."; }

# Print "module", "builtin", or "unknown".
usbhid_kind() {
    if [ -e /sys/module/usbhid/initstate ]; then
        echo module      # only loadable modules have initstate
    elif [ -d /sys/module/usbhid ]; then
        echo builtin
    else
        modules=/lib/modules/$(uname -r)
        if grep -qs '/usbhid\.ko$' "$modules/modules.builtin"; then
            echo builtin
        elif grep -qsE '/usbhid\.ko(\.[^:]*)?:' "$modules/modules.dep"; then
            echo module
        else
            echo unknown
        fi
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
    if have update-grub; then
        run update-grub
        return
    fi
    cfg=$(grub_cfg) || die "could not find grub.cfg."
    if have grub-mkconfig; then run grub-mkconfig -o "$cfg"
    elif have grub2-mkconfig; then run grub2-mkconfig -o "$cfg"
    else die "no grub-mkconfig found. Regenerate $cfg yourself."
    fi
}

# Print usbhid.quirks arguments from a command line or a bootloader assignment.
quirk_args() {
    awk -F "[[:space:]\"']+" '
        /^[[:space:]]*#/ { next }
        {
            sub(/^[[:space:]]*(GRUB_CMDLINE_LINUX(_DEFAULT)?|KERNEL_CMDLINE(\[[^]]+\])?)[[:space:]]*\+?=[[:space:]]*/, "")
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^#/) break
                if ($i ~ /^usbhid[.]quirks=/) print $i
            }
        }
    ' "$@"
}

reject_other_quirks() {
    other=$(printf '%s\n' "$1" | awk -v arg="$ARG" 'NF && $0 != arg')
    [ -z "$other" ] || die "Found other usbhid quirks in $2:
$other
Review the existing list and merge the Corsair quirk there before installing."
}

boot_args() {
    case $1 in
        rpm-ostree)
            saved=$(rpm-ostree kargs) || return 1
            printf '%s\n' "$saved" | quirk_args ;;
        grubby)
            saved=$(grubby --info=ALL) || return 1
            # Keep only argument records. A value may be the first word in args="...".
            records=$(printf '%s\n' "$saved" | awk '
                /^args=/ { print substr($0, 6); found = 1 }
                END { if (!found) exit 1 }
            ') || return 1
            printf '%s\n' "$records" | quirk_args ;;
        limine)
            config_args "$LIMINE_FILE" /etc/limine-entry-tool.conf /etc/limine-entry-tool.d/*.conf /etc/kernel/cmdline ;;
        grub)
            config_args "$GRUB_FILE" /etc/default/grub.d/*.cfg ;;
        *) config_args /etc/kernel/cmdline /boot/loader/entries/*.conf ;;
    esac
}

config_args() {
    for config do
        if [ -e "$config" ] || [ -L "$config" ]; then
            quirk_args "$config" || return 1
        fi
    done
}

modprobe_args() {
    if config=$(modprobe --showconfig 2>/dev/null); then
        printf '%s\n' "$config" | awk -F "[[:space:]\"']+" '
            { sub(/^[[:space:]]+/, "") }
            $1 == "options" && $2 == "usbhid" {
                for (i = 3; i <= NF; i++)
                    if ($i ~ /^quirks=/) print "usbhid." $i
            }
        '
    else
        # BusyBox modprobe can print the insertion commands without loading modules.
        config=$(modprobe -D usbhid) || return 1
        printf '%s\n' "$config" | awk -F "[[:space:]\"']+" '
            $1 == "insmod" && $2 ~ /\/usbhid[.]ko([.][^[:space:]]+)?$/ {
                found = 1
                for (i = 3; i <= NF; i++)
                    if ($i ~ /^quirks=/) print "usbhid." $i
            }
            END { if (!found) exit 1 }
        '
    fi
}

check_conflicts() {
    if [ "$kind" = module ] && [ "$method" != rpm-ostree ]; then
        options=$(modprobe_args) || die "could not inspect the effective modprobe configuration."
        reject_other_quirks "$options" "modprobe configuration"
    fi
    current_args=$(quirk_args /proc/cmdline) || die "could not read the running kernel command line."
    reject_other_quirks "$current_args" "the running kernel command line"
    saved_args=$(boot_args "$method") || die "could not inspect the saved boot options."
    reject_other_quirks "$saved_args" "the saved boot options"
}

manual_help() {
    cat <<HELP
Automatic boot option editing is unavailable for this configuration.
$1 this kernel option yourself, then reboot:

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

# Serialize changes and remember incomplete rebuilds across invocations.
lock_changes() {
    need_root
    have flock || die "flock is required to serialize configuration changes."
    exec 9>"$LOCK_FILE"
    flock -n 9 || die "another install or uninstall is already running."
}

begin_rebuild() {
    mkdir -p "$STATE_DIR" || die "could not create $STATE_DIR."
    pending_tmp=$(mktemp "$STATE_DIR/.pending.XXXXXX") || die "could not create a rebuild record."
    if ! printf '%s\n' "$1" >"$pending_tmp" || ! mv -f "$pending_tmp" "$PENDING_FILE"; then
        rm -f "$pending_tmp"
        die "could not record the pending rebuild."
    fi
}

finish_rebuild() {
    [ -f "$PENDING_FILE" ] || return 0
    IFS= read -r pending <"$PENDING_FILE" || die "could not read the pending rebuild record."
    case $pending in
        initramfs) rebuild_initramfs ;;
        grub) rebuild_grub ;;
        limine) run limine-update ;;
        *) die "invalid rebuild record in $PENDING_FILE." ;;
    esac || die "the $pending rebuild failed. Retry this command to finish the rebuild before rebooting."
    rm "$PENDING_FILE" || die "could not clear the rebuild record."
    rebuilt=$pending
}

# Only an exact file produced by this script (or the documented manual setup) is managed.
modprobe_state() {
    if [ -L "$MODPROBE_FILE" ]; then
        echo foreign
    elif [ -f "$MODPROBE_FILE" ] && printf '%s\n' "$MODPROBE_LINE" | cmp -s - "$MODPROBE_FILE"; then
        echo managed
    elif [ -e "$MODPROBE_FILE" ]; then
        echo foreign
    else
        echo absent
    fi
}

write_modprobe() (
    umask 022
    temp=$(mktemp "${MODPROBE_FILE}.XXXXXX") || exit 1
    trap 'rm -f "$temp"' EXIT
    printf '%s\n' "$MODPROBE_LINE" >"$temp" &&
        chmod 644 "$temp" &&
        ln -T "$temp" "$MODPROBE_FILE"
)

# Detect and remove the exact line this script writes. Treat modified marks as foreign.
marked_state() {
    if [ ! -e "$1" ] && [ ! -L "$1" ]; then
        echo absent
        return
    fi
    awk -v managed="$2" -v mark="$MARK" '
        $0 == managed { found = 1; next }
        index($0, mark) { foreign = 1 }
        END { print foreign ? "foreign" : (found ? "managed" : "absent") }
    ' "$1"
}

edit_marked() (
    target=$(readlink -f "$1") && [ -f "$target" ] || exit 1
    temp=$(mktemp "${target}.XXXXXX") || exit 1
    trap 'rm -f "$temp"' EXIT
    cp -p "$target" "$temp" || exit 1
    case $3 in
        add)
            if [ ! -e "$1.k65-backup" ] && [ ! -L "$1.k65-backup" ]; then
                cp -p "$target" "$1.k65-backup" || exit 1
            fi
            last=$(tail -c 1 "$temp") || exit 1
            if [ -n "$last" ]; then
                printf '\n' >>"$temp" || exit 1
            fi
            printf '%s\n' "$2" >>"$temp" || exit 1 ;;
        remove)
            grep -vxF -- "$2" "$target" >"$temp" || [ "$?" -eq 1 ] || exit 1 ;;
    esac
    mv -f "$temp" "$target"
)

change_marked() {
    state=$(marked_state "$2" "$3") || die "could not read $2."
    case $4:$state in
        *:foreign) die "found a modified Corsair line in $2. Review it before retrying." ;;
        remove:absent) return 0 ;;
        add:managed) [ "${rebuilt:-}" != "$1" ] || return 0 ;;
    esac
    case $1 in
        limine)
            have limine-update || die "limine-update is required to edit $2."
            if [ "$4:$state" = add:absent ]; then
                # Creating the first default assignment can disable Limine's
                # fallback to /etc/kernel/cmdline or /proc/cmdline.
                limine_has_default || manual_help Add
            fi ;;
        grub)
            if ! have update-grub && ! have grub-mkconfig && ! have grub2-mkconfig; then
                die "a GRUB rebuild command is required to edit $2."
            fi
            if ! have update-grub; then
                grub_cfg >/dev/null || die "could not find grub.cfg."
            fi ;;
    esac
    begin_rebuild "$1"
    if [ "$4:$state" != add:managed ]; then
        edit_marked "$2" "$3" "$4" || die "could not edit $2."
    fi
    finish_rebuild
}

limine_has_default() {
    for config in "$LIMINE_FILE" /etc/limine-entry-tool.conf /etc/limine-entry-tool.d/*.conf; do
        if grep -qsE "^[[:space:]]*KERNEL_CMDLINE\[default\][[:space:]]*\+?=[[:space:]\"']*[^[:space:]\"'#]" "$config"; then
            return 0
        fi
    done
    return 1
}

install_fix() {
    lock_changes
    method=$(boot_method)
    kind=$(usbhid_kind)
    [ "$method" = nixos ] && nixos_help Add
    finish_rebuild
    if [ "$kind" = unknown ] && [ "$method" != rpm-ostree ]; then
        die "could not determine how the running kernel provides usbhid."
    fi
    check_conflicts
    echo "usbhid: $kind. Boot options: $method."

    if [ "$kind" = module ] && [ "$method" != rpm-ostree ]; then
        case $(modprobe_state) in
            foreign) die "$MODPROBE_FILE already contains local configuration. Review it before installing." ;;
            absent)
                mkdir -p "${MODPROBE_FILE%/*}" || die "could not create the modprobe configuration directory."
                begin_rebuild initramfs
                write_modprobe || die "could not create $MODPROBE_FILE."
                echo "Wrote $MODPROBE_FILE"
                finish_rebuild ;;
            managed)
                # Legacy or manual installs may have skipped the initramfs rebuild.
                if [ "${rebuilt:-}" != initramfs ]; then
                    begin_rebuild initramfs
                    finish_rebuild
                fi ;;
        esac
    else
        case $method in
            rpm-ostree)
                run rpm-ostree kargs --append-if-missing="$ARG" || die "rpm-ostree could not add the boot option." ;;
            grubby)
                run grubby --update-kernel=ALL --args="$ARG" || die "grubby could not add the boot option." ;;
            limine) change_marked limine "$LIMINE_FILE" "$LIMINE_LINE" add ;;
            grub) change_marked grub "$GRUB_FILE" "$GRUB_LINE" add ;;
            *) manual_help Add ;;
        esac
    fi
    printf 'Done. Reboot, then run status with this script.\n'
}

uninstall_fix() {
    lock_changes
    method=$(boot_method)
    [ "$method" = nixos ] && nixos_help Remove
    finish_rebuild
    case $(modprobe_state) in
        managed)
            begin_rebuild initramfs
            rm "$MODPROBE_FILE" || die "could not remove $MODPROBE_FILE."
            echo "Removed $MODPROBE_FILE"
            finish_rebuild ;;
        foreign) printf 'Preserving local configuration in %s.\n' "$MODPROBE_FILE" >&2 ;;
    esac
    change_marked limine "$LIMINE_FILE" "$LIMINE_LINE" remove
    change_marked grub "$GRUB_FILE" "$GRUB_LINE" remove
    case $method in
        rpm-ostree|grubby)
            saved_args=$(boot_args "$method") || die "could not inspect the saved boot options."
            if printf '%s\n' "$saved_args" | grep -qxF "$ARG"; then
                case $method in
                    rpm-ostree) run rpm-ostree kargs --delete-if-present="$ARG" ;;
                    grubby) run grubby --update-kernel=ALL --remove-args="$ARG" ;;
                esac || die "could not remove the boot option with $method. Retry uninstall."
                rebuilt=1
            fi ;;
    esac
    if [ -n "${rebuilt:-}" ]; then
        echo "Done. Reboot to finish."
    elif [ "$method" = manual ] && quirk_args /proc/cmdline | grep -qxF "$ARG"; then
        manual_help Remove
    else
        echo "No managed setting found."
    fi
}

# The xHCI positions are read separately and give a snapshot of queued work.
show_polling() {
    if [ "$(id -u)" != 0 ]; then
        echo "Polling:  run with sudo to check"
        return
    fi
    for name in /sys/kernel/debug/usb/xhci/*/devices/*/name; do
        [ "$(cat "$name" 2>/dev/null)" = "$1" ] || continue
        slot=${name%/name}
        for pair in 0x81:ep02 0x82:ep04 0x83:ep06; do
            endpoint=${pair%:*}
            ring=$slot/${pair#*:}
            if ! enqueue=$(cat "$ring/enqueue" 2>/dev/null) ||
               ! dequeue=$(cat "$ring/dequeue" 2>/dev/null) ||
               [ -z "$enqueue" ] || [ -z "$dequeue" ]; then
                printf 'Endpoint %s: queue unavailable\n' "$endpoint"
            elif [ "$enqueue" != "$dequeue" ]; then
                printf 'Endpoint %s: transfer queued\n' "$endpoint"
            else
                printf 'Endpoint %s: no transfer observed\n' "$endpoint"
            fi
        done
        return
    done
    echo "Polling:  unavailable (needs debugfs and an xHCI USB controller)"
}

active_quirk() {
    # The last matching USB ID wins. The third hex digit from the right holds bit 10.
    awk -F, -v id="$USB_ID" '
        BEGIN { split(id, usb, ":") }
        {
            for (i = 1; i <= NF; i++) {
                split(tolower($i), field, ":")
                if (field[1] ~ ("^0x0*" usb[1] "$") &&
                    field[2] ~ ("^0x0*" usb[2] "$") &&
                    field[3] ~ /^0x[0-9a-f]+$/)
                    mask = substr(field[3], 3)
            }
        }
        END {
            if (length(mask) >= 3 && substr(mask, length(mask) - 2, 1) ~ /^[4-7c-f]$/)
                exit 0
            exit 1
        }
    '
}

status() {
    rc=1
    echo "usbhid:   $(usbhid_kind)"
    if ! quirks=$(cat /sys/module/usbhid/parameters/quirks 2>/dev/null); then
        echo "Setting:  unavailable (usbhid parameters could not be read)"
    elif printf '%s\n' "$quirks" | active_quirk; then
        echo "Setting:  active"
        rc=0
    else
        echo "Setting:  inactive (install it, then reboot)"
    fi
    if [ -f "$PENDING_FILE" ]; then
        echo "Rebuild:  pending (retry install or uninstall before rebooting)"
    fi
    found=
    for dev in /sys/bus/usb/devices/*; do
        [ "$(cat "$dev/idVendor" 2>/dev/null)" = "${USB_ID%:*}" ] || continue
        [ "$(cat "$dev/idProduct" 2>/dev/null)" = "${USB_ID#*:}" ] || continue
        echo "Receiver: found on USB port ${dev##*/}"
        show_polling "${dev##*/}"
        found=1
    done
    [ -n "$found" ] || echo "Receiver: not plugged in"
    return "$rc"
}

case ${1:-} in
    install) install_fix ;;
    uninstall) uninstall_fix ;;
    status) status ;;
    *) echo "Usage: sudo sh $0 install|status|uninstall" >&2; exit 64 ;;
esac
