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
#
# A wrong kernel command line can leave a system unable to find its root disk.
# With Limine (Omarchy), the new command line is therefore checked before any
# file changes, and the boot menu is read back after the rebuild.

set -u

USB_ID=1b1c:2b07
QUIRK=0x1b1c:0x2b07:0x0400
ARG=usbhid.quirks=$QUIRK
MODPROBE_FILE=/etc/modprobe.d/corsair-k65-plus.conf
GRUB_FILE=/etc/default/grub
LIMINE_FILE=/etc/default/limine
LIMINE_DIR=/etc/limine-entry-tool.d
LIMINE_DROPIN=$LIMINE_DIR/corsair-k65-plus.conf
MARK='# corsair-k65-plus-fix'
MODPROBE_LINE="options usbhid quirks=$QUIRK"
GRUB_LINE="GRUB_CMDLINE_LINUX=\"\${GRUB_CMDLINE_LINUX:-} $ARG\" $MARK"
# Limine's configuration is not a shell script: a comment after a value becomes
# part of the command line. Keep the comment on a line of its own.
DROPIN_TEXT="$MARK
KERNEL_CMDLINE[default]+=\" $ARG\""
# Earlier versions added this line to $LIMINE_FILE. It stops the system booting.
BROKEN_LINE="KERNEL_CMDLINE[default]+=\" $ARG\" $MARK"
LOCK_FILE=/run/corsair-k65-plus-fix.lock
STATE_DIR=/var/lib/corsair-k65-plus-fix
PENDING_FILE=$STATE_DIR/rebuild-pending

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
run() { printf '+ %s\n' "$*"; "$@"; }
need_root() { [ "$(id -u)" = 0 ] || die "run this with sudo or as root."; }

# True if file $2 holds exactly the text $1 and a final newline. Minimal systems
# may lack cmp, so compare in the shell.
file_is() {
    [ -f "$2" ] || return 1
    [ "$(cat "$2"; echo x)" = "$(printf '%s\n' "$1"; echo x)" ]
}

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
        limine)
            # The Limine steps check the configuration first, then rebuild.
            [ "$method" != limine ] || return 0
            die "a Limine rebuild is pending, but the Limine tools were not found. Do not reboot until it is rebuilt." ;;
        *) die "invalid rebuild record in $PENDING_FILE." ;;
    esac || die "the $pending rebuild failed. Retry this command to finish the rebuild before rebooting."
    rm "$PENDING_FILE" || die "could not clear the rebuild record."
    rebuilt=$pending
}

# Only an exact file produced by this script (or the documented manual setup) is managed.
modprobe_state() {
    if [ -L "$MODPROBE_FILE" ]; then
        echo foreign
    elif file_is "$MODPROBE_LINE" "$MODPROBE_FILE"; then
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

# --- Limine -----------------------------------------------------------------

# Kernels Limine builds boot entries for.
limine_kernels() {
    for dir in /usr/lib/modules/*/; do
        [ -f "${dir}modules.builtin" ] || continue
        pacman -Qqo "${dir}modules.builtin" 2>/dev/null
    done | sort -u
}

# Print the command line Limine would give kernel $1 if $2 were its default
# file and $3 its drop-in directory. Other files are mounted over the real ones
# in a private mount namespace, so nothing on disk changes.
limine_cmdline() {
    if [ "$2" = "$LIMINE_FILE" ] && [ "$3" = "$LIMINE_DIR" ]; then
        output=$(limine-entry-tool --get-cmdline "$1" </dev/null) || return 1
    else
        output=$(unshare -m sh -c '
            mount --bind "$1" "$2" && mount --bind "$3" "$4" &&
                exec limine-entry-tool --get-cmdline "$5"
        ' sh "$2" "$LIMINE_FILE" "$3" "$LIMINE_DIR" "$1" </dev/null) || return 1
    fi
    output=$(printf '%s\n' "$output" | tail -n 1 | awk '{ $1 = $1; print }')
    [ -n "$output" ] || return 1
    printf '%s\n' "$output"
}

# Say why command line $1 might not boot this system; print nothing if it looks
# right. $2 is the running command line, which is known to boot.
cmdline_problem() {
    NEW=$1 RUNNING=$2 awk '
        function key(word) { sub(/=.*/, "", word); return word }
        BEGIN {
            count = split(ENVIRON["NEW"], words, /[ \t]+/)
            for (i = 1; i <= count; i++) {
                if (words[i] ~ /^#/) { print "\"" words[i] "\" would hide everything after it"; exit }
                if (words[i] ~ /^["\047]/) { print "it has a stray quote: " words[i]; exit }
                present[words[i]] = 1
                new[key(words[i])] = words[i]
            }
            count = split(ENVIRON["RUNNING"], words, /[ \t]+/)
            for (i = 1; i <= count; i++) {
                name = key(words[i])
                if (name ~ /^rd[.]luks[.]/ && !(words[i] in present)) {
                    print "it lacks " words[i]; exit
                }
                if (name ~ /^(root|rootflags|rootfstype|cryptdevice|cryptkey|resume|resume_offset)$/)
                    old[name] = words[i]
            }
            for (name in old)
                if (new[name] != old[name]) { print "it lacks " old[name]; exit }
        }
    '
}

without_arg() {
    printf '%s\n' "$1" | awk -v arg="$ARG" '{
        line = ""
        for (i = 1; i <= NF; i++)
            if ($i != arg) line = line (line == "" ? "" : " ") $i
        print line
    }'
}

count_arg() {
    printf '%s\n' "$1" | awk -v arg="$ARG" '{
        for (i = 1; i <= NF; i++) if ($i == arg) found++
    } END { print found + 0 }'
}

dropin_state() {
    if [ -L "$LIMINE_DROPIN" ]; then
        echo foreign
    elif file_is "$DROPIN_TEXT" "$LIMINE_DROPIN"; then
        echo managed
    elif [ -e "$LIMINE_DROPIN" ]; then
        echo foreign
    else
        echo absent
    fi
}

# Set broken and dropin to describe what is on disk now.
limine_inspect() {
    case $(marked_state "$LIMINE_FILE" "$BROKEN_LINE") in
        managed) broken=1 ;;
        absent) broken= ;;
        *) die "found a modified Corsair line in $LIMINE_FILE. Review it before retrying." ;;
    esac
    dropin=$(dropin_state)
    [ "$dropin" != foreign ] || die "$LIMINE_DROPIN already contains local configuration. Review it before retrying."
}

# Stop without changing anything.
refuse() {
    [ -z "$broken" ] || printf 'DO NOT REBOOT until this line is gone from %s, then run limine-update:\n%s\n' \
        "$LIMINE_FILE" "$BROKEN_LINE" >&2
    die "$*
Nothing was changed."
}

# Simulate the change ($1 is add or remove) and stop unless every boot entry
# would still find its disks. Nothing on disk changes here.
limine_check() {
    have limine-entry-tool || refuse "limine-entry-tool is required to check the boot command line."
    have unshare || refuse "unshare is required to check the boot command line."
    running=$(cat /proc/cmdline) || refuse "could not read the running kernel command line."
    case $running in
        *.snapshots/*) refuse "this system is booted from a snapshot. Restore it or boot normally first." ;;
    esac
    kernels=$(limine_kernels)
    [ -n "$kernels" ] || refuse "could not find an installed kernel to check."

    work=$(mktemp -d) || refuse "could not create a temporary directory."
    trap 'rm -rf "$work"' EXIT
    mkdir -p "$LIMINE_DIR" "$work/base.d" || refuse "could not prepare the boot option check."
    cp -a "$LIMINE_DIR/." "$work/base.d/" || refuse "could not copy $LIMINE_DIR."
    rm -f "$work/base.d/${LIMINE_DROPIN##*/}"
    cp -a "$work/base.d" "$work/with.d" || refuse "could not prepare the boot option check."
    printf '%s\n' "$DROPIN_TEXT" >"$work/with.d/${LIMINE_DROPIN##*/}" || refuse "could not prepare the boot option check."
    cp "$LIMINE_FILE" "$work/default" || refuse "could not copy $LIMINE_FILE."
    if [ -n "$broken" ]; then
        grep -vxF -- "$BROKEN_LINE" "$LIMINE_FILE" >"$work/default" || [ "$?" -eq 1 ] ||
            refuse "could not prepare the boot option check."
    fi

    # "without" is the boot configuration minus this fix; "expected" is the goal.
    : >"$work/expected" && : >"$work/without" || refuse "could not prepare the boot option check."
    for kernel in $kernels; do
        for entry in "$kernel" "$kernel-fallback"; do
            base=$(limine_cmdline "$entry" "$work/default" "$work/base.d") ||
                refuse "could not read the boot command line for $entry."
            new=$base
            if [ "$1" = add ]; then
                new=$(limine_cmdline "$entry" "$work/default" "$work/with.d") ||
                    refuse "could not check the new boot command line for $entry."
                [ "$(without_arg "$new")" = "$(without_arg "$base")" ] ||
                    refuse "adding the option would change other boot options for $entry.
Add $ARG to your Limine configuration by hand instead."
            fi
            # A fallback entry may be a deliberately different rescue setup.
            [ "$entry" = "$kernel" ] || continue
            problem=$(cmdline_problem "$new" "$running") || refuse "could not check the boot command line."
            [ -z "$problem" ] || refuse "the next boot command line for $entry looks unsafe: $problem.
If you changed boot settings since the last boot, review them first."
            if [ "$1" = add ] && [ "$(count_arg "$new")" = 0 ]; then
                refuse "your Limine configuration would ignore the new option for $entry.
Add $ARG to your Limine configuration by hand instead."
            fi
            printf '%s\t%s\n' "$entry" "$new" >>"$work/expected"
            printf '%s\t%s\n' "$entry" "$base" >>"$work/without"
        done
    done
}

limine_conf() {
    esp=$(sed -n "s/^[[:space:]]*ESP_PATH=[\"']*\([^\"']*\).*/\1/p" "$LIMINE_FILE" | tail -n 1)
    for dir in $esp /boot /efi /boot/efi; do
        [ -f "$dir/limine.conf" ] && { echo "$dir/limine.conf"; return 0; }
    done
    return 1
}

# Check that the configuration and the rebuilt boot menu match what was checked.
limine_verify() {
    tab=$(printf '\t')
    menu=$(limine_conf) || { echo "Could not find limine.conf to check." >&2; return 1; }
    while IFS=$tab read -r kernel expected; do
        actual=$(limine_cmdline "$kernel" "$LIMINE_FILE" "$LIMINE_DIR") || return 1
        [ "$actual" = "$expected" ] || { echo "The $kernel command line is not what was checked." >&2; return 1; }
        # Kernel entries start with exactly two slashes; snapshots are deeper.
        # With unified kernel images the menu has no command line to compare.
        WANT=$expected awk -v name="$kernel" '
            /^[[:space:]]*\// {
                title = $0
                sub(/^[[:space:]]*/, "", title)
                sub(/[[:space:]]*$/, "", title)
                inside = (title == "//" name || title == "//+" name)
                next
            }
            inside && /^[[:space:]]*(kernel_)?cmdline:/ {
                sub(/^[^:]*:/, "")
                $1 = $1
                seen = 1
                if ($0 == ENVIRON["WANT"]) matched = 1
            }
            END { exit (seen && !matched) ? 1 : 0 }
        ' "$menu" || { echo "The $kernel entry in $menu does not have the checked command line." >&2; return 1; }
    done <"$work/expected"
}

limine_rebuild() {
    if have limine-mkinitcpio; then run limine-mkinitcpio; else run limine-update; fi
}

limine_write_dropin() (
    umask 022
    temp=$(mktemp "$LIMINE_DIR/.corsair.XXXXXX") || exit 1
    trap 'rm -f "$temp"' EXIT
    printf '%s\n' "$DROPIN_TEXT" >"$temp" &&
        chmod 644 "$temp" &&
        mv -f "$temp" "$LIMINE_DROPIN"
)

limine_remove_broken() {
    [ -n "$broken" ] || return 0
    edit_marked "$LIMINE_FILE" "$BROKEN_LINE" remove || die "could not edit $LIMINE_FILE. Do not reboot until this line is removed:
$BROKEN_LINE"
    echo "Removed the line from $LIMINE_FILE that would have stopped this system booting."
}

# Every state these steps pass through was checked by limine_check, so stopping
# part way does not leave an unbootable command line.
limine_install() {
    limine_inspect
    limine_check add
    begin_rebuild limine
    limine_remove_broken
    if [ "$dropin" = absent ]; then
        limine_write_dropin || die "could not create $LIMINE_DROPIN."
        echo "Wrote $LIMINE_DROPIN"
    fi
    if limine_rebuild && limine_verify; then
        rm "$PENDING_FILE" || die "could not clear the rebuild record."
        echo "Checked: the next boot keeps your disk settings and adds $ARG."
        return 0
    fi
    echo "The rebuild or its check failed. Removing the setting again." >&2
    if rm -f "$LIMINE_DROPIN" && cp "$work/without" "$work/expected" && limine_rebuild && limine_verify; then
        rm "$PENDING_FILE" || die "could not clear the rebuild record."
        die "the setting was not installed. The boot configuration was rebuilt without it."
    fi
    die "DO NOT REBOOT. The boot configuration could not be rebuilt and checked.
Fix the errors above, then run uninstall with this script until it succeeds."
}

limine_uninstall() {
    limine_inspect
    if [ -z "$broken" ] && [ "$dropin" = absent ] && [ ! -f "$PENDING_FILE" ]; then
        return 0
    fi
    limine_check remove
    begin_rebuild limine
    limine_remove_broken
    if [ "$dropin" = managed ]; then
        rm "$LIMINE_DROPIN" || die "could not remove $LIMINE_DROPIN."
        echo "Removed $LIMINE_DROPIN"
    fi
    { limine_rebuild && limine_verify; } ||
        die "DO NOT REBOOT. The boot configuration could not be rebuilt and checked.
Fix the errors above, then run uninstall again."
    rm "$PENDING_FILE" || die "could not clear the rebuild record."
    rebuilt=limine
}

# Set saved (will the next boot load the setting?) and warning for status.
# Returns 1 if the next boot is unsafe.
limine_status() {
    if grep -qsxF -- "$BROKEN_LINE" "$LIMINE_FILE"; then
        warning="Next boot: DANGER, DO NOT REBOOT. $LIMINE_FILE has a line from an earlier version.
           Run install or uninstall with this script to remove it."
        return 1
    fi
    [ "$(id -u)" = 0 ] || return 0
    have limine-entry-tool || return 0
    running=$(cat /proc/cmdline)
    all= failed=
    for kernel in $(limine_kernels); do
        if ! next=$(limine_cmdline "$kernel" "$LIMINE_FILE" "$LIMINE_DIR"); then
            warning="Next boot: could not be checked for $kernel"
            failed=1
            continue
        fi
        problem=$(cmdline_problem "$next" "$running")
        if [ -n "$problem" ]; then
            warning="Next boot: WARNING for $kernel: $problem"
            return 1
        fi
        if args_enable "$(printf '%s\n' "$next" | quirk_args)"; then
            all=${all:-yes}
        else
            all=no
        fi
    done
    [ -n "$failed" ] || saved=${all:-unknown}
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
            limine) limine_install ;;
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
    if [ "$method" = limine ]; then
        limine_uninstall
    elif [ -e "$LIMINE_DROPIN" ] || grep -qsF -- "$MARK" "$LIMINE_FILE"; then
        die "found a Corsair Limine setting, but the Limine tools are missing. Nothing was changed there."
    fi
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

# "Listening" means a read from that endpoint is queued. The xHCI positions are
# read separately, so this is a snapshot.
show_polling() {
    if [ "$(id -u)" != 0 ]; then
        echo "Endpoints: run with sudo to check"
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
                printf 'Endpoint %s: could not be checked\n' "$endpoint"
            elif [ "$enqueue" != "$dequeue" ]; then
                printf 'Endpoint %s: listening\n' "$endpoint"
            else
                printf 'Endpoint %s: not listening\n' "$endpoint"
            fi
        done
        return
    done
    echo "Endpoints: unavailable (needs debugfs and an xHCI USB controller)"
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

# Do these usbhid.quirks= arguments turn the setting on?
args_enable() {
    printf '%s\n' "$1" | sed 's/^usbhid[.]quirks=//' | tr '\n' ',' | active_quirk
}

# Print yes, no, or unknown: will the next boot load the setting? Not for Limine.
saved_state() {
    if [ "$kind" = module ] && [ "$method" != rpm-ostree ]; then
        options=$(modprobe_args 2>/dev/null) || { echo unknown; return; }
        args_enable "$options" && { echo yes; return; }
    fi
    options=$(boot_args "$method" 2>/dev/null) || { echo unknown; return; }
    if args_enable "$options"; then
        echo yes
    elif [ "$kind" != module ] && { [ "$method" = manual ] || [ "$method" = nixos ]; }; then
        echo unknown     # the option may be set somewhere this script does not read
    else
        echo no
    fi
}

# Say in one line whether the fix is on now and whether it will stay on.
fix_summary() {
    case $active:$saved in
        unloaded:yes) echo "installed (usbhid is not loaded right now; it applies when it loads)"; return ;;
        unloaded:no) echo "not installed (usbhid is not loaded right now)"; return ;;
        unloaded:*) echo "unknown (usbhid is not loaded right now)"; return ;;
        unknown:*) echo "unknown (usbhid settings could not be read)"; return ;;
        yes:yes) echo "on (stays on after restarts)"; return ;;
        yes:no) echo "on for now, but a restart turns it off (run install to keep it)"; return ;;
        yes:unknown) text=on ;;
        no:yes)
            if [ -z "$warning" ] && [ ! -f "$PENDING_FILE" ]; then
                echo "installed (restart to turn it on)"
            else
                echo "installed, but not on yet"
            fi
            return ;;
        no:no) echo "off (run install, then restart)"; return ;;
        *) text=off ;;
    esac
    [ "$(id -u)" = 0 ] || text="$text (run with sudo for details)"
    echo "$text"
}

status() {
    rc=1
    method=$(boot_method)
    kind=$(usbhid_kind)
    echo "usbhid:   $kind"
    if ! quirks=$(cat /sys/module/usbhid/parameters/quirks 2>/dev/null); then
        # A loadable usbhid is only in memory while a USB keyboard or mouse needs it.
        if [ "$kind" = module ] && [ ! -d /sys/module/usbhid ]; then active=unloaded; else active=unknown; fi
    elif printf '%s\n' "$quirks" | active_quirk; then
        active=yes
        rc=0
    else
        active=no
    fi
    saved=unknown warning=
    if [ "$method" = limine ]; then
        limine_status || rc=1
    else
        saved=$(saved_state)
    fi
    echo "Fix:      $(fix_summary)"
    if [ -f "$PENDING_FILE" ]; then
        echo "Rebuild:  pending (retry install or uninstall before rebooting)"
        rc=1
    fi
    [ -z "$warning" ] || printf '%s\n' "$warning"
    found=
    for dev in /sys/bus/usb/devices/*; do
        [ "$(cat "$dev/idVendor" 2>/dev/null)" = "${USB_ID%:*}" ] || continue
        [ "$(cat "$dev/idProduct" 2>/dev/null)" = "${USB_ID#*:}" ] || continue
        # Linux names a USB device <bus>-<port>, with dots for ports behind hubs.
        name=${dev##*/}
        echo "Receiver: plugged in (USB bus ${name%%-*}, port ${name#*-})"
        show_polling "$name"
        found=1
    done
    [ -n "$found" ] || echo "Receiver: not plugged in"
    return "$rc"
}

for tool in awk cat chmod cp grep id ln mkdir mktemp mv readlink rm sed sort tail tr uname; do
    have "$tool" || die "$tool is required but was not found."
done

case ${1:-} in
    install) install_fix ;;
    uninstall) uninstall_fix ;;
    status) status ;;
    *) echo "Usage: sudo sh $0 install|status|uninstall" >&2; exit 64 ;;
esac
