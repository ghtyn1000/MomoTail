//
//  TailFilter.mm —— 接收侧屏蔽
//
//  两种用法：
//    真·屏蔽：某些 uid / 关键词的消息不显示（drop），或改写为 [已屏蔽]（mask）
//    字段嗅探：dump 消息对象，确定 uid / text 到底存在哪个 key
//

#import "TailFilter.h"
#import "TailConfig.h"

#import <objc/runtime.h>
#import <UIKit/UIKit.h>

static NSString *const kLog = @"[MomoTail]";

#pragma mark - KVC / ivar 取值

static NSArray<NSString *> *UIDKeys(void) {
    static NSArray *k;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        k = @[ @"senderId", @"senderUid", @"fromUid", @"fromUserId",
               @"fromId", @"uid", @"userId", @"sendUid", @"peerId",
               @"toUid", @"toUserId", @"targetUid" ];
    });
    return k;
}

static NSArray<NSString *> *TextKeys(void) {
    static NSArray *k;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        k = @[ @"text", @"content", @"msgContent", @"message", @"body",
               @"displayText", @"plainText", @"title", @"subtitle" ];
    });
    return k;
}

id TailExtractValue(id obj, NSArray<NSString *> *keys) {
    if (!obj) return nil;

    // 1) KVC
    for (NSString *key in keys) {
        @try {
            id v = [obj valueForKey:key];
            if (v && v != [NSNull null]) return v;
        } @catch (NSException *e) {
            // 没这个 key，试下一个
        }
    }

    // 2) 扫 ivar（属性名常带下划线前缀）
    Class cls = object_getClass(obj);
    while (cls && cls != [NSObject class]) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *iname = ivar_getName(ivars[i]);
            if (!iname) continue;
            NSString *name = @(iname);
            NSString *trimmed = [name hasPrefix:@"_"] ? [name substringFromIndex:1] : name;
            for (NSString *key in keys) {
                if ([trimmed caseInsensitiveCompare:key] == NSOrderedSame) {
                    id v = object_getIvar(obj, ivars[i]);
                    if (v && v != [NSNull null]) { free(ivars); return v; }
                }
            }
        }
        free(ivars);
        cls = class_getSuperclass(cls);
    }
    return nil;
}

void TailDumpObject(id obj) {
    if (!obj) { NSLog(@"%@ dump: nil", kLog); return; }

    NSLog(@"%@ ===== dump %@ (%p) =====", kLog, NSStringFromClass([obj class]), obj);

    @try { NSLog(@"%@  description: %@", kLog, [obj description]); } @catch (NSException *e) {}

    unsigned int pcount = 0;
    objc_property_t *props = class_copyPropertyList([obj class], &pcount);
    for (unsigned int i = 0; i < pcount; i++) {
        const char *pname = property_getName(props[i]);
        if (!pname) continue;
        NSString *name = @(pname);
        @try {
            id v = [obj valueForKey:name];
            NSLog(@"%@  prop.%@ = %@", kLog, name, v);
        } @catch (NSException *e) {
            NSLog(@"%@  prop.%@ = <读取失败>", kLog, name);
        }
    }
    free(props);

    Class cls = [obj class];
    while (cls && cls != [NSObject class]) {
        unsigned int icount = 0;
        Ivar *ivars = class_copyIvarList(cls, &icount);
        for (unsigned int i = 0; i < icount; i++) {
            const char *iname = ivar_getName(ivars[i]);
            const char *itype = ivar_getTypeEncoding(ivars[i]);
            if (!iname || !itype) continue;
            if (itype[0] == '@') {
                id v = object_getIvar(obj, ivars[i]);
                NSLog(@"%@  ivar.%s (%s) = %@", kLog, iname, itype, v);
            } else {
                NSLog(@"%@  ivar.%s (%s) = <标量>", kLog, iname, itype);
            }
        }
        free(ivars);
        cls = class_getSuperclass(cls);
    }
}

#pragma mark - 屏蔽判定

static BOOL TailUidMatches(NSString *uid) {
    if (uid.length == 0) return NO;
    for (id b in [TailConfig shared].blockUids) {
        if ([b isKindOfClass:[NSString class]] && [b isEqualToString:uid]) return YES;
        if ([b isKindOfClass:[NSNumber class]] && [[b stringValue] isEqualToString:uid]) return YES;
    }
    return NO;
}

BOOL TailShouldBlockMessage(id msg, NSString **hitReason) {
    TailConfig *cfg = [TailConfig shared];
    if (!msg) return NO;

    // 1) uid 黑名单
    id uid = TailExtractValue(msg, UIDKeys());
    if (uid) {
        NSString *uidStr = [uid isKindOfClass:[NSNumber class]] ? [uid stringValue]
                                                                : [uid description];
        if (TailUidMatches(uidStr)) {
            if (hitReason) *hitReason = [NSString stringWithFormat:@"uid=%@", uidStr];
            return YES;
        }
    }

    // 2) 关键词
    id text = TailExtractValue(msg, TextKeys());
    if ([text isKindOfClass:[NSAttributedString class]]) text = [text string];
    if ([text isKindOfClass:[NSString class]] && [(NSString *)text length] > 0) {
        for (NSString *kw in cfg.blockKeywords) {
            if (![kw isKindOfClass:[NSString class]] || kw.length == 0) continue;
            if ([(NSString *)text rangeOfString:kw].location != NSNotFound) {
                if (hitReason) *hitReason = [NSString stringWithFormat:@"kw=%@", kw];
                return YES;
            }
        }
    }
    return NO;
}

static void TailApplyMask(id msg) {
    for (NSString *key in TextKeys()) {
        @try {
            id cur = [msg valueForKey:key];
            if ([cur isKindOfClass:[NSString class]] ||
                [cur isKindOfClass:[NSAttributedString class]]) {
                [msg setValue:@"[已屏蔽]" forKey:key];
                NSLog(@"%@ mask: %@ -> [已屏蔽]", kLog, key);
                return;
            }
        } @catch (NSException *e) {}
    }
    NSLog(@"%@ mask 失败：没找到可写的文本字段", kLog);
}

#pragma mark - 安装

static NSMutableSet *gFilterKeys;

BOOL TailFilterInstallRule(NSString *clsName, NSString *selName,
                           NSInteger argIndex, NSString *action) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gFilterKeys = [NSMutableSet set]; });

    Class cls = objc_getClass(clsName.UTF8String);
    if (!cls) {
        NSLog(@"%@ 屏蔽规则跳过（类不存在）: %@", kLog, clsName);
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        NSLog(@"%@ 屏蔽规则跳过（方法不存在）: %@ %@", kLog, clsName, selName);
        return NO;
    }

    NSString *key = [NSString stringWithFormat:@"%@::%@", clsName, selName];
    @synchronized (gFilterKeys) {
        if ([gFilterKeys containsObject:key]) return YES;
        [gFilterKeys addObject:key];
    }

    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
    NSUInteger argc = sig.numberOfArguments >= 2 ? sig.numberOfArguments - 2 : 0;
    if (argIndex < 0 || (NSUInteger)argIndex >= argc) {
        NSLog(@"%@ 屏蔽规则跳过（arg 越界）: %@", kLog, key);
        return NO;
    }

    TailConfig *cfg = [TailConfig shared];
    NSString *act = action.length ? action : cfg.filterAction;
    BOOL wantDrop = [act isEqualToString:@"drop"];
    BOOL wantMask = [act isEqualToString:@"mask"];
    char rt = [sig methodReturnType][0];
    BOOL retObj = (rt == '@');

    // 原 IMP 必须在 method_setImplementation 之前捕获：
    // 装完之后 method_getImplementation(m) 返回的就是新 block，会造成无限递归。
    IMP origIMP = method_getImplementation(m);

    IMP newIMP = NULL;

    if (retObj) {
        if (argc == 1) {
            newIMP = imp_implementationWithBlock(^id(id self, SEL _c, id a0) {
                NSString *reason = nil;
                if (TailShouldBlockMessage(a0, &reason)) {
                    if ([TailConfig shared].dumpMessageObject) TailDumpObject(a0);
                    NSLog(@"%@ 命中屏蔽 %@: %@", kLog, reason, wantDrop ? @"drop" : @"mask");
                    if (wantMask) TailApplyMask(a0);
                    if (wantDrop) return (id)nil;
                }
                return ((id (*)(id, SEL, id))origIMP)(self, _c, a0);
            });
        } else if (argc == 2) {
            newIMP = imp_implementationWithBlock(^id(id self, SEL _c, id a0, id a1) {
                id target = (argIndex == 0) ? a0 : a1;
                NSString *reason = nil;
                if (TailShouldBlockMessage(target, &reason)) {
                    if ([TailConfig shared].dumpMessageObject) TailDumpObject(target);
                    NSLog(@"%@ 命中屏蔽 %@: %@", kLog, reason, wantDrop ? @"drop" : @"mask");
                    if (wantMask) TailApplyMask(target);
                    if (wantDrop) return (id)nil;
                }
                return ((id (*)(id, SEL, id, id))origIMP)(self, _c, a0, a1);
            });
        }
    } else {
        if (argc == 1) {
            newIMP = imp_implementationWithBlock(^(id self, SEL _c, id a0) {
                NSString *reason = nil;
                if (TailShouldBlockMessage(a0, &reason)) {
                    if ([TailConfig shared].dumpMessageObject) TailDumpObject(a0);
                    NSLog(@"%@ 命中屏蔽 %@: %@", kLog, reason, wantDrop ? @"drop" : @"mask");
                    if (wantMask) TailApplyMask(a0);
                    if (wantDrop) return;
                }
                ((void (*)(id, SEL, id))origIMP)(self, _c, a0);
            });
        } else if (argc == 2) {
            newIMP = imp_implementationWithBlock(^(id self, SEL _c, id a0, id a1) {
                id target = (argIndex == 0) ? a0 : a1;
                NSString *reason = nil;
                if (TailShouldBlockMessage(target, &reason)) {
                    if ([TailConfig shared].dumpMessageObject) TailDumpObject(target);
                    NSLog(@"%@ 命中屏蔽 %@: %@", kLog, reason, wantDrop ? @"drop" : @"mask");
                    if (wantMask) TailApplyMask(target);
                    if (wantDrop) return;
                }
                ((void (*)(id, SEL, id, id))origIMP)(self, _c, a0, a1);
            });
        }
    }

    if (!newIMP) {
        NSLog(@"%@ 屏蔽规则暂不支持（参数 %lu 个，返回 %c）: %@",
              kLog, (unsigned long)argc, rt, key);
        return NO;
    }

    method_setImplementation(m, newIMP);
    NSLog(@"%@ 屏蔽规则已装: %@ arg=%ld action=%@", kLog, key, (long)argIndex, act);
    return YES;
}

void TailFilterInstallFromConfig(void) {
    TailConfig *cfg = [TailConfig shared];
    if (cfg.inboundRules.count == 0) {
        NSLog(@"%@ 未配置 inboundRules，接收侧屏蔽未启用", kLog);
        return;
    }
    for (TailHookRule *r in cfg.inboundRules) {
        if (!r.enabled) continue;
        TailFilterInstallRule(r.cls, r.sel, r.argIndex,
                              r.kind.length ? r.kind : cfg.filterAction);
    }
}
