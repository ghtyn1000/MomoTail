//
//  TailParser.mm —— 拼接 / 变量 / 截断 / 变形
//

#import "TailParser.h"
#import "TailSpool.h"
#import <UIKit/UIKit.h>

static NSString *const kTailLog = @"[MomoTail]";

#pragma mark - 变量

NSString *TailExpandVariables(NSString *tmpl, NSDictionary *ctx) {
    if (tmpl.length == 0) return @"";

    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];

    f.dateFormat = @"HH:mm:ss";
    NSString *time = [f stringFromDate:[NSDate date]];
    f.dateFormat = @"yyyy-MM-dd";
    NSString *date = [f stringFromDate:[NSDate date]];

    NSString *nick = ctx[@"nick"] ?: @"";
    NSString *room = ctx[@"room"] ?: @"";

    NSMutableString *s = [tmpl mutableCopy];
    [s replaceOccurrencesOfString:@"{time}" withString:time
                           options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"{date}" withString:date
                           options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"{nick}" withString:nick
                           options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"{room}" withString:room
                           options:0 range:NSMakeRange(0, s.length)];
    return s;
}

#pragma mark - 截断

NSString *TailTruncate(NSString *text, NSInteger maxLength) {
    if (maxLength <= 0 || text.length <= (NSUInteger)maxLength) return text;

    // 先粗切，再按 composed sequence 修正，避免截断 emoji / 组合字符
    NSRange r = [text rangeOfComposedCharacterSequencesForRange:
                 NSMakeRange(0, (NSUInteger)maxLength)];
    NSString *cut = [text substringToIndex:r.location];
    if (cut.length == 0) cut = [text substringToIndex:1];
    return cut;
}

#pragma mark - 关键词变形

NSString *TailDeformWords(NSString *text, NSArray<NSString *> *words) {
    if (text.length == 0 || words.count == 0) return text;

    // 零宽空格 U+200B + 全角化，服务端做子串匹配时失效，客户端渲染看起来一样
    NSMutableString *out = [text mutableCopy];
    for (NSString *w in words) {
        if (w.length == 0) continue;
        NSRange search = NSMakeRange(0, out.length);
        while (search.location != NSNotFound && search.length > 0) {
            NSRange hit = [out rangeOfString:w options:0 range:search];
            if (hit.location == NSNotFound) break;

            NSMutableString *deformed = [NSMutableString string];
            for (NSUInteger i = 0; i < w.length; i++) {
                unichar c = [w characterAtIndex:i];
                // ASCII 转全角
                if (c >= '!' && c <= '~') c = (unichar)(c + 0xFEE0);
                [deformed appendFormat:@"%C", c];
                if (i + 1 < w.length) [deformed appendString:@"\u200B"];
            }
            [out replaceCharactersInRange:hit withString:deformed];

            NSUInteger next = hit.location + deformed.length;
            if (next >= out.length) break;
            search = NSMakeRange(next, out.length - next);
        }
    }
    return out;
}

#pragma mark - 核心拼接

static BOOL TailAlreadyHasTail(NSString *text, NSString *tail) {
    if (tail.length == 0 || text.length == 0) return NO;
    NSString *plainTail = tail;
    // 变形后的尾巴用「去零宽 + 半角化」再比一次
    NSString *stripped = [text stringByReplacingOccurrencesOfString:@"\u200B" withString:@""];

    if ([text hasSuffix:plainTail]) return YES;
    if ([stripped hasSuffix:plainTail]) return YES;

    // 反向：把尾巴转成全角再比
    NSMutableString *fw = [NSMutableString string];
    for (NSUInteger i = 0; i < plainTail.length; i++) {
        unichar c = [plainTail characterAtIndex:i];
        if (c >= '!' && c <= '~') c = (unichar)(c + 0xFEE0);
        [fw appendFormat:@"%C", c];
    }
    if ([stripped hasSuffix:fw]) return YES;
    return NO;
}

NSString *TailApplyToText(NSString *original, NSDictionary *context) {
    TailConfig *cfg = [TailConfig shared];
    if (!cfg.enabled) return original;
    if (original == nil) return nil;

    TailSpool *spool = [TailSpool shared];

    // 节流：太频繁就放弃这次拼接（消息照发，只是不带尾巴）
    if (![spool allowSendForText:original]) {
        if (cfg.verbose) NSLog(@"%@ 节流命中，本条不追加尾巴", kTailLog);
        return original;
    }

    NSString *tail = [spool pickTailWithContext:context];
    if (tail.length == 0) return original;

    if (cfg.antiFilter) {
        tail = TailDeformWords(tail, cfg.antiFilterWords);
    }

    // 纯空白/纯换行不追加，避免把空消息变成只有尾巴
    NSString *trimmed = [original stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return original;

    if (cfg.dedupe && TailAlreadyHasTail(original, tail)) {
        if (cfg.verbose) NSLog(@"%@ 已含尾巴，跳过: %@", kTailLog, original);
        return original;
    }

    // 内容指纹：最近发过一模一样的整条消息 -> 把尾巴做随机化变体
    NSString *probeText = (cfg.mode == TailModePrepend)
                        ? [tail stringByAppendingString:original]
                        : [original stringByAppendingString:tail];
    if ([spool isRecentlySent:probeText]) {
        tail = [spool randomizeText:tail];
        if (cfg.verbose) NSLog(@"%@ 内容重复，尾巴已随机化 (强度 %ld)",
                               kTailLog, (long)cfg.randomizeStrength);
    } else if (cfg.randomizeStrength > 0) {
        tail = [spool randomizeText:tail];
    }

    NSString *result;
    if (cfg.mode == TailModePrepend) {
        result = [tail stringByAppendingString:original];
    } else {
        result = [original stringByAppendingString:tail];
    }

    // 超长时截断原文，保住尾巴（尾巴才是目的）
    if (cfg.maxLength > 0 && result.length > (NSUInteger)cfg.maxLength) {
        NSInteger keep = cfg.maxLength - (NSInteger)tail.length;
        if (keep < 8) {
            // 尾巴比上限还长，只能截尾巴
            result = TailTruncate(result, cfg.maxLength);
        } else {
            NSString *cutOriginal = TailTruncate(original, keep);
            result = (cfg.mode == TailModePrepend)
                   ? [tail stringByAppendingString:cutOriginal]
                   : [cutOriginal stringByAppendingString:tail];
        }
        if (cfg.verbose) {
            NSLog(@"%@ 超长截断 -> %lu (上限 %ld)", kTailLog,
                  (unsigned long)result.length, (long)cfg.maxLength);
        }
    }

    [spool recordSentText:result];

    if (cfg.verbose) {
        NSLog(@"%@ 拼接: [%lu] -> [%lu] \n  in : %@\n  out: %@",
              kTailLog,
              (unsigned long)original.length,
              (unsigned long)result.length,
              original, result);
    }
    return result;
}

id TailApplyToObject(id original, NSDictionary *context) {
    if (!original) return nil;
    TailConfig *cfg = [TailConfig shared];
    if (!cfg.enabled) return original;

    // NSString
    if ([original isKindOfClass:[NSString class]]) {
        return TailApplyToText((NSString *)original, context);
    }

    // NSMutableString
    if ([original isKindOfClass:[NSMutableString class]]) {
        NSString *r = TailApplyToText((NSString *)original, context);
        return [r mutableCopy];
    }

    // NSAttributedString：保留属性，只追加带属性的尾巴
    if ([original isKindOfClass:[NSAttributedString class]]) {
        if (cfg.onlyText == NO) return original;   // onlyText=YES 时跳过富文本

        NSAttributedString *attr = (NSAttributedString *)original;
        NSString *plain = attr.string;
        NSString *tail = [[TailSpool shared] pickTailWithContext:context];
        if (tail.length == 0 || plain.length == 0) return original;
        if (cfg.antiFilter) tail = TailDeformWords(tail, cfg.antiFilterWords);
        if (cfg.dedupe && TailAlreadyHasTail(plain, tail)) return original;

        NSMutableAttributedString *m = [attr mutableCopy];
        NSDictionary *attrs = nil;
        if (m.length > 0) {
            attrs = [m attributesAtIndex:m.length - 1 effectiveRange:NULL];
        }
        NSAttributedString *tailAttr =
            [[NSAttributedString alloc] initWithString:tail attributes:attrs];

        if (cfg.mode == TailModePrepend) {
            [m insertAttributedString:tailAttr atIndex:0];
        } else {
            [m appendAttributedString:tailAttr];
        }

        if (cfg.maxLength > 0 && m.length > (NSUInteger)cfg.maxLength) {
            NSAttributedString *cut =
                [m attributedSubstringFromRange:NSMakeRange(0, (NSUInteger)cfg.maxLength)];
            return [cut mutableCopy];
        }
        return m;
    }

    return original;
}
