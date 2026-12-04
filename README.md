# uuyc — 网易UU远程 Fedora 安装与修复

记录在 Fedora 45（GNOME 49 / Wayland / systemd 262）上安装网易UU远程官方 Linux 客户端时的排障过程与修复脚本。

## 现象

- 官方 deb 安装后，客户端启动画面出现后窗口消失，不进入登录/主界面。
- `uuyc.service` 反复重启，日志：
  `server_start result=failed reason=IPC server could not listen`
- `uuyc_server` 以 code 2 退出，GUI 无法连接本地 IPC。

## 根因

`uuyc_server` 初始化本地 IPC 端点时会逐级校验控制 socket 的父目录：

1. 必须是目录；
2. 属主必须是 **root (uid 0)**；
3. group/other 不能有写权限（除非设置了 sticky 位）。

本机 `/` 曾被改为 `siem:siem`，校验到 `/` 时 `st_uid(1000) != 0`，返回 `EACCES(13)`，
最终报 `ipc_server_init result=failed stage=resolve code=13` → `IPC server could not listen`。

修复：

```sh
sudo chown root:root /
sudo systemctl restart uuyc.service
```

服务端随后正常监听：

- `/run/user/<uid>/uuyc-utils-local-socket-<uid>/uuyc-*.sock`
- `/run/uuyc-server-storage.sock`

GUI 显示主界面。

## 安装要点（Fedora）

官方 [install.sh](./install.sh) 仅支持 Ubuntu 18.04+，Fedora 需手动安装官方 deb 内容：

1. 下载 deb（官方 API 的 `nrd-uuyc_<version>_amd64.deb`）。
2. 解包到根目录：`/opt/uuyc`、`/usr/lib/uuyc`、systemd unit、`/var/lib/Netease/uuyc`。
3. 关键修正：
   - 恢复 `/lib -> usr/lib` 软链接（deb 内的 `lib/` 目录会覆盖该软链接）。
   - `/opt` 属主必须为 `root:root`（服务端启动自检）。
   - `/` 属主必须为 `root:root`（本文根因）。
   - unit 文件执行 `restorecon`，确保 SELinux 类型为 `systemd_unit_file_t`。
   - 安装依赖：`webkit2gtk4.1`、`libsoup3`、`libXres` 等。
4. 启动服务：`sudo systemctl enable --now uuyc.socket uuyc.service`。
5. 用户级 GUI 自启动：`~/.config/autostart/uuyc.desktop` 或 `systemctl --user enable uuyc-gui.service`。

## 脚本

- `scripts/check-env.sh`：只读检查（根目录属主、setuid 位、服务状态、socket）。
- `scripts/fix-root-owner.sh`：修复 `/` 属主（需 root）。
- `scripts/rescue-restore-perms.sh`：救援模式下恢复 RPM 记录的属主与权限（修复 chown 清除 setuid 位的问题）。

## 注意：不要随意 chown -R /usr

`chown` 会清除文件的 setuid/setgid 位。若已执行 `chown -R root:root /usr`，需在救援模式（GRUB `rd.break`）中执行：

```sh
mount -o remount,rw /sysroot
chroot /sysroot
rpm --setugids -a      # 先恢复属主
rpm --setperms -a      # 再恢复权限（必须在 chown 之后）
exit
exit
```

## 参考

- 官方安装脚本：[install.sh](./install.sh)
- 服务端日志：`/opt/uuyc/log/server/log/*.slog`
