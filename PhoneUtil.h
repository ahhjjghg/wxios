// 手机号规范化与批量文本解析（与安卓版 PhoneNumberNormalizer 规则一致）
//  - 剔除：空白（含全角空格/不间断空格/零宽字符/BOM）、横线、中英文括号
//  - 去 86 / 0086 前缀、去 +
//  - 必须是 11 位且 ^1[3-9]\d{9}$
//  - 按行切；一行多个时按 , ， ; ； Tab / 空格 切
#ifndef WXPHONE_PHONEUTIL_H
#define WXPHONE_PHONEUTIL_H
#import <Foundation/Foundation.h>

static BOOL wxphIsBlankChar(unichar c) {
    if ([[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c]) return YES;
    return c == 0x00A0 || c == 0x3000 || c == 0xFEFF || c == 0x200B || c == 0x200C || c == 0x200D || c == 0x2060;
}

static NSString *wxphTrimBlank(NSString *s) {
    if (!s.length) return @"";
    NSUInteger a = 0, b = s.length;
    while (a < b && wxphIsBlankChar([s characterAtIndex:a])) a++;
    while (b > a && wxphIsBlankChar([s characterAtIndex:b - 1])) b--;
    return [s substringWithRange:NSMakeRange(a, b - a)];
}

static NSString *wxphClean(NSString *raw) {
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if (wxphIsBlankChar(c)) continue;
        if (c == '-' || c == '(' || c == ')' || c == 0xFF08 || c == 0xFF09) continue;
        [out appendFormat:@"%C", c];
    }
    return out;
}

static NSString *wxphNormalizePhone(NSString *raw) {
    if (!raw.length) return nil;
    NSString *s = wxphClean(raw);
    if (!s.length) return nil;
    if ([s hasPrefix:@"+"]) s = [s substringFromIndex:1];
    if (s.length == 13 && [s hasPrefix:@"86"]) s = [s substringFromIndex:2];
    else if (s.length == 15 && [s hasPrefix:@"0086"]) s = [s substringFromIndex:4];
    if (s.length != 11) return nil;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    unichar c0 = [s characterAtIndex:0], c1 = [s characterAtIndex:1];
    if (c0 != '1' || c1 < '3' || c1 > '9') return nil;
    return s;
}

// 返回 @{@"phones": NSArray<NSString *>, @"dupes": @(n), @"invalid": @(n)}
static NSDictionary *wxphParsePhones(NSString *text) {
    NSMutableArray<NSString *> *phones = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    __block NSUInteger dupes = 0;
    __block NSUInteger invalid = 0;

    void (^accept)(NSString *) = ^(NSString *cand) {
        NSString *cleaned = wxphClean(cand);
        if (!cleaned.length) return;
        BOOL hasDigit = NO;
        for (NSUInteger i = 0; i < cleaned.length; i++) {
            unichar c = [cleaned characterAtIndex:i];
            if (c >= '0' && c <= '9') { hasDigit = YES; break; }
        }
        if (!hasDigit) return;
        NSString *n = wxphNormalizePhone(cand);
        if (!n) { invalid++; return; }
        if ([seen containsObject:n]) { dupes++; return; }
        [seen addObject:n];
        [phones addObject:n];
    };

    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    for (NSString *rawLine in lines) {
        NSString *line = wxphTrimBlank(rawLine);
        if (!line.length) continue;
        if (wxphNormalizePhone(line)) { accept(line); continue; }
        NSArray<NSString *> *segs = [line componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",，;；\t"]];
        for (NSString *seg in segs) {
            NSString *s = wxphTrimBlank(seg);
            if (!s.length) continue;
            if (wxphNormalizePhone(s)) { accept(s); continue; }
            NSArray<NSString *> *toks = [s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \u3000\u00A0"]];
            for (NSString *tok in toks) {
                NSString *t = wxphTrimBlank(tok);
                if (t.length) accept(t);
            }
        }
    }
    return @{@"phones": phones, @"dupes": @(dupes), @"invalid": @(invalid)};
}

#endif
