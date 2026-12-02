//
//  TailJB.mm —— jbroot 解析实现
//
//  策略（从可靠到兜底）：
//    1. 环境变量 JBROOT
//    2. dlsym 找 roothide 的 jbroot() API
//    3. 扫 .jbroot-* 隐藏目录（roothide 的真实布局）
//    4. /var/jb（Dopamine / palera1n rootless）
//    5. "/"（有根越狱）
//  每一步都用"目录里有没有越狱特征文件"来验证，避免把真实 rootfs 当成 jbroot。
//

#import "TailJB.h"
#import <dlfcn.h>
#import <string.h>

static NSString *gRoot = nil;
static BOOL gResolved = NO;
static NSString *gKind = nil;   // "roothide" / "rootless" / "rootful"

static NSString *const kLog = @"[MomoTail]";

#pragma mark - 特征判定

static BOOL TailLooksLikeJailbreakRoot(NSString *root) {
    if (root.length == 0) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *probes[] = {
        @"usr/lib/libellekit.dylib",
        @"usr/lib/libsubstrate.dylib",
        @"Library/MobileSubstrate",
        @"usr/bin/dpkg",
        @"usr/lib/TweakInject",
    };
    for (size_t i = 0; i < sizeof(probes) / sizeof(probes[0]); i++) {
        NSString *p = [root stringByAppendingPathComponent:probes[i]];
        if ([fm fileExistsAtPath:p]) return YES;
    }
    return NO;
}

#pragma mark - 1. 环境变量

static NSString *TailRootFromEnv(void) {
    const char *e = getenv("JBROOT");
    if (!e || !*e) return nil;
    NSString *s = @(e);
    return TailLooksLikeJailbreakRoot(s) ? s : nil;
}

#pragma mark - 2. jbroot() API

typedef const char *(*TailJbrootFn)(const char *);

static NSString *TailRootFromAPI(void) {
    TailJbrootFn fn = (TailJbrootFn)dlsym(RTLD_DEFAULT, "jbroot");
    if (!fn) {
        void *h = dlopen("libroothide.dylib", RTLD_LAZY);
        if (!h) h = dlopen("/usr/lib/libroothide.dylib", RTLD_LAZY);
        if (h) fn = (TailJbrootFn)dlsym(h, "jbroot");
    }
    if (!fn) return nil;

    // jbroot() 各版本语义略有差别：传个已知路径再把尾巴切掉最稳
    const char *r = fn("/Library/MobileSubstrate");
    if (!r) r = fn("/");
    if (!r) return nil;

    NSString *s = @(r);
    NSRange rg = [s rangeOfString:@"/Library/MobileSubstrate"];
    if (rg.location != NSNotFound) {
        s = [s substringToIndex:rg.location];
    }
    while ([s hasSuffix:@"/"] && s.length > 1) {
        s = [s substringToIndex:s.length - 1];
    }
    if (s.length == 0) return nil;
    return TailLooksLikeJailbreakRoot(s) ? s : nil;
}

#pragma mark - 3. 扫描 .jbroot-*

static NSString *TailRootFromScan(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *parents = @[
        @"/var/containers/Bundle/Application",
        @"/var/mobile",
        @"/var/tmp",
        @"/var/containers/Shared/SystemGroup",
    ];

    for (NSString *parent in parents) {
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:parent error:NULL];
        for (NSString *it in items) {
            if (!([it hasPrefix:@".jbroot"] || [it rangeOfString:@"jbroot"].location != NSNotFound)) {
                continue;
            }
            NSString *full = [parent stringByAppendingPathComponent:it];
            if (TailLooksLikeJailbreakRoot(full)) {
                return full;
            }
        }
    }
    return nil;
}

#pragma mark - 4/5. 兜底

static NSString *TailRootFromClassic(void) {
    NSString *jb = @"/var/jb";
    if (TailLooksLikeJailbreakRoot(jb)) return jb;
    return @"/";
}

#pragma mark - 对外

NSString *TailJBRoot(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *root = TailRootFromEnv();
        NSString *kind = @"roothide";
        if (!root) { root = TailRootFromEnv(); }

        if (!root) {
            root = TailRootFromAPI();
        }
        if (!root) {
            root = TailRootFromScan();
        }
        if (!root) {
            root = TailRootFromClassic();
        }

        if ([root isEqualToString:@"/"]) {
            kind = @"rootful";
        } else if ([root isEqualToString:@"/var/jb"]) {
            kind = @"rootless";
        } else {
            kind = @"roothide";
        }

        gRoot = root.length ? root : @"/";
        gKind = kind;
        gResolved = YES;

        NSLog(@"%@ jbroot = %@  (%@)", kLog, gRoot, gKind);
    });
    return gRoot ?: @"/";
}

NSString *TailJBPath(NSString *absPath) {
    if (absPath.length == 0) return absPath;
    NSString *root = TailJBRoot();
    if ([root isEqualToString:@"/"]) return absPath;

    // 已经是越狱侧绝对路径才加前缀
    if (![absPath hasPrefix:@"/"]) {
        absPath = [@"/" stringByAppendingString:absPath];
    }
    // 已经是完整 jbroot 路径就别重复加
    if ([absPath hasPrefix:root]) return absPath;

    return [root stringByAppendingString:absPath];
}

BOOL TailIsRoothide(void) {
    (void)TailJBRoot();
    return [gKind isEqualToString:@"roothide"];
}

BOOL TailIsRootless(void) {
    (void)TailJBRoot();
    return [gKind isEqualToString:@"rootless"];
}

NSString *TailFirstExisting(NSArray<NSString *> *candidates) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in candidates) {
        if (p.length && [fm fileExistsAtPath:p]) return p;
    }
    return nil;
}
