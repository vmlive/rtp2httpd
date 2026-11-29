#!/usr/bin/env bash
# Download and install the Android build on an ADB-connected set-top box.
set -euo pipefail

usage() {
  cat <<'USAGE'
用法：bash android-support/install.sh [--serial SERIAL] [--tag TAG] [--start]

  --serial SERIAL  选择 adb devices 中的设备，可用 ANDROID_SERIAL 环境变量代替
  --tag TAG        指定 GitHub Release 标签，默认 v1.0.0-android.1
  --start          安装后在当前终端前台启动，监听机顶盒的 127.0.0.1:5140
  -h, --help       显示帮助
USAGE
}

fail() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

tag=v1.0.0-android.1
serial=${ANDROID_SERIAL:-}
start=0
while (($#)); do
  case "$1" in
    --serial)
      (($# >= 2)) || fail '--serial 需要设备序列号'
      serial=$2
      shift 2
      ;;
    --tag)
      (($# >= 2)) || fail '--tag 需要 Release 标签'
      tag=$2
      shift 2
      ;;
    --start)
      start=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "未知选项 $1，请用 --help 查看用法"
      ;;
  esac
done

[[ $tag =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]] || fail "无效的 Release 标签 $tag"
for tool in adb curl unzip; do
  command -v "$tool" >/dev/null || fail "请在电脑上安装 $tool"
done

if command -v sha256sum >/dev/null; then
  sha_cmd=(sha256sum)
elif command -v shasum >/dev/null; then
  sha_cmd=(shasum -a 256)
else
  fail '请在电脑上安装 sha256sum 或 shasum'
fi

adb_cmd=(adb)
if [[ -n $serial ]]; then
  adb_cmd+=(-s "$serial")
fi
if [[ $("${adb_cmd[@]}" get-state | tr -d '\r') != device ]]; then
  fail '请打开机顶盒的 ADB 调试、授权连接，并用 adb devices 检查设备。连接多台设备时用 --serial 指定一台'
fi

getprop() {
  "${adb_cmd[@]}" shell getprop "$1" | tr -d '\r\n'
}

api=$(getprop ro.build.version.sdk)
[[ $api =~ ^[1-9][0-9]{0,3}$ ]] && ((api >= 14)) || fail "不支持的 Android API 级别：${api:-未知}"
abis=$(getprop ro.product.cpu.abilist)
if [[ -z $abis ]]; then
  abis="$(getprop ro.product.cpu.abi),$(getprop ro.product.cpu.abi2)"
fi

if ((api >= 21)) && [[ ,$abis, == *,arm64-v8a,* ]]; then
  target=arm64-v8a
elif [[ ,$abis, == *,armeabi-v7a,* ]]; then
  target=armeabi-v7a
  if ((api < 21)); then
    target=armeabi-v7a-api14
  fi
else
  fail "没有适用于此设备的构建包（API $api，ABI $abis）"
fi

temp=$(mktemp -d "${TMPDIR:-/tmp}/rtp2httpd-android.XXXXXX")
remote=/data/local/tmp/rtp2httpd
staged=
cleanup() {
  if [[ -n $staged ]]; then
    "${adb_cmd[@]}" shell "rm -f '$staged'" >/dev/null 2>&1 || true
  fi
  rm -rf -- "$temp"
}
trap cleanup EXIT

archive="rtp2httpd-android-$target.zip"
url="https://github.com/vmlive/rtp2httpd/releases/download/$tag"
printf '检测到 Android API %s，选择 %s（%s）。\n' "$api" "$target" "$tag"

download() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 2 --max-time 120 "$url/$1" -o "$temp/$1" || fail "无法下载 $1（$tag）"
}

verify() {
  local manifest=$1 name=$2 expected actual
  expected=$(awk -v name="$name" '$2 == name || $2 == "*" name { print $1 }' "$temp/$manifest")
  [[ $expected =~ ^[0-9a-f]{64}$ ]] || fail "$manifest 中缺少有效的 $name 校验值"
  actual=$("${sha_cmd[@]}" < "$temp/$name")
  [[ ${actual%% *} == "$expected" ]] || fail "$name 的 SHA-256 校验失败"
}

download rtp2httpd-android-SHA256SUMS
download "$archive"
verify rtp2httpd-android-SHA256SUMS "$archive"
unzip -p "$temp/$archive" rtp2httpd > "$temp/rtp2httpd"
unzip -p "$temp/$archive" SHA256SUMS > "$temp/SHA256SUMS"
verify SHA256SUMS rtp2httpd

staged="$remote.new.${temp##*.}"
"${adb_cmd[@]}" push "$temp/rtp2httpd" "$staged" || fail '上传二进制失败，请检查 ADB 连接和设备存储空间'
probe=$("${adb_cmd[@]}" shell "chmod 755 '$staged' && '$staged' --help && echo RTP2HTTPD_PROBE_OK" | tr -d '\r') ||
  fail '机顶盒上的二进制启动验证失败'
# Older adbd versions may report a successful host exit even if the remote command fails.
if ! grep -Fxq RTP2HTTPD_PROBE_OK <<< "$probe" || ! grep -Fxq "Version ${tag#v}" <<< "$probe"; then
  printf '%s\n' "$probe" >&2
  fail '机顶盒无法运行这个二进制，或二进制版本与 Release 标签不符'
fi
# Android 4's Toolbox mv takes only source and destination.
installed=$("${adb_cmd[@]}" shell "if (cd '$remote') 2>/dev/null; then exit 1; fi; mv '$staged' '$remote' && echo RTP2HTTPD_INSTALL_OK" | tr -d '\r') ||
  fail "无法安装到 $remote"
grep -Fxq RTP2HTTPD_INSTALL_OK <<< "$installed" || fail "无法覆盖 $remote，请检查该路径是否为目录或无写权限"

staged=
printf '已安装 %s 到 %s。\n' "$tag" "$remote"
if ((start)); then
  printf '正在前台启动。关闭终端前请先按 Ctrl+C 停止服务。\n'
  cleanup
  trap - EXIT
  exec "${adb_cmd[@]}" shell -t "$remote -C -l 127.0.0.1:5140"
fi
