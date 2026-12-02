//
//  TailProbe.h —— 运行时嗅探：把陌陌里可疑的类/方法打出来
//  陌陌类名是混淆的，所以不能硬编码，只能扫。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 扫所有类，类名或方法名命中关键词就打日志
void TailProbeRun(NSString *_Nullable keyword);

/// 只打印某个类的方法（已知类名后精查）
void TailProbeDumpClass(NSString *className);

/// 打印当前已加载镜像（排查 dylib 是否真的进来了）
void TailProbeDumpImages(void);

NS_ASSUME_NONNULL_END
