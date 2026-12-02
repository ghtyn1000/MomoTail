//
//  TailDiag.h —— 发送结果诊断
//
//  目的：区分「本地说成功但服务端丢了」和「本地就失败了」。
//  做法：hook 发送回调/状态更新点，把 msgid、状态码、error 全打出来。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装一条诊断规则（argIndex 指向消息对象或结果对象）
BOOL TailDiagInstallRule(NSString *cls, NSString *sel, NSInteger argIndex);

/// 读 TailConfig.diagRules 全装
void TailDiagInstallFromConfig(void);

/// 手动把一条消息的发送状态打全（供别处调用）
void TailDiagLogMessage(id _Nullable msg, NSString *_Nullable note);

NS_ASSUME_NONNULL_END
