# uuyc — 网易UU远程 Fedora 安装与修复

在 Fedora 45（GNOME Shell 51.1 / Wayland / systemd）上安装网易UU远程官方 Linux 客户端。
官方 `install.sh` 只支持 Ubuntu，本项目提供等价的 Fedora 脚本安装流程，并收录排障中发现的修复。

## 快速开始

```sh
git clone https://cnb.cool/yanzhiming/uuyc.git
cd uuyc
sudo sh install-fedora.sh
```

也可以使用已下载的官方 deb（离线或测试）：

```sh
sudo sh install-fedora.sh --package-file ./nrd-uuyc_4.48.7.27441-1_amd64.deb
```

指定其它下载地址：

```sh
sudo sh install-fedora.sh --package-url 'https://example.com/uuyc.deb'
```

安装完成后从应用菜单启动“网易UU远程”，或运行 `uuyc`。

## install-fedora.sh 做了什么

1. 从官方发布通道下载与官网相同的 amd64 deb（默认
   `https://api.nrd.nie.163.com/api/v1/release/dl/8?channel=gwqd`）。
2. 使用 `ar` + `tar` 解包，不依赖 `dpkg` / `apt`。
3. 校验包名、架构、版本号，并输出 SHA256。
4. 安装前停止已运行的服务与客户端；安装 `/opt/uuyc`、`/usr/bin`、systemd
   unit、桌面文件、图标和 GNOME 扩展。
5. 保护 Fedora 的 `/lib -> usr/lib` 软链接（deb 内的 `lib/` 目录不得覆盖它）。
6. 补做 deb `postinst` 在 Fedora 上需要的手工步骤：`/var/lib/Netease/uuyc`
   存储目录、`install_config.ini`、`/opt/uuyc/log` 各种日志目录及权限。
7. `systemctl enable uuyc.socket uuyc.service` 并启动 socket。
8. 将 GNOME 扩展 `drag-monitor@uuyc.netease.com` 的 `shell-version`
   补充为当前 GNOME Shell 主版本（系统副本 + 执行 sudo 的桌面用户副本）。
9. 可选：按官方安装脚本同样的方式，交互式安装锁屏远程桌面扩展
   `allowlockedremotedesktop@kamens.us`（仅 Wayland，默认不安装）。

安装脚本会检查 `/` 与 `/run` 的属主和权限；不满足 UU 服务端 IPC 校验时会
直接报错并给出修复命令（见下文根因）。

## 修复内容

### 1. 服务端 IPC 无法监听（根因）

`uuyc_server` 初始化本地 IPC 端点时会逐级校验控制 socket 的父目录：

1. 必须是目录；
2. 属主必须是 **root (uid 0)**；
3. group/other 不能有写权限（除非设置了 sticky 位）。

本机 `/` 曾被改为 `siem:siem`，校验到 `/` 时 `st_uid(1000) != 0`，返回
`EACCES(13)`，最终报：

```text
ipc_server_init result=failed stage=resolve code=13
IPC server could not listen
```

修复：

```sh
sudo chown root:root /
sudo systemctl restart uuyc.service
```

服务端随后正常监听 `/run/uuyc-utils-*` 与 `/run/uuyc-server-storage.sock`，
GUI 显示主界面。

### 2. GNOME 扩展在 GNOME 51 上显示 OUT OF DATE

官方 deb 内的扩展 metadata 只声明了 `46`；客户端用户目录中的副本声明
`46`、`49`，在 GNOME Shell 51.1 上都会被标记为 OUT OF DATE，扩展不会加载。
`install-fedora.sh` 会读取当前 `gnome-shell --version`，把主版本追加进
`shell-version`：

- `/usr/share/gnome-shell/extensions/drag-monitor@uuyc.netease.com/metadata.json`
- `~/.local/share/gnome-shell/extensions/drag-monitor@uuyc.netease.com/metadata.json`

GNOME Shell 只在启动/重登时读取扩展 metadata，**注销并重新登录后生效**。

### 3. 125% 分数缩放下的 Qt 界面模糊（可选）

UU 是 Qt5/X11 应用。GNOME 分数缩放会给 XWayland 2x 缓冲区，合成器再下采样到
物理分辨率；Qt 默认按 1x 渲染，文字被缩小重采样后发虚。强制 Qt 2x 渲染可以让
文字清晰度与原生应用一致：

```sh
./scripts/fix-qt-scaling.sh enable    # 写入 QT_SCALE_FACTOR=2 并重启 GUI
./scripts/fix-qt-scaling.sh disable   # 移除并重启 GUI
./scripts/fix-qt-scaling.sh status
```

仅在 125%/150% 等分数缩放下使用；100% 缩放不要启用，否则界面会过大。
窗口尺寸的进一步调整尚未处理，后续再修。

## 脚本

- `install-fedora.sh`：Fedora 脚本安装器（下载、解包、安装、修复、systemd、扩展）。
- `scripts/check-env.sh`：只读检查（目录属主、服务、socket、扩展、Qt 缩放配置）。
- `scripts/fix-root-owner.sh`：修复 `/` 属主（需 root）。
- `scripts/fix-qt-scaling.sh`：分数缩放下启用/禁用 Qt 2x 渲染。
- `scripts/rescue-restore-perms.sh`：救援模式下恢复 RPM 记录的属主与权限。

## Fedora 依赖

deb 已自带大部分运行库。Fedora 侧仍需常见的桌面/多媒体库，例如：

```sh
sudo dnf install webkit2gtk4.1 libXres libsoup3 pulseaudio-libs \
    xkeyboard-config mesa-libGL libxkbcommon-x11 bubblewrap
```

若缺少库，服务日志会给出 `error while loading shared libraries`；可按提示补装。

## 注意：不要随意 chown -R /usr

`chown` 会清除文件的 setuid/setgid 位。若已执行 `chown -R root:root /usr`，需在
救援模式（GRUB `rd.break`）中执行：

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
