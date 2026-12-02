//
//  TailJB.h —— jbroot 路径解析
//
//  roothide 没有固定的 /var/jb，jbroot 是随机隐藏目录，
//  必须运行时用 jbroot() 解析，或者扫描 .jbroot-* 目录。
//  直接写死 /var/jb 或 /usr/lib 在 roothide 上一律找不到。
//
//  本模块只处理"越狱侧文件"（/usr/lib、/Library、/usr/bin）。
//  用户数据路径（/var/mobile/...）不要走这里 —— 那是真实 rootfs。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 当前 jbroot；有根越狱返回 @"/"，找不到返回 @"" 之外的空串时按 rootful 处理
FOUNDATION_EXPORT NSString *TailJBRoot(void);

/// 把 "/usr/lib/xxx" 解析成真实路径。不是越狱侧路径就直接原样返回。
FOUNDATION_EXPORT NSString *TailJBPath(NSString *absPath);

/// 是否处于 roothide（jbroot 不是 /var/jb、也不是 /）
FOUNDATION_EXPORT BOOL TailIsRoothide(void);

/// 是否处于 rootless（/var/jb）
FOUNDATION_EXPORT BOOL TailIsRootless(void);

/// 依次尝试若干候选路径，返回第一个存在的；都不存在返回 nil
FOUNDATION_EXPORT NSString *_Nullable TailFirstExisting(NSArray<NSString *> *candidates);

NS_ASSUME_NONNULL_END
