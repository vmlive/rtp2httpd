#!/system/bin/sh
# Install an Android build from local ZIPs or a pinned online release.
set -eu

fail() {
  echo "错误：$*" >&2
  exit 1
}

usage() {
  echo "离线：sh install-device.sh [--start]"
  echo "在线：sh install-device.sh --online [--boot auto|magisk|init.d|custom|none] [--mirror URL] [--start]"
  echo "检测：sh install-device.sh --check-boot [--boot auto|magisk|init.d]"
  echo "--boot custom 生成 /data/rtp2httpd/start.sh，供已有的开机脚本调用。"
  echo "离线模式使用脚本旁边的 Release ZIP 和 rtp2httpd-android-SHA256SUMS。"
}

start=0
online=0
check_boot=0
boot=auto
mirror=
while :; do
  case $# in 0) break ;; esac
  case $1 in
    --start) start=1 ;;
    --online) online=1 ;;
    --check-boot) online=1; check_boot=1 ;;
    --boot)
      case ${2:-} in
        auto|magisk|init.d|custom|none) boot=$2 ;;
        *) fail '--boot 需要 auto、magisk、init.d、custom 或 none' ;;
      esac
      shift
      ;;
    --mirror)
      case ${2:-} in
        https://?*|http://?*) mirror=${2%/} ;;
        *) fail '--mirror 需要 HTTP(S) 目录地址' ;;
      esac
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) fail "未知选项 $1，请用 --help 查看用法" ;;
  esac
  shift
done
case "$online:$boot:$mirror" in
  1:*|0:auto:) ;;
  *) fail '--boot 和 --mirror 用于在线安装' ;;
esac
case "$check_boot:$boot" in 1:custom|1:none) fail '--check-boot 支持 auto、magisk 或 init.d' ;; esac

# On older Android releases, some commands exist only as BusyBox applets.
run_tool() {
  if command -v "$1" >/dev/null 2>&1; then
    "$@"
  elif command -v busybox >/dev/null 2>&1; then
    busybox "$@"
  else
    fail "缺少 $1，请使用含此 applet 的 BusyBox"
  fi
}

is_dir() {
  (cd "$1") 2>/dev/null
}

magisk_available() {
  is_dir /data/adb || return 1
  if command -v magisk >/dev/null 2>&1 && magisk -v >/dev/null 2>&1; then
    return 0
  fi
  for path in /sbin/magisk /debug_ramdisk/magisk; do
    if "$path" -v >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

initd_declared() {
  is_dir /system/etc/init.d || return 1
  for rc in /init.rc /init.*.rc /system/etc/init/*.rc /vendor/etc/init/*.rc; do
    if run_tool grep -Eq '^[[:space:]]*exec[[:space:]]+.*run-parts[[:space:]]+([^[:space:]]+[[:space:]]+)*/system/etc/init[.]d([[:space:]]|$)' "$rc" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

scan_boot_hints() {
  for file in /init.rc /init.*.rc /system/etc/init/*.rc /system/etc/init/hw/*.rc \
    /vendor/etc/init/*.rc /vendor/etc/init/hw/*.rc /odm/etc/init/*.rc /odm/etc/init/hw/*.rc \
    /product/etc/init/*.rc /system_ext/etc/init/*.rc \
    /system/bin/sysinit /system/bin/*init*.sh /vendor/bin/*init*.sh /odm/bin/*init*.sh \
    /system/bin/install-recovery.sh /system/etc/install-recovery.sh /data/local/userinit.sh; do
    if ! (run_tool test -f "$file") 2>/dev/null; then
      continue
    fi
    # Only copy a known keyword and its location, never the rest of the line.
    (run_tool grep -nE 'run-parts|init[.]d|sysinit|userinit[.]sh|install-recovery[.]sh' "$file") 2>/dev/null |
      while IFS= read -r hit; do
        line_number=${hit%%:*}
        case $line_number in ''|*[!0-9]*) continue ;; esac
        content=${hit#*:}
        content=${content#"${content%%[![:space:]]*}"}
        case $content in
          \#*) continue ;;
          *run-parts*) keyword=run-parts ;;
          *init.d*) keyword=init.d ;;
          *sysinit*) keyword=sysinit ;;
          *userinit.sh*) keyword=userinit.sh ;;
          *install-recovery.sh*) keyword=install-recovery.sh ;;
          *) continue ;;
        esac
        echo "$file:$line_number $keyword"
      done
  done
}

boot_diagnostics() {
  echo '开机启动诊断（只读）：'
  for prop in ro.product.model ro.hardware ro.build.version.release ro.build.version.sdk; do
    echo "$prop=$(getprop "$prop")"
  done
  if magisk_available; then
    echo 'Magisk 命令可用'
  else
    echo '未检测到可用的 Magisk 命令'
  fi
  for dir in /data/adb/service.d /system/etc/init.d; do
    if ! is_dir "$dir"; then
      echo "$dir：目录不可访问或不存在"
    elif (run_tool test -w "$dir") 2>/dev/null; then
      echo "$dir：可写"
    else
      echo "$dir：存在，未确认可写"
    fi
  done
  if ! echo run-parts | (run_tool grep -nE 'run-parts') >/dev/null 2>&1; then
    echo '无法扫描启动配置，可检查系统或 BusyBox 的 grep 是否支持 -nE'
    return
  fi
  hints=$(scan_boot_hints)
  echo '启动线索（仅列出文件、行号和命中的关键词）：'
  case $hints in
    '') echo '未找到已知启动关键词' ;;
    *) echo "$hints" ;;
  esac
}

require_root() {
  if ! uid=$(run_tool id 2>/dev/null); then
    fail '无法检查当前权限'
  fi
  case $uid in 0|uid=0\(*|uid=0\ *) ;; *) fail '在线安装和开机启动需要 root shell' ;; esac
}

select_boot() {
  if case $boot in auto|magisk) magisk_available ;; *) false ;; esac; then
    boot_dir=/data/adb/service.d
    boot_name=rtp2httpd.sh
  elif case $boot in auto) initd_declared ;; init.d) is_dir /system/etc/init.d ;; *) false ;; esac; then
    boot_dir=/system/etc/init.d
    boot_name=99rtp2httpd
  else
    case $check_boot in 1) boot_diagnostics ;; esac
    fail '未确认开机入口。可用 --check-boot 查看线索；已有自定义入口时用 --online --boot custom；仅安装可用 --online --boot none'
  fi
  if is_dir "$boot_dir" && ! run_tool test -w "$boot_dir"; then
    fail "开机启动目录不可写：$boot_dir"
  fi
  echo "开机启动入口：$boot_dir/$boot_name"
}

boot_dir=
case $online in
  1)
    require_root
    case $boot in custom|none) ;; *) select_boot ;; esac
    case $check_boot in 1) exit 0 ;; esac
    ;;
esac

api=$(getprop ro.build.version.sdk)
case $api in
  ''|*[!0-9]*|0*) fail "无效的 Android API 级别：${api:-未知}" ;;
esac
case $((api >= 14)) in 1) ;; *) fail "不支持的 Android API 级别：$api" ;; esac

abis=$(getprop ro.product.cpu.abilist)
case $abis in
  '') abis="$(getprop ro.product.cpu.abi),$(getprop ro.product.cpu.abi2)" ;;
esac
case "$((api >= 21)):,$abis," in
  1:*,arm64-v8a,*) target=arm64-v8a ;;
  1:*,armeabi-v7a,*) target=armeabi-v7a ;;
  0:*,armeabi-v7a,*) target=armeabi-v7a-api14 ;;
  *) fail "没有适用于此设备的构建包（API $api，ABI $abis）" ;;
esac

archive_name="rtp2httpd-android-$target.zip"
echo "检测到 Android API $api，选择 $archive_name。"

verify_hash() {
  actual=$(run_tool sha256sum < "$2") || fail "无法计算 $2 的 SHA-256"
  case "${actual%% *}" in
    '') fail "无法读取 $2 的 SHA-256" ;;
    "$1") ;;
    *) fail "$2 的 SHA-256 校验失败" ;;
  esac
}

verify() {
  expected=
  while read -r sum filename remainder; do
    case $filename in
      "$3"|"*$3") expected=$sum; break ;;
    esac
  done < "$1"
  verify_hash "$expected" "$2"
}

download() {
  if command -v curl >/dev/null 2>&1 &&
    curl -fsSL --proto '=http,https' --proto-redir '=http,https' --connect-timeout 12 --max-time 90 "$1" -o "$2"; then
    return 0
  fi
  if command -v wget >/dev/null 2>&1 && wget -O "$2" "$1"; then
    return 0
  fi
  if command -v busybox >/dev/null 2>&1 && busybox wget -O "$2" "$1"; then
    return 0
  fi
  fail "下载失败：$1。老机顶盒可用 --mirror 指向局域网中的下载目录"
}

cleanup() {
  case ${hook_stage:-} in '') ;; *) run_tool rm -r "$hook_stage" || true ;; esac
  run_tool rm -r "$stage" || true
}

hook_stage=
new_config=0
case $online in
  0)
    # Resolve local archives relative to the script rather than the caller.
    case $0 in
      */*) cd "${0%/*}" || fail '无法进入脚本所在目录' ;;
    esac
    archive="$PWD/$archive_name"
    if ! (: < "$archive" && : < rtp2httpd-android-SHA256SUMS) 2>/dev/null; then
      fail "请把 $archive_name 和 rtp2httpd-android-SHA256SUMS 放到脚本旁边"
    fi
    verify rtp2httpd-android-SHA256SUMS "$archive" "$archive_name"
    directory=/data/local/tmp
    ;;
  1)
    directory=/data/rtp2httpd
    if run_tool test -L "$directory"; then
      fail "$directory 是符号链接，请检查安装路径"
    fi
    if ! is_dir "$directory"; then
      (umask 077; run_tool mkdir "$directory") || fail "无法创建安装目录 $directory"
    fi
    run_tool test -O "$directory" || fail "$directory 必须归当前 root 用户所有"
    run_tool chmod 700 "$directory"
    case $boot in custom) boot_dir=$directory; boot_name=start.sh ;; esac
    ;;
esac

remote="$directory/rtp2httpd"
stage="$directory/.rtp2httpd-install.$$"
if is_dir "$remote"; then
  fail "$remote 是目录，无法安装为文件"
fi
(umask 077; run_tool mkdir "$stage") || fail "无法创建安装临时目录 $stage"
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

case $online in
  1)
    # Pin the current release and the public example for verified LAN mirrors too.
    release_base=https://github.com/vmlive/rtp2httpd/releases/download/v1.0.0-android.1
    config_url=https://raw.githubusercontent.com/vmlive/rtp2httpd/baf9ece79e46f81963cbc05c4f79a292218f5856/android-support/rtp2httpd.conf.example
    case $mirror in
      '') ;;
      *) release_base=$mirror; config_url="$mirror/rtp2httpd.conf.example" ;;
    esac
    case $target in
      arm64-v8a) archive_sha=c4305714f69c28cb421ba0dfff05790c3193558d87ecfd0e729c7562501cc09d ;;
      armeabi-v7a) archive_sha=6ffd608cbbee74a6ecfbb6b0a946d21c11fa67030d6a4ca9433e6d131cc6f730 ;;
      armeabi-v7a-api14) archive_sha=03a5843da2313eca6a6e077ca00e7843280d003f3500c804028605c15c01adb6 ;;
    esac
    archive="$stage/$archive_name"
    download "$release_base/$archive_name" "$archive"
    verify_hash "$archive_sha" "$archive"

    config="$directory/rtp2httpd.conf"
    if run_tool test -L "$config"; then
      fail "$config 是符号链接，请检查配置路径"
    fi
    if run_tool test -e "$config"; then
      run_tool test -f "$config" && run_tool test -O "$config" ||
        fail "$config 必须是 root 所有的普通文件"
      echo "保留配置 $config。"
    else
      download "$config_url" "$stage/rtp2httpd.conf"
      verify_hash 909a1d1f46a0e4684ed2b6b67ec6856a65b6b892272b86a4243642938f06c036 "$stage/rtp2httpd.conf"
      run_tool chmod 600 "$stage/rtp2httpd.conf"
      new_config=1
    fi
    ;;
esac

run_tool unzip -p "$archive" rtp2httpd > "$stage/rtp2httpd" || fail "无法从 $archive 提取二进制"
run_tool unzip -p "$archive" SHA256SUMS > "$stage/SHA256SUMS" || fail "无法从 $archive 提取校验文件"
verify "$stage/SHA256SUMS" "$stage/rtp2httpd" rtp2httpd
run_tool chmod 755 "$stage/rtp2httpd"
"$stage/rtp2httpd" --help >/dev/null || fail '设备无法试运行新版，请检查 ABI 或安装路径的执行权限'

case $boot_dir in
  '') ;;
  *)
    if ! is_dir "$boot_dir"; then
      run_tool mkdir "$boot_dir" || fail "无法创建开机启动目录 $boot_dir"
    fi
    if is_dir "$boot_dir/$boot_name"; then
      fail "$boot_dir/$boot_name 是目录，无法安装启动脚本"
    fi
    if run_tool test -L "$boot_dir/$boot_name"; then
      fail "$boot_dir/$boot_name 是符号链接，请检查启动脚本路径"
    fi
    if run_tool test -e "$boot_dir/$boot_name" &&
      ! run_tool grep -Fxq '# Managed by rtp2httpd install-device.sh' "$boot_dir/$boot_name"; then
      fail "$boot_dir/$boot_name 已存在，请先检查该启动脚本"
    fi
    hook_candidate="$boot_dir/.rtp2httpd-hook.$$"
    (umask 077; run_tool mkdir "$hook_candidate") || fail "无法写入开机启动目录 $boot_dir"
    hook_stage=$hook_candidate
    run_tool cat > "$hook_stage/$boot_name" <<'BOOT'
#!/system/bin/sh
# Managed by rtp2httpd install-device.sh
umask 077
trap '' HUP
export PATH=/system/bin:/system/xbin:/vendor/bin:/sbin:/data/adb/magisk
dir=/data/rtp2httpd
"$dir/rtp2httpd" -c "$dir/rtp2httpd.conf" --pid-file "$dir/rtp2httpd.pid" </dev/null >>"$dir/service.log" 2>&1 &
BOOT
    run_tool chmod 755 "$hook_stage/$boot_name"
    ;;
esac

# Android 4 Toolbox mv accepts only the source and destination.
run_tool mv "$stage/rtp2httpd" "$remote" || fail "无法安装到 $remote"
case $new_config in
  1) run_tool mv "$stage/rtp2httpd.conf" "$config" ;;
esac
case $boot_dir in
  '') ;;
  *)
    run_tool mv "$hook_stage/$boot_name" "$boot_dir/$boot_name" ||
      fail "新版已安装，写入启动脚本失败：$boot_dir/$boot_name"
    ;;
esac
case "$online:$boot" in
  1:custom)
    echo "已安装 $remote，使用配置 $config。"
    echo "请让已有的开机脚本调用：/system/bin/sh $boot_dir/$boot_name"
    ;;
  1:none) echo "已安装 $remote，使用配置 $config。本次安装跳过开机启动注册。" ;;
  1:*) echo "已安装 $remote，开机时使用 $config。" ;;
  0:*) echo "已安装 $remote。" ;;
esac

case "$start:$online" in
  1:0)
    cleanup
    trap - EXIT HUP INT TERM
    exec "$remote" -C -l 127.0.0.1:5140
    ;;
  1:1)
    cleanup
    trap - EXIT HUP INT TERM
    exec "$remote" -c "$config" --pid-file "$directory/rtp2httpd.pid"
    ;;
esac
