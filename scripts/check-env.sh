#!/bin/sh
# 只读环境检查：UU远程在 Fedora 上的依赖与 IPC 前置条件
set -u

echo "== 目录属主 =="
ls -ld / /run /opt /opt/uuyc /var/lib/Netease/uuyc 2>/dev/null

echo
echo "== setuid 关键程序 =="
ls -l /usr/bin/sudo /usr/bin/su /usr/bin/pkexec /usr/bin/passwd 2>/dev/null

echo
echo "== 服务状态 =="
systemctl is-active uuyc.service uuyc.socket 2>/dev/null

echo
echo "== 运行进程 =="
pgrep -a uuyc | head -10

echo
echo "== IPC 套接字 =="
ss -xlp 2>/dev/null | grep -i uuyc || true

echo
echo "== 最近错误 =="
journalctl -u uuyc.service -n 20 --no-pager 2>/dev/null | grep -Ei 'error|failed|listen' | tail -10
