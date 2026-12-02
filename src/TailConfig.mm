//
//  TailConfig.mm
//

#import "TailConfig.h"
#import "TailJB.h"

static NSString *const kTailLogPrefix = @"[MomoTail]";

@implementation TailHookRule

+ (instancetype)ruleWithDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    TailHookRule *r = [TailHookRule new];
    r.cls      = dict[@"class"] ?: dict[@"cls"];
    r.sel      = dict[@"selector"] ?: dict[@"sel"];
    r.argIndex = [dict[@"arg"] integerValue];
    r.kind     = dict[@"kind"] ?: @"string";
    r.retType  = dict[@"ret"] ?: @"";
    r.enabled  = dict[@"enabled"] ? [dict[@"enabled"] boolValue] : YES;
    if (r.cls.length == 0 || r.sel.length == 0) return nil;
    return r;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"%@[%@ %@] arg=%ld kind=%@",
            self.enabled ? @"" : @"(off)",
            self.cls, self.sel, (long)self.argIndex, self.kind];
}

@end

@interface TailConfig ()
@property (nonatomic, copy) NSString *loadedFrom;
@end

@implementation TailConfig

+ (instancetype)shared {
    static TailConfig *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [TailConfig new]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        [self applyDefaults];
        [self reload];
    }
    return self;
}

- (void)applyDefaults {
    _enabled         = YES;
    _tailText        = @"";
    _mode            = TailModeAppend;
    _onlyText        = YES;
    _maxLength       = 3000;
    _dedupe          = YES;
    _antiFilter      = NO;
    _antiFilterWords = @[ @"微信", @"VX", @"vx", @"QQ", @"扣扣", @"加V", @"薇" ];
    _stealth         = NO;
    _probe           = YES;                 // 默认开探测，方便第一次定位
    _probeKeyword    = @"Input";
    _verbose         = YES;
    _rules           = @[];

    _tailTemplates     = @[];
    _randomizeStrength = 1;
    _minInterval       = 0;
    _perMinute         = 0;
    _historySize       = 50;

    _blockUids     = @[];
    _blockKeywords = @[];
    _filterAction  = @"log";
    _inboundRules  = @[];
    _diagRules     = @[];
    _dumpMessageObject = NO;
}

+ (NSString *)configPath {
    // 真实用户数据路径优先（各越狱通用），再补 jbroot 内的变体（roothide）
    NSArray *cands = @[
        @"/var/mobile/Library/Preferences/com.momotail.plist",
        TailJBPath(@"/var/mobile/Library/Preferences/com.momotail.plist"),
        @"/var/mobile/Documents/MomoTail.plist",
        TailJBPath(@"/var/mobile/Documents/MomoTail.plist"),
        @"/var/jb/var/mobile/Library/Preferences/com.momotail.plist",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in cands) {
        if (p.length && [fm fileExistsAtPath:p]) return p;
    }
    return cands[0];   // 默认写到真实路径
}

- (void)reload {
    NSString *path = [TailConfig configPath];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];

    if (![d isKindOfClass:[NSDictionary class]]) {
        NSLog(@"%@ 配置不存在或格式错误: %@ (用默认值)", kTailLogPrefix, path);
        return;
    }
    self.loadedFrom = path;

    if (d[@"enabled"])    self.enabled    = [d[@"enabled"] boolValue];
    if (d[@"tailText"])   self.tailText   = [d[@"tailText"] description];
    if (d[@"mode"])       self.mode       = (TailMode)[d[@"mode"] integerValue];
    if (d[@"onlyText"])   self.onlyText   = [d[@"onlyText"] boolValue];
    if (d[@"maxLength"])  self.maxLength  = [d[@"maxLength"] integerValue];
    if (d[@"dedupe"])     self.dedupe     = [d[@"dedupe"] boolValue];
    if (d[@"antiFilter"]) self.antiFilter = [d[@"antiFilter"] boolValue];
    if (d[@"stealth"])    self.stealth    = [d[@"stealth"] boolValue];
    if (d[@"probe"])      self.probe      = [d[@"probe"] boolValue];
    if (d[@"verbose"])    self.verbose    = [d[@"verbose"] boolValue];
    if (d[@"probeKeyword"]) self.probeKeyword = [d[@"probeKeyword"] description];

    if ([d[@"antiFilterWords"] isKindOfClass:[NSArray class]]) {
        self.antiFilterWords = d[@"antiFilterWords"];
    }

    if ([d[@"tailTemplates"] isKindOfClass:[NSArray class]]) {
        self.tailTemplates = d[@"tailTemplates"];
    }
    if (d[@"randomizeStrength"]) self.randomizeStrength = [d[@"randomizeStrength"] integerValue];
    if (d[@"minInterval"])       self.minInterval       = [d[@"minInterval"] integerValue];
    if (d[@"perMinute"])         self.perMinute         = [d[@"perMinute"] integerValue];
    if (d[@"historySize"])       self.historySize       = [d[@"historySize"] integerValue];

    if ([d[@"blockUids"] isKindOfClass:[NSArray class]]) {
        self.blockUids = d[@"blockUids"];
    }
    if ([d[@"blockKeywords"] isKindOfClass:[NSArray class]]) {
        self.blockKeywords = d[@"blockKeywords"];
    }
    if (d[@"filterAction"]) self.filterAction = [d[@"filterAction"] description];
    if (d[@"dumpMessageObject"]) self.dumpMessageObject = [d[@"dumpMessageObject"] boolValue];

    if ([d[@"rules"] isKindOfClass:[NSArray class]]) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *rd in d[@"rules"]) {
            TailHookRule *r = [TailHookRule ruleWithDictionary:rd];
            if (r) [arr addObject:r];
        }
        self.rules = arr;
    }

    if ([d[@"inboundRules"] isKindOfClass:[NSArray class]]) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *rd in d[@"inboundRules"]) {
            TailHookRule *r = [TailHookRule ruleWithDictionary:rd];
            if (r) [arr addObject:r];
        }
        self.inboundRules = arr;
    }

    if ([d[@"diagRules"] isKindOfClass:[NSArray class]]) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *rd in d[@"diagRules"]) {
            TailHookRule *r = [TailHookRule ruleWithDictionary:rd];
            if (r) [arr addObject:r];
        }
        self.diagRules = arr;
    }

    NSLog(@"%@ 配置已加载 from=%@ enabled=%d tail=\"%@\" rules=%lu"
          @" probe=%d stealth=%d",
          kTailLogPrefix, path, self.enabled, self.tailText,
          (unsigned long)self.rules.count, self.probe, self.stealth);

    for (TailHookRule *r in self.rules) {
        NSLog(@"%@   rule: %@", kTailLogPrefix, r);
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<TailConfig enabled=%d tail=%@ mode=%ld rules=%lu>",
            self.enabled, self.tailText, (long)self.mode,
            (unsigned long)self.rules.count];
}

@end
