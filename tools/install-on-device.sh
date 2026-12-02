#!/bin/sh
# ============================================================
# install-on-device.sh —— 越狱设备安装器（roothide / rootless / rootful 通吃）
#
# 自动识别三种布局：
#   roothide : jbroot 是随机隐藏目录，用 jbroot()/扫描 .jbroot-* 解析
#   rootless : /var/jb（Dopamine、palera1n rootless）
#   rootful  : /（unc0ver、Taurine、palera1n rootful）
#
# 用法（手机上，root）：
#   sh /var/mobile/install-on-device.sh             # 安装
#   sh /var/mobile/install-on-device.sh --verify    # 体检（把输出发我）
#   sh /var/mobile/install-on-device.sh --uninstall # 卸载
#   sh /var/mobile/install-on-device.sh xxx.deb     # 用 deb 装
# ============================================================
set -u

RED='\033[31m'; GRN='\033[32m'; CYN='\033[36m'; YLW='\033[33m'; RST='\033[0m'
say() { printf "${CYN}[*]${RST} %s\n" "$*"; }
ok()  { printf "${GRN}[+]${RST} %s\n" "$*"; }
warn(){ printf "${YLW}[!]${RST} %s\n" "$*"; }
die() { printf "${RED}[x]${RST} %s\n" "$*"; exit 1; }

# ---------- 参数 ----------
MODE="install"
SRC="/var/mobile"
for a in "$@"; do
    case "$a" in
        --verify)    MODE="verify" ;;
        --uninstall) MODE="uninstall" ;;
        -h|--help)   sed -n '2,20p' "$0"; exit 0 ;;
        *)           SRC="$a" ;;
    esac
done

# ---------- 识别越狱布局 ----------
JB=""
KIND="rootful"

# 1) roothide 的 jbroot 命令
if command -v jbroot >/dev/null 2>&1; then
    JB=$(jbroot 2>/dev/null | tr -d '\r\n')
    [ -n "$JB" ] && KIND="roothide"
fi

# 2) 扫 .jbroot-* 隐藏目录
if [ -z "$JB" ]; then
    for d in /var/containers/Bundle/Application/.jbroot* \
             /var/mobile/.jbroot* \
             /var/tmp/.jbroot*; do
        if [ -d "$d" ]; then JB="$d"; KIND="roothide"; break; fi
    done
fi

# 3) 标准 rootless
if [ -z "$JB" ] && [ -d /var/jb ]; then
    JB="/var/jb"
    KIND="rootless"
fi

if [ "$KIND" = "rootful" ]; then
    LIBDIR="/Library/MobileSubstrate/DynamicLibraries"
    ELLEK="/usr/lib/TweakInject"
    SBRELOAD="/usr/bin/sbreload"
    DPKG="/usr/bin/dpkg"
else
    LIBDIR="$JB/Library/MobileSubstrate/DynamicLibraries"
    ELLEK="$JB/usr/lib/TweakInject"
    SBRELOAD="$JB/usr/bin/sbreload"
    DPKG="$JB/usr/bin/dpkg"
fi
[ -x "$DPKG" ] || DPKG=$(command -v dpkg 2>/dev/null || echo "/usr/bin/dpkg")

PREFDIR="/var/mobile/Library/Preferences"

FILTER='{
    Filter = {
        Bundles = (
            "com.immomo.momo"
        );
    };
}'

# ---------- 环境横幅 ----------
echo
say "越狱环境"
echo "  类型   : $KIND"
echo "  jbroot : ${JB:-<无，rootful>}"
echo "  注入   : $LIBDIR"
echo "  ElleKit: $ELLEK"
echo "  respring: $SBRELOAD"
echo "  配置   : $PREFDIR/com.momotail.plist"

if [ "$KIND" = "roothide" ]; then
    ok "识别为 roothide（随机 jbroot）"
    if [ -f "$JB/usr/lib/libellekit.dylib" ] || [ -d "$JB/usr/lib/ellekit" ]; then
        ok "ElleKit 在位"
    else
        warn "jbroot 里没找到 ElleKit，注入可能不工作"
    fi
fi

if command -v sysctl >/dev/null 2>&1; then
    echo "  cputype=$(sysctl -n hw.cputype 2>/dev/null || echo '?')  （16777228 = arm64）"
fi

# ---------- 卸载 ----------
if [ "$MODE" = "uninstall" ]; then
    say "卸载"
    rm -f "$LIBDIR/MomoTail.dylib" "$LIBDIR/MomoTail.plist"
    rm -f "$ELLEK/MomoTail.dylib" "$ELLEK/MomoTail.plist"
    ok "已删除（配置保留）"
    killall -9 Momo 2>/dev/null || true
    exit 0
fi

# ---------- 架构 ----------
ARCHS=""
check_macho() {
    f="$1"
    [ -f "$f" ] || { warn "文件不存在: $f"; return 1; }
    magic=$(od -An -tx1 -N4 "$f" 2>/dev/null | tr -d ' \n')
    case "$magic" in
        cffaedfe) ok "Mach-O 64 位" ;;
        cafebabe) ok "Mach-O FAT" ;;
        cefaedfe) warn "32 位 Mach-O，iOS 11+ 不加载"; return 1 ;;
        *)        warn "不是 Mach-O，前 4 字节=$magic"; return 1 ;;
    esac
    if command -v lipo >/dev/null 2>&1; then
        ARCHS=$(lipo -archs "$f" 2>/dev/null || echo "")
        say "架构: $ARCHS"
    fi
    return 0
}

# ---------- 体检 ----------
if [ "$MODE" = "verify" ]; then
    echo
    say "文件"
    ls -l "$LIBDIR"/MomoTail.* 2>/dev/null || warn "没找到 MomoTail.dylib / .plist"
    echo
    say "架构"
    check_macho "$LIBDIR/MomoTail.dylib" || true
    case "$ARCHS" in
        *arm64e*) ok "含 arm64e —— A16 (iPhone 14 Pro Max) 可用" ;;
        arm64)    warn "只有 arm64 —— arm64e 进程会拒绝加载（iPhone 14 是 arm64e！）" ;;
        *)        : ;;
    esac
    echo
    say "Filter"
    cat "$LIBDIR/MomoTail.plist" 2>/dev/null || warn "缺 Filter"
    echo
    say "依赖"
    if command -v otool >/dev/null 2>&1; then
        otool -L "$LIBDIR/MomoTail.dylib" 2>/dev/null | head -8
        echo "  ※ 不应依赖 libsubstrate（roothide 只有 ElleKit）"
    else
        echo "  (无 otool)"
    fi
    echo
    say "配置"
    ls -l "$PREFDIR/com.momotail.plist" 2>/dev/null || warn "配置不存在，会用内置默认值"
    echo
    say "进程"
    pgrep -x Momo >/dev/null 2>&1 && echo "  Momo 运行中" || echo "  Momo 未运行"
    echo
    echo "日志： idevicesyslog | grep MomoTail"
    exit 0
fi

# ---------- 安装 ----------
echo
say "源: $SRC"

if [ -f "$SRC" ] && [ "${SRC##*.}" = "deb" ]; then
    say "走 dpkg：$DPKG"
    "$DPKG" -i "$SRC" || die "dpkg 失败"
else
    [ -d "$SRC" ] || die "源目录不存在: $SRC"
    mkdir -p "$LIBDIR" || die "无法创建 $LIBDIR"

    if [ -f "$SRC/MomoTail.dylib" ]; then
        check_macho "$SRC/MomoTail.dylib" || warn "继续装，但可能不加载"
        cp -f "$SRC/MomoTail.dylib" "$LIBDIR/" || die "拷贝失败"
        chmod 0755 "$LIBDIR/MomoTail.dylib"
        ok "dylib -> $LIBDIR/MomoTail.dylib"
    else
        die "找不到 $SRC/MomoTail.dylib"
    fi

    if [ -f "$SRC/MomoTail.plist" ]; then
        cp -f "$SRC/MomoTail.plist" "$LIBDIR/"
        ok "Filter -> 用你提供的"
    else
        printf '%s\n' "$FILTER" > "$LIBDIR/MomoTail.plist"
        ok "Filter -> 自动生成"
    fi
    chmod 0644 "$LIBDIR/MomoTail.plist"

    if [ -d "$ELLEK" ]; then
        cp -f "$LIBDIR/MomoTail.dylib" "$ELLEK/" 2>/dev/null || true
        cp -f "$LIBDIR/MomoTail.plist" "$ELLEK/" 2>/dev/null || true
        ok "已同步到 ElleKit: $ELLEK"
    fi

    if [ -f "$SRC/com.momotail.plist" ]; then
        mkdir -p "$PREFDIR"
        cp -f "$SRC/com.momotail.plist" "$PREFDIR/"
        ok "配置 -> $PREFDIR/com.momotail.plist"
    else
        warn "没给配置，用内置默认（probe=ON）"
    fi
    chown mobile:mobile "$PREFDIR/com.momotail.plist" 2>/dev/null || true
    chmod 0644 "$PREFDIR/com.momotail.plist" 2>/dev/null || true
fi

# ---------- 生效 ----------
echo
say "生效"
killall -9 Momo 2>/dev/null && ok "Momo 已结束" || warn "Momo 没在跑"

if [ -x "$SBRELOAD" ]; then
    "$SBRELOAD" >/dev/null 2>&1 && ok "respring（sbreload）"
else
    killall -9 SpringBoard 2>/dev/null && ok "respring（SpringBoard）" || true
fi

echo
ok "完成"
echo
echo "下一步："
echo "  1) 打开陌陌 -> 聊天页 -> 打字别发"
echo "  2) idevicesyslog | grep MomoTail"
echo "  3) CANDIDATE 行填进 $PREFDIR/com.momotail.plist 的 rules"
echo "  4) killall -9 Momo"
echo
echo "体检： sh $0 --verify"
