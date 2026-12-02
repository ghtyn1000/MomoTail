//
//  TailSpool.h —— 尾巴模板池 / 内容随机化 / 发送节流
//
//  解决的是「内容指纹」问题：
//    同一条尾巴连发几十次，服务端按文本指纹去重，后面的消息静默丢
//    弃 —— 自己这边显示已发送，对方什么也收不到。
//  对策：每次取不同模板 + 轻微随机化 + 强制最小间隔。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TailSpool : NSObject

+ (instancetype)shared;

/// 从 templates 里随机取一条并做变量替换；templates 空则退回 cfg.tailText
- (NSString *_Nullable)pickTailWithContext:(NSDictionary *_Nullable)ctx;

/// 发送节流：YES = 允许发，NO = 太频繁应跳过
- (BOOL)allowSendForText:(NSString *)text;

/// 把最近发过的文本记入历史（用于指纹去重）
- (void)recordSentText:(NSString *)text;

/// 内容重复检测：返回 YES 表示最近发过同样的东西
- (BOOL)isRecentlySent:(NSString *)text;

/// 轻微随机化（不可见变体），让指纹变而显示几乎不变
- (NSString *)randomizeText:(NSString *)text;

/// 清空历史（调试用）
- (void)resetHistory;

@end

NS_ASSUME_NONNULL_END
