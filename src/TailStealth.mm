//
//  TailStealth.mm
//

#import "TailStealth.h"
#import "TailJB.h"

#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>
#import <sys/stat.h>
#import <unistd.h>
#import <stdio.h>
#import <mach-o/dyld.h>

static NSString *const kLog = @"[MomoTail]";

typedef void *MSHookFunction_t(void *sym, void *repl, void **orig);
static MSHookFunction_t *gMSHookFunction = NULL;
static BOOL gStealthOn = NO;
static NSInteger gSelfIndex = -1;

static void ResolveSubstrate(void) {
    if (gMSHookFunction) return;

    // roothide 的 jbroot 是随机路径，Dopamine 是 /var/jb，有根就是 /。
    // 全部交给 TailJBPath 解析，再按 substrate -> ellekit 顺序探。
    NSArray<NSString *> *cands = @[
        TailJBPath(@"/usr/lib/libsubstrate.dylib"),
        TailJBPath(@"/usr/lib/libellekit.dylib"),
        TailJBPath(@"/usr/lib/libhooker.dylib"),
        @"/usr/lib/libsubstrate.dylib",
        @"/var/jb/usr/lib/libsubstrate.dylib",
        @"/usr/lib/libellekit.dylib",
    ];

    void *h = NULL;
    NSString *hit = nil;
    for (NSString *p in cands) {
        if (!p.length) continue;
        h = dlopen(p.UTF8String, RTLD_LAZY);
        if (h) { hit = p; break; }
    }

    if (h) gMSHookFunction = (MSHookFunction_t *)dlsym(h, "MSHookFunction");

    NSLog(@"%@ hook 引擎: %@ -> %s  (jbroot=%@)",
          kLog,
          hit ?: @"(none)",
          gMSHookFunction ? "MSHookFunction 可用" : "无 MSHookFunction",
          TailJBRoot());
}

#pragma mark - dyld 镜像列表

static uint32_t (*orig_image_count)(void) = NULL;
static const char *(*orig_image_name)(uint32_t) = NULL;

static BOOL IsSelfName(const char *n) {
    if (!n) return NO;
    return strstr(n, "MomoTail") != NULL;
}

static uint32_t my_image_count(void) {
    uint32_t c = orig_image_count ? orig_image_count() : 0;
    if (gSelfIndex >= 0 && c > 0) return c - 1;
    return c;
}

static const char *my_image_name(uint32_t i) {
    if (!orig_image_name) return NULL;
    if (gSelfIndex >= 0) {
        if ((NSInteger)i >= gSelfIndex) {
            return orig_image_name(i + 1);
        }
    }
    return orig_image_name(i);
}

void TailStealthHideSelf(void) {
    uint32_t c = _dyld_image_count();
    for (uint32_t i = 0; i < c; i++) {
        if (IsSelfName(_dyld_get_image_name(i))) {
            gSelfIndex = (NSInteger)i;
            break;
        }
    }
    NSLog(@"%@ 自身镜像 index=%ld (共 %u 个镜像)", kLog, (long)gSelfIndex, c);

    ResolveSubstrate();
    if (!gMSHookFunction) {
        NSLog(@"%@ 没有 substrate，跳过 dyld 隐藏", kLog);
        return;
    }
    gMSHookFunction((void *)_dyld_image_count, (void *)my_image_count,
                    (void **)&orig_image_count);
    gMSHookFunction((void *)_dyld_get_image_name, (void *)my_image_name,
                    (void **)&orig_image_name);
    NSLog(@"%@ dyld 镜像列表 hook 完成", kLog);
}

#pragma mark - 文件路径

static NSArray<NSString *> *BlacklistPaths(void) {
    static NSArray *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *m = [NSMutableArray arrayWithArray:@[
            @"/Applications/Cydia.app",
            @"/bin/bash",
            @"/bin/sh",
            @"/usr/sbin/sshd",
            @"/etc/apt",
            @"/usr/bin/ssh",
            @"/usr/lib/libsubstrate.dylib",
            @"/var/jb",
            @"/var/lib/dpkg",
            @"/var/cache/apt",
            @"/private/var/lib/apt",
            @"/Library/MobileSubstrate",
            @"/usr/lib/libellekit.dylib",
            @"/usr/lib/TweakInject",
            @"/var/containers/Bundle/tweaksupport",
        ]];

        // roothide / rootless 的真实路径是动态的，补进去
        NSString *root = TailJBRoot();
        if (root.length > 0 && ![root isEqualToString:@"/"]) {
            [m addObject:root];
            [m addObject:TailJBPath(@"/usr/lib/libellekit.dylib")];
            [m addObject:TailJBPath(@"/usr/lib/libsubstrate.dylib")];
            [m addObject:TailJBPath(@"/usr/bin/dpkg")];
            [m addObject:TailJBPath(@"/Library/MobileSubstrate")];
            [m addObject:TailJBPath(@"/usr/lib/TweakInject")];
        }
        paths = [m copy];
    });
    return paths;
}

static BOOL ShouldHidePath(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return NO;
    if (IsSelfName(path.UTF8String)) return YES;
    for (NSString *p in BlacklistPaths()) {
        if ([path isEqualToString:p]) return YES;
    }
    return NO;
}

static BOOL (*orig_fileExists)(id, SEL, NSString *) = NULL;

static BOOL my_fileExists(id self, SEL _cmd, NSString *path) {
    if (ShouldHidePath(path)) return NO;
    return orig_fileExists ? orig_fileExists(self, _cmd, path) : NO;
}

// C 层：stat / access / fopen 也一并处理，防的是直接用 POSIX 的检测
static int (*orig_stat)(const char *path, struct stat *buf);
static int my_stat(const char *path, struct stat *buf) {
    if (path && ShouldHidePath(@(path))) return -1;
    return orig_stat ? orig_stat(path, buf) : -1;
}

static int (*orig_access)(const char *path, int mode);
static int my_access(const char *path, int mode) {
    if (path && ShouldHidePath(@(path))) return -1;
    return orig_access ? orig_access(path, mode) : -1;
}

static FILE *(*orig_fopen)(const char *path, const char *mode);
static FILE *my_fopen(const char *path, const char *mode) {
    if (path && ShouldHidePath(@(path))) return NULL;
    return orig_fopen ? orig_fopen(path, mode) : NULL;
}

void TailStealthHideJailbreakPaths(void) {
    ResolveSubstrate();

    Method m = class_getInstanceMethod([NSFileManager class],
                                       @selector(fileExistsAtPath:));
    if (m) {
        orig_fileExists = (BOOL (*)(id, SEL, NSString *))method_getImplementation(m);
        method_setImplementation(m, (IMP)my_fileExists);
        NSLog(@"%@ NSFileManager.fileExistsAtPath: 已 hook", kLog);
    }

    if (gMSHookFunction) {
        gMSHookFunction((void *)stat,   (void *)my_stat,   (void **)&orig_stat);
        gMSHookFunction((void *)access, (void *)my_access, (void **)&orig_access);
        gMSHookFunction((void *)fopen,  (void *)my_fopen,  (void **)&orig_fopen);
        NSLog(@"%@ stat/access/fopen 已 hook", kLog);
    } else {
        NSLog(@"%@ 无 substrate，POSIX 检测未处理", kLog);
    }
}

#pragma mark - 汇总

void TailStealthEnable(void) {
    if (gStealthOn) return;
    gStealthOn = YES;

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
            TailStealthHideSelf();
            TailStealthHideJailbreakPaths();

            // 隐藏自己也在 UIApplication 的证书查询里露出来的路径
            NSArray *certs = @[ @"/usr/share/sudoers",
                                @"/usr/libexec/sftp-server",
                                @"/usr/bin/ssh-keyscan" ];
            NSLog(@"%@ 附加黑名单参考: %@", kLog, certs);
        }
    });
}

void TailStealthSelfCheck(void) {
    NSLog(@"%@ ---- 自检 ----", kLog);
    uint32_t c = _dyld_image_count();
    BOOL seen = NO;
    for (uint32_t i = 0; i < c; i++) {
        const char *n = _dyld_get_image_name(i);
        if (IsSelfName(n)) { seen = YES; NSLog(@"%@ 仍可见: image[%u] %s", kLog, i, n); }
    }
    NSLog(@"%@ 自身在镜像列表可见=%d（false 才算藏好）", kLog, seen);
    NSLog(@"%@ /var/jb 存在=%d  jbroot=%@  类型=%@",
          kLog,
          (int)[[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb"],
          TailJBRoot(),
          TailIsRoothide() ? @"roothide" : (TailIsRootless() ? @"rootless" : @"rootful"));
    NSLog(@"%@ 已装 hook: 见 TailInstalledHooks()", kLog);
}
