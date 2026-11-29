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

用 `adb shell getprop ro.build.version.sdk` 检查 API 级别，用 `adb shell getprop ro.product.cpu.abi` 检查设备的首选 ABI。解压对应的构建包，从二进制所在目录执行：

```bash
sha256sum --check SHA256SUMS
adb push rtp2httpd /data/local/tmp/rtp2httpd
adb shell chmod 755 /data/local/tmp/rtp2httpd
adb shell /data/local/tmp/rtp2httpd -C -l 127.0.0.1:5140
```

需要自定义频道或监听配置时，用仓库的 `rtp2httpd.conf` 作模板，将配置上传到 `/data/local/tmp/`，并用 `-c /data/local/tmp/rtp2httpd.conf` 指定配置文件。为局域网客户端提供服务时，按需配置监听地址和 `r2h-token`。

远程播放列表和节目单可以通过 `curl`、`uclient-fetch`、`wget` 或 `busybox wget` 抓取。把可用工具所在的目录加入启动进程的 `PATH`。BusyBox 只需启用 `wget` applet，即可直接用于 HTTP 抓取。通过 BusyBox 抓取 HTTPS 地址时，该 applet 还需要支持 HTTPS。
