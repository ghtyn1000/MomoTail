//
//  TailGenericHook.mm
//  实现要点：
//   1) 用 imp_implementationWithBlock 换掉方法实现
//   2) block 内部用 NSInvocation 调原 IMP（避免手写 12 种函数签名 cast）
//   3) 返回值按 methodReturnLength 原样 memcpy 回去，保证 ABI 正确
//

#import "TailGenericHook.h"
#import "TailConfig.h"
#import "TailParser.h"

#import <UIKit/UIKit.h>

static NSString *const kLog = @"[MomoTail]";

#pragma mark - 记录表

@interface TailRec : NSObject
@property (nonatomic, assign) Class        cls;
@property (nonatomic, assign) SEL          sel;
@property (nonatomic, assign) IMP          origIMP;
@property (nonatomic, strong) NSMethodSignature *sig;
@property (nonatomic, assign) NSInteger    argIndex;
@property (nonatomic, copy)   NSString    *kind;
@property (nonatomic, assign) char         retType;
@end

@implementation TailRec
@end

static NSMutableArray<TailRec *> *gRecs;      // 所有规则（含被拒的探针）
static NSMutableSet *gInstalled;              // "cls::sel" 去重
static dispatch_queue_t gLock;

static TailRec *LookupRec(Class cls, SEL sel) {
    @synchronized (gRecs) {
        for (TailRec *r in gRecs) {
            if (r.cls == cls && sel_isEqual(r.sel, sel)) return r;
        }
    }
    return nil;
}

#pragma mark - 调原实现

static void TailPrepareArg(TailRec *r, id *objs, NSUInteger count) {
    if (r.argIndex < 0 || (NSUInteger)r.argIndex >= count) return;
    id v = objs[r.argIndex];
    if (!v) return;

    id out = TailApplyToObject(v, nil);
    if (out && out != v) {
        objs[r.argIndex] = out;
    }
}

static void TailInvokeOrig(TailRec *r, id self, id *objs, NSUInteger count,
                           void *retBuf, NSUInteger retLen) {
    @try {
        NSMethodSignature *sig = r.sig;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = self;
        inv.selector = r.sel;

        for (NSUInteger i = 0; i < count; i++) {
            id a = objs[i];
            [inv setArgument:&a atIndex:(NSInteger)(i + 2)];
        }
        [inv invokeWithTarget:self];

        if (retBuf && retLen > 0) {
            [inv getReturnValue:retBuf];
        }
    } @catch (NSException *e) {
        NSLog(@"%@ 调用原实现异常 %@ %@: %@", kLog, r.cls, NSStringFromSelector(r.sel), e);
    }
}

#pragma mark - block 生成
//  按「返回类型 × 参数个数」生成 block，覆盖 void / BOOL / id 三类返回

static IMP MakeBlockIMP(TailRec *r, NSUInteger argc) {
    char rt = r.retType;
    BOOL isVoid = (rt == 'v');

    if (isVoid) {
        switch (argc) {
            case 0:
                return imp_implementationWithBlock(^(id self, SEL _c) {
                    TailInvokeOrig(r, self, NULL, 0, NULL, 0);
                });
            case 1:
                return imp_implementationWithBlock(^(id self, SEL _c, id a0) {
                    id objs[] = {a0};
                    TailPrepareArg(r, objs, 1);
                    TailInvokeOrig(r, self, objs, 1, NULL, 0);
                });
            case 2:
                return imp_implementationWithBlock(^(id self, SEL _c, id a0, id a1) {
                    id objs[] = {a0, a1};
                    TailPrepareArg(r, objs, 2);
                    TailInvokeOrig(r, self, objs, 2, NULL, 0);
                });
            case 3:
                return imp_implementationWithBlock(^(id self, SEL _c, id a0, id a1, id a2) {
                    id objs[] = {a0, a1, a2};
                    TailPrepareArg(r, objs, 3);
                    TailInvokeOrig(r, self, objs, 3, NULL, 0);
                });
            default:
                return NULL;
        }
    }

    // BOOL / 整型：按 BOOL 处理（1 字节）
    if (rt == 'B' || rt == 'c') {
        switch (argc) {
            case 0:
                return imp_implementationWithBlock(^BOOL(id self, SEL _c) {
                    BOOL ret = NO;
                    TailInvokeOrig(r, self, NULL, 0, &ret, sizeof(ret));
                    return ret;
                });
            case 1:
                return imp_implementationWithBlock(^BOOL(id self, SEL _c, id a0) {
                    id objs[] = {a0};
                    TailPrepareArg(r, objs, 1);
                    BOOL ret = NO;
                    TailInvokeOrig(r, self, objs, 1, &ret, sizeof(ret));
                    return ret;
                });
            case 2:
                return imp_implementationWithBlock(^BOOL(id self, SEL _c, id a0, id a1) {
                    id objs[] = {a0, a1};
                    TailPrepareArg(r, objs, 2);
                    BOOL ret = NO;
                    TailInvokeOrig(r, self, objs, 2, &ret, sizeof(ret));
                    return ret;
                });
            case 3:
                return imp_implementationWithBlock(^BOOL(id self, SEL _c, id a0, id a1, id a2) {
                    id objs[] = {a0, a1, a2};
                    TailPrepareArg(r, objs, 3);
                    BOOL ret = NO;
                    TailInvokeOrig(r, self, objs, 3, &ret, sizeof(ret));
                    return ret;
                });
            default:
                return NULL;
        }
    }

    // id / 指针 / 对象
    switch (argc) {
        case 0:
            return imp_implementationWithBlock(^id(id self, SEL _c) {
                id ret = nil;
                TailInvokeOrig(r, self, NULL, 0, &ret, sizeof(ret));
                return ret;
            });
        case 1:
            return imp_implementationWithBlock(^id(id self, SEL _c, id a0) {
                id objs[] = {a0};
                TailPrepareArg(r, objs, 1);
                id ret = nil;
                TailInvokeOrig(r, self, objs, 1, &ret, sizeof(ret));
                return ret;
            });
        case 2:
            return imp_implementationWithBlock(^id(id self, SEL _c, id a0, id a1) {
                id objs[] = {a0, a1};
                TailPrepareArg(r, objs, 2);
                id ret = nil;
                TailInvokeOrig(r, self, objs, 2, &ret, sizeof(ret));
                return ret;
            });
        case 3:
            return imp_implementationWithBlock(^id(id self, SEL _c, id a0, id a1, id a2) {
                id objs[] = {a0, a1, a2};
                TailPrepareArg(r, objs, 3);
                id ret = nil;
                TailInvokeOrig(r, self, objs, 3, &ret, sizeof(ret));
                return ret;
            });
        default:
            return NULL;
    }
}

#pragma mark - 对外

BOOL TailHookMethod(Class cls, SEL sel, NSInteger argIndex, NSString *kind) {
    if (!cls || !sel) return NO;

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gRecs      = [NSMutableArray array];
        gInstalled = [NSMutableSet set];
        gLock      = dispatch_queue_create("com.momotail.hook", DISPATCH_QUEUE_SERIAL);
    });

    NSString *key = [NSString stringWithFormat:@"%s::%s",
                     class_getName(cls), sel_getName(sel)];
    @synchronized (gInstalled) {
        if ([gInstalled containsObject:key]) return YES;
    }

    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        NSLog(@"%@ 跳过（找不到方法）: %@", kLog, key);
        return NO;
    }

    // 参数必须是对象类型：否则没法安全替换
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
    NSUInteger argc = sig.numberOfArguments >= 2 ? sig.numberOfArguments - 2 : 0;

    char rt = [sig methodReturnType][0];

    TailRec *r = [TailRec new];
    r.cls      = cls;
    r.sel      = sel;
    r.sig      = sig;
    r.argIndex = argIndex;
    r.kind     = kind ?: @"string";
    r.retType  = rt;

    if (argIndex < 0 || (NSUInteger)argIndex >= argc) {
        NSLog(@"%@ 跳过（argIndex=%ld 越界，方法只有 %lu 个参数）: %@",
              kLog, (long)argIndex, (unsigned long)argc, key);
        return NO;
    }

    const char *argType = [sig getArgumentTypeAtIndex:(NSUInteger)(argIndex + 2)];
    if (argType[0] != '@') {
        NSLog(@"%@ 跳过（参数不是对象，type=%s）: %@", kLog, argType, key);
        return NO;
    }

    if (rt == 'f' || rt == 'd' || rt == '{' || rt == '[') {
        NSLog(@"%@ 跳过（返回类型 %c 暂不支持，请换一个中间层方法）: %@", kLog, rt, key);
        return NO;
    }

    IMP newIMP = MakeBlockIMP(r, argc);
    if (!newIMP) {
        NSLog(@"%@ 跳过（参数个数 %lu 暂不支持，最多 3 个）: %@",
              kLog, (unsigned long)argc, key);
        return NO;
    }

    r.origIMP = method_getImplementation(m);

    @synchronized (gRecs) { [gRecs addObject:r]; }

    method_setImplementation(m, newIMP);

    @synchronized (gInstalled) { [gInstalled addObject:key]; }

    NSLog(@"%@ ✅ hook 已装: %@ arg=%ld kind=%@ argc=%lu ret=%c",
          kLog, key, (long)argIndex, r.kind, (unsigned long)argc, rt);
    return YES;
}

BOOL TailHookMethodNamed(NSString *clsName, NSString *selName,
                         NSInteger argIndex, NSString *kind) {
    Class cls = objc_getClass(clsName.UTF8String);
    if (!cls) {
        NSLog(@"%@ 跳过（类不存在，可能在别的版本叫别的名字）: %@", kLog, clsName);
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel) return NO;
    return TailHookMethod(cls, sel, argIndex, kind);
}

void TailInstallRulesFromConfig(void) {
    TailConfig *cfg = [TailConfig shared];
    if (cfg.rules.count == 0) {
        NSLog(@"%@ 没有配置 hooks 规则，只跑探测模式", kLog);
        return;
    }
    for (TailHookRule *rule in cfg.rules) {
        if (!rule.enabled) continue;
        TailHookMethodNamed(rule.cls, rule.sel, rule.argIndex, rule.kind);
    }
}

NSArray<NSString *> *TailInstalledHooks(void) {
    @synchronized (gInstalled) {
        return gInstalled.allObjects ?: @[];
    }
}
