# ============================================================
# build-on-windows.ps1 —— 在 Windows 上一键编译出可安装的 MomoTail.deb
#
#   第一次（需要管理员权限，装完要重启一次）：
#       .\tools\build-on-windows.ps1 -InstallWsl
#
#   重启后（普通权限即可）：
#       .\tools\build-on-windows.ps1
#
#   产物会出现在  dist\  目录，直接丢进 Filza 安装。
#
#   无根越狱（Dopamine / palera1n rootless）：
#       .\tools\build-on-windows.ps1 -Rootless
# ============================================================
param(
    [switch]$InstallWsl,
    [switch]$Rootless,
    [string]$Distro = "Ubuntu"
)

$ErrorActionPreference = "Stop"
$ProjectDir = Split-Path -Parent $PSScriptRoot
$DistDir    = Join-Path $ProjectDir "dist"

function Say($msg) { Write-Host "[*] $msg" -ForegroundColor Cyan }
function Ok($msg)  { Write-Host "[+] $msg" -ForegroundColor Green }
function Die($msg) { Write-Host "[!] $msg" -ForegroundColor Red; exit 1 }

# ----------------------------------------------------------- 1. WSL 检查
Say "检查 WSL"
$wslExe = Join-Path $env:SystemRoot "System32\wsl.exe"
if (-not (Test-Path $wslExe)) { Die "系统里没有 wsl.exe，需要 Windows 10 2004+ 或 Windows 11" }

# wsl.exe 的输出是 UTF-16LE；没有发行版时它会打印帮助文本。
# 所以必须用 Unicode 解码 + 只接受"像发行版名"的行，否则帮助文本会被当成发行版。
function Get-WslDistros {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $wslExe
    $psi.Arguments = "-l -q"
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow  = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::Unicode
    $psi.StandardErrorEncoding  = [Text.Encoding]::Unicode
    try {
        $p = [Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        $null = $p.StandardError.ReadToEnd()
        $p.WaitForExit(10000) | Out-Null
    } catch { return @() }
    if (-not $out) { return @() }
    return @(
        $out -split '\r?\n' |
            ForEach-Object { $_.Trim() -replace ([char]0), '' } |
            Where-Object { $_ -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,40}$' }
    )
}

$distros = @(Get-WslDistros)

if ($distros.Count -eq 0) {
    if ($InstallWsl) {
        Say "安装 $Distro（需要管理员权限，装完必须重启）"
        & $wslExe --install -d $Distro
        Write-Host ""
        Write-Host "重启之后回来再跑一次：" -ForegroundColor Yellow
        Write-Host "  .\tools\build-on-windows.ps1" -ForegroundColor Yellow
        exit 0
    }
    Write-Host "[!] 没有可用的 WSL 发行版。" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  A) 一键装（管理员 PowerShell）：" -ForegroundColor Cyan
    Write-Host "       .\tools\build-on-windows.ps1 -InstallWsl"
    Write-Host "     装完重启，再运行本脚本。"
    Write-Host ""
    Write-Host "  B) 手动装：" -ForegroundColor Cyan
    Write-Host "       wsl --install -d Ubuntu"
    Write-Host "     重启后运行： .\tools\build-on-windows.ps1"
    Write-Host ""
    Write-Host "  C) 完全不想装东西 —— GitHub Actions，零本地环境：" -ForegroundColor Cyan
    Write-Host "     把 MomoTail 目录推到一个 GitHub 仓库，Actions 自动出 deb。"
    Write-Host "     详见 IMPORT.md 第 0 节。"
    exit 0
}

if ($distros -notcontains $Distro) {
    Say "没找到 $Distro，使用已有的：$($distros -join ', ')"
    $Distro = $distros[0]
}
Ok "WSL 发行版: $Distro"

# ----------------------------------------------------------- 2. 路径转换
$unixProject = (& $wslExe -d $Distro -- wslpath -a $ProjectDir).Trim()
if (-not $unixProject) { Die "路径转换失败: $ProjectDir" }
Say "WSL 内路径: $unixProject"

# ----------------------------------------------------------- 3. 生成构建脚本
$rootlessFlag = if ($Rootless) { "--rootless" } else { "" }

$sh = @"
set -euo pipefail
cd "$unixProject"

echo '[*] 安装构建依赖'
sudo -n true 2>/dev/null || echo '    (下面可能要输一次 sudo 密码)'
sudo apt-get update -qq
sudo apt-get install -y -qq clang lld make git python3 fakeroot dpkg-dev xz-utils >/dev/null

# theos 需要 ld64，Linux 上用 lld 提供的 ld64.lld 顶替
if ! command -v ld64 >/dev/null 2>&1; then
  sudo ln -sf "`$(command -v ld64.lld)" /usr/local/bin/ld64 || true
fi

export THEOS=`$HOME/theos
if [ ! -d "`$THEOS/makefiles" ]; then
  echo '[*] 克隆 Theos'
  git clone --recursive --depth 1 https://github.com/theos/theos.git "`$THEOS"
fi

if [ ! -d "`$THEOS/sdks" ] || [ -z "`$(ls -A "`$THEOS/sdks" 2>/dev/null)" ]; then
  echo '[*] 下载 iPhoneOS SDK（约 100MB，几分钟）'
  tmp=`$(mktemp -d)
  git clone --depth 1 https://github.com/theos/sdks.git "`$tmp/sdks"
  mkdir -p "`$THEOS/sdks"
  cp -r "`$tmp"/sdks/iPhoneOS*.sdk "`$THEOS/sdks/" || true
  rm -rf "`$tmp"
fi
ls "`$THEOS/sdks" | head -3

export PATH="`$THEOS/bin:`$PATH"

echo '[*] 编译'
make clean >/dev/null 2>&1 || true
make package FINALPACKAGE=1

mkdir -p dist
cp -v packages/*.deb dist/ || true

DY=`$(find .theos/obj -name 'MomoTail.dylib' | head -1)
if [ -z "`$DY" ]; then
  echo '[!] 没找到 MomoTail.dylib，编译失败'
  exit 1
fi
cp -v "`$DY" dist/
python3 tools/mkdeb.py --dylib "`$DY" --out dist $rootlessFlag || true
echo '[*] 产物：'
ls -la dist/
"@

$tmpSh = Join-Path $env:TEMP "momotail_build.sh"
# 统一 LF，避免 WSL 里 bash 报 \r 错误
[IO.File]::WriteAllText($tmpSh, ($sh -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
$unixSh = (& $wslExe -d $Distro -- wslpath -a $tmpSh).Trim()

# ----------------------------------------------------------- 4. 执行
Say "开始编译（首次要下 SDK，几分钟）"
& $wslExe -d $Distro -- bash $unixSh
if ($LASTEXITCODE -ne 0) { Die "编译失败，看上面 WSL 输出的第一条 error" }

# ----------------------------------------------------------- 5. 汇总
Ok "完成"
if (Test-Path $DistDir) {
    Get-ChildItem $DistDir | Select-Object Name, @{n='MB';e={[math]::Round($_.Length/1MB,2)}} | Format-Table -AutoSize
}
Write-Host ""
Write-Host "装到设备：" -ForegroundColor Yellow
Write-Host "  1) Filza 里点开 dist\*.deb -> 安装"
Write-Host "  2) 或 ssh:  dpkg -i /var/mobile/*.deb && killall -9 Momo"
Write-Host "  3) 然后:  idevicesyslog | grep MomoTail"
