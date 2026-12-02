#!/usr/bin/env bash
# ============================================================
# build.sh —— 一条命令出 .deb（macOS / Linux / WSL 通用）
#
#   macOS:  ./build.sh              # 用 Xcode 自带 iPhoneOS SDK
#   Linux:  ./build.sh --with-sdk   # 额外拉 theos/sdks
#   WSL:    ./build.sh --with-sdk
#
# 产物:
#   packages/*.deb    （theos 打的）
#   dist/*.deb        （mkdeb.py 重打的，含预置配置）
#   dist/*.dylib
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

WITH_SDK=0
for a in "$@"; do
  case "$a" in
    --with-sdk) WITH_SDK=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
  esac
done

cyan() { printf '\033[36m[*] %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m[+] %s\033[0m\n' "$*"; }
die()  { printf '\033[31m[!] %s\033[0m\n' "$*" >&2; exit 1; }

# ---------- 1. 环境检查 ----------
cyan "检查工具链"
command -v clang >/dev/null || die "缺 clang"
command -v make  >/dev/null || die "缺 make"
command -v git   >/dev/null || die "缺 git"
echo "    clang: $(clang --version | head -1)"

# ---------- 2. Theos ----------
if [[ -z "${THEOS:-}" ]]; then
  if [[ -d "$HOME/theos/makefiles" ]]; then
    export THEOS="$HOME/theos"
  else
    cyan "安装 Theos 到 $HOME/theos"
    git clone --recursive --depth 1 https://github.com/theos/theos.git "$HOME/theos"
    export THEOS="$HOME/theos"
  fi
fi
ok "THEOS=$THEOS"
export PATH="$THEOS/bin:$PATH"

# ---------- 3. iOS SDK ----------
if [[ ! -d "$THEOS/sdks" ]] || [[ -z "$(ls -A "$THEOS/sdks" 2>/dev/null)" ]]; then
  if [[ "$(uname -s)" == "Darwin" ]]; then
    cyan "macOS：theos 会直接用 Xcode 的 iPhoneOS SDK"
  else
    cyan "非 macOS：拉 theos/sdks"
    tmp="$(mktemp -d)"
    git clone --depth 1 https://github.com/theos/sdks.git "$tmp/sdks"
    mkdir -p "$THEOS/sdks"
    cp -r "$tmp"/sdks/iPhoneOS*.sdk "$THEOS/sdks/" || die "SDK 复制失败"
    rm -rf "$tmp"
  fi
fi
ls "$THEOS/sdks" 2>/dev/null | head -5 || true

# ---------- 4. 编译 ----------
cyan "编译"
make clean >/dev/null 2>&1 || true
make package FINALPACKAGE=1

mkdir -p dist
shopt -s nullglob
debs=(packages/*.deb)
if (( ${#debs[@]} )); then
  cp -v "${debs[@]}" dist/
fi

DY=$(find .theos/obj -name 'MomoTail.dylib' | head -1 || true)
if [[ -n "$DY" ]]; then
  cp -v "$DY" dist/
  ok "dylib: dist/MomoTail.dylib"
  if command -v lipo >/dev/null; then lipo -info dist/MomoTail.dylib; fi

  # ---------- 5. 用 mkdeb 再打一个带预置配置的 deb ----------
  if command -v python3 >/dev/null; then
    cyan "用 mkdeb.py 重打包（含预置 plist）"
    python3 tools/mkdeb.py --dylib "$DY" --out dist || true
  fi
else
  die "没找到 MomoTail.dylib，编译失败，翻上面的 error"
fi

# ---------- 6. 汇总 ----------
echo
ok "完成。产物："
ls -la dist/
cat <<'EOF'

安装（越狱设备，任选其一）：
  1) Filza 里点开 dist/*.deb -> 安装
  2) ssh 进去:  dpkg -i /var/mobile/dist/*.deb && killall -9 Momo

无根越狱（Dopamine / palera1n rootless）：
  python3 tools/mkdeb.py --dylib dist/MomoTail.dylib --rootless

装完看日志：
  idevicesyslog | grep MomoTail
EOF
