#!/bin/sh
set -eu

PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin

# ===================== 基础配置 =====================
LOG_PREFIX="[ivicoo-recovery]"

FACTORY_MNT="/mnt/factory"
DATA_MNT="/mnt/data"

FACTORY_ROOTFS="$FACTORY_MNT/rootfs.img.gz"
FACTORY_HOMEOPT="$FACTORY_MNT/homeopt.tar.gz"

UI_LANG="zh_CN"
UI_STATUS="/run/factory_reset_ui.status"
UI_CHOICE="/run/factory_reset_ui.choice"
UI_REQUEST="/run/factory_reset_ui.request"
UI_DISPLAY="/usr/bin/factory_reset_display"

DD_BS="4M"

DATA_MOUNTED=0
RESET_MODE=""

SELECT_TIMEOUT=30
DEFAULT_RESET_MODE="rootfs"
# =================== 看门狗 ========================
WDT_CANDIDATES="/dev/watchdog /dev/watchdog0"
WDT_SYSFS_DIR="/sys/class/watchdog"
WDT_TIMEOUT_SEC=120
WDT_FEED_INTERVAL_SEC=2
WDT_PID=""
WDT_DEV=""

# ====================================================

log() {
	echo "$LOG_PREFIX $*"
}

start_watchdog_feeder() {
	local dev=""
	local pid=""

	for dev in $WDT_CANDIDATES; do
		[ -c "$dev" ] || continue

		log "try start watchdog feeder with $dev"

		(
			exec 9>"$dev" || exit 1

			while true; do
				printf '\0' >&9 2>/dev/null || exit 1
				sleep "$WDT_FEED_INTERVAL_SEC"
			done
		) &

		pid="$!"

		sleep 1

		if kill -0 "$pid" 2>/dev/null; then
			WDT_PID="$pid"
			WDT_DEV="$dev"
			log "watchdog feeder started: dev=$WDT_DEV pid=$WDT_PID interval=${WDT_FEED_INTERVAL_SEC}s"
			return 0
		fi

		log "watchdog feeder failed with $dev"
	done

	log "WARN: no usable hardware watchdog device, recovery may be reset"
	return 0
}

tr_title() {
	case "$1" in
		select)
			[ "$UI_LANG" = "zh_CN" ] && printf '请选择恢复方式' || printf 'Select reset mode'
			;;
		reset)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂设置' || printf 'FACTORY RESET'
			;;
		failed)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂失败' || printf 'FACTORY RESET FAILED'
			;;
		complete)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂完成' || printf 'FACTORY RESET COMPLETE'
			;;
	esac
}

tr_msg() {
	case "$1" in
		select)
			[ "$UI_LANG" = "zh_CN" ] && printf '请选择恢复方式，%s 秒后默认恢复系统' "$SELECT_TIMEOUT" || printf 'Select reset mode. Default: restore system after %ss.' "$SELECT_TIMEOUT"
			;;
		preparing)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在准备恢复环境...' || printf 'Preparing recovery environment...'
			;;
		verify_rootfs)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在校验系统出厂镜像...' || printf 'Verifying system factory image...'
			;;
		verify_userdata)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在校验用户数据出厂包...' || printf 'Verifying user data factory package...'
			;;
		restore_system_a)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在恢复系统分区 A...' || printf 'Restoring system slot A...'
			;;
		restore_system_b)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在恢复系统分区 B...' || printf 'Restoring system slot B...'
			;;
		restore_userdata)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在恢复用户数据...' || printf 'Restoring user data...'
			;;
		clean_ota)
			[ "$UI_LANG" = "zh_CN" ] && printf '正在清理 OTA 状态...' || printf 'Cleaning OTA state...'
			;;
		finish)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复完成，即将重启...' || printf 'Recovery completed. Rebooting...'
			;;
	esac
}

mode_text() {
	case "$1" in
		rootfs)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复系统' || printf 'Restore system'
			;;
		userdata)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复用户数据' || printf 'Restore user data'
			;;
		all)
			[ "$UI_LANG" = "zh_CN" ] && printf '恢复所有' || printf 'Restore all'
			;;
	esac
}

write_status() {
	local title="$1"
	local message="$2"
	local progress="$3"
	local tmp="/run/factory_reset_ui.status.tmp"

	mkdir -p /run

	{
		printf '%s\n' "$title"
		printf '%s\n' "$message"
		printf '%s\n' "$progress"
		printf '%s\n' "$UI_LANG"
	} > "$tmp"

	if [ -f "$UI_STATUS" ] && cmp -s "$tmp" "$UI_STATUS"; then
		rm -f "$tmp"
		return 0
	fi

	mv "$tmp" "$UI_STATUS"
}

start_ui_once() {
	[ -x "$UI_DISPLAY" ] || {
		log "UI display not found or not executable: $UI_DISPLAY"
		return 0
	}

	if pidof "$(basename "$UI_DISPLAY")" >/dev/null 2>&1; then
		return 0
	fi

	log "try start UI: $UI_DISPLAY"
	log "status file: $UI_STATUS"
	log "request file: $UI_REQUEST"
	log "choice file: $UI_CHOICE"

	ls -l /dev/fb0 /dev/dri/card0 /dev/input/event* 2>/dev/null || true
	ls -l /usr/share/fonts/ivicoo/NotoSansCJK-Regular.ttc 2>/dev/null || true

	FACTORY_RESET_UI_CHOICE="$UI_CHOICE" \
	FACTORY_RESET_UI_REQUEST="$UI_REQUEST" \
	FACTORY_RESET_UI_TIMEOUT="$SELECT_TIMEOUT" \
		"$UI_DISPLAY" "$(tr_title reset)" "$(tr_msg preparing)" 0 0 "$UI_STATUS" \
		>/run/factory_reset_ui.log 2>&1 &

	UI_PID="$!"

	sleep 1

	if ! kill -0 "$UI_PID" 2>/dev/null; then
		log "UI exited immediately, dump /run/factory_reset_ui.log:"
		cat /run/factory_reset_ui.log 2>/dev/null || true
	else
		log "UI started, pid=$UI_PID"
	fi
}

screen() {
	local title="$1"
	local message="$2"
	local progress="${3:-0}"

	write_status "$title" "$message" "$progress"
	start_ui_once

	log "$title - $message - ${progress}%"
}

die() {
	log "ERROR: $*"
	screen "$(tr_title failed)" "$*" 100
	sync
	sleep 5
	reboot -f
}

normalize_mode() {
	case "$1" in
		rootfs|1|system|root)
			printf 'rootfs'
			;;
		userdata|2|data|user|homeopt)
			printf 'userdata'
			;;
		all|3|both|full)
			printf 'all'
			;;
		*)
			printf ''
			;;
	esac
}

parse_cmdline_mode() {
	local item value

	for item in $(cat /proc/cmdline 2>/dev/null || true); do
		case "$item" in
			factory_reset.mode=*)
				value="${item#factory_reset.mode=}"
				value="$(normalize_mode "$value")"
				if [ -n "$value" ]; then
					RESET_MODE="$value"
					return 0
				fi
				;;
		esac
	done

	return 1
}

read_request_mode_from_userdata() {
	local req="$DATA_MNT/factory_reset_request"
	local value=""

	[ "$DATA_MOUNTED" = "1" ] || return 1
	[ -f "$req" ] || return 1

	value="$(grep -E '^MODE=' "$req" 2>/dev/null | head -1 | cut -d= -f2- || true)"
	value="$(normalize_mode "$value")"

	if [ -n "$value" ]; then
		RESET_MODE="$value"
		log "use mode from $req: $RESET_MODE"
		return 0
	fi

	return 1
}

ask_reset_mode() {
	local choice=""
	local left="$SELECT_TIMEOUT"

	rm -f "$UI_CHOICE" "$UI_REQUEST"
	mkdir -p /run

	echo "select_mode" > "$UI_REQUEST"

	screen "$(tr_title select)" "$(tr_msg select)" 0

	while [ "$left" -gt 0 ]; do
		if [ -f "$UI_CHOICE" ]; then
			choice="$(cat "$UI_CHOICE" 2>/dev/null | head -1 | tr -d '\r\n' || true)"
			choice="$(normalize_mode "$choice")"
			if [ -n "$choice" ]; then
				RESET_MODE="$choice"
				rm -f "$UI_REQUEST"
				log "selected mode from UI: $RESET_MODE"
				return 0
			fi
		fi

		log "wait selection, ${left}s left, default=rootfs"

		sleep 1
		left=$((left - 1))
	done

	RESET_MODE="$DEFAULT_RESET_MODE"
	echo "$RESET_MODE" > "$UI_CHOICE"
	rm -f "$UI_REQUEST"

	log "no selection within ${SELECT_TIMEOUT}s, use default mode: $RESET_MODE"
	return 0
}

find_dev() {
	local name="$1"

	if [ -e "/dev/disk/by-partlabel/$name" ]; then
		readlink -f "/dev/disk/by-partlabel/$name"
		return 0
	fi

	case "$name" in
		misc)      echo /dev/mmcblk0p2 ;;
		boot_a)    echo /dev/mmcblk0p3 ;;
		boot_b)    echo /dev/mmcblk0p4 ;;
		system_a)  echo /dev/mmcblk0p6 ;;
		system_b)  echo /dev/mmcblk0p7 ;;
		factory)   echo /dev/mmcblk0p9 ;;
		recovery)  echo /dev/mmcblk0p10 ;;
		userdata)  echo /dev/mmcblk0p11 ;;
		*) return 1 ;;
	esac
}

prepare_mounts() {
	mount -t proc proc /proc 2>/dev/null || true
	mount -t sysfs sysfs /sys 2>/dev/null || true
	mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
	mkdir -p /dev/block/by-name

	for p in misc boot_a boot_b system_a system_b factory recovery userdata; do
		dev="$(find_dev "$p" || true)"
		if [ -n "${dev:-}" ] && [ -e "$dev" ]; then
			ln -sf "$dev" "/dev/block/by-name/$p"
			log "$p -> $dev"
		fi
	done
}

mount_factory() {
	local factory_dev

	factory_dev="$(find_dev factory)"
	[ -b "$factory_dev" ] || die "factory device not found: $factory_dev"

	mkdir -p "$FACTORY_MNT"

	if mountpoint -q "$FACTORY_MNT"; then
		return 0
	fi

	log "mount factory readonly: $factory_dev"
	mount -o ro "$factory_dev" "$FACTORY_MNT" || die "mount factory failed"
}

mount_userdata_optional() {
	local userdata_dev

	if [ "$DATA_MOUNTED" = "1" ]; then
		return 0
	fi

	userdata_dev="$(find_dev userdata)"
	[ -b "$userdata_dev" ] || return 1

	mkdir -p "$DATA_MNT"

	if mount "$userdata_dev" "$DATA_MNT" 2>/dev/null; then
		DATA_MOUNTED=1
		log "mount userdata ok: $userdata_dev"
		return 0
	fi

	log "userdata optional mount failed: $userdata_dev"
	return 1
}

mount_userdata_required() {
	local userdata_dev

	if [ "$DATA_MOUNTED" = "1" ]; then
		return 0
	fi

	userdata_dev="$(find_dev userdata)"
	[ -b "$userdata_dev" ] || die "userdata device not found: $userdata_dev"

	mkdir -p "$DATA_MNT"

	if mount "$userdata_dev" "$DATA_MNT" 2>/dev/null; then
		DATA_MOUNTED=1
		return 0
	fi

	log "userdata mount failed, try e2fsck"

	if command -v e2fsck >/dev/null 2>&1; then
		e2fsck -fy "$userdata_dev" || true
	fi

	if mount "$userdata_dev" "$DATA_MNT" 2>/dev/null; then
		DATA_MOUNTED=1
		return 0
	fi

	log "userdata still cannot mount, recreate ext4"

	if command -v mkfs.ext4 >/dev/null 2>&1; then
		mkfs.ext4 -F "$userdata_dev" || die "mkfs.ext4 userdata failed"
	else
		die "mkfs.ext4 not found"
	fi

	mount "$userdata_dev" "$DATA_MNT" || die "mount userdata after mkfs failed"
	DATA_MOUNTED=1
}

sha256_check() {
	local file="$1"
	local sumfile=""
	local expected=""
	local actual=""

	if [ -f "$file.sha256" ]; then
		sumfile="$file.sha256"
	elif [ -f "$file.sha256sum" ]; then
		sumfile="$file.sha256sum"
	else
		die "missing sha256 file for $file"
	fi

	expected="$(awk '{print $1}' "$sumfile" | head -1)"
	actual="$(sha256sum "$file" | awk '{print $1}')"

	if [ "$expected" != "$actual" ]; then
		die "sha256 failed: $file"
	fi

	log "sha256 ok: $file"
}

check_tar_homeopt() {
	tar -tzf "$FACTORY_HOMEOPT" | while read -r name; do
		case "$name" in
			/*|../*|*"/../"*|*"/.."|*../*)
				echo "invalid path in tar: $name"
				exit 1
				;;
			home|home/*|opt|opt/*)
				;;
			*)
				echo "unexpected path in tar: $name"
				exit 1
				;;
		esac
	done || die "homeopt tar content check failed"
}

need_rootfs() {
	case "$RESET_MODE" in
		rootfs|all) return 0 ;;
		*) return 1 ;;
	esac
}

need_userdata() {
	case "$RESET_MODE" in
		userdata|all) return 0 ;;
		*) return 1 ;;
	esac
}

check_factory_files() {
	if need_rootfs; then
		screen "$(tr_title reset)" "$(tr_msg verify_rootfs)" 10

		[ -f "$FACTORY_ROOTFS" ] || die "missing $FACTORY_ROOTFS"
		sha256_check "$FACTORY_ROOTFS"
	fi

	if need_userdata; then
		screen "$(tr_title reset)" "$(tr_msg verify_userdata)" 20

		[ -f "$FACTORY_HOMEOPT" ] || die "missing $FACTORY_HOMEOPT"
		sha256_check "$FACTORY_HOMEOPT"
		check_tar_homeopt
	fi
}

clean_ota_state_if_possible() {
	[ "$DATA_MOUNTED" = "1" ] || return 0

	screen "$(tr_title reset)" "$(tr_msg clean_ota)" 25

	rm -f "$DATA_MNT/ota/state/pending.conf"
	rm -f "$DATA_MNT/ota/pending_ota.conf"
	rm -f "$DATA_MNT/ota/rootfs.raw.img"
	rm -f "$DATA_MNT/ota/"*.raw.img 2>/dev/null || true
	rm -rf "$DATA_MNT/ota/package"
	rm -rf "$DATA_MNT/ota/work/"*

	mkdir -p "$DATA_MNT/ota/state" "$DATA_MNT/ota/logs"
}

restore_gz_to_dev() {
	local img="$1"
	local dev="$2"
	local pipe="/tmp/rootfs.pipe"
	local gzpid=""

	[ -b "$dev" ] || die "target block device not found: $dev"

	rm -f "$pipe"
	mkfifo "$pipe"

	gzip -dc "$img" > "$pipe" &
	gzpid="$!"

	dd if="$pipe" of="$dev" bs="$DD_BS" conv=fsync || {
		rm -f "$pipe"
		kill "$gzpid" 2>/dev/null || true
		die "dd failed: $dev"
	}

	wait "$gzpid" || {
		rm -f "$pipe"
		die "gzip failed: $img"
	}

	rm -f "$pipe"

	sync
	blockdev --flushbufs "$dev" 2>/dev/null || true
}

post_check_ext4() {
	local dev="$1"

	if command -v e2fsck >/dev/null 2>&1; then
		e2fsck -fy "$dev" || log "WARN: e2fsck returned non-zero: $dev"
	fi

	if command -v debugfs >/dev/null 2>&1; then
		printf 'set_super_value state 1\nq\n' | debugfs -w "$dev" >/dev/null 2>&1 || true
	fi

	sync
	blockdev --flushbufs "$dev" 2>/dev/null || true
}

restore_system_slots() {
	screen "$(tr_title reset)" "$(tr_msg restore_system_a)" 45
	restore_gz_to_dev "$FACTORY_ROOTFS" "$(find_dev system_a)"
	post_check_ext4 "$(find_dev system_a)"

	screen "$(tr_title reset)" "$(tr_msg restore_system_b)" 65
	restore_gz_to_dev "$FACTORY_ROOTFS" "$(find_dev system_b)"
	post_check_ext4 "$(find_dev system_b)"
}

restore_home_opt() {
	local workdir="$DATA_MNT/.factory_homeopt_new"
	local backupdir="$DATA_MNT/.factory_homeopt_backup"

	screen "$(tr_title reset)" "$(tr_msg restore_userdata)" 80

	mount_userdata_required

	rm -rf "$workdir" "$backupdir"
	mkdir -p "$workdir" "$backupdir"

	tar --numeric-owner -xzpf "$FACTORY_HOMEOPT" -C "$workdir" || die "extract homeopt failed"

	[ -d "$workdir/home" ] || die "home missing in homeopt package"
	[ -d "$workdir/opt" ] || die "opt missing in homeopt package"

	if [ -e "$DATA_MNT/home" ]; then
		mv "$DATA_MNT/home" "$backupdir/home" || die "backup old home failed"
	fi

	if [ -e "$DATA_MNT/opt" ]; then
		mv "$DATA_MNT/opt" "$backupdir/opt" || die "backup old opt failed"
	fi

	mv "$workdir/home" "$DATA_MNT/home" || {
		[ -d "$backupdir/home" ] && mv "$backupdir/home" "$DATA_MNT/home"
		die "restore home failed"
	}

	mv "$workdir/opt" "$DATA_MNT/opt" || {
		[ -d "$backupdir/opt" ] && mv "$backupdir/opt" "$DATA_MNT/opt"
		die "restore opt failed"
	}

	rm -rf "$workdir" "$backupdir"
	sync
}

write_factory_marker() {
	[ "$DATA_MOUNTED" = "1" ] || return 0

	cat > "$DATA_MNT/factory_reset_pending" <<EOF
OPERATION=factory_reset
RESULT=pending
MODE=$RESET_MODE
TIME=$(date '+%F_%H%M' 2>/dev/null || true)
EOF

	chmod 0640 "$DATA_MNT/factory_reset_pending" 2>/dev/null || true
	sync
}

mark_ab_good_if_possible() {
	if [ -x /usr/bin/updateEngine ]; then
		/usr/bin/updateEngine --misc=now || true
	fi
}

main() {
	prepare_mounts

	start_watchdog_feeder

	i=0
	while [ ! -e /dev/fb0 ] && [ "$i" -lt 5 ]; do
		log "wait for /dev/fb0..."
		sleep 1
		i=$((i + 1))
	done

	if [ ! -e /dev/fb0 ]; then
		log "WARN: /dev/fb0 not found, graphical UI will not be shown"
	fi

	mount_userdata_optional || true

	if ! parse_cmdline_mode; then
		if ! read_request_mode_from_userdata; then
			ask_reset_mode
		fi
	fi

	log "factory reset mode: $RESET_MODE"

	screen "$(tr_title reset)" "已选择：$(mode_text "$RESET_MODE")" 5

	mount_factory

	check_factory_files

	if need_rootfs; then
		mount_userdata_optional || true
		clean_ota_state_if_possible
		restore_system_slots
	fi

	if need_userdata; then
		mount_userdata_required
		restore_home_opt
	fi

	write_factory_marker

	if need_rootfs; then
		mark_ab_good_if_possible
	fi

	screen "$(tr_title complete)" "$(tr_msg finish)" 100

	sync
	sleep 3
	reboot -f
}

main "$@"

