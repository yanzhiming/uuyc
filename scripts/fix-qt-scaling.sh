#!/bin/sh
# 改善 GNOME 分数缩放（如 125%）下 UU（Qt5/X11）界面模糊。
#
# 原理：GNOME 的分数缩放会给 XWayland 一个 2x 缓冲区（本机 3072x1728），
# 合成器再下采样到物理分辨率（1920x1080）。UU 是 Qt5/X11 应用，默认按 1x
# 渲染，文字被缩小并重采样后发虚。强制 Qt 按 2x 渲染，再由合成器缩放到
# 物理像素，清晰度即可与原生 GTK 应用一致。
#
# 仅适用于 125%/150% 等分数缩放；100% 缩放请不要启用。
# 启用前会读取 monitors.xml 检查当前缩放，100% 时默认拒绝，避免界面被放大一倍。
# 需要重启 UU GUI 生效。
#
# 用法（以桌面用户身份运行，不要 sudo）：
#   ./scripts/fix-qt-scaling.sh enable
#   ./scripts/fix-qt-scaling.sh enable --force   # 100% 下仍要启用
#   ./scripts/fix-qt-scaling.sh disable
#   ./scripts/fix-qt-scaling.sh status

set -eu

action=${1:-status}
force=0
if [ "${2:-}" = "--force" ]; then
    force=1
elif [ -n "${2:-}" ]; then
    echo "未知参数：$2" >&2
    echo "用法: $0 enable|disable|status [--force]" >&2
    exit 2
fi

if [ "$(id -u)" = 0 ]; then
    echo "请以桌面用户身份运行，不要使用 sudo" >&2
    exit 1
fi

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
unit_dir="$config_home/systemd/user/uuyc-gui.service.d"
override="$unit_dir/override.conf"
monitors="$config_home/monitors.xml"

detect_scales() {
    [ -f "$monitors" ] || return 0
    sed -n 's:.*<scale>\([^<]*\)</scale>.*:\1:p' "$monitors" | sort -u
}

max_scale() {
    detect_scales | awk 'BEGIN { m = 0 } { if ($1 + 0 > m) m = $1 + 0 } END { if (m > 0) print m }'
}

is_fractional() {
    scale=$(max_scale)
    [ -n "$scale" ] || return 1
    awk -v s="$scale" 'BEGIN { exit !(s > 1) }'
}

reload_gui() {
    systemctl --user daemon-reload
    if systemctl --user is-active --quiet uuyc-gui.service; then
        systemctl --user restart uuyc-gui.service
    fi
}

case "$action" in
    enable)
        if ! is_fractional && [ "$force" -ne 1 ]; then
            echo "当前 GNOME 显示器缩放为 100%（或未检测到分数缩放）。" >&2
            echo "此时启用 QT_SCALE_FACTOR=2 会让 UU 界面放大一倍。" >&2
            echo "如确认仍要启用，请执行：$0 enable --force" >&2
            exit 1
        fi
        mkdir -p -- "$unit_dir"
        cat > "$override" <<'EOF'
[Service]
# GNOME 分数缩放：XWayland 使用 2x 缓冲，Qt5 默认 1x 渲染会被下采样导致模糊。
# 强制 Qt 2x 渲染；仅用于 125%/150% 等分数缩放，100% 缩放不要启用。
Environment=QT_SCALE_FACTOR=2
EOF
        reload_gui
        echo "已启用 QT_SCALE_FACTOR=2：$override"
        ;;
    disable)
        rm -f -- "$override"
        rmdir -- "$unit_dir" 2>/dev/null || true
        reload_gui
        echo "已移除 Qt 缩放覆盖配置"
        ;;
    status)
        scales=$(detect_scales | tr '\n' ' ')
        scales=${scales% }
        if [ -n "$scales" ]; then
            echo "当前 GNOME 显示器缩放：$scales"
        else
            echo "当前 GNOME 显示器缩放：未检测到（$monitors）"
        fi
        if [ -f "$override" ]; then
            echo "Qt 缩放覆盖：已启用"
            cat -- "$override"
        else
            echo "Qt 缩放覆盖：未启用"
        fi
        ;;
    *)
        echo "用法: $0 enable|disable|status [--force]" >&2
        exit 2
        ;;
esac
