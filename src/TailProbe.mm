//
//  TailProbe.mm
//

#import "TailProbe.h"
#import "TailConfig.h"

#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <stdlib.h>

static NSString *const kLog = @"[MomoTail]";

/// 判定一个 selector 是否"像发送/输入"
static BOOL TailSelLooksInteresting(const char *name) {
    if (!name) return NO;
    const char *pats[] = {
        "send", "Send", "insert", "Insert", "append", "Append",
        "post", "Post", "publish", "Publish",
        "text", "Text", "content", "Content",
        "message", "Message", "msg", "Msg",
        "draft", "Draft",
    };
    for (size_t i = 0; i < sizeof(pats) / sizeof(pats[0]); i++) {
        if (strstr(name, pats[i])) return YES;
    }
    return NO;
}

void TailProbeRun(NSString *keyword) {
    NSString *kw = keyword.length ? keyword : @"Input";

    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;

    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);

    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSUInteger scanned = 0, hit = 0;

    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        const char *cname = class_getName(cls);
        if (!cname) continue;

        // 本 dylib 自己的类不算
        if (strncmp(cname, "Tail", 4) == 0) continue;

        NSString *name = @(cname);
        BOOL nameHit = [name rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound;
        if (!nameHit) continue;

        scanned++;

        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        NSMutableArray<NSString *> *interesting = [NSMutableArray array];

        for (unsigned int j = 0; j < mcount; j++) {
            const char *sname = sel_getName(method_getName(methods[j]));
            if (!TailSelLooksInteresting(sname)) continue;

            const char *types = method_getTypeEncoding(methods[j]);
            NSString *s = @(sname);
            [interesting addObject:[NSString stringWithFormat:@"%@  (%s)", s, types]];

            // 参数类型概览：只列对象参数的位置
            NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:types];
            NSMutableString *argDesc = [NSMutableString string];
            for (NSUInteger k = 2; k < sig.numberOfArguments; k++) {
                const char *at = [sig getArgumentTypeAtIndex:k];
                [argDesc appendFormat:@" arg%lu=%s", (unsigned long)(k - 2), at];
            }
            if (argDesc.length) {
                [candidates addObject:[NSString stringWithFormat:
                    @"{\"class\":\"%@\",\"selector\":\"%@\",\"arg\":0,\"kind\":\"string\"}   //%@",
                    name, s, argDesc]];
            }
        }
        free(methods);

        if (interesting.count > 0) {
            hit++;
            NSLog(@"%@ ── %@", kLog, name);
            for (NSString *line in interesting) {
                NSLog(@"%@     - %@", kLog, line);
            }
        }
    }
    free(classes);

    NSLog(@"%@ 探测完成: 扫描 %lu 个类, 命中 %lu 个, 候选规则 %lu 条",
          kLog, (unsigned long)scanned, (unsigned long)hit,
          (unsigned long)candidates.count);

    if (candidates.count) {
        NSLog(@"%@ ===== 把下面几条挑出来填进 com.momotail.plist 的 rules =====", kLog);
        for (NSString *c in candidates) {
            NSLog(@"%@ CANDIDATE %@", kLog, c);
        }
        NSLog(@"%@ ===========================================================", kLog);
    }
}

void TailProbeDumpClass(NSString *className) {
    Class cls = objc_getClass(className.UTF8String);
    if (!cls) {
        NSLog(@"%@ 类不存在: %@", kLog, className);
        return;
    }
    unsigned int mcount = 0;
    Method *methods = class_copyMethodList(cls, &mcount);
    NSLog(@"%@ ===== %@ (%u 个方法) =====", kLog, className, mcount);
    for (unsigned int i = 0; i < mcount; i++) {
        NSLog(@"%@   - %s  %s", kLog,
              sel_getName(method_getName(methods[i])),
              method_getTypeEncoding(methods[i]));
    }
    free(methods);

    Class meta = object_getClass(cls);
    if (meta) {
        Method *cm = class_copyMethodList(meta, &mcount);
        for (unsigned int i = 0; i < mcount; i++) {
            NSLog(@"%@   + %s  %s", kLog,
                  sel_getName(method_getName(cm[i])),
                  method_getTypeEncoding(cm[i]));
        }
        free(cm);
    }
}

void TailProbeDumpImages(void) {
    uint32_t c = _dyld_image_count();
    for (uint32_t i = 0; i < c; i++) {
        const char *n = _dyld_get_image_name(i);
        if (n) NSLog(@"%@ image[%u] %s", kLog, i, n);
    }
}
