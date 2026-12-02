//
//  Tweak.mm —— MomoTail 入口（纯 Objective-C，不依赖 Logos / substrate 编译期符号）
//
//  为什么不用 %hook：
//    %hook 展开后会引用 MSHookMessageEx，链接期需要 substrate stub，
//    在没有 substrate 的构建环境（CI / Linux）里会直接链接失败。
//    本项目全部 hook 都走 runtime + imp_implementationWithBlock，
//    只需要运行时用 dlsym 找 MSHookFunction（找不到也能工作）。
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <unistd.h>

#import "src/TailConfig.h"
#import "src/TailJB.h"
#import "src/TailParser.h"
#import "src/TailSpool.h"
#import "src/TailGenericHook.h"
#import "src/TailFilter.h"
#import "src/TailDiag.h"
#import "src/TailProbe.h"
#import "src/TailStealth.h"

#define TLOG(fmt, ...) NSLog(@"[MomoTail] " fmt, ##__VA_ARGS__)

#pragma mark - 第二遍安装

// 某些类在 App 初始化完成后才注册，6 秒后再扫一次
static void MomoTailSecondPass(void) {
    @autoreleasepool {
        TailConfig *cfg = [TailConfig shared];
        [cfg reload];
        TailInstallRulesFromConfig();
        TailFilterInstallFromConfig();
        TailDiagInstallFromConfig();
        TLOG(@"二次安装完成，发送侧 %lu 条",
             (unsigned long)TailInstalledHooks().count);
    }
}

#pragma mark - 入口

__attribute__((constructor))
static void MomoTailInit(void) {
    @autoreleasepool {
        TLOG(@"=========== MomoTail 0.1.0 loaded ===========");
        TLOG(@"process=%@ pid=%d", [[NSProcessInfo processInfo] processName], getpid());
        // roothide 的 jbroot 是随机路径，这行是排错第一现场
        TLOG(@"jbroot=%@  type=%@", TailJBRoot(),
             TailIsRoothide() ? @"roothide" : (TailIsRootless() ? @"rootless" : @"rootful"));

        TailConfig *cfg = [TailConfig shared];
        [cfg reload];

        if (cfg.stealth) {
            TailStealthEnable();
            TailStealthSelfCheck();
        }

        if (cfg.probe) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    TLOG(@"开始探测，关键词=%@", [TailConfig shared].probeKeyword);
                    TailProbeRun([TailConfig shared].probeKeyword);
                }
            });
        }

        // 发送侧加尾巴
        TailInstallRulesFromConfig();
        // 接收侧屏蔽
        TailFilterInstallFromConfig();
        // 发送回执诊断
        TailDiagInstallFromConfig();

        TLOG(@"一次安装完成: %@", TailInstalledHooks());

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            MomoTailSecondPass();
        });
    }
}
