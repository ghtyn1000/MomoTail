//
//  TailParser.h —— 文本拼接核心
//

#import <Foundation/Foundation.h>
#import "TailConfig.h"

NS_ASSUME_NONNULL_BEGIN

/// 把尾巴拼到一段文本上（已经是最终结果，调用方直接 replace）
/// @param original 原文本（NSString / NSAttributedString）
/// @param context  变量上下文，可放 nick / roomName 等，用于 {nick} 替换
FOUNDATION_EXPORT id _Nullable TailApplyToObject(id _Nullable original,
                                                NSDictionary *_Nullable context);

/// 纯字符串版本
FOUNDATION_EXPORT NSString *_Nullable TailApplyToText(NSString *_Nullable original,
                                                     NSDictionary *_Nullable context);

/// 变量替换：{time} {date} {nick} {room}
/// 注意：.mm 按 C++ 编译，参数名不能叫 template（C++ 关键字）
FOUNDATION_EXPORT NSString *TailExpandVariables(NSString *tmpl,
                                                NSDictionary *_Nullable context);

/// 按 composed character sequence 安全截断，不会把 emoji 劈开
FOUNDATION_EXPORT NSString *TailTruncate(NSString *text, NSInteger maxLength);

/// 关键词变形，绕过服务端文本过滤
FOUNDATION_EXPORT NSString *TailDeformWords(NSString *text, NSArray<NSString *> *words);

NS_ASSUME_NONNULL_END
