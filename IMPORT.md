# 导入指南 —— 三种装法

按你的设备状态选一条。**先看第 0 节能不能编出二进制。**

---

## 0. 先拿到 MomoTail.dylib

iOS dylib 必须有 Apple 目标工具链（clang + ld64）和 iPhoneOS SDK 的系统库 stub。
Windows 上没有这两样，所以二进制必须在下面任一环境里产出：

| 环境 | 耗时 | 说明 |
|---|---|---|
| **Windows 本机（一条命令）** | 首次 ~10 分钟（装 WSL + 重启） | `tools\build-on-windows.ps1`，全自动 |
| **GitHub Actions** | 3 分钟 | 零本地环境，push 即出 deb |
| macOS（有 Xcode） | 1 分钟 | `./build.sh` 一条命令 |
| WSL2 + Ubuntu（手动） | 5 分钟 | `./build.sh --with-sdk` |
| 越狱设备本体 | 不推荐 | 手机上装 theos 太折腾 |

### 路线 0：Windows 本机一条命令

脚本会自动装依赖、拉 Theos、拉 iPhoneOS SDK、编译、打 deb，产物落到 `dist\`。

```powershell
# 第一次：管理员 PowerShell（装 WSL，装完必须重启一次）
cd C:\Users\Administrator\Desktop\女女\1\MomoTail
powershell -ExecutionPolicy Bypass -File .\tools\build-on-windows.ps1 -InstallWsl

# 重启后：普通 PowerShell 即可
powershell -ExecutionPolicy Bypass -File .\tools\build-on-windows.ps1

# 无根越狱（Dopamine / palera1n rootless）加一个开关
powershell -ExecutionPolicy Bypass -File .\tools\build-on-windows.ps1 -Rootless
```

> `-ExecutionPolicy Bypass` 是必须的，Windows 默认禁止运行 .ps1。
> 脚本检测不到 WSL 时会直接告诉你怎么装，不会乱跑。

### 路线 A：GitHub Actions（什么都不用装）

```bash
# 在 MomoTail 目录里
git init && git add -A && git commit -m "MomoTail"
git remote add origin https://github.com/<你的账号>/MomoTail.git
git push -u origin main
```

1. 打开仓库 → **Actions** → `build-momotail` → 跑完（约 3 分钟）
2. 点开这次运行 → 底部 **Artifacts** → 下载 `MomoTail-deb.zip`
3. 解压得到 `com.momotail_0.1.0_iphoneos-arm64.deb` + `MomoTail.dylib`

> 用 `macos-14` runner 是因为它自带 Xcode 的 iPhoneOS SDK，theos 开箱可用，
> 比 Ubuntu 自建交叉工具链稳得多。public 仓库不消耗额度。

### 路线 B：macOS 本机

```bash
export THEOS=$HOME/theos
git clone --recursive https://github.com/theos/theos.git $THEOS   # 只需一次
cd MomoTail && ./build.sh
```

### 路线 C：WSL2 + Ubuntu

```powershell
wsl --install -d Ubuntu
```
重启后进 Ubuntu：

```bash
sudo apt update && sudo apt install -y clang lld make git python3 fakeroot dpkg-dev
sudo ln -sf "$(command -v ld64.lld)" /usr/local/bin/ld64
cd /mnt/c/Users/Administrator/Desktop/女女/1/MomoTail
./build.sh --with-sdk
```

---

## 1. 越狱设备 —— 一条命令装（推荐，不用 deb）

**越狱环境不校验签名**，dylib 放进 `DynamicLibraries` 目录就会被 substrate/ElleKit 加载，
deb 只是安装方便，不是必需。设备端脚本已经写好，自动分辨无根/有根：

```bash
# 把三样东西传到手机 /var/mobile/
scp MomoTail.dylib MomoTail.plist com.momotail.plist root@<设备IP>:/var/mobile/
scp tools/install-on-device.sh root@<设备IP>:/var/mobile/

ssh root@<设备IP>
sh /var/mobile/install-on-device.sh          # 装
sh /var/mobile/install-on-device.sh --verify # 复查：架构 / Filter / 依赖
sh /var/mobile/install-on-device.sh --uninstall
```

脚本干的事：

| 步骤 | 说明 |
|---|---|
| 环境探测 | `/var/jb` 存在 → rootless，路径自动加前缀 |
| 架构校验 | 读 Mach-O magic，`cffaedfe`=arm64，`cafebabe`=FAT；异常会警告 |
| 落位 | dylib + Filter → `DynamicLibraries`，配置 → `Preferences` |
| ElleKit 兼容 | 检测到 `/var/jb/usr/lib/TweakInject` 时同步一份 |
| Filter 兜底 | 没给 `MomoTail.plist` 就自动生成 `Bundles = com.immomo.momo` |
| 生效 | `killall -9 Momo` + respring |

也支持直接喂 deb：`sh install-on-device.sh /var/mobile/xxx.deb`

### 三种越狱布局（脚本自动识别）

| | roothide | Dopamine / palera1n rootless | 有根（unc0ver/Taurine） |
|---|---|---|---|
| 根 | 随机隐藏目录 `.jbroot-xxxx` | `/var/jb` | `/` |
| 解析 | 必须用 `jbroot()` 运行时解析 | 直接拼 `/var/jb` | 直接路径 |
| 注入器 | roothide 内置 ElleKit | ElleKit | substrate / libhooker |
| 注入目录 | `$JBROOT/Library/MobileSubstrate/DynamicLibraries` | `/var/jb/Library/...` | `/Library/...` |
| 打包 scheme | `roothide`（roothide 的 theos） | `rootless` | 不设 |

**roothide 专属注意（iPhone 14 Pro Max = A16 = arm64e）**：

1. **jbroot 是随机的**。硬编码 `/var/jb` 一律失效——工程里 `TailJB.mm` 用
   `getenv("JBROOT")` → `dlsym("jbroot")` → 扫 `.jbroot-*` → `/var/jb` → `/` 五级兜底，
   启动日志会打 `jbroot = ... (roothide)`，一眼能确认解析对不对。
2. **A16 必须 arm64e**。`ARCHS = arm64 arm64e` 已设；只有 arm64 的 dylib 在 roothide 上
   dyld 直接拒绝，表现是"装好了但日志里啥都没有"。`--verify` 会读切片并明确警告。
3. **不能链接 substrate**。roothide 只有 ElleKit，`MSHookFunction` 从
   `$JBROOT/usr/lib/libellekit.dylib` 取；工程已去掉 `-lsubstrate` 依赖。
4. **theos 要用 roothide 的分支**才认 `roothide` scheme；用官方 theos 会报
   `unknown scheme`，此时加 `THEOS_PACKAGE_SCHEME=rootless` 即可（roothide 对 rootless 包
   也能装，只是路径前缀不同）。


## 1b. 越狱设备 —— 装 deb


把 `com.momotail_0.1.0_iphoneos-arm64.deb` 传到手机：

```bash
scp com.momotail_0.1.0_iphoneos-arm64.deb root@<设备IP>:/var/mobile/
ssh root@<设备IP>
dpkg -i /var/mobile/com.momotail_0.1.0_iphoneos-arm64.deb
killall -9 Momo
```

或者直接 **Filza** 里点开 deb → 安装。

装完位置：

```
/Library/MobileSubstrate/DynamicLibraries/MomoTail.dylib
/Library/MobileSubstrate/DynamicLibraries/MomoTail.plist   <- Filter: com.immomo.momo
/var/mobile/Library/Preferences/com.momotail.plist          <- 你的配置
```

**无根越狱**（Dopamine / palera1n rootless / XinaA15）路径全在 `/var/jb` 下：

```bash
python3 tools/mkdeb.py --dylib MomoTail.dylib --rootless
```
装到 `/var/jb/Library/MobileSubstrate/DynamicLibraries/`。

---

## 2. 越狱设备 —— 不装 deb，手动放文件

不想动 dpkg 就这么干：

```bash
scp MomoTail.dylib  root@<IP>:/Library/MobileSubstrate/DynamicLibraries/
scp MomoTail.plist  root@<IP>:/Library/MobileSubstrate/DynamicLibraries/
scp layout/var/mobile/Library/Preferences/com.momotail.plist root@<IP>:/var/mobile/Library/Preferences/
ssh root@<IP> 'chown mobile:mobile /var/mobile/Library/Preferences/com.momotail.plist; killall -9 Momo'
```

`MomoTail.plist` 就是 Filter，内容：

```
{ Filter = { Bundles = ( "com.immomo.momo" ); }; }
```

没有它 dylib 不会被注入。这是最常见的"装了没反应"原因。

---

## 3. 未越狱设备 —— ipa 注入

需要重签名，Windows 上可用 Sideloadly / 爱思助手，但**必须有可用的 Apple ID 或
开发者证书**，且 7 天要重签一次。

```bash
# 需要 macOS 或 Linux 上的 insert_dylib
../ios-dylib-demo/inject/inject.sh momo.ipa MomoTail.dylib
```

然后把 `Payload/Momo.app/` 里的产物重签打包成 ipa，用 Sideloadly 装。

配置放哪：未越狱时 `/var/mobile/...` 不可写，把 `TailConfig.mm` 的
`+configPath` 候选项里加一条 App 沙盒内的路径，例如：

```objc
NSHomeDirectory(), @"Documents/MomoTail.plist"
```
然后用「文件」App 或爱思把 plist 丢进 App 的 Documents。

---

## 4. 装完验证（三步）

```bash
# 1. dylib 有没有加载
idevicesyslog | grep "MomoTail 0.1.0 loaded"

# 2. 探测有没有跑（3 秒后）
idevicesyslog | grep "CANDIDATE"

# 3. hook 有没有装上
idevicesyslog | grep "hook 已装"
```

三条都有 → 链路通了。缺哪条对应哪一步出问题：

| 缺哪条 | 原因 |
|---|---|
| 第 1 条没有 | dylib 没注入：Filter plist 名字/位置不对，或 Bundle ID 不对 |
| 第 2 条没有 | `probe` 被关，或 3 秒内没进到聊天页 |
| 第 3 条没有 | `rules` 里的类名/selector 是占位符没换，日志会打「类不存在」 |

---

## 5. 默认配置说明

装完第一次跑，`probe = YES`，会在 3 秒后把陌陌里所有名字含 `Input` 的类
及其发送相关方法打到 syslog。你要做的只有一件事：

1. 进聊天页，打一句话别发
2. 看日志里的 `CANDIDATE {"class":...}` 行
3. 复制进 `/var/mobile/Library/Preferences/com.momotail.plist` 的 `rules`
4. `killall -9 Momo`

详见 [README.md](README.md) 第三节。
