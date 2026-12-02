//
//  TailStealth.h —— 隐藏 dylib 自身与常见越狱痕迹
//  只在你确认陌陌有检测、且普通注入会闪退时才开
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 隐藏自身镜像名（_dyld_get_image_count / _dyld_get_image_name）
void TailStealthHideSelf(void);

/// 对常见越狱路径返回"不存在"
void TailStealthHideJailbreakPaths(void);

/// 一次性打开
void TailStealthEnable(void);

/// 自检：现在还能不能被看到（日志输出）
void TailStealthSelfCheck(void);

NS_ASSUME_NONNULL_END
