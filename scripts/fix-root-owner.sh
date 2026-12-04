#!/bin/sh
# 修复 UU远程 服务端 IPC 校验失败：根目录必须属于 root
set -e

if [ "$(id -u)" -ne 0 ]; then
    echo "请用 root 运行：sudo $0" >&2
    exit 1
fi

chown root:root /
ls -ld /
systemctl restart uuyc.service || true
