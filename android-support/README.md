# Android 机顶盒

Android 构建保留状态页和转流，移除内置播放器和频道快照。根据机顶盒的 ABI 和系统版本选择构建包。

| 构建包 | 架构 | 系统版本 |
| --- | --- | --- |
| `rtp2httpd-android-arm64-v8a` | ARM64 | Android 5.0（API 21）及以上 |
| `rtp2httpd-android-armeabi-v7a` | 32 位 ARMv7 | Android 5.0（API 21）及以上 |
| `rtp2httpd-android-armeabi-v7a-api14` | 32 位 ARMv7 | Android 4.0 至 4.4（API 14 至 19） |

API 14 版使用 Android 4.0 动态链接器支持的非 PIE 格式。Android 5.0 起要求 PIE，请选用对应架构的 API 21 版。老款机顶盒建议先用默认的单 worker 运行。设备内置浏览器较旧时，可以从另一台设备的现代浏览器打开状态页。

## 构建

在 Linux x86_64 上准备 CMake、GNU binutils 和 `.nvmrc` 指定的 Node.js 版本。API 21 使用 Android NDK r28c，API 14 使用 r17c。从仓库根目录执行：

```bash
corepack pnpm install --frozen-lockfile
export ANDROID_NDK_HOME=/path/to/android-ndk-r28c
android-support/build.sh arm64-v8a
android-support/build.sh armeabi-v7a
ANDROID_NDK_HOME=/path/to/android-ndk-r17c android-support/build.sh armeabi-v7a 14
```

产物位于 `build-android-<ABI>-api<级别>/dist/`。分支构建的产物可从 GitHub Actions 下载。发布指向含 Android 工作流的标签后，工作流会把三个 ZIP 和压缩包 SHA-256 校验文件附加到 GitHub Release。使用含 `-android` 的标签（如 `v1.0.0-android.1`）时，通用平台发布任务会跳过。

## 安装和启动

### 在机顶盒上在线安装并注册开机启动

下载 [install-device.sh](https://raw.githubusercontent.com/vmlive/rtp2httpd/main/android-support/install-device.sh)，复制到机顶盒。在 root shell 中执行：

```sh
cd /data/local/tmp
sh install-device.sh --check-boot
sh install-device.sh --online
```

脚本检查可用的 Magisk `service.d` 或 ROM 的直接 `init.d` 启动入口，自动选择 Android 发布包并校验 SHA-256。程序和配置安装到 `/data/rtp2httpd/`。首次安装下载 [公开配置样例](https://raw.githubusercontent.com/vmlive/rtp2httpd/main/android-support/rtp2httpd.conf.example)；升级时保留已有配置。样例沿用 5240 端口，默认监听本机。编辑 `/data/rtp2httpd/rtp2httpd.conf` 可设置播放列表和局域网监听地址。

如果 ROM 文档明确说明会执行 `/system/etc/init.d`，可以用 `--boot init.d` 指定。目录需要可写。脚本会在检测不到启动入口时停止，注册后可通过一次设备重启确认，服务日志位于 `/data/rtp2httpd/service.log`。给在线安装命令加 `--start`，可在当前终端立即用这份配置启动。

暂时无法确认 ROM 的启动入口时，`--check-boot` 会列出只读诊断和匹配到的启动线索。要先安装并前台运行，可以执行 `sh install-device.sh --online --boot none --start`。

老设备若无法访问 GitHub 的 HTTPS，可把 Release ZIP 和原样的 `rtp2httpd.conf.example` 放到局域网 HTTP 下载目录，然后运行 `sh install-device.sh --online --mirror http://电脑IP:8000`。镜像文件同样按脚本里固定的 SHA-256 值校验。

### 接入已有的自定义开机脚本

如果设备已有能以 root 权限后台启动服务的开机脚本，可以使用自定义模式。

```sh
sh install-device.sh --online --boot custom
```

安装器会生成 `/data/rtp2httpd/start.sh`，由你将下面这一行接入已有的开机脚本。以后使用同一模式升级即可沿用该调用。

```sh
/system/bin/sh /data/rtp2httpd/start.sh
```

如果原先手动配置了 `rtp2httpd` 的启动命令或循环，用上面这一行替换那一段，保留开机脚本的其他内容。安装器只写自己的程序、配置和启动脚本。需要沿用旧配置时，可将它复制到 `/data/rtp2httpd/rtp2httpd.conf`，再将权限设为 `600`。

完成接入后重启设备，检查 `/data/rtp2httpd/rtp2httpd.pid` 和 `/data/rtp2httpd/service.log`。自定义模式的开机启动依赖 ROM 实际执行已有脚本，以及相应的 SELinux 域有权访问安装目录和启动程序。

### 在机顶盒上离线安装

把 `install-device.sh`、对应架构的 Release ZIP 和 `rtp2httpd-android-SHA256SUMS` 放进机顶盒上的同一个目录。设备需要 `unzip` 和 `sha256sum`，可使用 BusyBox 提供的 applet。进入该目录后执行：

```sh
sh install-device.sh
```

脚本会根据设备的 API 和 ABI 选包，校验文件，并在试运行成功后替换 `/data/local/tmp/rtp2httpd`。已有配置文件会保留。添加 `--start` 可在当前终端启动，使用 `127.0.0.1:5140`。

### 通过 ADB 一键安装

在 Linux、macOS 或 WSL 的电脑上准备 Bash、ADB、curl、unzip 和 SHA-256 工具。开启机顶盒的 ADB 调试，在机顶盒上授权电脑，并确认 `adb devices` 将设备列为 `device`。从仓库根目录执行：

```bash
bash android-support/install.sh
```

脚本读取机顶盒的 Android API 和 ABI，从 GitHub Release 下载对应的 ZIP，校验 ZIP 和二进制后安装到 `/data/local/tmp/rtp2httpd`。默认版本为 `v1.0.0-android.1`。连接了多台设备时，用 `--serial <设备序列号>` 选择机顶盒。需要指定版本时，用 `--tag <标签>`。

添加 `--start` 可在当前终端前台启动，监听机顶盒的 `127.0.0.1:5140`。升级已运行的服务时，请先停止原进程，再使用 `--start`。

### 手动安装

用 `adb shell getprop ro.build.version.sdk` 检查 API 级别，用 `adb shell getprop ro.product.cpu.abi` 检查设备的首选 ABI。解压对应的构建包，从二进制所在目录执行：

```bash
sha256sum --check SHA256SUMS
adb push rtp2httpd /data/local/tmp/rtp2httpd
adb shell chmod 755 /data/local/tmp/rtp2httpd
adb shell /data/local/tmp/rtp2httpd -C -l 127.0.0.1:5140
```

需要自定义频道或监听配置时，用仓库的 `rtp2httpd.conf` 作模板，将配置上传到 `/data/local/tmp/`，并用 `-c /data/local/tmp/rtp2httpd.conf` 指定配置文件。为局域网客户端提供服务时，按需配置监听地址和 `r2h-token`。

远程播放列表和节目单可以通过 `curl`、`uclient-fetch`、`wget` 或 `busybox wget` 抓取。把可用工具所在的目录加入启动进程的 `PATH`。BusyBox 只需启用 `wget` applet，即可直接用于 HTTP 抓取。通过 BusyBox 抓取 HTTPS 地址时，该 applet 还需要支持 HTTPS。
