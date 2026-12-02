//
//  TailConfig.h —— 运行时配置（plist 驱动，改完不用重编译）
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// tail 追加位置
typedef NS_ENUM(NSInteger, TailMode) {
    TailModeAppend  = 0,   // 原文 + 尾巴
    TailModePrepend = 1,   // 尾巴 + 原文
};

@class TailHookRule;

@interface TailConfig : NSObject

@property (nonatomic, assign) BOOL     enabled;
@property (nonatomic, copy)   NSString *tailText;
@property (nonatomic, assign) TailMode  mode;
@property (nonatomic, assign) BOOL     onlyText;      // 只处理纯文本，跳过富文本/图片
@property (nonatomic, assign) NSInteger maxLength;    // 消息总长上限（陌陌服务端有限制）
@property (nonatomic, assign) BOOL     dedupe;        // 已含尾巴则不重复追加
@property (nonatomic, assign) BOOL     antiFilter;    // 关键词变形（零宽/全角）
@property (nonatomic, copy)   NSArray<NSString *> *antiFilterWords;

@property (nonatomic, assign) BOOL     stealth;       // 隐藏自身 + 越狱痕迹
@property (nonatomic, assign) BOOL     probe;         // 打印候选类/方法
@property (nonatomic, copy)   NSString *probeKeyword;
@property (nonatomic, assign) BOOL     verbose;

#pragma mark - 尾巴随机化 / 节流（防内容指纹去重）

/// 尾巴模板池，非空时优先于 tailText
@property (nonatomic, copy) NSArray<NSString *> *tailTemplates;
/// 随机化强度 0-3：0 不动，3 最随机（插零宽变体，肉眼无感）
@property (nonatomic, assign) NSInteger randomizeStrength;
/// 两条消息最小间隔（秒），0 = 不限
@property (nonatomic, assign) NSInteger minInterval;
/// 每 60 秒最多发多少条，0 = 不限
@property (nonatomic, assign) NSInteger perMinute;
/// 内容指纹历史长度（最近 N 条）
@property (nonatomic, assign) NSInteger historySize;

#pragma mark - 接收侧屏蔽

/// 屏蔽的对方 uid（string 数组）
@property (nonatomic, copy) NSArray<NSString *> *blockUids;
/// 接收侧关键词，命中即处理
@property (nonatomic, copy) NSArray<NSString *> *blockKeywords;
/// "drop" = 完全不显示；"mask" = 文本替换成 [已屏蔽]；"log" = 只打日志
@property (nonatomic, copy) NSString *filterAction;
/// 接收侧 hook 规则（指向消息模型/入库方法）
@property (nonatomic, copy) NSArray<TailHookRule *> *inboundRules;

#pragma mark - 发送诊断

/// 发送回执 hook 规则（指向发送结果回调）
@property (nonatomic, copy) NSArray<TailHookRule *> *diagRules;
/// 诊断时把一个消息对象的所有属性/ivar 打出来
@property (nonatomic, assign) BOOL dumpMessageObject;

@property (nonatomic, copy)   NSArray<TailHookRule *> *rules;

+ (instancetype)shared;

/// 重新读盘（收到 Darwin 通知或改完 plist 后调用）
- (void)reload;

/// 配置文件的真实路径（rootless 会自动切 /var/jb）
+ (NSString *)configPath;

@end

#pragma mark - 单条 hook 规则

@interface TailHookRule : NSObject
@property (nonatomic, copy)   NSString *cls;       // 类名，例: MMInputView
@property (nonatomic, copy)   NSString *sel;       // 方法名，例: sendText:extra:
@property (nonatomic, assign) NSInteger argIndex;  // 要改第几个参数（0 起）
@property (nonatomic, copy)   NSString *kind;      // "string" | "attributed"
@property (nonatomic, copy)   NSString *retType;   // "void" | "id"，不填自动探测
@property (nonatomic, assign) BOOL      enabled;
+ (nullable instancetype)ruleWithDictionary:(NSDictionary *)dict;
@end

NS_ASSUME_NONNULL_END
