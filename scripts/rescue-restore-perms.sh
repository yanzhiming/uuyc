#!/bin/sh
# 仅在救援模式（GRUB rd.break）chroot /sysroot 后运行。
# 用途：chown -R root:root /usr 会清除 setuid/setgid 位，用 RPM 数据库恢复。
set -e

if ! command -v rpm >/dev/null 2>&1; then
    echo "未找到 rpm，请确认已在 chroot /sysroot 环境中运行" >&2
    exit 1
fi

echo "恢复属主（chown 会清除 setuid，必须在设置权限之前）..."
rpm --setugids -a

echo "恢复权限..."
rpm --setperms -a

echo "检查 sudo:"
ls -l /usr/bin/sudo
