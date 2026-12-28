#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#include "PhoneUtil.h"

// 共享目录（安卓版控制台的同款“本地队列”用文件实现）
static NSString *const kBase = @"/var/jb/var/mobile/Library/WeChatHelper";
static NSString *const kBaseOld = @"/var/mobile/Library/WeChatHelper";

static NSString *bp(NSString *name) { return [kBase stringByAppendingPathComponent:name]; }

static void mark(NSString *msg) {
    NSString *path = bp(@"tweak.log");
    NSString *line = [NSString stringWithFormat:@"%@ %@", [NSDate date], msg];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) { [fm createFileAtPath:path contents:nil attributes:nil]; }
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        char nl = 10;
        [fh writeData:[NSData dataWithBytes:&nl length:1]];
        [fh closeFile];
    }
}

static NSString *readText(NSString *path) {
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
}
static void writeText(NSString *path, NSString *txt) {
    [txt writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static NSString *trimWS(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL gRunning = NO;
static BOOL gPaused = NO;
static NSArray<NSString *> *gNumbers = nil;
static NSUInteger gIndex = 0;
static NSUInteger gRound = 1;
static NSUInteger gPass = 0;
static UILabel *gStatusLabel = nil;
static UIButton *gToggleBtn = nil;
static UIWindow *gPanel = nil;
static UIViewController *gPanelVC = nil;
static UIView *gPanelBody = nil;
static UIButton *gBubbleBtn = nil;
static BOOL gCollapsed = NO;
static BOOL gThreadStarted = NO;
static NSHashTable *gWebViews = nil;
static volatile int gJsBusy = 0;
static double gJsLastStart = 0;
static double gLastJsClick = 0;
static double gLastJsLog = 0;
static double gTapT = 0;
static double gLastStatusAt = 0;
static double gLastTextLog = 0;
static NSString *gLastJsDiag = nil;
static NSString *gTapName = nil;
static NSString *gLastMsg = @"";
static BOOL gAwaitCode = NO;
static double gCodeTapAt = 0;
static double gLastRateAt = 0;
static double gLastCancelAt = 0;
static double gLastBackAt = 0;

static BOOL tapGuard(NSString *name) {
    double t = [NSDate date].timeIntervalSince1970;
    if ([gTapName isEqualToString:name] && t - gTapT < 1.2) return NO;
    gTapName = name; gTapT = t;
    return YES;
}

#pragma mark - 读界面文字

static NSString *textOf(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) return ((UILabel *)v).text;
    if ([v isKindOfClass:UIButton.class]) {
        NSString *t = [(UIButton *)v titleForState:UIControlStateNormal];
        if (t.length) return t;
    }
    if ([v isKindOfClass:UITextField.class]) {
        UITextField *t = (UITextField *)v;
        return t.text.length ? t.text : t.placeholder;
    }
    if ([v isKindOfClass:UITextView.class]) return ((UITextView *)v).text;
    return v.accessibilityLabel;
}

static void collectViews(UIView *root, NSMutableArray<UIView *> *out) {
    if (!root || out.count > 4000) return;
    [out addObject:root];
    for (UIView *c in root.subviews) collectViews(c, out);
}

static NSArray<UIView *> *allViews(void) {
    NSMutableArray<UIView *> *out = [NSMutableArray array];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w == gPanel) continue;
            collectViews(w, out);
        }
    }
    return out;
}

static BOOL isShown(UIView *v) {
    UIView *c = v;
    for (int i = 0; i < 6 && c; i++, c = c.superview) {
        if (c.hidden || c.alpha < 0.01) return NO;
    }
    return YES;
}

static UIView *findByWords(NSArray<UIView *> *views, NSArray<NSString *> *words, BOOL exact) {
    for (UIView *v in views) {
        if (!v.window || !isShown(v)) continue;
        NSString *t = [textOf(v) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!t.length || t.length > 120) continue;
        for (NSString *w in words) {
            if (exact ? [t isEqualToString:w] : [t containsString:w]) return v;
        }
    }
    return nil;
}

static BOOL anyText(NSArray<UIView *> *views, NSArray<NSString *> *words) {
    return findByWords(views, words, NO) != nil;
}

static BOOL tapView(UIView *v) {
    UIView *cur = v;
    for (int i = 0; i < 6 && cur; i++, cur = cur.superview) {
        if ([cur isKindOfClass:UIControl.class]) {
            [(UIControl *)cur sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        if ([cur accessibilityActivate]) return YES;
    }
    return NO;
}

static void collectA11y(id container, NSMutableArray *out, int depth) {
    if (!container || depth > 6 || out.count > 4000) return;
    NSArray *arr = nil;
    @try { arr = [container accessibilityElements]; } @catch (NSException *e) {}
    if ([arr isKindOfClass:NSArray.class]) {
        for (id el in arr) { if (el) { [out addObject:el]; collectA11y(el, out, depth + 1); } }
    }
    NSInteger n = NSNotFound;
    @try { n = [container accessibilityElementCount]; } @catch (NSException *e) { n = NSNotFound; }
    if (n != NSNotFound && n > 0 && n < 4000) {
        for (NSInteger i = 0; i < n && i < 400; i++) {
            id el = nil;
            @try { el = [container accessibilityElementAtIndex:i]; } @catch (NSException *e) {}
            if (el) { [out addObject:el]; collectA11y(el, out, depth + 1); }
        }
    }
}

static NSArray *webA11yElements(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (UIView *v in allViews()) collectA11y(v, out, 0);
    return out;
}

static NSString *a11yText(id el) {
    @try {
        NSString *s = nil;
        if ([el respondsToSelector:@selector(accessibilityLabel)]) s = [el accessibilityLabel];
        if (![s isKindOfClass:NSString.class] || s.length == 0) {
            if ([el respondsToSelector:@selector(accessibilityValue)]) s = [el accessibilityValue];
        }
        if ([s isKindOfClass:NSString.class] && s.length) return s;
    } @catch (NSException *e) {}
    return nil;
}

static id findElByWords(NSArray *els, NSArray<NSString *> *words) {
    for (id el in els) {
        NSString *t = a11yText(el);
        if (!t.length) continue;
        for (NSString *w in words) if ([t containsString:w]) return el;
    }
    return nil;
}

static BOOL activateEl(id el) {
    @try { if ([el respondsToSelector:@selector(accessibilityActivate)] && [el accessibilityActivate]) return YES; } @catch (NSException *e) {}
    return NO;
}

static UITextField *phoneField(NSArray<UIView *> *views) {
    for (UIView *v in views) {
        if (![v isKindOfClass:UITextField.class] || !v.window || !isShown(v)) continue;
        UITextField *t = (UITextField *)v;
        NSString *h = t.placeholder ?: @"";
        NSString *l = t.accessibilityLabel ?: @"";
        if ([h containsString:@"手机号"] || [l containsString:@"手机号"]) return t;
    }
    return nil;
}

#pragma mark - 文件队列（与 App 共享）

static NSArray<NSString *> *loadNumbers(void) {
    NSString *txt = readText(bp(@"numbers.txt"));
    if (!txt.length) txt = readText([kBaseOld stringByAppendingPathComponent:@"numbers.txt"]);
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *t = trimWS(line);
        if (!t.length || [t hasPrefix:@"#"]) continue;
        NSString *n = wxphNormalizePhone(t) ?: t;
        if (![arr containsObject:n]) [arr addObject:n];
    }
    return arr;
}

// statuses.txt: phone|state|note|createdAtMs|ratePasses|rateTotalMs|rateDay
static long long nowMs(void) { return (long long)([NSDate date].timeIntervalSince1970 * 1000.0); }
static long long dayKeyNow(void) {
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    return (long long)(([NSDate date].timeIntervalSince1970 + tz.secondsFromGMT) / 86400.0);
}

static NSMutableDictionary *loadMeta(void) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSString *txt = readText(bp(@"statuses.txt"));
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray *p = [line componentsSeparatedByString:@"|"];
        if (p.count < 2) continue;
        NSString *ph = trimWS(p[0]);
        if (!ph.length) continue;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        d[@"state"] = trimWS(p[1]);
        d[@"note"] = p.count > 2 ? p[2] : @"";
        d[@"created"] = p.count > 3 ? @([trimWS(p[3]) longLongValue]) : @(0);
        d[@"rpass"] = p.count > 4 ? @([trimWS(p[4]) intValue]) : @(0);
        d[@"rtotal"] = p.count > 5 ? @([trimWS(p[5]) longLongValue]) : @(0);
        d[@"rday"] = p.count > 6 ? @([trimWS(p[6]) longLongValue]) : @(0);
        m[ph] = d;
    }
    return m;
}

static void saveMeta(NSDictionary *m) {
    NSMutableString *out = [NSMutableString string];
    for (NSString *ph in loadNumbers()) {
        NSDictionary *d = m[ph];
        if (!d) continue;
        [out appendFormat:@"%@|%@|%@|%lld|%d|%lld|%lld\n", ph, d[@"state"] ?: @"pending", d[@"note"] ?: @"",
            [d[@"created"] longLongValue], [d[@"rpass"] intValue], [d[@"rtotal"] longLongValue], [d[@"rday"] longLongValue]];
    }
    writeText(bp(@"statuses.txt"), out);
}

static void setPhoneState(NSString *phone, NSString *state, NSString *note) {
    if (!phone.length) return;
    NSMutableDictionary *m = loadMeta();
    NSMutableDictionary *d = m[phone];
    if (!d) { d = [NSMutableDictionary dictionary]; m[phone] = d; }
    d[@"state"] = state ?: @"pending";
    if (note) d[@"note"] = note;
    if ([d[@"created"] longLongValue] == 0) d[@"created"] = @(nowMs());
    saveMeta(m);
}

static void setFirstRate(NSString *phone, long long totalMs, long long dayKey) {
    if (!phone.length) return;
    NSMutableDictionary *m = loadMeta();
    NSMutableDictionary *d = m[phone];
    if (!d) { d = [NSMutableDictionary dictionary]; m[phone] = d; }
    if (!d[@"state"]) d[@"state"] = @"pending";
    if (!d[@"note"]) d[@"note"] = @"";
    if ([d[@"created"] longLongValue] == 0) d[@"created"] = @(nowMs());
    d[@"rpass"] = @(0);
    d[@"rtotal"] = @(totalMs);
    d[@"rday"] = @(dayKey);
    saveMeta(m);
}

// 当前号码的“遍数/耗时”统计（同号重复 A 模式）
static NSString *gStatPhone = nil;
static int gPassCount = 0;
static long long gPassTotalMs = 0;
static long long gPassStartMs = 0;
static void resetPassStat(NSString *phone) {
    gStatPhone = phone;
    gPassCount = 0;
    gPassTotalMs = 0;
    gPassStartMs = nowMs();
}

static void passDone(void) {
    long long now = nowMs();
    gPassCount++;
    gPassTotalMs += MAX(0LL, now - gPassStartMs);
    gPassStartMs = now;
    mark(@"一遍完成");
}

// 点满 200 次都没提示频繁：标注异常 + 移到号码列表第一个（之后每轮跳过）
static void moveToTopAndMarkAbnormal(NSString *phone) {
    if (!phone.length) return;
    setPhoneState(phone, @"abnormal", @"异常");
    NSMutableArray *nums = [loadNumbers() mutableCopy];
    [nums removeObject:phone];
    [nums insertObject:phone atIndex:0];
    NSMutableString *out = [NSMutableString string];
    for (NSString *p in nums) [out appendFormat:@"%@\n", p];
    writeText(bp(@"numbers.txt"), out);
    mark([NSString stringWithFormat:@"异常：%@ 点满 200 次仍未提示频繁 -> 标注异常并移到列表第一个", phone]);
}

static void recordRateLimit(NSString *num) {
    long long now = nowMs();
    long long used = gPassTotalMs + MAX(0LL, now - gPassStartMs);
    NSMutableDictionary *meta = loadMeta();
    NSDictionary *md = meta[num];
    long long dayKey = dayKeyNow();
    BOOL recordedToday = (md && [md[@"rday"] longLongValue] == dayKey && [md[@"rtotal"] longLongValue] > 0);
    if (!recordedToday) {
        // 只记录当天首次频繁的用时
        setFirstRate(num, used, dayKey);
        mark([NSString stringWithFormat:@"首次频繁！用时 %.1f 秒 -> 换下一个号码 (%@)", used / 1000.0, num]);
    } else {
        mark([NSString stringWithFormat:@"本轮结束（操作频繁），换下一个号码 (%@)", num]);
    }
    setPhoneState(num, @"failed", @"操作频繁");
    resetPassStat(nil);
}

static NSString *readControl(void) { return trimWS(readText(bp(@"control"))); }
static void writeControl(NSString *v) { writeText(bp(@"control"), v); }

static void writeStatus(NSString *cur, NSString *msg, BOOL force) {
    double t = [NSDate date].timeIntervalSince1970;
    if (!force && t - gLastStatusAt < 0.35) return;
    gLastStatusAt = t;
    if (msg.length) gLastMsg = msg;
    NSUInteger total = gNumbers.count;
    NSUInteger idx = total ? MIN(gIndex + 1, total) : 0;
    NSString *s = [NSString stringWithFormat:@"running=%d|paused=%d|index=%lu|total=%lu|round=%lu|current=%@|msg=%@|ts=%.0f",
                   gRunning ? 1 : 0, gPaused ? 1 : 0, (unsigned long)idx, (unsigned long)total,
                   (unsigned long)gRound, cur ?: @"", gLastMsg ?: @"", t];
    writeText(bp(@"status.txt"), s);
}

static void updatePanelUI(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gStatusLabel) return;
        NSUInteger total = gNumbers.count;
        if (gRunning && total) {
            NSUInteger i = gIndex % total;
            gStatusLabel.text = [NSString stringWithFormat:@"运行中 %lu/%lu  %@", (unsigned long)(i + 1), (unsigned long)total, gNumbers[i]];
            [gToggleBtn setTitle:@"暂停" forState:UIControlStateNormal];
        } else if (gPaused) {
            gStatusLabel.text = total ? [NSString stringWithFormat:@"已暂停 · 共 %lu 个", (unsigned long)total] : @"已暂停";
            [gToggleBtn setTitle:@"继续" forState:UIControlStateNormal];
        } else {
            gStatusLabel.text = total ? [NSString stringWithFormat:@"已停止 · 共 %lu 个", (unsigned long)total] : @"已停止 · 没有号码";
            [gToggleBtn setTitle:@"开始" forState:UIControlStateNormal];
        }
    });
}

#pragma mark - 主流程（一次判断）

static void step(void) {
    gNumbers = loadNumbers();
    if (!gNumbers.count) {
        writeStatus(nil, @"没有号码", NO);
        updatePanelUI();
        return;
    }
    if (gIndex >= gNumbers.count) { gIndex = 0; gRound++; }
    NSString *num = gNumbers[gIndex % gNumbers.count];
    if (![gStatPhone isEqualToString:num]) resetPassStat(num);
    // 异常号码：每轮跳过
    {
        NSDictionary *mdA = loadMeta()[num];
        if ([mdA[@"state"] isEqualToString:@"abnormal"]) {
            gIndex++;
            updatePanelUI();
            writeStatus(nil, @"跳过异常号码", YES);
            return;
        }
    }
    // 满 10 天：直接从列表里移除
    {
        NSMutableDictionary *meta = loadMeta();
        NSDictionary *md = meta[num];
        long long created = [md[@"created"] longLongValue];
        if (created > 0 && nowMs() - created > 10LL * 86400000LL) {
            NSMutableArray *nums = [loadNumbers() mutableCopy];
            [nums removeObject:num];
            NSMutableString *out = [NSMutableString string];
            for (NSString *p in nums) [out appendFormat:@"%@\n", p];
            writeText(bp(@"numbers.txt"), out);
            [meta removeObjectForKey:num];
            saveMeta(meta);
            mark([NSString stringWithFormat:@"已满 10 天：从列表移除 (%@)", num]);
            if (gIndex >= nums.count) gIndex = 0;
            writeStatus(nil, @"已满10天 移出列表", YES);
            updatePanelUI();
            return;
        }
    }

    NSArray<UIView *> *views = allViews();
    NSArray *els = webA11yElements();
    {
        double t = [NSDate date].timeIntervalSince1970;
        if (t - gLastTextLog > 1.5) {
            gLastTextLog = t;
            NSMutableArray *ls = [NSMutableArray array];
            for (UIView *v in views) {
                NSString *tx = textOf(v);
                if ([tx isKindOfClass:NSString.class] && tx.length && tx.length < 200) {
                    NSString *tx1 = [[tx stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"|" withString:@"/"];
                    if (![ls containsObject:tx1]) [ls addObject:tx1];
                }
            }
            NSUInteger cap = MIN(ls.count, 25);
            NSMutableArray *eS = [NSMutableArray array];
            for (id el in els) { NSString *t = a11yText(el); if (t.length) [eS addObject:t]; }
            mark([NSString stringWithFormat:@"views=%lu els=%lu vtexts=%lu: %@  [els: %@]", (unsigned long)views.count, (unsigned long)els.count, (unsigned long)ls.count, [[ls subarrayWithRange:NSMakeRange(0, cap)] componentsJoinedByString:@"|"], [eS componentsJoinedByString:@"/"]]);
        }
    }

    // 0) 微信崩溃修复 / 提示弹窗：「我知道了」「暂不重启」「清理缓存」「重启微信」
    {
        UIView *b = findByWords(views, @[@"我知道了"], YES);
        if (b) { tapView(b); mark(@"dialog 我知道了"); writeStatus(num, @"点了 我知道了", YES); usleep(300000); return; }
        b = findByWords(views, @[@"暂不重启"], YES);
        if (b) { tapView(b); mark(@"dialog 暂不重启"); writeStatus(num, @"点了 暂不重启", YES); usleep(300000); return; }
        b = findByWords(views, @[@"清理缓存"], YES);
        if (b) { tapView(b); mark(@"dialog 清理缓存"); writeStatus(num, @"点了 清理缓存", YES); usleep(300000); return; }
        b = findByWords(views, @[@"重启微信"], YES);
        if (b) { tapView(b); mark(@"dialog 重启微信"); usleep(300000); return; }
    }

    // 0.5) 换号后页面还停在上一个号码的短信登录页 → 点「返回」回手机号输入页
    {
        UIView *numLabel = nil;
        for (UIView *v in views) {
            if (!v.window || !isShown(v)) continue;
            NSString *t = textOf(v);
            if (![t isKindOfClass:NSString.class]) continue;
            if ([t containsString:@"手机号 +86"] || [t containsString:@"手机号+"]) { numLabel = v; break; }
        }
        if (numLabel) {
            NSString *digits = [[textOf(numLabel) componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
            if (digits.length >= 11 && ![digits containsString:num]) {
                // 只需要「返回」一次：回到手机号输入页；2.5 秒内不重复点，避免退过头到登录/注册欢迎页
                double tb = [NSDate date].timeIntervalSince1970;
                if (tb - gLastBackAt > 2.5) {
                    UIView *back = findByWords(views, @[@"返回"], YES);
                    if (!back) back = findByWords(views, @[@"返回"], NO);
                    if (back) {
                        gLastBackAt = tb;
                        tapView(back);
                        mark([NSString stringWithFormat:@"换号 -> 返回一次 (was %@)", digits]);
                        usleep(150000);
                    }
                }
                return;
            }
        }
    }

    // WebView 无障碍元素分支
    {
        id el = findElByWords(els, @[@"操作频繁", @"操作频率过快", @"稍后重试", @"稍后再试", @"过于频繁", @"操作过于频繁", @"访问频繁", @"访问过于频繁", @"请求频繁", @"请求过于频繁"]);
        if (el) {
            id b = findElByWords(els, @[@"确定", @"我知道了", @"取消", @"关闭"]);
            if (b) activateEl(b);
            gAwaitCode = NO;
            gLastRateAt = [NSDate date].timeIntervalSince1970;
            mark(@"els 操作频繁 -> next");
            recordRateLimit(num);
            gIndex++;
            updatePanelUI();
            writeStatus(num, @"操作频繁 换号", YES);
            return;
        }
        if (findElByWords(els, @[@"确认手机号码", @"将发送验证码", @"发送验证码短信"])) {
            double tn = [NSDate date].timeIntervalSince1970;
            if (tn - gLastCancelAt < 0.7) return;
            gLastCancelAt = tn;
            id b = findElByWords(els, @[@"取消"]);
            if (b) { activateEl(b); mark(@"els confirm -> cancel"); }
            gAwaitCode = NO;
            passDone();
            gPass++;
            if (gPassCount >= 200) { moveToTopAndMarkAbnormal(num); gIndex = 0; updatePanelUI(); writeStatus(nil, @"异常 换号", YES); }
            return;
        }
        el = findElByWords(els, @[@"我不会"]);
        if (el) { activateEl(el); mark(@"els tap 我不会"); usleep(300000); return; }
        el = findElByWords(els, @[@"用短信验证码登录", @"短信验证码登录"]);
        if (el) { activateEl(el); mark(@"els tap 用短信验证码登录"); usleep(150000); return; }
        el = findElByWords(els, @[@"获取验证码", @"获取短信验证码"]);
        if (el) { double t0 = [NSDate date].timeIntervalSince1970; if (gAwaitCode && t0 - gCodeTapAt < 3.0) return; gAwaitCode = YES; gCodeTapAt = t0; activateEl(el); mark(@"els tap 获取验证码"); usleep(200000); return; }
    }

    // WebView（主页面 JS）：能读到的直接找；读不到的「我不会」由注入到所有 frame 的脚本去点
    {
        WKWebView *wv = nil;
        for (id o in gWebViews.allObjects) {
            if ([o isKindOfClass:WKWebView.class] && [(WKWebView *)o window]) { wv = (WKWebView *)o; break; }
        }
        if (wv) {
            gAwaitCode = NO;
            double now = [NSDate date].timeIntervalSince1970;
            if (gJsBusy && now - gJsLastStart > 4.0) gJsBusy = 0;
            if (!gJsBusy && now - gLastJsClick > 1.5) {
                gJsBusy = 1;
                gJsLastStart = now;
                NSString *js =
                    @"(function(){"
                    @"function norm(s){s=s||'';var r='';for(var i=0;i<s.length;i++){var c=s.charCodeAt(i);if(c>32&&c!==160&&c!==8203)r+=s[i];}return r;}"
                    @"function deepFind(doc,needle){var best=null;var els=doc.querySelectorAll('*');"
                      @"for(var i=0;i<els.length;i++){var el=els[i];var t=norm(el.textContent);"
                        @"if(t.indexOf(needle)>=0){var ch=false;for(var j=0;j<el.children.length;j++){if(norm(el.children[j].textContent).indexOf(needle)>=0){ch=true;break;}}"
                        @"if(!ch)return el;if(!best)best=el;}}return best;}"
                    @"var nd='我不会';var hit=null;try{hit=deepFind(document,nd);}catch(e){}"
                    @"if(hit){try{hit.click();}catch(e){}return 'OK main '+hit.tagName;}"
                    @"var ifr=[];try{var fe=document.querySelectorAll('iframe,frame');for(var i=0;i<fe.length;i++){ifr.push((fe[i].getAttribute('src')||'?').slice(0,120));}}catch(e){}"
                    @"var bt='';try{bt=norm(document.body?document.body.textContent:'').slice(0,100);}catch(e){}"
                    @"return 'NF ifr='+ifr.join(',')+' wxp='+(window.__wxph?1:0)+' mh='+((window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.wxph)?1:0)+' body='+bt;"
                    @"})()";
                [wv evaluateJavaScript:js completionHandler:^(id r, NSError *e) {
                    gJsBusy = 0;
                    NSString *rs = [r isKindOfClass:NSString.class] ? (NSString *)r : (e ? @"ERR" : @"nil");
                    double t = [NSDate date].timeIntervalSince1970;
                    if ([rs hasPrefix:@"OK"]) {
                        gLastJsClick = t;
                        mark([NSString stringWithFormat:@"js click 我不会(main): %@", rs]);
                    } else if (rs.length > 2) {
                        if (!gLastJsDiag || ![gLastJsDiag isEqualToString:rs] || t - gLastJsLog > 3.0) {
                            gLastJsDiag = [rs copy];
                            gLastJsLog = t;
                            mark([NSString stringWithFormat:@"js: %@", rs]);
                        }
                    }
                }];
            }
            writeStatus(num, nil, NO);
            return;
        }
    }

    // 1) 操作频繁 → 点 确定/我知道了/取消/关闭 → 当前号结束 → 下一个号
    if (anyText(views, @[@"操作频繁", @"操作频率过快", @"稍后重试", @"稍后再试", @"过于频繁", @"操作过于频繁", @"访问频繁", @"访问过于频繁", @"请求频繁", @"请求过于频繁"])) {
        double tn = [NSDate date].timeIntervalSince1970;
        if (tn - gLastRateAt < 1.0) return;
        gLastRateAt = tn;
        UIView *b = findByWords(views, @[@"确定", @"我知道了", @"取消", @"关闭"], YES);
        if (b) { tapView(b); usleep(150000); }
        gAwaitCode = NO;
        mark([NSString stringWithFormat:@"操作频繁 -> next (was %@)", num]);
        recordRateLimit(num);
        gIndex++;
        updatePanelUI();
        writeStatus(nil, @"操作频繁 换号", YES);
        return;
    }
    // 1.5) 兜底：出现「取消 + 确定」双按钮弹窗（文案读不到，通常是风控提示）→ 点确定，按操作频繁处理
    if (findByWords(views, @[@"确定"], YES) && findByWords(views, @[@"取消"], YES)) {
        double tn = [NSDate date].timeIntervalSince1970;
        if (tn - gLastRateAt < 1.0) return;
        gLastRateAt = tn;
        UIView *b = findByWords(views, @[@"确定"], YES);
        if (b) { tapView(b); usleep(150000); }
        gAwaitCode = NO;
        mark([NSString stringWithFormat:@"dialog(取消/确定) -> next (was %@)", num]);
        recordRateLimit(num);
        gIndex++;
        updatePanelUI();
        writeStatus(nil, @"弹窗确定 换号", YES);
        return;
    }
    // 2) 确认手机号码 / 将发送验证码 → 取消（这一遍结束，同一个号继续下一遍）
    if (anyText(views, @[@"确认手机号码", @"将发送验证码", @"发送验证码短信"])) {
        double tn = [NSDate date].timeIntervalSince1970;
        if (tn - gLastCancelAt < 0.7) return;
        gLastCancelAt = tn;
        UIView *b = findByWords(views, @[@"取消"], YES);
        if (b) { tapView(b); usleep(120000); }
        gAwaitCode = NO;
        passDone();
        gPass++;
        mark(@"confirm -> cancel");
        if (gPassCount >= 200) { moveToTopAndMarkAbnormal(num); gIndex = 0; updatePanelUI(); writeStatus(nil, @"异常 换号", YES); return; }
        return;
    }
    // 3) 我不会（滑块页原生文字）
    if (anyText(views, @[@"我不会"])) {
        UIView *b = findByWords(views, @[@"我不会"], NO);
        if (b) tapView(b);
        usleep(300000);
        return;
    }
    // 4) 手机号输入框
    UITextField *tf = phoneField(views);
    if (tf) {
        NSString *tfText = tf.text ?: @"";
        NSString *digits = [[tfText componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
        if (![digits isEqualToString:num]) {
            tf.text = num;
            [tf sendActionsForControlEvents:UIControlEventEditingChanged];
            setPhoneState(num, @"running", @"");
            mark([NSString stringWithFormat:@"filled phone field %@", num]);
            writeStatus(num, @"填手机号", YES);
            usleep(100000);
            return;
        }
    }
    // 5) 先点「用短信验证码登录」（密码登录页面上也有「获取验证码」，不先切过去会点错）
    UIView *sms = findByWords(views, @[@"用短信验证码登录", @"短信验证码登录"], NO);
    if (sms) { if (tapGuard(@"sms")) { tapView(sms); mark(@"tap 用短信验证码登录"); } usleep(150000); return; }
    // 6) 再点「获取验证码」（同一个按钮 2.5s 内不重复点，避免连点）
    UIView *getCode = findByWords(views, @[@"获取验证码", @"获取短信验证码"], NO);
    if (getCode) {
        double t0 = [NSDate date].timeIntervalSince1970;
        if (gAwaitCode && t0 - gCodeTapAt < 3.0) return; // 已点过，等弹窗/滑块/频繁出现
        gAwaitCode = YES; gCodeTapAt = t0;
        tapView(getCode); mark(@"tap 获取验证码");
        usleep(200000);
        return;
    }
    UIView *agree = findByWords(views, @[@"同意并继续"], NO);
    if (agree) { tapView(agree); usleep(400000); return; }
    UIView *next = findByWords(views, @[@"下一步"], YES);
    if (next) { tapView(next); usleep(400000); return; }
    if (anyText(views, @[@"注册"]) && findByWords(views, @[@"登录"], YES)) {
        if (tapGuard(@"login")) { tapView(findByWords(views, @[@"登录"], YES)); usleep(400000); }
        return;
    }
    writeStatus(num, nil, NO);
    updatePanelUI();
}

static void loopThread(void) {
    while (1) {
        NSString *ctl = readControl();
        BOOL run = [ctl isEqualToString:@"run"];
        BOOL paused = [ctl isEqualToString:@"pause"];
        if (run != gRunning || paused != gPaused) {
            gRunning = run; gPaused = paused;
            updatePanelUI();
            writeStatus(nil, paused ? @"已暂停" : (run ? @"运行中" : @"已停止"), YES);
        }
        if (!run) {
            double t = [NSDate date].timeIntervalSince1970;
            if (t - gLastStatusAt > 1.0) writeStatus(nil, nil, YES);
            usleep(200 * 1000);
            continue;
        }
        dispatch_sync(dispatch_get_main_queue(), ^{ step(); });
        usleep(120 * 1000);
    }
}

#pragma mark - 悬浮小窗（暂停/继续、＋号码、×）

@interface WXPHPanHandler : NSObject
@property (nonatomic, weak) UIWindow *win;
- (void)handlePan:(UIPanGestureRecognizer *)g;
@end
@implementation WXPHPanHandler
- (void)handlePan:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        UIView *v = g.view;
        CGPoint tr = [g translationInView:v.superview];
        [g setTranslation:CGPointZero inView:v.superview];
        UIWindow *w = self.win ?: (UIWindow *)v.window;
        if (!w) return;
        CGRect f = w.frame;
        f.origin.x += tr.x;
        f.origin.y += tr.y;
        CGRect sb = UIScreen.mainScreen.bounds;
        CGFloat minY = 44;
        f.origin.x = MAX(0, MIN(f.origin.x, sb.size.width - f.size.width));
        f.origin.y = MAX(minY, MIN(f.origin.y, sb.size.height - f.size.height - 20));
        w.frame = f;
    }
}
@end
static WXPHPanHandler *gPanHandler = nil;

static void showAddNumberAlert(void) {
    if (!gPanelVC) return;
    // 运行中打开添加框：自动临时暂停，添加完/取消后自动继续（同安卓悬浮窗行为）
    BOOL autoPaused = [readControl() isEqualToString:@"run"];
    if (autoPaused) writeControl(@"pause");
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"添加手机号" message:@"一行一个（支持粘贴，重复的自动去掉）" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.placeholder = @"手机号";
        t.keyboardType = UIKeyboardTypePhonePad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (autoPaused) writeControl(@"run");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *txt = ac.textFields.firstObject.text ?: @"";
        NSDictionary *res = wxphParsePhones(txt);
        NSArray *phones = res[@"phones"];
        if (!phones.count) {
            mark(@"panel add: 没有识别到有效手机号");
            if (autoPaused) writeControl(@"run");
            return;
        }
        NSMutableArray *cur = [loadNumbers() mutableCopy];
        NSMutableDictionary *meta = loadMeta();
        NSUInteger added = 0, existing = 0;
        long long now = nowMs();
        for (NSString *p in phones) {
            if ([cur containsObject:p]) {
                NSMutableDictionary *d = meta[p];
                if (d && [d[@"state"] isEqualToString:@"expired"]) {
                    d[@"state"] = @"pending"; d[@"created"] = @(now); d[@"note"] = @"";
                    d[@"rpass"] = @(0); d[@"rtotal"] = @(0); d[@"rday"] = @(0);
                    added++;
                } else {
                    existing++;
                }
            } else {
                [cur addObject:p];
                meta[p] = [@{@"state":@"pending", @"note":@"", @"created":@(now), @"rpass":@(0), @"rtotal":@(0), @"rday":@(0)} mutableCopy];
                added++;
            }
        }
        NSMutableString *out = [NSMutableString string];
        for (NSString *p in cur) [out appendFormat:@"%@\n", p];
        writeText(bp(@"numbers.txt"), out);
        saveMeta(meta);
        NSUInteger deduped = [res[@"dupes"] unsignedIntegerValue] + existing;
        mark([NSString stringWithFormat:@"添加手机号: 去重 %lu  添加 %lu  无效 %@", (unsigned long)deduped, (unsigned long)added, res[@"invalid"]]);
        if (autoPaused) writeControl(@"run");
    }]];
    [gPanelVC presentViewController:ac animated:YES completion:nil];
}

static void collapseToBubble(void) {
    if (!gPanel) return;
    gCollapsed = YES;
    CGRect sb = UIScreen.mainScreen.bounds;
    CGRect f = gPanel.frame;
    f.size = CGSizeMake(54, 54);
    f.origin.x = MAX(0, MIN(f.origin.x, sb.size.width - 54));
    f.origin.y = MAX(44, MIN(f.origin.y, sb.size.height - 54 - 20));
    gPanel.frame = f;
    gPanel.layer.cornerRadius = 27;
    gPanelBody.hidden = YES;
    gBubbleBtn.hidden = NO;
}

static void expandFromBubble(void) {
    if (!gPanel) return;
    gCollapsed = NO;
    CGRect sb = UIScreen.mainScreen.bounds;
    CGRect f = gPanel.frame;
    f.size = CGSizeMake(224, 104);
    f.origin.x = MAX(0, MIN(f.origin.x, sb.size.width - 224));
    f.origin.y = MAX(44, MIN(f.origin.y, sb.size.height - 104 - 20));
    gPanel.frame = f;
    gPanel.layer.cornerRadius = 10;
    gPanelBody.hidden = NO;
    gBubbleBtn.hidden = YES;
}

static void showPanel(void) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)s;
            break;
        }
    }
    if (!scene) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ showPanel(); });
        return;
    }
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.frame = CGRectMake(10, 120, 224, 104);
    w.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.82];
    w.windowLevel = UIWindowLevelAlert + 20;
    w.layer.cornerRadius = 10;
    w.layer.masksToBounds = YES;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = [UIColor clearColor];
    w.rootViewController = vc;
    gPanelVC = vc;

    // 拖动：整块浮窗都可以拖（限制在屏幕内）
    if (!gPanHandler) gPanHandler = [WXPHPanHandler new];
    gPanHandler.win = w;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:gPanHandler action:@selector(handlePan:)];
    pan.cancelsTouchesInView = NO;
    [vc.view addGestureRecognizer:pan];

    gPanelBody = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 224, 104)];
    gPanelBody.backgroundColor = [UIColor clearColor];
    [vc.view addSubview:gPanelBody];

    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(8, 4, 176, 46)];
    lab.numberOfLines = 2;
    lab.font = [UIFont systemFontOfSize:11];
    lab.textColor = [UIColor whiteColor];
    lab.text = @"已停止";
    [gPanelBody addSubview:lab];
    gStatusLabel = lab;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(6, 54, 103, 44);
    btn.titleLabel.font = [UIFont systemFontOfSize:14];
    [btn setTitle:@"开始" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor colorWithRed:0.3 green:0.95 blue:0.5 alpha:1] forState:UIControlStateNormal];
    [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        NSString *ctl = readControl();
        if ([ctl isEqualToString:@"run"]) writeControl(@"pause");
        else writeControl(@"run");
    }] forControlEvents:UIControlEventTouchUpInside];
    gToggleBtn = btn;
    [gPanelBody addSubview:btn];

    UIButton *btnAdd = [UIButton buttonWithType:UIButtonTypeSystem];
    btnAdd.frame = CGRectMake(115, 54, 103, 44);
    btnAdd.titleLabel.font = [UIFont systemFontOfSize:14];
    [btnAdd setTitle:@"添加" forState:UIControlStateNormal];
    [btnAdd setTitleColor:[UIColor colorWithRed:0.4 green:0.8 blue:1.0 alpha:1] forState:UIControlStateNormal];
    [btnAdd addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { showAddNumberAlert(); }] forControlEvents:UIControlEventTouchUpInside];
    [gPanelBody addSubview:btnAdd];

    UIButton *btnHide = [UIButton buttonWithType:UIButtonTypeSystem];
    btnHide.frame = CGRectMake(224 - 30, 2, 28, 28);
    btnHide.titleLabel.font = [UIFont systemFontOfSize:17];
    [btnHide setTitle:@"×" forState:UIControlStateNormal];
    [btnHide setTitleColor:[UIColor colorWithWhite:0.75 alpha:1.0] forState:UIControlStateNormal];
    [btnHide addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { collapseToBubble(); }] forControlEvents:UIControlEventTouchUpInside];
    [gPanelBody addSubview:btnHide];

    // 悬浮球：× 收起来后变成球，点球再展开（同安卓）
    gBubbleBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    gBubbleBtn.frame = CGRectMake(0, 0, 54, 54);
    gBubbleBtn.layer.cornerRadius = 27;
    gBubbleBtn.layer.masksToBounds = YES;
    gBubbleBtn.backgroundColor = [UIColor clearColor];
    [gBubbleBtn setTitle:@"助手" forState:UIControlStateNormal];
    [gBubbleBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    gBubbleBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    gBubbleBtn.hidden = YES;
    [gBubbleBtn addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { expandFromBubble(); }] forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:gBubbleBtn];

    w.hidden = NO;
    [w makeKeyAndVisible];
    gPanel = w;
    mark(@"panel shown");
}

#pragma mark - 注入到所有 frame（含跨域 captcha iframe）的「我不会」点击脚本

@interface WXPHMsgHandler : NSObject <WKScriptMessageHandler>
@end
@implementation WXPHMsgHandler
- (void)userContentController:(WKUserContentController *)ucc didReceiveScriptMessage:(WKScriptMessage *)m {
    if (![m.name isEqualToString:@"wxph"]) return;
    NSString *b = [m.body isKindOfClass:NSString.class] ? (NSString *)m.body : nil;
    if (b.length) mark([NSString stringWithFormat:@"F: %@", b]);
}
@end
static WXPHMsgHandler *gMsgHandler = nil;

static NSString *wxphFrameJS(void) {
    return @"(function(){"
        @"if(window.__wxph)return;window.__wxph=1;"
        @"function norm(s){s=s||'';var r='';for(var i=0;i<s.length;i++){var c=s.charCodeAt(i);if(c>32&&c!==160&&c!==8203)r+=s[i];}return r;}"
        @"function post(m){try{window.webkit.messageHandlers.wxph.postMessage(m);}catch(e){}}"
        @"function vis(el){try{var r=el.getBoundingClientRect();if(r.width<2||r.height<2)return false;var st=getComputedStyle(el);if(!st)return true;if(st.display==='none'||st.visibility==='hidden'||st.opacity==='0')return false;return true;}catch(e){return true;}}"
        @"var href='';try{href=location.href||'';}catch(e){}"
        @"post('loaded '+href.slice(0,120));"
        @"var sent=0;"
        @"function findHit(){"
          @"try{var a=document.getElementById('accessibilityText');if(a&&vis(a)){var p=null;try{p=a.closest?a.closest('.accessibilityButton'):null;}catch(e){}return vis(p||a)?(p||a):null;}}catch(e){}"
          @"var all=document.querySelectorAll('*');"
          @"for(var i=0;i<all.length;i++){var el=all[i];var t=norm(el.textContent);"
            @"if(t==='我不会'){var ch=false;for(var j=0;j<el.children.length;j++){if(norm(el.children[j].textContent)==='我不会'){ch=true;break;}}"
            @"if(!ch && vis(el))return el;}}return null;}"
        @"var tm=setInterval(function(){try{"
          @"if(!sent){sent=1;var bt='';try{bt=norm(document.body?document.body.textContent:'');}catch(e){}post('body '+bt.slice(0,120));}"
          @"var hit=findHit();"
          @"if(hit){clearInterval(tm);"
            @"var rc=hit.getBoundingClientRect();var cx=rc.left+rc.width/2,cy=rc.top+rc.height/2;"
            @"try{hit.click();}catch(e){}"
            @"post('clicked '+(hit.id||hit.tagName)+' '+(typeof hit.className==='string'?hit.className:'')+' '+href.slice(0,60));"
          @"}"
        @"}catch(e){if(!sent){sent=1;post('err '+e);}}},400);"
        @"})()";
}

%hook WKWebView
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    if (configuration) {
        WKUserContentController *ucc = configuration.userContentController;
        if (ucc) {
            if (!gMsgHandler) gMsgHandler = [WXPHMsgHandler new];
            [ucc removeScriptMessageHandlerForName:@"wxph"];
            [ucc addScriptMessageHandler:gMsgHandler name:@"wxph"];
            WKUserScript *us = [[WKUserScript alloc] initWithSource:wxphFrameJS() injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:NO];
            [ucc addUserScript:us];
            mark(@"user script added");
        } else {
            mark(@"ucc nil");
        }
    }
    self = %orig;
    if (self && gWebViews) [gWebViews addObject:self];
    return self;
}
%end

%ctor {
    gWebViews = [NSHashTable weakObjectsHashTable];
    mark(@"tweak v20 loaded (ctor)");
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kBase withIntermediateDirectories:YES attributes:nil error:nil];
    if (![fm fileExistsAtPath:bp(@"control")]) writeText(bp(@"control"), @"stop");
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            showPanel();
            if (!gThreadStarted) {
                gThreadStarted = YES;
                gNumbers = loadNumbers();
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ loopThread(); });
            }
        });
    });
}
