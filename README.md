# MomoTail —— 陌陌聊天尾巴 dylib

给陌陌（`com.immomo.momo`）发出去的文本消息自动附加尾巴。

核心设计：**陌陌的类名是混淆的、每个版本还会变**，所以不写死任何业务类。整个插件是
「配置驱动 + 运行时探测」——先跑探测把真实类名打出来，填进 plist 立刻生效，**换版本不用重编译**。

```
MomoTail/
├── Makefile                       # Theos
├── control
├── MomoTail.plist                 # Filter: com.immomo.momo
├── Tweak.xm                       # 入口：读配置 → 探测 → 装 hook
├── src/
│   ├── TailConfig.h/.mm           # plist 配置
│   ├── TailParser.h/.mm           # 拼接/变量/截断/关键词变形
│   ├── TailGenericHook.h/.mm      # 配置驱动 hook（改第 N 个字符串参数）
│   ├── TailProbe.h/.mm            # 嗅探候选类/方法
│   └── TailStealth.h/.mm          # 藏 dylib + 越狱路径
└── layout/var/mobile/Library/Preferences/com.momotail.plist   # 默认配置
```

---

## 一、原理：尾巴为什么能带上

一条文本消息在陌陌里要走四层：

```
输入框(UITextView) → 输入层业务对象 → 消息模型(MMMessage) → 协议序列化(protobuf) → TCP
     ↑ ①改这里最省事              ↑ ②最稳         ↑ ③最底层
```

只要在**序列化之前**把字符串改掉，服务端收到的就是改过的内容，存库、推给对方，全链路都带尾巴。
本插件主攻 ②，因为 ① 常被 App 二次读取覆盖（输入框原文另存了一份），③ 要还原 protobuf 结构。

`TailGenericHook` 干的事很朴素：把目标方法第 `argIndex` 个参数（必须是对象类型）过一遍
`TailApplyToObject`，再调原实现。签名用 `NSMethodSignature` 解析，返回值按 `methodReturnLength`
原样 memcpy 回寄存器，所以 `void` / `BOOL` / `id` 三种返回都不会踩 ABI。

---

## 二、编译安装

```bash
export THEOS=/opt/theos
cd MomoTail

make package                 # 出 deb
make install                 # 推到越狱机（改 Makefile 里的 THEOS_DEVICE_IP）

# 或只要 dylib，走非越狱注入
make dylib
# 产物 .theos/obj/debug/arm64/MomoTail.dylib
```

装完必须先杀一次陌陌：

```bash
killall -9 Momo
```

看日志：

```bash
idevicesyslog | grep MomoTail
# 或
log stream --device --predicate 'eventMessage CONTAINS "MomoTail"'
```

---

## 三、第一次跑：探测 → 填配置 → 生效

### 步骤 1：开探测

默认配置里 `probe = YES`。打开陌陌，进任意聊天页，**打一句话但先别发**，然后看日志：

```
[MomoTail] ── MMInputToolBarView
[MomoTail]     - sendText:  (v24@0:8@16)
[MomoTail]     - insertEmoji:  (v24@0:8@16)
[MomoTail] CANDIDATE {"class":"MMInputToolBarView","selector":"sendText:","arg":0,"kind":"string"}   // arg0=@
```

`CANDIDATE` 行的 JSON 就是可以直接粘的 rule。挑「参数类型是 `@`、方法名像发送」的那条。

### 步骤 2：填进 plist

`/var/mobile/Library/Preferences/com.momotail.plist`：

```xml
<key>rules</key>
<array>
    <dict>
        <key>class</key>    <string>MMInputToolBarView</string>
        <key>selector</key> <string>sendText:</string>
        <key>arg</key>      <integer>0</integer>
        <key>kind</key>     <string>string</string>
        <key>enabled</key>  <true/>
    </dict>
</array>
```

字段说明：

| 字段 | 含义 |
|---|---|
| `class` | 类名，探测日志里 `──` 后面那个 |
| `selector` | 方法名，**带冒号**，`sendText:` 不是 `sendText` |
| `arg` | 改第几个参数，0 起（不含 self/_cmd）。两参方法第二个参数填 1 |
| `kind` | `string` = 当 NSString 处理；`attributed` = 保留富文本属性 |
| `enabled` | false 可临时关掉某条，不用删 |
| `ret` | 可省略。填 `void`/`id` 可跳过自动探测，排错时有用 |

### 步骤 3：生效

改完 plist 不用重装，**再杀一次陌陌**（`killall -9 Momo`）。启动 6 秒后会自动二次读取配置，
所以也可以不杀，等 6 秒—— 但那 6 秒里发的消息不带尾巴。

日志里应该看到：

```
[MomoTail] ✅ hook 已装: MMInputToolBarView::sendText: arg=0 kind=string argc=1 ret=v
[MomoTail] 拼接: [6] -> [24]
  in : 你好
  out: 你好
【14:32:07 调试尾巴】
```

发出去，自己和对方都能看到尾巴 → 链路通了。

---

## 四、一条 rule 搞不定的时候

### 情况 A：hook 装上了，但发出去没尾巴
说明这个方法只是 UI 层，App 又从别处（比如输入框的 `text` 属性、或者 draft 缓存）重新取了原文。
处理：**往下沉一层**。探测 `probeKeyword` 改成 `Message`，找消息模型/发送管理器，一般长这样：

```
CANDIDATE {"class":"MMMessageSender","selector":"sendMsg:inSession:","arg":0,"kind":"string"}
```

或者找模型的构造/序列化方法：`-initWithText:`、`-setContent:`、`-dictionaryRepresentation`。

### 情况 B：参数是富文本
`argN={NSAttributedString=#}` 这种，`kind` 改成 `attributed`，并且把 `onlyText` 设成 `false`，
否则富文本消息会被跳过。

### 情况 C：一个方法改不动，要改两个
rules 是数组，同一类挂多条完全没问题。注意别把「发送」和「存草稿」同时挂上，
否则草稿里就有尾巴，再发送时会叠成两遍（虽然 `dedupe` 会兜住一部分）。

### 情况 D：方法有 4 个以上参数 / 返回值是结构体
`TailGenericHook` 明确拒绝并打日志（最多支持 3 个参数，返回 `void`/`BOOL`/`id`）。
这时候别硬挂发送方法，挂它上面一层把文本准备好再传下去的方法。

---

## 五、配置项全表

| key | 默认 | 说明 |
|---|---|---|
| `enabled` | true | 总开关 |
| `tailText` | 空 | 尾巴内容，支持 `{time}` `{date}` `{nick}` `{room}` |
| `mode` | 0 | 0 追加 / 1 前置 |
| `onlyText` | true | true 时跳过 NSAttributedString |
| `maxLength` | 3000 | 超长截**原文**保尾巴 |
| `dedupe` | true | 已有尾巴不重复加 |
| `antiFilter` | false | 关键词变形 |
| `antiFilterWords` | 微信/VX/QQ… | 要变形的词 |
| `stealth` | false | 藏自身镜像 + 越狱路径 |
| `probe` | true | 探测模式 |
| `probeKeyword` | Input | 探测关键词，类名包含即命中 |
| `verbose` | true | 每次拼接打日志 |

`antiFilter` 的变形是「全角化 + 零宽空格插入」，客户端渲染肉眼几乎一样，服务端做子串匹配时失效：
`微信` → `微\u200B信`（字符被转全角）。只在被过滤卡住时才开。

---

## 六、反检测（`stealth = YES`）

陌陌有越狱/注入检测，普通注入闪退时再开这一项。做了三件事：

1. `_dyld_image_count` / `_dyld_get_image_name` 双 hook —— 把 `MomoTail` 从镜像列表里摘掉；
2. `-[NSFileManager fileExistsAtPath:]` —— 对 `/var/jb`、`/Applications/Cydia.app`、
   `/usr/lib/libsubstrate.dylib`、`/var/lib/dpkg` 等路径返回 NO；
3. `stat` / `access` / `fopen` —— 防直接用 POSIX 的检测。

依赖 `MSHookFunction`（substrate 或 ellekit）。**无根越狱**（Dopamine/palera1n rootless）
路径全在 `/var/jb` 下，`TailStealth.mm` 里的 `ResolveSubstrate()` 已按顺序探。

> 注意：第 2、3 项是全局生效的，会把所有 `/var/jb` 访问都挡掉。如果你同时装了别的插件，
> 它们读写 `/var/jb` 会失败。只在确认需要时开。

---

## 七、非越狱路线

复用上一个工程的注入脚本：

```bash
../ios-dylib-demo/inject/inject.sh momo.ipa MomoTail.dylib
```

注入后 dylib 在 `Momo.app/` 里，配置得放进 App 容器。把 `TailConfig` 里的
`+configPath` 候选列表加一条 `@"/var/mobile/Documents/MomoTail.plist"`（已经有了），
然后用 Filza/爱思把 plist 丢进 `Documents` 即可，或者干脆打包进 ipa 的 `Payload/Momo.app/`。

---

## 八、会踩的坑

1. **hook 生效但消息带尾巴发了两次**：`dedupe` 被关了，或者同一文本走了两条链路（草稿 + 发送）。把 `dedupe` 打开。
2. **尾巴被截掉**：`maxLength` 太大触发了服务端截断。陌陌单条大约 3000，实际建议 800 以内。
3. **客服/系统消息也带尾巴**：那些走的是另一套发送通道，一般不是同一个 selector，挂到消息模型层反而会更广。想只对私聊生效，就在 `TailApplyToObject` 上加一个「当前会话类型」判断（hook 会话控制器的属性拿 channelType）。
4. **闪退**：九成是 `arg` 下标写错把非对象参数当对象处理了。插件会打 `跳过（参数不是对象）`，看日志别猜。
5. **emoji 被劈成半个**：`TailTruncate` 已按 composed character sequence 切，但如果你自己改了截断逻辑要留神。
6. **日志刷屏**：`verbose` 关掉。
7. **账号侧**：陌陌对「高频相似文本 + 引流关键词」有风控，同一尾巴短时间大量发送会被限流甚至限制功能。调试阶段把尾巴写成人能看出是调试标记的形式（带时间戳），比固定文案安全得多。

---

## 九、验收清单

- [ ] `idevicesyslog | grep "MomoTail 0.1.0 loaded"` 有输出 → dylib 加载成功
- [ ] 探测日志里有 `CANDIDATE` 行 → 探测有效
- [ ] `✅ hook 已装` + 类名是对的 → 规则填对
- [ ] `拼接: [n] -> [m]` → 文本确实被改
- [ ] 对端能看到尾巴 → 服务端已接受
- [ ] 反复发同一句不叠加 → dedupe 生效

---

## 十、对方收不到消息：原因清单

按出现概率排序，每条都给了判别方法。**别猜，用日志和对照实验定位**。

### 1. 内容被服务端静默拦截（最常见）

引流词、手机号、微信号、QQ 号、网址、二维码。特征是：**客户端显示发送成功、消息有 msgid、
自己这边看得到，对方什么都没有**。服务端走的是「先入库再审核，命中就不投递」。

判别：`TailDiag` 打出的 `status` / `errCode` 是正常值，但对方收不到；把尾巴去掉换成
一句「你好」再发，能收到 → 就是内容。

### 2. 账号降权 / 新号限制

新注册号、异地登录、同设备多开、行为节律异常。陌陌对「非好友首条消息」「每日主动发起会话数」
有硬限制，超了直接不投递。

判别：**换成老号发同样的内容能到** → 账号问题，不是插件问题。

### 3. 对方设置

- 仅接收关注/好友消息
- 陌生人消息折叠进「消息盒子」，要手动点「查看」
- 拉黑（拉黑后你发的一切都不到，且不会提示）

判别：**换一个号发给同一个人，能到** → 就是对方侧设置或拉黑。
这一类插件无解，`TailDiag` 只能帮你确认「本地发出去了、服务端也回了 msgid」。

### 4. 消息格式非法（插件自己造成的）

三个典型：
- 拼完超过服务端上限（约 3000）→ 服务端解析失败，静默丢弃
- 零宽字符堆叠（`randomizeStrength=3` 加太多）→ 部分版本的风控会标记「不可见字符」
- 富文本结构被破坏 → `onlyText` 应该是 `true`

判别：`TailDiag` 打出 `len=` 字段，看是不是超了；把 `randomizeStrength` 降到 1 再试。

### 5. 内容指纹去重 / 频次限制

同一条文本短时间发几十次，服务端按 hash 去重，后面的直接丢。

判别：把 `tailTemplates` 配成 5 条以上、`randomizeStrength=1`、`minInterval=3`，重测。

### 6. 设备/环境被标记

越狱、代理/VPN、多开分身。这类通常表现为「连登录都正常，就是消息不投递」。

判别：关代理、换网络、`stealth=YES` 重测。

### 7. 长连接丢消息

弱网下 seq 未 ack，客户端以为发了。特征是偶发、重发就好。

判别：`TailDiag` 里没有对应的发送回调日志 → 根本没走到回调，是链路问题。

---

## 十一、30 秒判定树

```
本机日志有 ✅ 拼接 + DIAG 有 status/msgid？
├─ 没有 → 没走到发送链路，hook 点选错了（回到第三节重选 selector）
└─ 有
   ├─ 对端看不到
   │  ├─ 同号换「你好」能到        → 内容被拦（第 1 条）→ 变形/换文案
   │  ├─ 换个老号发同内容能到      → 账号被降权（第 2 条）
   │  ├─ 换个号发给同一个人能到    → 对方设置/拉黑（第 3 条）
   │  └─ len 明显超限             → 格式非法（第 4 条）
```

---

## 十二、"屏蔽"的两个方向，别搞混

### 方向 A：屏蔽掉"看不到"这件事（让消息能到）

工程里已经内置，全部在 plist 里调：

| 手段 | 配置 | 对付哪条原因 |
|---|---|---|
| 模板池随机 | `tailTemplates`（≥5 条） | 内容指纹去重 |
| 零宽随机化 | `randomizeStrength: 1` | 内容指纹 + 逐字节比对 |
| 发送节流 | `minInterval` / `perMinute` | 频次限制 |
| 关键词变形 | `antiFilter` + `antiFilterWords` | 敏感词命中 |
| 长度收敛 | `maxLength: 800` | 超长丢弃 |
| 环境伪装 | `stealth: true` | 设备标记 |

代码里对应：`TailSpool`（模板/随机化/节流/指纹）+ `TailParser`（变形/截断）。

`randomizeStrength` 别贪：
- 1：末尾一个零宽 —— 最稳，肉眼无感
- 2：中段再一个 —— 偶发被「不可见字符」规则命中
- 3：多处随机 —— 显示仍然正常，但被风控标记的概率明显上升

### 方向 B：真·屏蔽某些人/某些词（不看他们的消息）

用 `inboundRules` + `blockUids` / `blockKeywords`，三档 action：

```xml
<key>filterAction</key><string>drop</string>   <!-- drop / mask / log -->
<key>blockUids</key><array><string>12345678</string></array>
<key>blockKeywords</key><array><string>兼职</string><string>刷单</string></array>

<key>inboundRules</key>
<array><dict>
  <key>class</key><string>MMMessageListController</string>
  <key>selector</key><string>insertMessage:</string>
  <key>arg</key><integer>0</integer>
  <key>kind</key><string>drop</string>
  <key>enabled</key><true/>
</dict></array>
```

- `drop`：不调原实现，消息根本进不了列表/数据库
- `mask`：文本字段改写成 `[已屏蔽]`，会话还在但内容看不到
- `log`：只打日志，先确认能不能命中，**新环境一律先用 log 跑一遍**

`arg` 指向消息对象那个参数。命中时会打：

```
[MomoTail] 命中屏蔽(drop): uid=12345678
```

`drop` 有风险：直接掐掉原实现，某些实现里后续逻辑会拿到 `nil` 崩。先用 `log` 确认命中率，
再换 `mask`（最安全），最后才考虑 `drop`。

**找不到 uid/text 存在哪个字段？** 把 `dumpMessageObject` 打开，命中时会把整个消息对象的
属性 + ivar 全打出来：

```
[MomoTail]  prop.senderId = 12345678
[MomoTail]  prop.content = 你好
[MomoTail]  ivar._msgType (i) = <标量>
```

照着把 key 补进 `TailFilter.mm` 的 `UIDKeys()` / `TextKeys()` 就行——已经内置了 12 个候选 uid key
和 9 个候选文本 key，多数版本能直接命中。

---

## 十三、抓包看服务端到底回了什么

```bash
# 越狱机直接抓
tcpdump -i any -s 0 -w /var/mobile/momo.pcap

# 未越狱：USB 转发到 Mac
rvictl -s <UDID>
```

陌陌是 TLS，抓到的是密文。要看明文就 hook BoringSSL 的写调用：

```javascript
// frida -U -f com.immomo.momo -l ssl.js
const w = Module.findExportByName(null, "SSL_write");
if (w) Interceptor.attach(w, {
  onEnter(a) {
    const len = a[2].toInt32();
    console.log("[SSL_write]", len);
    console.log(hexdump(a[1], { length: Math.min(len, 512) }));
  }
});
```

proto 字段是 varint + tag，肉眼能看出字面量：找 `text` 后面紧跟的字符串，就能确认
「客户端发出去的到底是什么」，以及服务端回的包里有 `msgid` 还是有错误码。

这条链路一旦打通，"看不到"就不再是玄学——每条都能落到具体一层。
