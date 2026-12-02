//
//  TailGenericHook.h —— 配置驱动的通用 hook
//  想改哪个方法的第几个字符串参数，只写 plist，不用重编译
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装一条 hook
/// @param cls      目标类（不存在返回 NO）
/// @param sel      目标方法
/// @param argIndex 要替换的参数下标（0 = 第一个方法参数，不含 self/_cmd）
/// @param kind     "string" / "attributed"
BOOL TailHookMethod(Class cls, SEL sel, NSInteger argIndex, NSString *_Nullable kind);

/// 按类名+方法名安装（供 plist 规则调用）
BOOL TailHookMethodNamed(NSString *clsName, NSString *selName,
                         NSInteger argIndex, NSString *_Nullable kind);

/// 读取 TailConfig.rules 全部安装
void TailInstallRulesFromConfig(void);

/// 已安装的 hook 列表（调试用）
NSArray<NSString *> *TailInstalledHooks(void);

NS_ASSUME_NONNULL_END
