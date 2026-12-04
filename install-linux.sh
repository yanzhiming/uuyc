#!/bin/sh
# ============================================================================
# install-linux.sh — 网易UU远程 Linux 跨发行版安装器
#
# 官方 install.sh 只支持 Ubuntu 18.04+。本脚本复用官方发布通道下载同一个
# amd64 deb，在主流 Linux 发行版上完成等效安装，并包含以下修复：
#
#   1. 安装前检查 / 与 /run 的属主/权限（UU 服务端 IPC 会逐级校验父目录）；
#   2. 安装 deb 负载时保护 /lib（usrmerge 发行版为 /lib -> usr/lib 软链接）；
#   3. 将 drag-monitor GNOME 扩展的 shell-version 补充为当前 GNOME Shell 主版本
#      （系统副本 + 所有本地用户副本），避免扩展显示 OUT OF DATE；
#   4. 补做 deb postinst 的存储目录、日志目录、systemd 配置；
#   5. 可选安装官方安装脚本同款的锁屏远程桌面扩展（仅 Wayland，交互确认）；
#   6. 安装后检查缺失的运行库，并按发行版给出依赖安装提示。
#
# 支持：Fedora/RHEL 系、Debian/Ubuntu 系、Arch 系、openSUSE 系，
#       以及其它使用 systemd 的 x86_64 (amd64) 发行版。
#
# 用法：
#   sudo sh install-linux.sh
#   sudo sh install-linux.sh --package-url <https-url>
#   sudo sh install-linux.sh --package-file /path/to/uuyc.deb
# ============================================================================

export LC_ALL=C.UTF-8
set -eu

RELEASE_PACKAGE_URL='https://api.nrd.nie.163.com/api/v1/release/dl/8?channel=gwqd'
EXTENSION_UUID='drag-monitor@uuyc.netease.com'
LOCKSCREEN_EXTENSION_UUID='allowlockedremotedesktop@kamens.us'

# 从仓库运行时，把可重复执行的扩展兼容工具一并装到系统里（GNOME 升级后可重跑）。
script_dir=''
if [ -n "${0:-}" ] && [ -f "$0" ]; then
	script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || script_dir=''
fi

usage() {
	cat <<'EOF'
用法:
  sudo sh install-linux.sh                        从官方发布通道下载并安装
  sudo sh install-linux.sh --package-url <URL>    使用指定的 deb 下载地址
  sudo sh install-linux.sh --package-file <PATH>  使用本地 deb（离线/测试）
  sudo sh install-linux.sh --help

说明:
  - 需要 Linux、root、systemd 与 x86_64 (amd64)；官方仅提供 amd64 deb。
  - 安装过程会停止正在运行的 UU 服务与客户端。
  - 安装完成后会启用 uuyc.socket / uuyc.service。
  - GNOME 扩展会按当前 GNOME Shell 版本补充兼容标记，注销重登后生效。
  - 可选安装第三方锁屏远程桌面扩展，默认不安装，会交互询问。
EOF
}

fail() {
	printf '[ERROR] stage=%s reason=%s\n' "$stage" "$1" >&2
	exit 1
}

warn() {
	printf '[警告] %s\n' "$*" >&2
}

version_ge() {
	# $1 >= $2
	[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

detect_distro() {
	[ -f /etc/os-release ] || fail os-release-unavailable
	os_id="$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"' | head -n1)"
	os_like="$(sed -n 's/^ID_LIKE=//p' /etc/os-release | tr -d '"' | head -n1)"
	os_pretty="$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '"' | head -n1)"
	[ -n "$os_pretty" ] || os_pretty=${os_id:-unknown}
	case " $os_id $os_like " in
		*' fedora '*|*' rhel '*|*' centos '*|*' rocky '*|*' alma '*|*' nobara '*|*' bazzite '*)
			distro_family=rpm ;;
		*' debian '*|*' ubuntu '*|*' linuxmint '*|*' pop '*|*' elementary '*|*' kali '*|*' raspbian '*)
			distro_family=debian ;;
		*' arch '*|*' archlinux '*|*' manjaro '*|*' endeavouros '*)
			distro_family=arch ;;
		*' opensuse '*|*' suse '*|*' sles '*|*' sled '*)
			distro_family=suse ;;
		*)
			distro_family=unknown ;;
	esac
	printf '[INFO] distribution=%s family=%s\n' "$os_pretty" "$distro_family"
}

dependency_hint() {
	case "$distro_family" in
		rpm) printf 'sudo dnf install webkit2gtk4.1 libXres libsoup3 pulseaudio-libs xkeyboard-config mesa-libGL libxkbcommon-x11 bubblewrap' ;;
		debian) printf 'sudo apt install libwebkit2gtk-4.1-0 libxres1 libpulse0 libxkbcommon-x11-0 libgl1 bubblewrap' ;;
		arch) printf 'sudo pacman -S webkit2gtk-4.1 libxres libpulse libxkbcommon mesa bubblewrap' ;;
		suse) printf 'sudo zypper install webkit2gtk4.1 libXres1 libpulse0 libxkbcommon-x11-0 Mesa-libGL1 bubblewrap' ;;
		*) printf '请按发行版文档安装 WebKitGTK 4.1、libXres、PulseAudio、libxkbcommon、OpenGL 与 bubblewrap' ;;
	esac
}

check_runtime_libs() {
	command -v ldd >/dev/null 2>&1 || return 0
	missing_all=''
	for binary in uuyc uuyc_server uuyc_service uuyc_healthd uuyc_webview_host; do
		[ -x "/opt/uuyc/bin/$binary" ] || continue
		missing="$(LD_LIBRARY_PATH=/opt/uuyc/lib ldd "/opt/uuyc/bin/$binary" 2>/dev/null |
			awk '/not found/ {print $1}' | sort -u | tr '\n' ' ')" || missing=''
		[ -z "$missing" ] || missing_all="$missing_all $binary: $missing;"
	done
	if [ -n "$missing_all" ]; then
		warn "检测到缺失的系统库：$missing_all"
		warn "依赖安装示例：$(dependency_hint)"
	fi
}

extract_tar() {
	case "$1" in
		*.zst) tar --zstd -xpf "$1" -C "$2" ;;
		*.xz) tar -xJpf "$1" -C "$2" ;;
		*.gz) tar -xzpf "$1" -C "$2" ;;
		*) tar -xpf "$1" -C "$2" ;;
	esac
}

check_secure_dir() {
	path=$1
	[ -d "$path" ] || fail "not-a-directory:$path"
	owner=$(stat -c '%u' -- "$path") || fail "stat-failed:$path"
	if [ "$owner" != 0 ]; then
		printf '[ERROR] %s 的属主是 uid=%s，UU 服务端 IPC 要求父目录属于 root。\n' "$path" "$owner" >&2
		printf '        请先修复后重试：sudo chown root:root %s\n' "$path" >&2
		fail "unsafe-directory-owner:$path"
	fi
	if find "$path" -maxdepth 0 -perm /022 ! -perm -1000 | grep -q .; then
		printf '[ERROR] %s 允许 group/other 写入且未设置 sticky 位，UU 服务端 IPC 会拒绝。\n' "$path" >&2
		printf '        请先修复后重试：sudo chmod g-w,o-w %s\n' "$path" >&2
		fail "unsafe-directory-permissions:$path"
	fi
}

ensure_dir() {
	mode=$1
	path=$2
	install -d -m "$mode" -- "$path" || return 1
	chmod "$mode" -- "$path" || return 1
	chown root:root -- "$path" || return 1
}

install_payload() {
	payload=$1
	archive=$2
	for entry in "$payload"/*; do
		[ -e "$entry" ] || continue
		base=${entry##*/}
		if [ "$base" = lib ]; then
			# usrmerge 发行版（Fedora、新版 Debian/Ubuntu）的 /lib -> usr/lib；
			# 非 usrmerge 发行版的 /lib 是真实目录，必须合并回 /lib。
			if [ -L /lib ] && [ "$(readlink -f /lib 2>/dev/null)" = /usr/lib ]; then
				dest=/usr/lib
			else
				dest=/lib
			fi
		else
			dest="/$base"
		fi
		if [ ! -d "$entry" ]; then
			cp -a --remove-destination "$entry" "/$base" || return 1
			continue
		fi
		[ -d "$dest" ] || mkdir -p "$dest" || return 1
		# 先打包再解包：tar --no-overwrite-dir 只保留既有目录的属性，
		# 文件仍按 deb 内的权限与属主替换，避免 cp -a 改写 /usr/bin、/usr/lib 的 555。
		tar -C "$entry" -cf "$archive" . || return 1
		tar -xpf "$archive" -C "$dest" --no-overwrite-dir || return 1
	done
	rm -f -- "$archive"
}

patch_extension_metadata() {
	metadata=$1
	major=$2
	[ -f "$metadata" ] || return 0
	python3 - "$metadata" "$major" <<'PY'
import json
import sys

path, major = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as file:
    data = json.load(file)
versions = data.get("shell-version")
if not isinstance(versions, list):
    versions = []
if major not in versions:
    versions.append(major)
    data["shell-version"] = versions
    with open(path, "w", encoding="utf-8") as file:
        json.dump(data, file, ensure_ascii=False, indent=2)
        file.write("\n")
PY
}

install_optional_extension() (
	if ! (exec 3<> /dev/tty) 2>/dev/null; then
		printf '[扩展] 无交互终端，跳过可选 GNOME 锁屏远程桌面扩展。\n'
		return 0
	fi
	exec 3<> /dev/tty
	desktop_uid="${SUDO_UID:-}"
	case "$desktop_uid" in
		''|*[!0-9]*|0)
			printf '[扩展] 请从普通桌面用户的终端使用 sudo 运行；本次跳过。\n'
			return 0
			;;
	esac
	if ! command -v loginctl >/dev/null; then
		printf '[扩展] 缺少工具 loginctl，跳过。\n'
		return 0
	fi
	session_id="$(loginctl show-user "$desktop_uid" --property=Display --value)" || return 1
	if [ -z "$session_id" ]; then
		printf '[扩展] 未找到该用户的桌面会话，跳过。\n'
		return 0
	fi
	session_info="$(loginctl show-session "$session_id" --property=User --property=Active --property=Type --property=Class --property=Remote)" || return 1
	session_uid=''; session_active=''; session_type=''; session_class=''; session_remote=''
	while IFS='=' read -r property value; do
		case "$property" in
			User) session_uid="$value" ;; Active) session_active="$value" ;;
			Type) session_type="$value" ;; Class) session_class="$value" ;; Remote) session_remote="$value" ;;
		esac
	done <<EOF
$session_info
EOF
	if [ "$session_uid" != "$desktop_uid" ] || [ "$session_active" != yes ] ||
	   [ "$session_class" != user ] || [ "$session_remote" != no ]; then
		printf '[扩展] 无匹配的活动本地桌面会话，跳过。\n'
		return 0
	fi
	if [ "$session_type" != wayland ]; then
		printf '[扩展] 当前不是 Wayland 会话，跳过（锁屏扩展仅用于 Wayland）。\n'
		return 0
	fi
	for tool in getent stat runuser gdbus gnome-extensions timeout sort; do
		if ! command -v "$tool" >/dev/null; then
			printf '[扩展] 缺少工具 %s，跳过；UU 远程安装不受影响。\n' "$tool"
			return 0
		fi
	done
	account="$(getent passwd "$desktop_uid")" || return 1
	IFS=: read -r desktop_user account_password account_uid account_gid account_name desktop_home account_shell <<EOF
$account
EOF
	if [ -z "$desktop_user" ] || [ "$account_uid" != "$desktop_uid" ] || [ "${desktop_home#/}" = "$desktop_home" ]; then
		printf '[扩展] 无法确认桌面用户身份，跳过。\n'
		return 0
	fi
	bus_path="/run/user/$desktop_uid/bus"
	bus_identity="$(stat -c '%u:%F' -- "$bus_path" 2>/dev/null)" || return 1
	if [ "$bus_identity" != "$desktop_uid:socket" ]; then
		printf '[扩展] 桌面会话总线身份不匹配，跳过。\n'
		return 0
	fi
	desktop_call() {
		runuser -u "$desktop_user" -- env -i HOME="$desktop_home" USER="$desktop_user" LOGNAME="$desktop_user" \
			PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C XDG_RUNTIME_DIR="/run/user/$desktop_uid" \
			DBUS_SESSION_BUS_ADDRESS="unix:path=$bus_path" "$@"
	}
	extension_state() (
		info="$(desktop_call timeout 15 gnome-extensions info "$1" 2>/dev/null)" || return 1
		state="$(printf '%s\n' "$info" | sed -n 's/^[[:space:]]*State:[[:space:]][[:space:]]*\(.\{1,\}\)$/\1/p')" || return 1
		[ -n "$state" ] || return 1
		printf '%s\n' "$state"
	)
	shell_reply="$(desktop_call gdbus call --session --timeout 10 --dest org.gnome.Shell.Extensions \
		--object-path /org/gnome/Shell/Extensions --method org.freedesktop.DBus.Properties.Get \
		org.gnome.Shell.Extensions ShellVersion 2>/dev/null)" || {
		printf '[扩展] 未找到可用的 GNOME 扩展服务，跳过。\n'; return 0;
	}
	shell_version="$(printf '%s\n' "$shell_reply" | sed -n "s/.*'\([0-9][0-9]*\.[0-9][0-9]*\)\(\.[0-9][0-9]*\)*'.*/\1/p")" || return 1
	if [ -z "$shell_version" ]; then
		printf '[扩展] 无法确认 GNOME Shell 版本，跳过。\n'
		return 0
	fi
	if ! version_ge "$shell_version" 3.38; then
		printf '[扩展] GNOME Shell %s 不满足该扩展的最低版本要求，跳过。\n' "$shell_version"
		return 0
	fi
	extension_list="$(desktop_call timeout 15 gnome-extensions list 2>/dev/null)" || return 1
	extension_installed=false
	if printf '%s\n' "$extension_list" | grep -F -x "$LOCKSCREEN_EXTENSION_UUID" >/dev/null; then
		extension_installed=true
		current_state="$(extension_state "$LOCKSCREEN_EXTENSION_UUID")" || return 1
		if [ "$current_state" = ACTIVE ] || [ "$current_state" = ENABLED ]; then
			printf '[扩展] 锁屏远程桌面扩展已安装并启用，无需重复安装。\n'
			return 0
		fi
	fi
	enabled_reply="$(desktop_call gdbus call --session --timeout 10 --dest org.gnome.Shell.Extensions \
		--object-path /org/gnome/Shell/Extensions --method org.freedesktop.DBus.Properties.Get \
		org.gnome.Shell.Extensions UserExtensionsEnabled 2>/dev/null)" || return 1
	if [ "$enabled_reply" != '(<true>,)' ]; then
		printf '[扩展] GNOME 全局用户扩展开关已关闭或状态无法确认；不会自动更改，跳过。\n'
		return 0
	fi
	printf '\n可选扩展：Allow Locked Remote Desktop\n安装用户：%s，GNOME Shell：%s\n' "$desktop_user" "$shell_version"
	printf '%s\n' '来源：GNOME 官方扩展平台，第三方维护，非 UU 远程或 GNOME 官方内置组件。' \
		'官网：https://extensions.gnome.org/extension/4338/allow-locked-remote-desktop/' \
		'用途：允许 GNOME 在锁屏状态下继续远程桌面连接。' \
		'风险：会改变默认锁屏远程访问保护，锁屏时仍可能被远程访问；扩展可能影响桌面稳定性，系统升级后可能不兼容。' \
		'请仅在信任远程访问人员、并符合设备安全策略时安装。安装时可能还需在 GNOME 桌面确认。'
	printf '是否安装并启用该扩展？[y/N] '
	if ! IFS= read -r answer <&3; then answer=''; fi
	case "$answer" in y|Y|yes|YES) ;; *) printf '[扩展] 已跳过。\n'; return 0 ;; esac
	if ! "$extension_installed"; then
		printf '[扩展] 请在 GNOME 桌面弹窗中确认安装，最多等待 180 秒；可选择取消。\n'
		install_reply="$(desktop_call gdbus call --session --timeout 180 --dest org.gnome.Shell \
			--object-path /org/gnome/Shell --method org.gnome.Shell.Extensions.InstallRemoteExtension \
			"$LOCKSCREEN_EXTENSION_UUID" 2>&1)" || {
			printf '[扩展] 安装请求失败或超时；UU 远程已安装成功。\n%s\n' "$install_reply"
			return 0
		}
		if [ "$install_reply" = "('cancelled',)" ]; then
			printf '[扩展] 已取消安装；UU 远程安装不受影响。\n'
			return 0
		fi
	fi
	current_state="$(extension_state "$LOCKSCREEN_EXTENSION_UUID")" || {
		printf '[扩展] 无法确认安装结果；请在 GNOME 扩展管理器检查。\n'
		return 0
	}
	case "$current_state" in
		ACTIVE|ENABLED) ;;
		INACTIVE|DISABLED|INITIALIZED)
			if ! desktop_call timeout 15 gnome-extensions enable "$LOCKSCREEN_EXTENSION_UUID"; then
				printf '[扩展] 启用失败；UU 远程已安装成功。\n'
				return 0
			fi
			current_state="$(extension_state "$LOCKSCREEN_EXTENSION_UUID")" || return 1
			;;
		*) printf '[扩展] 扩展存在错误或版本不兼容，未强制启用。\n'; return 0 ;;
	esac
	if [ "$current_state" = ACTIVE ] || [ "$current_state" = ENABLED ]; then
		printf '[扩展] 已安装并启用。锁屏远控效果仍需实际验证。\n'
	else
		printf '[扩展] 未确认启用成功；请在 GNOME 扩展管理器检查。\n'
	fi
)

main() (
	export PATH=/usr/sbin:/usr/bin:/sbin:/bin
	umask 077
	stage=arguments
	package_url="$RELEASE_PACKAGE_URL"
	package_file=''
	temporary_dir=''
	had_previous=false
	trap 'if [ -n "$temporary_dir" ]; then rm -rf -- "$temporary_dir"; fi' 0
	trap 'exit 130' INT
	trap 'exit 143' TERM
	while [ "$#" -gt 0 ]; do
		case "$1" in
			--package-url)
				[ "$#" -ge 2 ] || fail missing-argument
				package_url=$2
				shift 2
				;;
			--package-file)
				[ "$#" -ge 2 ] || fail missing-argument
				package_file=$2
				shift 2
				;;
			--help|-h) usage; exit 0 ;;
			*) fail unknown-argument ;;
		esac
	done
	if [ -n "$package_file" ]; then
		[ -f "$package_file" ] || fail local-package-not-found
	elif [ -n "$package_url" ]; then
		case "$package_url" in
			*[[:space:][:cntrl:]]*|*'#'*|*'\'*) fail invalid-https-url ;;
		esac
		printf '%s\n' "$package_url" | grep -E '^https://[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?/[^[:space:]]+$' >/dev/null || fail invalid-https-url
	fi

	stage=preflight
	[ "$(uname -s)" = Linux ] || fail unsupported-kernel
	[ "$(id -u)" = 0 ] || fail root-required
	[ -d /run/systemd/system ] || fail systemd-required
	detect_distro
	if command -v dpkg-query >/dev/null 2>&1 &&
		dpkg-query -W -f='${Status}' uuyc 2>/dev/null | grep -q 'install ok installed'; then
		warn "检测到 dpkg 已安装 uuyc；本脚本会直接覆盖其文件，apt/dpkg 的版本记录可能不一致。"
	fi
	for tool in grep sed cat tar python3 systemctl install mktemp rm chmod stat \
		sha256sum sort find cp mkdir readlink awk head tr cut getent; do
		command -v "$tool" >/dev/null || fail "missing-tool-$tool"
	done
	if [ -z "$package_file" ]; then
		command -v curl >/dev/null || fail missing-tool-curl
	fi
	if ! command -v dpkg-deb >/dev/null 2>&1; then
		command -v ar >/dev/null || fail missing-tool-ar
	fi
	check_secure_dir /
	check_secure_dir /run

	stage=download
	temporary_dir="$(mktemp -d /tmp/uuyc-linux-install.XXXXXXXXXX)" || fail temporary-directory-failed
	package_path="$temporary_dir/uuyc.deb"
	if [ -n "$package_file" ]; then
		cp -- "$package_file" "$package_path" || fail local-package-copy-failed
	else
		curl --fail --show-error --location --proto '=https' --proto-redir '=https' \
			--connect-timeout 15 --max-time 600 --retry 2 \
			--output "$package_path" -- "$package_url" || fail download-failed
	fi
	[ -s "$package_path" ] || fail empty-package
	package_sha256="$(sha256sum "$package_path" | cut -d' ' -f1)" || fail checksum-failed

	stage=verify
	mkdir -p "$temporary_dir/root" || fail temporary-directory-failed
	if command -v dpkg-deb >/dev/null 2>&1; then
		# Debian/Ubuntu 等发行版自带 dpkg-deb，直接解析，无需 ar/zstd。
		package_name="$(dpkg-deb -f "$package_path" Package 2>/dev/null)" || fail invalid-deb
		package_arch="$(dpkg-deb -f "$package_path" Architecture 2>/dev/null)" || fail invalid-deb
		package_version="$(dpkg-deb -f "$package_path" Version 2>/dev/null)" || fail invalid-deb
		dpkg-deb -x "$package_path" "$temporary_dir/root" || fail deb-extract-failed
	else
		members="$(ar t "$package_path")" || fail invalid-deb
		printf '%s\n' "$members" | grep -F -x debian-binary >/dev/null || fail invalid-deb
		control_member="$(printf '%s\n' "$members" | grep -E '^control\.tar(\.(gz|xz|zst))?$' | head -n1)" || true
		data_member="$(printf '%s\n' "$members" | grep -E '^data\.tar(\.(gz|xz|zst))?$' | head -n1)" || true
		[ -n "$control_member" ] || fail invalid-deb
		[ -n "$data_member" ] || fail invalid-deb
		case "$control_member $data_member" in
			*.zst*) command -v zstd >/dev/null 2>&1 || fail missing-tool-zstd ;;
		esac
		(cd "$temporary_dir" && ar x "$package_path") || fail deb-extract-failed
		mkdir -p "$temporary_dir/control" || fail temporary-directory-failed
		extract_tar "$temporary_dir/$control_member" "$temporary_dir/control" || fail deb-extract-failed
		extract_tar "$temporary_dir/$data_member" "$temporary_dir/root" || fail deb-extract-failed
		control_file="$temporary_dir/control/control"
		[ -f "$control_file" ] || fail invalid-deb
		package_name="$(sed -n 's/^Package:[[:space:]]*//p' "$control_file" | head -n1)"
		package_arch="$(sed -n 's/^Architecture:[[:space:]]*//p' "$control_file" | head -n1)"
		package_version="$(sed -n 's/^Version:[[:space:]]*//p' "$control_file" | head -n1)"
	fi
	[ "$package_name" = uuyc ] || fail package-name-mismatch
	[ "$package_arch" = amd64 ] || fail package-architecture-mismatch
	printf '%s\n' "$package_version" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+-[0-9]+$' >/dev/null || fail invalid-package-version
	printf '[INFO] product=uuyc arch=amd64 version=%s\n' "$package_version"
	printf '[INFO] sha256=%s\n' "$package_sha256"

	stage=stop
	if [ -x /opt/uuyc/bin/uuyc ]; then
		had_previous=true
	fi
	if [ -d /run/systemd/system ]; then
		if systemctl cat uuyc.socket >/dev/null 2>&1; then
			systemctl stop uuyc.socket uuyc.service || fail stop-existing-service-failed
		fi
	fi
	if [ -x /opt/uuyc/bin/Upgrade ]; then
		/opt/uuyc/bin/Upgrade stop-clients || fail stop-existing-clients-failed
	fi

	stage=install
	install_payload "$temporary_dir/root" "$temporary_dir/payload.tar" || fail install-payload-failed
	if command -v restorecon >/dev/null 2>&1; then
		restorecon -R /opt/uuyc /usr/lib/uuyc /usr/bin/uuyc /usr/bin/uuyc-cli \
			/usr/lib/systemd/system/uuyc.service /usr/lib/systemd/system/uuyc.socket \
			/usr/lib/systemd/user/uuyc-gui.service /usr/share/applications/uuyc.desktop \
			"/usr/share/gnome-shell/extensions/$EXTENSION_UUID" \
			/usr/share/icons/hicolor/256x256/apps/uuyc.ico >/dev/null 2>&1 ||
			warn "restorecon 失败，SELinux 上下文可能未刷新"
	fi
	if [ -x /usr/lib/uuyc/webview-apparmor ]; then
		# Debian/Ubuntu 上配置 WebView 的 AppArmor 放行；其它发行版为无操作。
		/usr/lib/uuyc/webview-apparmor configure ||
			warn "AppArmor WebView 配置失败（不影响基础远控功能）"
	fi
	check_runtime_libs

	stage=configure
	install -d -m 0755 /var/lib/Netease /var/lib/Netease/uuyc || fail storage-directory-failed
	chmod 0755 /var/lib/Netease /var/lib/Netease/uuyc || fail storage-directory-failed
	chown root:root /var/lib/Netease /var/lib/Netease/uuyc || fail storage-directory-failed
	install -d -m 0700 /var/lib/Netease/uuyc/cache /var/lib/Netease/uuyc/ftp_metadata || fail storage-directory-failed
	chmod 0700 /var/lib/Netease/uuyc/cache /var/lib/Netease/uuyc/ftp_metadata || fail storage-directory-failed
	chown root:root /var/lib/Netease/uuyc/cache /var/lib/Netease/uuyc/ftp_metadata || fail storage-directory-failed
	if [ ! -e /var/lib/Netease/uuyc/install_config.ini ]; then
		install -m 0644 /usr/lib/uuyc/install_config.ini /var/lib/Netease/uuyc/install_config.ini || fail install-config-failed
	fi
	chmod 0644 /var/lib/Netease/uuyc/install_config.ini || fail install-config-failed
	chown root:root /var/lib/Netease/uuyc/install_config.ini || fail install-config-failed
	for spec in \
		'0755 /opt/uuyc/log' \
		'1777 /opt/uuyc/log/client' \
		'1777 /opt/uuyc/log/client/log' \
		'0755 /opt/uuyc/log/server' \
		'0755 /opt/uuyc/log/server/log' \
		'0755 /opt/uuyc/log/healthd' \
		'0755 /opt/uuyc/log/healthd/log' \
		'1777 /opt/uuyc/log/upgrade' \
		'1777 /opt/uuyc/log/upgrade/log' \
		'0755 /opt/uuyc/log/service' \
		'0755 /opt/uuyc/log/service/log' \
		'1777 /opt/uuyc/log/launcher' \
		'1777 /opt/uuyc/log/launcher/log' \
		'1777 /opt/uuyc/log/uuyc-cli' \
		'1777 /opt/uuyc/log/uuyc-cli/log' \
		'1777 /opt/uuyc/log/webview_host' \
		'1777 /opt/uuyc/log/wow_helper_plugin' \
		'1777 /opt/uuyc/log/wow_helper_plugin/log'
	do
		mode=${spec%% *}
		path=${spec#* }
		ensure_dir "$mode" "$path" || fail "log-directory-failed:$path"
	done

	stage=extension
	gnome_major=''
	if command -v gnome-shell >/dev/null 2>&1; then
		gnome_major="$(gnome-shell --version 2>/dev/null | sed -n 's/^[^0-9]*\([0-9][0-9]*\)\..*/\1/p' | head -n1)" || true
	fi
	if [ -n "$gnome_major" ]; then
		if [ -n "$script_dir" ] && [ -f "$script_dir/scripts/fix-gnome-extension.sh" ]; then
			install -m 0755 "$script_dir/scripts/fix-gnome-extension.sh" /usr/lib/uuyc/fix-gnome-extension ||
				warn "安装扩展兼容修复工具失败"
		fi
		patch_extension_metadata "/usr/share/gnome-shell/extensions/$EXTENSION_UUID/metadata.json" "$gnome_major" ||
			warn "系统 GNOME 扩展 metadata 更新失败"
		# 兼容多用户与 ostree 系发行版（/home 或 /var/home）。
		user_homes="$(getent passwd | awk -F: '($6 ~ /^\/home\// || $6 ~ /^\/var\/home\//) {print $6}' | sort -u)" || user_homes=''
		sudo_home=''
		if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
			sudo_home="$(getent passwd "$SUDO_USER" | cut -d: -f6)" || sudo_home=''
		fi
		{
			printf '%s\n' "$user_homes"
			[ -z "$sudo_home" ] || printf '%s\n' "$sudo_home"
		} | sed '/^$/d' | sort -u > "$temporary_dir/user_homes"
		while IFS= read -r user_home; do
			[ -n "$user_home" ] || continue
			patch_extension_metadata "$user_home/.local/share/gnome-shell/extensions/$EXTENSION_UUID/metadata.json" "$gnome_major" ||
				warn "用户 GNOME 扩展 metadata 更新失败：$user_home"
		done < "$temporary_dir/user_homes"
		printf '[INFO] GNOME 扩展 shell-version 已补充 %s（系统副本 + 本地用户副本），注销重登后生效\n' "$gnome_major"
	else
		warn "未检测到 GNOME Shell，跳过扩展兼容性标记"
	fi

	stage=systemd
	systemctl daemon-reload || fail daemon-reload-failed
	systemctl enable uuyc.socket uuyc.service >/dev/null 2>&1 || fail enable-service-failed
	systemctl start uuyc.socket || fail start-socket-failed
	systemctl is-active --quiet uuyc.socket || fail control-socket-not-active
	printf '[OK] uuyc.socket active\n'
	if [ "$had_previous" = false ] && [ -f /usr/lib/uuyc/start-after-install ]; then
		python3 /usr/lib/uuyc/start-after-install || warn "首次安装后的客户端启动步骤未完成"
	fi

	if ! install_optional_extension; then
		printf '[扩展] 可选步骤未完成；UU 远程已安装成功，不受影响。\n' >&2
	fi

	printf '[OK] package=uuyc version=%s installed\n' "$package_version"
	printf '[INFO] 从应用菜单启动“网易UU远程”，或运行 uuyc。\n'
	printf '[INFO] 若扩展仍显示 OUT OF DATE，请注销并重新登录 GNOME。\n'
)

main "$@"
