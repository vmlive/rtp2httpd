# Android 机顶盒

支持 Android 7.0（API 24）及以上，以及 `arm64-v8a` 和 `armeabi-v7a` 两种 ABI。Android 构建保留状态页和转流，移除内置播放器和频道快照。

## 构建

在 Linux x86_64 上准备 CMake、Android NDK r28c 和 `.nvmrc` 指定的 Node.js 版本。从仓库根目录执行：

```bash
corepack pnpm install --frozen-lockfile
export ANDROID_NDK_HOME=/path/to/android-ndk-r28c
android-support/build.sh arm64-v8a
android-support/build.sh armeabi-v7a
```

每个架构的二进制和校验文件位于 `build-android-<ABI>/dist/`。分支构建的产物可从 GitHub Actions 下载。发布指向含 Android 工作流的标签后，工作流会把两个 ZIP 和压缩包 SHA-256 校验文件附加到 GitHub Release。

## 安装和启动

用 `adb shell getprop ro.product.cpu.abilist` 检查设备支持的 ABI。解压对应的构建包，从二进制所在目录执行：

```bash
sha256sum --check SHA256SUMS
adb push rtp2httpd /data/local/tmp/rtp2httpd
adb shell chmod 755 /data/local/tmp/rtp2httpd
adb shell /data/local/tmp/rtp2httpd -C -l 127.0.0.1:5140
```

需要自定义频道或监听配置时，用仓库的 `rtp2httpd.conf` 作模板，将配置上传到 `/data/local/tmp/`，并用 `-c /data/local/tmp/rtp2httpd.conf` 指定配置文件。为局域网客户端提供服务时，按需配置监听地址和 `r2h-token`。远程 HTTP(S) 播放列表和节目单的抓取需要设备的 `PATH` 中有 `curl`、`wget` 或 `uclient-fetch`。
