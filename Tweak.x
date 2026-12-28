#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSString *const kNumbersPath = @"/var/mobile/Library/WeChatHelper/numbers.txt";


static void mark(NSString *msg) {
    NSString *path = @"/var/jb/var/mobile/Library/WeChatHelper/tweak.log";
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

static BOOL gRunning = NO;
static NSArray<NSString *> *gNumbers = nil;
static NSUInteger gIndex = 0;
static UILabel *gStatusLabel = nil;
static UIButton *gToggleBtn = nil;
static UIWindow *gPanel = nil;
static BOOL gThreadStarted = NO;
static NSHashTable *gWebViews = nil;
static volatile int gJsBusy = 0;
static double gJsLastStart = 0;
static double gLastJsClick = 0;
static double gLastJsLog = 0;
static double gTapT = 0;
static NSString *gLastJsDiag = nil;
static NSString *gTapName = nil;

static BOOL tapGuard(NSString *name) {
    double t = [NSDate date].timeIntervalSince1970;
    if ([gTapName isEqualToString:name] && t - gTapT < 2.5) return NO;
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
        if (!t.length || t.length > 30) continue;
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


#pragma mark - 读号码文件

static void loadNumbers(void) {
    // 无根越狱（palera1n rootless）在 /var/jb 下；有根越狱在 /var/mobile 下 —— 两个都试
    NSString *txt = [NSString stringWithContentsOfFile:@"/var/jb/var/mobile/Library/WeChatHelper/numbers.txt" encoding:NSUTF8StringEncoding error:nil];
    if (!txt.length) txt = [NSString stringWithContentsOfFile:kNumbersPath encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *t = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length == 0 || [t hasPrefix:@"#"]) continue;
        [arr addObject:t];
    }
    gNumbers = arr;
    if (gNumbers.count && gIndex >= gNumbers.count) gIndex = 0;
}

static void setStatus(NSString *s) {
    dispatch_async(dispatch_get_main_queue(), ^{ if (gStatusLabel) gStatusLabel.text = s; });
}

#pragma mark - 主流程（一次判断）

static void step(void) {
    if (!gNumbers.count) {
        loadNumbers();
        if (!gNumbers.count) { setStatus(@"没号码: 放 numbers.txt"); return; }
    }
    NSArray<UIView *> *views = allViews();
    NSArray *els = webA11yElements();
    {
        NSMutableArray *ls = [NSMutableArray array];
        for (UIView *v in views) { NSString *t = textOf(v); if ([t isKindOfClass:NSString.class] && t.length && t.length < 40 && ![ls containsObject:t]) [ls addObject:t]; }
        NSUInteger cap = MIN(ls.count, 25);
        mark([NSString stringWithFormat:@"views=%lu els=%lu vtexts=%lu: %@", (unsigned long)views.count, (unsigned long)els.count, (unsigned long)ls.count, [[ls subarrayWithRange:NSMakeRange(0, cap)] componentsJoinedByString:@"|"]]);
    }
    // WebView（滑块页/安全验证页等）里的内容不在 UIView 树里 → 从无障碍元素里找、直接激活
    {
        id el = findElByWords(els, @[@"操作频繁", @"操作频率过快", @"稍后重试", @"稍后再试", @"过于频繁"]);
        if (el) {
            id b = findElByWords(els, @[@"确定", @"我知道了", @"取消", @"关闭"]);
            if (b) activateEl(b);
            mark(@"els 操作频繁 -> next");
            gIndex++;
            return;
        }
        if (findElByWords(els, @[@"确认手机号码", @"将发送验证码", @"发送验证码短信"])) {
            id b = findElByWords(els, @[@"取消"]);
            if (b) { activateEl(b); mark(@"els confirm -> cancel"); }
            return;
        }
        el = findElByWords(els, @[@"我不会"]);
        if (el) { activateEl(el); mark(@"els tap 我不会"); usleep(800000); return; }
        el = findElByWords(els, @[@"用短信验证码登录", @"短信验证码登录"]);
        if (el) { activateEl(el); mark(@"els tap 用短信验证码登录"); usleep(900000); return; }
        el = findElByWords(els, @[@"获取验证码", @"获取短信验证码"]);
        if (el) { activateEl(el); mark(@"els tap 获取验证码"); usleep(800000); return; }
    }
    NSUInteger n = gIndex % gNumbers.count;
    NSString *num = gNumbers[n];
    setStatus([NSString stringWithFormat:@"运行中 %lu/%lu  %@", (unsigned long)(n + 1), (unsigned long)gNumbers.count, num]);

    // 网页（WKWebView）里的按钮读不到无障碍元素时，直接用 JS 在页面里找并点「我不会」
    {
        WKWebView *wv = nil;
        for (id o in gWebViews.allObjects) {
            if ([o isKindOfClass:WKWebView.class] && [(WKWebView *)o window]) { wv = (WKWebView *)o; break; }
        }
        if (wv) {
            double now = [NSDate date].timeIntervalSince1970;
            if (gJsBusy && now - gJsLastStart > 4.0) gJsBusy = 0; // JS 调用超时复位
            if (!gJsBusy && now - gLastJsClick > 1.5) {
                gJsBusy = 1;
                gJsLastStart = now;
                NSString *js = @"(function(){"
                    @"function norm(s){return (s||'').replace(/[\\s\\u00a0\\u200b]+/g,'');}"
                    @"function deepFind(doc,needle){"
                      @"var best=null;var els=doc.querySelectorAll('*');"
                      @"for(var i=0;i<els.length;i++){var el=els[i];var t=norm(el.textContent);"
                        @"if(t.indexOf(needle)>=0){var ch=false;for(var j=0;j<el.children.length;j++){if(norm(el.children[j].textContent).indexOf(needle)>=0){ch=true;break;}}"
                        @"if(!ch)return el; if(!best)best=el;}}"
                      @"return best;}"
                    @"function clickEl(el){var r='';try{el.scrollIntoView({block:'center'});}catch(e){}"
                      @"var rc=el.getBoundingClientRect();var cx=rc.left+rc.width/2,cy=rc.top+rc.height/2;"
                      @"try{el.click();r+='c';}catch(e){}"
                      @"try{['mousedown','mouseup','click'].forEach(function(tp){el.dispatchEvent(new MouseEvent(tp,{bubbles:true,cancelable:true,view:window,clientX:cx,clientY:cy}));});r+='m';}catch(e){}"
                      @"try{if(typeof Touch==='function'){var t=new Touch({identifier:Date.now(),target:el,clientX:cx,clientY:cy,pageX:cx,pageY:cy,screenX:cx,screenY:cy});"
                        @"el.dispatchEvent(new TouchEvent('touchstart',{bubbles:true,cancelable:true,touches:[t],targetTouches:[t],changedTouches:[t]}));"
                        @"el.dispatchEvent(new TouchEvent('touchend',{bubbles:true,cancelable:true,touches:[],targetTouches:[],changedTouches:[t]}));r+='t';}}catch(e){}"
                      @"return r||'x';}"
                    @"var nd='我不会';var f=null,where='';"
                    @"try{f=deepFind(document,nd);if(f)where='doc';}catch(e){}"
                    @"if(!f){try{var fr=window.frames;for(var i=0;i<fr.length;i++){try{var d=fr[i].document;if(d){var ff=deepFind(d,nd);if(ff){f=ff;where='frame'+i+' '+(fr[i].location.href||'');}}}catch(e){}}}catch(e){}}"
                    @"if(f){var how=clickEl(f);var tg=(f.tagName||'')+'.'+(typeof f.className==='string'?f.className:'');return 'OK '+where+' '+tg.slice(0,40)+' how='+how+' txt='+norm(f.textContent).slice(0,30);}"
                    @"var ifr=[];try{var fe=document.querySelectorAll('iframe,frame');for(var i=0;i<fe.length;i++){ifr.push((fe[i].getAttribute('src')||fe[i].name||'?').slice(0,160));}}catch(e){}"
                    @"var html='';try{html=document.documentElement?document.documentElement.outerHTML:'';}catch(e){}"
                    @"var hit=html.indexOf(nd);var i1=html.indexOf('iframe');var snip=i1>=0?norm(html.slice(i1,i1+200)):'';"
                    @"var bt='';try{bt=norm(document.body?document.body.textContent:'').slice(0,160);}catch(e){}"
                    @"var fb='';try{if(window.frames.length){fb=norm(window.frames[0].document.body?window.frames[0].document.body.textContent:'').slice(0,120);}}catch(e){fb='xorigin';}"
                    @"return 'NF ifr='+ifr.join(',')+' hit='+hit+' hlen='+html.length+' fb='+fb+' is='+snip+' wxp='+(window.__wxph?1:0)+' mh='+((window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.wxph)?1:0)+' body='+bt;"
                    @"})()";
                [wv evaluateJavaScript:js completionHandler:^(id r, NSError *e) {
                    gJsBusy = 0;
                    NSString *rs = [r isKindOfClass:NSString.class] ? (NSString *)r : (e ? [NSString stringWithFormat:@"ERR %@", e.localizedDescription] : @"nil");
                    double t = [NSDate date].timeIntervalSince1970;
                    if ([rs hasPrefix:@"OK"]) {
                        gLastJsClick = t;
                        mark([NSString stringWithFormat:@"js click 我不会: %@", rs]);
                    } else if (rs.length > 2) {
                        if (!gLastJsDiag || ![gLastJsDiag isEqualToString:rs] || t - gLastJsLog > 3.0) {
                            gLastJsDiag = [rs copy];
                            gLastJsLog = t;
                            mark([NSString stringWithFormat:@"js diag: %@", rs]);
                        }
                    }
                }];
            }
            return; // 网页在的时候只用 JS，不再用原生点击（防止重复点获取验证码、叠多个滑块）
        }
    }

    // 1) 操作频繁 → 点 确定/我知道了/取消 关掉 → 换下一个号
    if (anyText(views, @[@"操作频繁", @"操作频率过快", @"稍后重试", @"稍后再试", @"过于频繁"])) {
        UIView *b = findByWords(views, @[@"确定", @"我知道了", @"取消", @"关闭"], YES);
        if (b) { tapView(b); usleep(300000); }
        gIndex++;
        return;
    }
    // 2) 确认手机号码 / 将发送验证码 → 点 取消（这一遍结束，同一个号继续下一遍）
    if (anyText(views, @[@"确认手机号码", @"将发送验证码", @"发送验证码短信"])) {
        UIView *b = findByWords(views, @[@"取消"], YES);
        if (b) { tapView(b); usleep(250000); }
        return;
    }
    // 3) 我不会（滑块页）
    if (anyText(views, @[@"我不会"])) {
        UIView *b = findByWords(views, @[@"我不会"], NO);
        if (b) tapView(b);
        usleep(800000);
        return;
    }
    // 4) 先找手机号输入框，没填/填的不是这个号就填号
    UITextField *tf = phoneField(views);
    if (tf) {
        NSString *tfText = tf.text ?: @"";
        NSString *digits = [[tfText componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
        if (![digits isEqualToString:num]) {
            tf.text = num;
            [tf sendActionsForControlEvents:UIControlEventEditingChanged];
            mark(@"filled phone field");
            usleep(400000);
            return;
        }
    }
    // 5) 先点「用短信验证码登录」（密码登录页面上就有「获取验证码」，不先切过去会点错）
    UIView *sms = findByWords(views, @[@"用短信验证码登录", @"短信验证码登录"], NO);
    if (sms) { if (tapGuard(@"sms")) { tapView(sms); mark(@"tap 用短信验证码登录"); } usleep(900000); return; }
    // 6) 再点「获取验证码」（同一个按钮 2.5s 内不重复点，避免连点）
    UIView *getCode = findByWords(views, @[@"获取验证码", @"获取短信验证码"], NO);
    if (getCode) { if (tapGuard(@"code")) { tapView(getCode); mark(@"tap 获取验证码"); } usleep(800000); return; }
    UIView *agree = findByWords(views, @[@"同意并继续"], NO);
    if (agree) { tapView(agree); usleep(700000); return; }
    UIView *next = findByWords(views, @[@"下一步"], YES);
    if (next) { tapView(next); usleep(700000); return; }
    // 7) 欢迎页：登录
    if (anyText(views, @[@"注册"]) && findByWords(views, @[@"登录"], YES)) {
        tapView(findByWords(views, @[@"登录"], YES));
        usleep(700000);
        return;
    }
    // 其它（倒计时/加载）：等下一拍
}

static void loopThread(void) {
    while (1) {
        if (!gRunning) { usleep(300 * 1000); continue; }
        dispatch_sync(dispatch_get_main_queue(), ^{ step(); });
        usleep(350 * 1000);
    }
}

#pragma mark - 悬浮小窗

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
    w.frame = CGRectMake(10, 120, 210, 84);
    w.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.82];
    w.windowLevel = UIWindowLevelAlert + 20;
    w.layer.cornerRadius = 10;
    w.layer.masksToBounds = YES;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = [UIColor clearColor];
    w.rootViewController = vc;

    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(8, 4, 194, 42)];
    lab.numberOfLines = 2;
    lab.font = [UIFont systemFontOfSize:11];
    lab.textColor = [UIColor whiteColor];
    lab.text = @"未运行";
    [vc.view addSubview:lab];
    gStatusLabel = lab;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(8, 48, 194, 30);
    btn.titleLabel.font = [UIFont systemFontOfSize:14];
    [btn setTitle:@"启动" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor colorWithRed:0.3 green:0.95 blue:0.5 alpha:1] forState:UIControlStateNormal];
    __weak UIButton *wb = btn;
    [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        gRunning = !gRunning;
        if (gRunning) loadNumbers();
        [wb setTitle:(gRunning ? @"停止" : @"启动") forState:UIControlStateNormal];
        setStatus(gRunning ? @"运行中" : @"已停止");
    }] forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:btn];
    gToggleBtn = btn;

    w.hidden = NO;
    [w makeKeyAndVisible];
    gPanel = w;
    mark(@"panel shown");
}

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
        @"function norm(s){return (s||'').replace(/[\\s\\u00a0\\u200b]+/g,'');}"
        @"function post(m){try{window.webkit.messageHandlers.wxph.postMessage(m);}catch(e){}}"
        @"var href='';try{href=location.href||'';}catch(e){}"
        @"post('loaded '+href.slice(0,120));"
        @"var sent=0,last=0;"
        @"setInterval(function(){try{"
          @"if(!sent){sent=1;var bt='';try{bt=norm(document.body?document.body.textContent:'');}catch(e){}post('body '+bt.slice(0,120));}"
          @"var all=document.querySelectorAll('*');var hit=null;"
          @"for(var i=0;i<all.length;i++){var el=all[i];var t=norm(el.textContent);"
            @"if(t==='我不会'){var ch=false;for(var j=0;j<el.children.length;j++){if(norm(el.children[j].textContent)==='我不会'){ch=true;break;}}"
            @"if(!ch){hit=el;break;}}}"
          @"if(hit){var now=Date.now();if(now-last>1500){last=now;try{hit.click();}catch(e){}"
            @"post('clicked '+hit.tagName+' '+(typeof hit.className==='string'?hit.className:'')+' '+href.slice(0,60));}}}"
        @"}catch(e){if(!sent){sent=1;post('err '+e);}}},400);"
        @"})()";
}


%ctor {
    gWebViews = [NSHashTable weakObjectsHashTable];
    mark(@"tweak v15 loaded (ctor)");
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            showPanel();
            if (!gThreadStarted) {
                gThreadStarted = YES;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ loopThread(); });
            }
            // 自动开始：手机上有 autostart 文件时不用点「启动」
            NSString *asf = @"/var/jb/var/mobile/Library/WeChatHelper/autostart";
            if ([[NSFileManager defaultManager] fileExistsAtPath:asf] && !gRunning) {
                gRunning = YES;
                loadNumbers();
                if (gToggleBtn) [gToggleBtn setTitle:@"停止" forState:UIControlStateNormal];
                setStatus(@"自动运行中");
                mark(@"autostart on");
            }
        });
    });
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
