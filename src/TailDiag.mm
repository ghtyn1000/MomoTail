//
//  TailDiag.mm —— 发送结果诊断
//
//  目的：区分「本地说成功但服务端丢了」和「本地就失败了」。
//  做法：hook 发送回调/状态更新点，把 msgid、状态码、error、文本长度全打出来。
//

#import "TailDiag.h"
#import "TailConfig.h"
#import "TailFilter.h"      // 复用 TailExtractValue

#import <objc/runtime.h>

static NSString *const kLog = @"[MomoTail]";
static __thread int gDepth = 0;

static NSArray<NSString *> *StatusKeys(void) {
    static NSArray *k;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        k = @[ @"msgId", @"messageId", @"serverId", @"seq", @"msgSeq", @"svrId",
               @"status", @"sendStatus", @"state", @"sendState", @"sendStateType",
               @"errCode", @"errorCode", @"code", @"error", @"errMsg" ];
    });
    return k;
}

void TailDiagLogMessage(id msg, NSString *note) {
    if (!msg) return;

    NSMutableString *line = [NSMutableString string];
    if (note.length) [line appendFormat:@"%@ ", note];
    [line appendFormat:@"<%@ %p>", NSStringFromClass([msg class]), msg];

    for (NSString *key in StatusKeys()) {
        @try {
            id v = [msg valueForKey:key];
            if (v && v != [NSNull null]) {
                [line appendFormat:@" %@=%@", key, v];
            }
        } @catch (NSException *e) {}
    }

    id text = TailExtractValue(msg, @[ @"text", @"content", @"msgContent", @"body" ]);
    id uid  = TailExtractValue(msg, @[ @"senderId", @"senderUid", @"fromUid", @"uid", @"from" ]);
    if ([text isKindOfClass:[NSAttributedString class]]) text = [text string];
    if (text) [line appendFormat:@" text=[%@]", text];
    if (uid)  [line appendFormat:@" from=%@", uid];

    if ([text isKindOfClass:[NSString class]]) {
        [line appendFormat:@" len=%lu", (unsigned long)[(NSString *)text length]];
    }

    NSLog(@"%@ DIAG %@", kLog, line);
}

BOOL TailDiagInstallRule(NSString *clsName, NSString *selName, NSInteger argIndex) {
    Class cls = objc_getClass(clsName.UTF8String);
    if (!cls) {
        NSLog(@"%@ 诊断规则跳过（类不存在）: %@", kLog, clsName);
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        NSLog(@"%@ 诊断规则跳过（方法不存在）: %@ %@", kLog, clsName, selName);
        return NO;
    }

    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
    NSUInteger argc = sig.numberOfArguments >= 2 ? sig.numberOfArguments - 2 : 0;
    if (argIndex < 0 || (NSUInteger)argIndex >= argc) {
        NSLog(@"%@ 诊断规则跳过（arg 越界）: %@", kLog, clsName);
        return NO;
    }

    char rt = [sig methodReturnType][0];
    BOOL retObj = (rt == '@');

    // 原 IMP 必须在 setImplementation 之前捕获，否则 block 内拿到的是自己 -> 无限递归
    IMP origIMP = method_getImplementation(m);

    // 参数可能是 NSError，单独格式化
    void (^report)(id) = ^(id target) {
        if ([target isKindOfClass:[NSError class]]) {
            NSError *e = (NSError *)target;
            NSLog(@"%@ DIAG NSError domain=%@ code=%ld desc=%@",
                  kLog, e.domain, (long)e.code, e.localizedDescription);
        } else {
            TailDiagLogMessage(target, @"send-cb");
        }
    };

    IMP newIMP = NULL;

    if (retObj) {
        if (argc == 1) {
            newIMP = imp_implementationWithBlock(^id(id self, SEL _c, id a0) {
                if (gDepth == 0) { gDepth++; report(a0); gDepth--; }
                return ((id (*)(id, SEL, id))origIMP)(self, _c, a0);
            });
        } else if (argc == 2) {
            newIMP = imp_implementationWithBlock(^id(id self, SEL _c, id a0, id a1) {
                if (gDepth == 0) {
                    gDepth++;
                    id target = (argIndex == 0) ? a0 : a1;
                    id other  = (argIndex == 0) ? a1 : a0;
                    report(target);
                    if (other && [other isKindOfClass:[NSError class]]) report(other);
                    gDepth--;
                }
                return ((id (*)(id, SEL, id, id))origIMP)(self, _c, a0, a1);
            });
        }
    } else {
        if (argc == 1) {
            newIMP = imp_implementationWithBlock(^(id self, SEL _c, id a0) {
                if (gDepth == 0) { gDepth++; report(a0); gDepth--; }
                ((void (*)(id, SEL, id))origIMP)(self, _c, a0);
            });
        } else if (argc == 2) {
            newIMP = imp_implementationWithBlock(^(id self, SEL _c, id a0, id a1) {
                if (gDepth == 0) {
                    gDepth++;
                    id target = (argIndex == 0) ? a0 : a1;
                    id other  = (argIndex == 0) ? a1 : a0;
                    report(target);
                    if (other && [other isKindOfClass:[NSError class]]) report(other);
                    gDepth--;
                }
                ((void (*)(id, SEL, id, id))origIMP)(self, _c, a0, a1);
            });
        }
    }

    if (!newIMP) {
        NSLog(@"%@ 诊断规则暂不支持（参数 %lu 个，返回 %c）: %@ %@",
              kLog, (unsigned long)argc, rt, clsName, selName);
        return NO;
    }

    method_setImplementation(m, newIMP);
    NSLog(@"%@ 诊断 hook 已装: %@ %@ arg=%ld", kLog, clsName, selName, (long)argIndex);
    return YES;
}

void TailDiagInstallFromConfig(void) {
    TailConfig *cfg = [TailConfig shared];
    if (cfg.diagRules.count == 0) {
        NSLog(@"%@ 未配置 diagRules，发送诊断未启用", kLog);
        return;
    }
    for (TailHookRule *r in cfg.diagRules) {
        if (!r.enabled) continue;
        TailDiagInstallRule(r.cls, r.sel, r.argIndex);
    }
}
