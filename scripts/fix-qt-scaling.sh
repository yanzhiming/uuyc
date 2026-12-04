#!/bin/sh
# 改善 GNOME 分数缩放（如 125%）下 UU（Qt5/X11）界面模糊。
#
# 原理：GNOME 的分数缩放会给 XWayland 一个 2x 缓冲区（本机 3072x1728），
# 合成器再下采样到物理分辨率（1920x1080）。UU 是 Qt5/X11 应用，默认按 1x
# 渲染，文字被缩小并重采样后发虚。强制 Qt 按 2x 渲染，再由合成器缩放到
# 物理像素，清晰度即可与原生 GTK 应用一致。
#
# 仅适用于 125%/150% 等分数缩放；100% 缩放请不要启用。
# 需要重启 UU GUI 生效。
#
# 用法（以桌面用户身份运行，不要 sudo）：
#   ./scripts/fix-qt-scaling.sh enable
#   ./scripts/fix-qt-scaling.sh disable
#   ./scripts/fix-qt-scaling.sh status

set -eu

action=${1:-status}
if [ "$(id -u)" = 0 ]; then
    echo "请以桌面用户身份运行，不要使用 sudo" >&2
    exit 1
fi

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
unit_dir="$config_home/systemd/user/uuyc-gui.service.d"
override="$unit_dir/override.conf"

reload_gui() {
    systemctl --user daemon-reload
    if systemctl --user is-active --quiet uuyc-gui.service; then
        systemctl --user restart uuyc-gui.service
    fi
}

case "$action" in
    enable)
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
        if [ -f "$override" ]; then
            echo "已启用：$override"
            cat -- "$override"
        else
            echo "未启用"
        fi
        ;;
    *)
        echo "用法: $0 enable|disable|status" >&2
        exit 2
        ;;
esac
