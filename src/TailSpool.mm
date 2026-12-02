//
//  TailSpool.mm
//

#import "TailSpool.h"
#import "TailConfig.h"
#import "TailParser.h"

#import <CommonCrypto/CommonDigest.h>

static NSString *const kLog = @"[MomoTail]";

@interface TailSpool ()
@property (nonatomic, strong) NSMutableArray<NSString *> *history;
@property (nonatomic, assign) NSTimeInterval lastSendTime;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *sendTimestamps;
@property (nonatomic, assign) NSUInteger rrIndex;   // 轮询下标，保证模板都会用到
@end

@implementation TailSpool

+ (instancetype)shared {
    static TailSpool *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [TailSpool new]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _history = [NSMutableArray array];
        _sendTimestamps = [NSMutableArray array];
        _rrIndex = 0;
    }
    return self;
}

#pragma mark - 模板

- (NSString *)pickTailWithContext:(NSDictionary *)ctx {
    TailConfig *cfg = [TailConfig shared];
    NSArray<NSString *> *pool = cfg.tailTemplates;

    if (pool.count == 0) {
        return TailExpandVariables(cfg.tailText ?: @"", ctx);
    }

    // 随机 + 轮询混合：既不全一样，也不会长时间漏掉某个模板
    NSUInteger idx;
    if ((arc4random_uniform(100) % 3) == 0) {
        idx = arc4random_uniform((uint32_t)pool.count);
    } else {
        idx = self.rrIndex % pool.count;
        self.rrIndex++;
    }

    NSString *tmpl = pool[idx];
    NSString *out = TailExpandVariables(tmpl, ctx);
    return out;
}

#pragma mark - 节流

- (BOOL)allowSendForText:(NSString *)text {
    TailConfig *cfg = [TailConfig shared];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

    // 1) 最小间隔
    if (cfg.minInterval > 0 &&
        now - self.lastSendTime < (NSTimeInterval)cfg.minInterval) {
        NSLog(@"%@ 节流：距上次 %.1fs < %lds，跳过",
              kLog, now - self.lastSendTime, (long)cfg.minInterval);
        return NO;
    }

    // 2) 每分钟上限
    if (cfg.perMinute > 0) {
        NSMutableArray *keep = [NSMutableArray array];
        for (NSNumber *t in self.sendTimestamps) {
            if (now - t.doubleValue < 60.0) [keep addObject:t];
        }
        self.sendTimestamps = keep;
        if (keep.count >= (NSUInteger)cfg.perMinute) {
            NSLog(@"%@ 节流：最近 60s 已发 %lu 条，达到上限 %ld",
                  kLog, (unsigned long)keep.count, (long)cfg.perMinute);
            return NO;
        }
    }

    self.lastSendTime = now;
    [self.sendTimestamps addObject:@(now)];
    return YES;
}

#pragma mark - 指纹

static NSString *TailHash(NSString *s) {
    const char *c = s.UTF8String;
    if (!c) return @"";
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(c, (CC_LONG)strlen(c), digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

- (void)recordSentText:(NSString *)text {
    if (text.length == 0) return;
    NSString *h = TailHash(text);
    [self.history addObject:h];

    NSUInteger cap = (NSUInteger)[TailConfig shared].historySize;
    if (cap == 0) cap = 50;
    while (self.history.count > cap) {
        [self.history removeObjectAtIndex:0];
    }
}

- (BOOL)isRecentlySent:(NSString *)text {
    if (text.length == 0) return NO;
    NSString *h = TailHash(text);
    return [self.history containsObject:h];
}

- (void)resetHistory {
    [self.history removeAllObjects];
    [self.sendTimestamps removeAllObjects];
    self.lastSendTime = 0;
}

#pragma mark - 随机化

- (NSString *)randomizeText:(NSString *)text {
    if (text.length == 0) return text;

    // 只在尾巴上做手脚，正文一个字都不动
    TailConfig *cfg = [TailConfig shared];
    if (cfg.randomizeStrength == 0) return text;

    NSMutableString *out = [text mutableCopy];

    // 强度 1：末尾加零宽空格（不可见，但字节序列变了）
    // 强度 2：再在中间插入一个零宽字符
    // 强度 3：加随机数量的零宽字符（肉眼完全无感，指纹彻底变）
    if (cfg.randomizeStrength >= 1) {
        [out appendString:@"\u200B"];
    }
    if (cfg.randomizeStrength >= 2) {
        NSUInteger pos = out.length / 2;
        if (pos > 0 && pos < out.length) {
            [out insertString:@"\u200C" atIndex:pos];
        }
    }
    if (cfg.randomizeStrength >= 3) {
        uint32_t extra = arc4random_uniform(3) + 1;
        for (uint32_t i = 0; i < extra; i++) {
            NSUInteger p = arc4random_uniform((uint32_t)out.length + 1);
            [out insertString:(i % 2 ? @"\u200B" : @"\u2060") atIndex:p];
        }
    }
    return out;
}

@end
