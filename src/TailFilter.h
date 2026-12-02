//
//  TailFilter.h —— 接收侧屏蔽 + 消息对象字段嗅探
//
//  两个用途：
//    1) 真·屏蔽：某些 uid / 关键词的消息不显示（drop），或替换成 [已屏蔽]（mask）
//    2) 字段嗅探：把一个消息对象的所有属性/ivar 打出来，帮你确定
//       uid 和 text 到底存在哪个 key 上 —— 这是 hook 接收链路的前置工作
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 从任意对象里按候选 key 依次尝试取值（KVC + ivar 兜底）
FOUNDATION_EXPORT id _Nullable TailExtractValue(id _Nullable obj,
                                               NSArray<NSString *> *candidateKeys);

/// 消息对象字段嗅探：打印全部属性、ivar 及其值
FOUNDATION_EXPORT void TailDumpObject(id _Nullable obj);

/// 判定一条消息是否该被处理掉
/// @return YES 表示命中屏蔽规则
FOUNDATION_EXPORT BOOL TailShouldBlockMessage(id _Nullable msg,
                                             NSString *_Nullable *_Nullable hitReason);

/// 安装一条接收侧规则
/// @param action "drop" / "mask" / "log"
BOOL TailFilterInstallRule(NSString *cls, NSString *sel, NSInteger argIndex, NSString *action);

/// 读 TailConfig.inboundRules 全装
void TailFilterInstallFromConfig(void);

NS_ASSUME_NONNULL_END
