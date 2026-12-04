# uuyc — 网易UU远程 Linux 安装与修复

在 Linux 上安装网易UU远程官方客户端。官方 `install.sh` 只支持 Ubuntu 18.04+，
本项目提供跨发行版的脚本安装流程，并收录排障中发现的修复。

实测环境为 Fedora 45 / GNOME Shell 51.1，使用的官方安装包为
`nrd-uuyc_4.48.7.27441-1_amd64.deb`。

> 安装脚本会从官方发布通道下载当时最新的 deb，实际版本以安装输出为准；
> 若上游包结构或行为发生变化，可能需要同步更新脚本。

## 支持的发行版

- Fedora / RHEL / CentOS Stream / Rocky / AlmaLinux 等 rpm 系
- Debian / Ubuntu / Linux Mint / Pop!_OS 等 deb 系
- Arch / Manjaro / EndeavourOS
- openSUSE / SLES
- 其它使用 systemd 的 x86_64 发行版（未识别时按通用流程安装）

官方仅提供 `amd64` deb，因此只支持 x86_64；安装需要 systemd。

## 快速开始

一键安装：

```sh
curl -fsSL 'https://cnb.cool/yanzhiming/uuyc/-/git/raw/main/install-linux.sh' | sudo sh
```

> 仓库根目录的 `install.sh` 是官方 Ubuntu 脚本；Fedora 等其它发行版请使用
> `install-linux.sh`（即上面的地址）。

也可以克隆仓库后本地执行：

```sh
git clone https://cnb.cool/yanzhiming/uuyc.git
cd uuyc
sudo sh install-linux.sh
```

使用已下载的官方 deb（离线或测试）：

```sh
sudo sh install-linux.sh --package-file ./nrd-uuyc_4.48.7.27441-1_amd64.deb
```

指定其它下载地址：

```sh
sudo sh install-linux.sh --package-url 'https://example.com/uuyc.deb'
```

安装完成后从应用菜单启动“网易UU远程”，或运行 `uuyc`。

## install-linux.sh 做了什么

1. 从官方发布通道下载与官网相同的 amd64 deb（默认
   `https://api.nrd.nie.163.com/api/v1/release/dl/8?channel=gwqd`）。
2. 解包：deb 系优先用 `dpkg-deb`，其它发行版用 `ar` + `tar`（支持 zst/xz/gz）。
3. 校验包名、架构、版本号，并输出 SHA256。
4. 停止已运行的 UU 服务与客户端。
5. 安装 `/opt/uuyc`、`/usr/bin`、systemd unit、桌面文件、图标和 GNOME 扩展。
6. 自动识别 usrmerge：`/lib -> usr/lib` 的发行版合并到 `/usr/lib`，
   非 usrmerge 的发行版合并回 `/lib`，不会破坏 `/lib`。
7. 补做 deb `postinst` 的存储目录、`install_config.ini`、日志目录与权限。
8. 在 Ubuntu 24.04+ 等启用 AppArmor 用户命名空间限制的系统上配置 WebView 放行；
   其它发行版自动跳过。
9. `systemctl enable uuyc.socket uuyc.service` 并启动 socket。
10. 按当前 GNOME Shell 主版本修补 UU 的 `drag-monitor` 扩展，
    覆盖系统副本和所有本地用户副本。
11. 可选：交互式安装官方同款的锁屏远程桌面扩展
    `allowlockedremotedesktop@kamens.us`（仅 Wayland，默认不安装）。
12. 检查运行库缺失情况，并按发行版打印依赖安装提示。

安装脚本会检查 `/` 与 `/run` 的属主和权限；不满足 UU 服务端 IPC 校验时会
直接报错并给出修复命令（见下文根因）。

## 跨 GNOME 版本

扩展 `drag-monitor@uuyc.netease.com` 的 metadata 只声明了发布时的 GNOME
版本（deb 内为 `46`，用户缓存可能为 `46`、`49`），GNOME 大版本升级后会显示
`OUT OF DATE` 并停止加载。

安装脚本不硬编码版本，而是读取 `gnome-shell --version` 的主版本，并追加到：

- `/usr/share/gnome-shell/extensions/drag-monitor@uuyc.netease.com/metadata.json`
- `/home/*/.local/share/gnome-shell/extensions/drag-monitor@uuyc.netease.com/metadata.json`
- `/var/home/*/...`（ostree 系发行版）

GNOME Shell 只在启动/重登时读取扩展 metadata，**注销并重新登录后生效**。

GNOME 大版本升级后，可重新执行上面的网络安装命令，或使用仓库脚本：

```sh
sudo ./scripts/fix-gnome-extension.sh
```

克隆安装时，安装器还会把该工具装到 `/usr/lib/uuyc/fix-gnome-extension`，
可直接重复运行；使用网络一行命令安装时，重新执行同一命令即可刷新。

## 修复内容

### 1. 服务端 IPC 无法监听（根因）

`uuyc_server` 初始化本地 IPC 端点时会逐级校验控制 socket 的父目录：

1. 必须是目录；
2. 属主必须是 **root (uid 0)**；
3. group/other 不能有写权限（除非设置了 sticky 位）。

某些环境下 `/` 的属主可能被改成普通用户（例如 `user:user`），校验到 `/` 时
`st_uid(1000) != 0`，返回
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
GUI 显示主界面。安装脚本会自动做同样的前置检查。

### 2. GNOME 扩展 OUT OF DATE

见上文“跨 GNOME 版本”。`scripts/fix-gnome-extension.sh` 可重复运行，
适用于任意 GNOME 46+ 版本。

### 3. 125% 分数缩放下的 Qt 界面模糊（可选）

UU 是 Qt5/X11 应用。GNOME 分数缩放会给 XWayland 2x 缓冲区，合成器再下采样到
物理分辨率；Qt 默认按 1x 渲染，文字被缩小重采样后发虚。强制 Qt 2x 渲染可以让
文字清晰度与原生应用一致：

```sh
./scripts/fix-qt-scaling.sh enable    # 仅分数缩放；100% 时会拒绝
./scripts/fix-qt-scaling.sh disable   # 移除并重启 GUI
./scripts/fix-qt-scaling.sh status    # 查看当前缩放与启用状态
```

脚本会读取 `~/.config/monitors.xml` 判断当前缩放；100% 时 `enable` 会直接退出，
确需启用可加 `--force`。仅在 125%/150% 等分数缩放下使用，否则界面会过大。
窗口尺寸的进一步调整尚未处理，后续再修。

## 依赖

deb 已自带大部分运行库。各发行版通常还需要：

```sh
# Fedora / RHEL
sudo dnf install webkit2gtk4.1 libXres libsoup3 pulseaudio-libs \
    xkeyboard-config mesa-libGL libxkbcommon-x11 bubblewrap

# Debian / Ubuntu
sudo apt install libwebkit2gtk-4.1-0 libxres1 libpulse0 \
    libxkbcommon-x11-0 libgl1 bubblewrap

# Arch
sudo pacman -S webkit2gtk-4.1 libxres libpulse libxkbcommon mesa bubblewrap

# openSUSE
sudo zypper install webkit2gtk4.1 libXres1 libpulse0 \
    libxkbcommon-x11-0 Mesa-libGL1 bubblewrap
```

若缺少库，安装脚本会根据 `ldd` 输出提醒并打印对应安装命令。

## 脚本

- `install-linux.sh`：跨发行版安装器（下载、解包、安装、修复、systemd、扩展）。
- `scripts/fix-gnome-extension.sh`：为当前 GNOME Shell 版本修正扩展标记（可重跑）。
- `scripts/fix-qt-scaling.sh`：分数缩放下启用/禁用 Qt 2x 渲染。
- `scripts/check-env.sh`：只读检查（目录属主、服务、socket、扩展、Qt 缩放配置）。
- `scripts/fix-root-owner.sh`：修复 `/` 属主（需 root）。
- `scripts/rescue-restore-perms.sh`：救援模式下恢复 RPM 记录的属主与权限。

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
