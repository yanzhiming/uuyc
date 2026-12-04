#!/bin/sh
# 为 UU 的 drag-monitor GNOME 扩展补充当前 GNOME Shell 主版本。
#
# UU 的扩展 metadata 只声明了发布时的 GNOME 版本；GNOME 大版本升级后会显示
# OUT OF DATE 并停止加载。安装脚本会自动执行本逻辑；升级 GNOME 后可再次运行：
#
#   sudo ./scripts/fix-gnome-extension.sh
#
# 会更新系统副本以及所有本地用户（/home、/var/home）的扩展副本。
# 重新登录 GNOME 后生效。

set -eu

UUID='drag-monitor@uuyc.netease.com'

if [ "$(id -u)" -ne 0 ]; then
    echo "请用 root 运行：sudo $0" >&2
    exit 1
fi
if ! command -v gnome-shell >/dev/null 2>&1; then
    echo "未找到 gnome-shell，跳过扩展兼容标记"
    exit 0
fi

major="$(gnome-shell --version 2>/dev/null | sed -n 's/^[^0-9]*\([0-9][0-9]*\)\..*/\1/p' | head -n1)"
if [ -z "$major" ]; then
    echo "无法解析 GNOME Shell 版本，跳过" >&2
    exit 1
fi

patch() {
    metadata=$1
    [ -f "$metadata" ] || return 0
    result="$(python3 - "$metadata" "$major" <<'PY'
import json
import sys

path, major = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as file:
    data = json.load(file)
versions = data.get("shell-version")
if not isinstance(versions, list):
    versions = []
changed = major not in versions
if changed:
    versions.append(major)
    data["shell-version"] = versions
    with open(path, "w", encoding="utf-8") as file:
        json.dump(data, file, ensure_ascii=False, indent=2)
        file.write("\n")
print("changed" if changed else "unchanged")
PY
)" || {
        echo "更新失败：$metadata" >&2
        return 1
    }
    if [ "$result" = changed ]; then
        echo "已更新：$metadata（GNOME Shell $major）"
    else
        echo "无需更新：$metadata"
    fi
}

patch "/usr/share/gnome-shell/extensions/$UUID/metadata.json"

getent passwd |
    awk -F: '($6 ~ /^\/home\// || $6 ~ /^\/var\/home\//) {print $6}' |
    sort -u |
    while IFS= read -r home; do
        [ -n "$home" ] || continue
        patch "$home/.local/share/gnome-shell/extensions/$UUID/metadata.json" ||
            echo "更新失败：$home/.local/share/gnome-shell/extensions/$UUID/metadata.json" >&2
    done

echo "完成；重新登录 GNOME 后生效。"
