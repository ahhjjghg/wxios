#import "ConsoleViewController.h"
#include "../PhoneUtil.h"

static NSString *const kBaseDir = @"/var/jb/var/mobile/Library/WeChatHelper";
static NSString *BP(NSString *n) { return [kBaseDir stringByAppendingPathComponent:n]; }

static NSString *readText(NSString *p) {
    return [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil] ?: @"";
}
static void ensureDir(void) {
    [[NSFileManager defaultManager] createDirectoryAtPath:kBaseDir withIntermediateDirectories:YES attributes:nil error:nil];
}
static void writeText(NSString *p, NSString *t) {
    ensureDir();
    [t writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static NSString *trimWS(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static long long nowMs(void) { return (long long)([NSDate date].timeIntervalSince1970 * 1000.0); }
static long long dayKeyNow(void) {
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    return (long long)(([NSDate date].timeIntervalSince1970 + tz.secondsFromGMT) / 86400.0);
}
static void appLog(NSString *msg) {
    ensureDir();
    NSString *path = BP(@"tweak.log");
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
    }
    NSString *line = [NSString stringWithFormat:@"%@ APP: %@\n", [NSDate date], msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static UIButton *makeBtn(NSString *title, CGFloat fontSize) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.titleLabel.font = [UIFont systemFontOfSize:fontSize];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.7;
    b.layer.borderColor = [UIColor systemBlueColor].CGColor;
    b.layer.borderWidth = 0.8;
    b.layer.cornerRadius = 6;
    [b setTitle:title forState:UIControlStateNormal];
    return b;
}

#pragma mark - 号码行

@interface PhoneCell : UITableViewCell
@property (nonatomic, strong) UILabel *lblPhone;
@property (nonatomic, strong) UILabel *lblState;
@property (nonatomic, copy) NSString *phone;
@end

@implementation PhoneCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _lblPhone = [UILabel new];
        _lblPhone.font = [UIFont boldSystemFontOfSize:17];
        [self.contentView addSubview:_lblPhone];
        _lblState = [UILabel new];
        _lblState.font = [UIFont systemFontOfSize:12];
        _lblState.textColor = [UIColor darkGrayColor];
        [self.contentView addSubview:_lblState];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat tw = w - 28;
    self.lblPhone.frame = CGRectMake(14, 10, tw, 24);
    self.lblState.frame = CGRectMake(14, 36, tw, 16);
}
@end

#pragma mark - 通用多行号码输入（添加 / 批量删除共用）

@interface NumbersInputVC : UIViewController
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) NSString *hintText;
@property (nonatomic, copy) NSString *submitTitle;
@property (nonatomic, copy) void (^onSubmit)(NSString *text);
@property (nonatomic, copy) void (^onCancel)(void);
@property (nonatomic, strong) UITextView *tv;
@property (nonatomic, strong) UIButton *btnSubmit;
@property (nonatomic, strong) UIButton *btnCancel;
@end

@implementation NumbersInputVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, w, 26)];
    title.text = self.titleText ?: @"";
    title.font = [UIFont boldSystemFontOfSize:18];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];
    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(8, 54, w - 16, 18)];
    hint.text = self.hintText ?: @"";
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = [UIColor grayColor];
    hint.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:hint];
    self.tv = [[UITextView alloc] initWithFrame:CGRectMake(8, 78, w - 16, h - 78 - 130)];
    self.tv.font = [UIFont systemFontOfSize:15];
    self.tv.keyboardType = UIKeyboardTypePhonePad;
    self.tv.layer.borderColor = [UIColor lightGrayColor].CGColor;
    self.tv.layer.borderWidth = 0.5;
    self.tv.layer.cornerRadius = 4;
    [self.view addSubview:self.tv];
    // 键盘上方工具栏「完成」按钮（数字键盘没有回车键，用它收键盘）
    UIToolbar *tb = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, w, 44)];
    tb.items = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
        [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:self action:@selector(dismissKeyboard)]
    ];
    self.tv.inputAccessoryView = tb;
    // 点空白处也能收键盘
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboard)];
    tap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:tap];
    UIButton *bAdd = makeBtn(self.submitTitle ?: @"确定", 15);
    bAdd.frame = CGRectMake(8, h - 60, (w - 24) / 2, 44);
    [bAdd addTarget:self action:@selector(tapAdd) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:bAdd];
    UIButton *bCancel = makeBtn(@"取消", 15);
    bCancel.frame = CGRectMake(16 + (w - 24) / 2, h - 60, (w - 24) / 2, 44);
    [bCancel addTarget:self action:@selector(tapCancel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:bCancel];
    self.btnSubmit = bAdd;
    self.btnCancel = bCancel;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbShow:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbHide:) name:UIKeyboardWillHideNotification object:nil];
}
- (void)dismissKeyboard { [self.view endEditing:YES]; }
- (void)kbShow:(NSNotification *)n {
    CGRect kb = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat kbH = kb.size.height;
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    // 键盘上面还有 44 的工具栏，按钮放在工具栏上方
    CGFloat btnY = h - kbH - 44 - 8 - 44;
    if (btnY < 100) btnY = 100;
    self.btnSubmit.frame = CGRectMake(8, btnY, (w - 24) / 2, 44);
    self.btnCancel.frame = CGRectMake(16 + (w - 24) / 2, btnY, (w - 24) / 2, 44);
    self.tv.frame = CGRectMake(8, 78, w - 16, MAX(60, btnY - 78 - 8));
}
- (void)kbHide:(NSNotification *)n {
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    self.btnSubmit.frame = CGRectMake(8, h - 60, (w - 24) / 2, 44);
    self.btnCancel.frame = CGRectMake(16 + (w - 24) / 2, h - 60, (w - 24) / 2, 44);
    self.tv.frame = CGRectMake(8, 78, w - 16, h - 78 - 130);
}
- (void)tapAdd {
    NSString *text = self.tv.text ?: @"";
    void (^cb)(NSString *) = self.onSubmit;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(text); }];
}
- (void)tapCancel {
    void (^cb)(void) = self.onCancel;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(); }];
}
@end

#pragma mark - 设置 / 日志

@interface LogVC : UIViewController
@property (nonatomic, strong) UITextView *tv;
@end

@implementation LogVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, w, 26)];
    title.text = @"设置 / 日志";
    title.font = [UIFont boldSystemFontOfSize:18];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];
    self.tv = [[UITextView alloc] initWithFrame:CGRectMake(8, 58, w - 16, h - 58 - 190)];
    self.tv.editable = NO;
    self.tv.font = [UIFont systemFontOfSize:11];
    self.tv.layer.borderColor = [UIColor lightGrayColor].CGColor;
    self.tv.layer.borderWidth = 0.5;
    [self.view addSubview:self.tv];
    NSArray *titles = @[@"刷新日志", @"清空全部号码", @"关闭"];
    CGFloat bw = (w - 16 - 12) / 3.0;
    for (int i = 0; i < titles.count; i++) {
        UIButton *b = makeBtn(titles[i], 13);
        b.frame = CGRectMake(8 + i * (bw + 6), h - 160, bw, 42);
        b.tag = i;
        [b addTarget:self action:@selector(tapBtn:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(8, h - 112, w - 16, 80)];
    tip.numberOfLines = 5;
    tip.font = [UIFont systemFontOfSize:11];
    tip.textColor = [UIColor grayColor];
    tip.text = @"「开始」后微信界面左上角会出现小浮窗：暂停/继续、添加、×。点 × 会收成「助手」悬浮球，点球可再展开，整块浮窗可拖动。\n号码满 10 天会自动从列表移除，重新添加会重新计时。\n微信崩溃修复弹窗会自动点掉，微信退出后会自动重开。";
    [self.view addSubview:tip];
    [self reloadLog];
}
- (void)reloadLog {
    NSString *log = readText(BP(@"tweak.log"));
    if (log.length > 12000) log = [log substringFromIndex:log.length - 12000];
    self.tv.text = log;
    [self.tv scrollRangeToVisible:NSMakeRange(self.tv.text.length, 0)];
}
- (void)tapBtn:(UIButton *)b {
    if (b.tag == 0) {
        [self reloadLog];
    } else if (b.tag == 1) {
        writeText(BP(@"numbers.txt"), @"");
        writeText(BP(@"statuses.txt"), @"");
        writeText(BP(@"control"), @"stop");
        appLog(@"已清空全部号码");
        [self reloadLog];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}
@end

#pragma mark - 控制台主界面

@interface ConsoleViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UILabel *lblStatus;
@property (nonatomic, strong) UIButton *btnAdd, *btnStart, *btnStop, *btnClearSearch, *btnDelFound, *btnBatchDelete, *btnSettings;
@property (nonatomic, strong) UITextField *etSearch;
@property (nonatomic, strong) UILabel *lblSearchInfo;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, copy) NSArray<NSString *> *numbers;
@property (nonatomic, copy) NSArray<NSString *> *shown;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary *> *meta;
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, copy) NSString *lastSig;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) BOOL autoPausedForModal;
@end

@implementation ConsoleViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.numbers = @[];
    self.shown = @[];
    self.meta = @{};
    self.keyword = @"";

    self.lblStatus = [UILabel new];
    self.lblStatus.numberOfLines = 3;
    self.lblStatus.font = [UIFont systemFontOfSize:15];
    [self.view addSubview:self.lblStatus];

    self.btnAdd = makeBtn(@"添加手机号", 15);
    [self.btnAdd addTarget:self action:@selector(showAddDialog) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnAdd];
    self.btnStart = makeBtn(@"开始", 16);
    [self.btnStart addTarget:self action:@selector(doStart) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnStart];
    self.btnStop = makeBtn(@"停止", 16);
    [self.btnStop addTarget:self action:@selector(doStop) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnStop];

    self.etSearch = [UITextField new];
    self.etSearch.placeholder = @"搜索号码（输入即筛选）";
    self.etSearch.font = [UIFont systemFontOfSize:14];
    self.etSearch.borderStyle = UITextBorderStyleRoundedRect;
    self.etSearch.keyboardType = UIKeyboardTypeNumberPad;
    self.etSearch.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.etSearch.delegate = self;
    [self.etSearch addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    [self.view addSubview:self.etSearch];
    self.btnClearSearch = makeBtn(@"清除", 13);
    [self.btnClearSearch addTarget:self action:@selector(doClearSearch) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnClearSearch];

    self.lblSearchInfo = [UILabel new];
    self.lblSearchInfo.font = [UIFont systemFontOfSize:12];
    self.lblSearchInfo.textColor = [UIColor darkGrayColor];
    [self.view addSubview:self.lblSearchInfo];
    self.btnDelFound = makeBtn(@"删除搜到的", 12);
    [self.btnDelFound setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    self.btnDelFound.layer.borderColor = [UIColor systemRedColor].CGColor;
    [self.btnDelFound addTarget:self action:@selector(confirmDeleteFound) forControlEvents:UIControlEventTouchUpInside];
    self.btnDelFound.hidden = YES;
    [self.view addSubview:self.btnDelFound];

    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 64;
    self.table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.table registerClass:[PhoneCell class] forCellReuseIdentifier:@"cell"];
    [self.view addSubview:self.table];

    self.btnBatchDelete = makeBtn(@"批量删除", 14);
    [self.btnBatchDelete addTarget:self action:@selector(showBatchDelete) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnBatchDelete];
    self.btnSettings = makeBtn(@"设置 / 日志", 14);
    [self.btnSettings addTarget:self action:@selector(showSettings) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnSettings];

    [self refresh];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}

- (void)dealloc { [self.timer invalidate]; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat top = 50;
    if (@available(iOS 11.0, *)) top = self.view.safeAreaInsets.top + 4;
    CGFloat bottom = 0;
    if (@available(iOS 11.0, *)) bottom = self.view.safeAreaInsets.bottom;
    CGFloat y = top;
    self.lblStatus.frame = CGRectMake(12, y, w - 24, 66); y += 72;
    CGFloat gap = 8, bw3 = (w - 24 - 2 * gap) / 3.0;
    self.btnAdd.frame = CGRectMake(12, y, bw3, 48);
    self.btnStart.frame = CGRectMake(12 + bw3 + gap, y, bw3, 48);
    self.btnStop.frame = CGRectMake(12 + 2 * (bw3 + gap), y, bw3, 48); y += 54;
    CGFloat cbw = 52;
    self.etSearch.frame = CGRectMake(12, y, w - 24 - cbw - 6, 36);
    self.btnClearSearch.frame = CGRectMake(w - 12 - cbw, y, cbw, 36); y += 42;
    self.lblSearchInfo.frame = CGRectMake(12, y, w - 24 - 116, 30);
    self.btnDelFound.frame = CGRectMake(w - 12 - 110, y, 110, 30); y += 34;
    CGFloat bottomBarH = 50 + bottom;
    self.table.frame = CGRectMake(0, y, w, h - y - bottomBarH - 6);
    CGFloat btnsW = (w - 24 - 8);
    self.btnBatchDelete.frame = CGRectMake(12, h - bottomBarH + 6, btnsW * 0.42, 42);
    self.btnSettings.frame = CGRectMake(12 + btnsW * 0.42 + 8, h - bottomBarH + 6, btnsW * 0.58, 42);
}

#pragma mark 数据

- (NSArray<NSString *> *)loadNumbers {
    NSString *txt = readText(BP(@"numbers.txt"));
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *t = trimWS(line);
        if (!t.length || [t hasPrefix:@"#"]) continue;
        NSString *n = wxphNormalizePhone(t) ?: t;
        if (![arr containsObject:n]) [arr addObject:n];
    }
    return arr;
}
- (void)saveNumbers:(NSArray<NSString *> *)nums {
    NSMutableString *out = [NSMutableString string];
    for (NSString *p in nums) [out appendFormat:@"%@\n", p];
    writeText(BP(@"numbers.txt"), out);
}
// statuses.txt: phone|state|note|createdAtMs|ratePasses|rateTotalMs|rateDay
- (NSDictionary<NSString *, NSDictionary *> *)loadMeta {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSString *txt = readText(BP(@"statuses.txt"));
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray *p = [line componentsSeparatedByString:@"|"];
        if (p.count < 2) continue;
        NSString *ph = trimWS(p[0]);
        if (!ph.length) continue;
        m[ph] = @{@"state": trimWS(p[1]),
                  @"note": p.count > 2 ? p[2] : @"",
                  @"created": @(p.count > 3 ? [trimWS(p[3]) longLongValue] : 0),
                  @"rpass": @(p.count > 4 ? [trimWS(p[4]) intValue] : 0),
                  @"rtotal": @(p.count > 5 ? [trimWS(p[5]) longLongValue] : 0),
                  @"rday": @(p.count > 6 ? [trimWS(p[6]) longLongValue] : 0)};
    }
    return m;
}
- (void)saveMeta:(NSDictionary<NSString *, NSDictionary *> *)m numbers:(NSArray<NSString *> *)nums {
    NSMutableString *out = [NSMutableString string];
    for (NSString *ph in nums) {
        NSDictionary *d = m[ph];
        if (!d) continue;
        [out appendFormat:@"%@|%@|%@|%lld|%d|%lld|%lld\n", ph, d[@"state"] ?: @"pending", d[@"note"] ?: @"",
         [d[@"created"] longLongValue], [d[@"rpass"] intValue], [d[@"rtotal"] longLongValue], [d[@"rday"] longLongValue]];
    }
    writeText(BP(@"statuses.txt"), out);
}
- (NSDictionary<NSString *, NSString *> *)statusKV {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *kv in [readText(BP(@"status.txt")) componentsSeparatedByString:@"|"]) {
        NSRange r = [kv rangeOfString:@"="];
        if (r.location != NSNotFound) d[[kv substringToIndex:r.location]] = [kv substringFromIndex:r.location + 1];
    }
    return d;
}

#pragma mark 刷新界面

- (void)refresh {
    NSArray<NSString *> *nums0 = [self loadNumbers];
    NSDictionary<NSString *, NSDictionary *> *meta0 = [self loadMeta];
    long long now0 = nowMs();
    NSMutableArray *alive = [NSMutableArray array];
    NSUInteger pruned = 0;
    for (NSString *p in nums0) {
        long long created = [meta0[p][@"created"] longLongValue];
        if (created > 0 && now0 - created > 10LL * 86400000LL) { pruned++; continue; }
        [alive addObject:p];
    }
    if (pruned > 0) {
        [self saveNumbers:alive];
        [self saveMeta:meta0 numbers:alive];
        appLog([NSString stringWithFormat:@"已满 10 天：从列表移除 %lu 个号码", (unsigned long)pruned]);
    }
    self.numbers = [self loadNumbers];
    self.meta = [self loadMeta];
    NSMutableArray *sh = [NSMutableArray array];
    for (NSString *p in self.numbers) {
        if (!self.keyword.length || [p containsString:self.keyword]) [sh addObject:p];
    }
    self.shown = sh;

    NSDictionary<NSString *, NSString *> *st = [self statusKV];
    BOOL running = [st[@"running"] isEqualToString:@"1"];
    BOOL paused = [st[@"paused"] isEqualToString:@"1"];
    NSString *cur = st[@"current"] ?: @"";
    long long now = nowMs();
    NSUInteger total = self.numbers.count, done = 0, pendingCnt = 0, abnormalCnt = 0;
    for (NSString *p in self.numbers) {
        NSString *s = self.meta[p][@"state"] ?: @"pending";
        if ([s isEqualToString:@"pending"] || [s isEqualToString:@"running"]) pendingCnt++;
        else if ([s isEqualToString:@"abnormal"]) abnormalCnt++;
        else done++;
    }
    NSMutableString *txt = [NSMutableString stringWithFormat:@"共 %lu 个号码\n已完成 %lu  ·  等待 %lu", (unsigned long)total, (unsigned long)done, (unsigned long)pendingCnt];
    if (abnormalCnt > 0) [txt appendFormat:@"  ·  异常 %lu", (unsigned long)abnormalCnt];
    [txt appendString:@"\n"];
    if (running) {
        NSString *idx = st[@"index"] ?: @"1", *rnd = st[@"round"] ?: @"1";
        [txt appendFormat:@"正在跑第 %@ 个（第 %@ 轮）", idx, rnd];
        if (cur.length) [txt appendFormat:@"  %@", cur];
    } else if (paused) {
        [txt appendString:@"已暂停 — 点「开始」或悬浮窗「继续」恢复"];
    } else {
        [txt appendString:(total == 0 ? @"还没有号码，点「添加手机号」" : @"已停止 — 点「开始」继续")];
    }
    self.lblStatus.text = txt;
    self.btnStart.enabled = !running;
    self.btnStop.enabled = running || paused;

    if (self.keyword.length) self.lblSearchInfo.text = [NSString stringWithFormat:@"搜到 %lu 个 · 共 %lu 个", (unsigned long)self.shown.count, (unsigned long)total];
    else self.lblSearchInfo.text = [NSString stringWithFormat:@"共 %lu 个", (unsigned long)total];
    self.btnDelFound.hidden = !(self.keyword.length && self.shown.count > 0);
    [self.btnDelFound setTitle:[NSString stringWithFormat:@"删除搜到 %lu 个", (unsigned long)self.shown.count] forState:UIControlStateNormal];

    NSMutableString *sig = [NSMutableString stringWithString:self.keyword ?: @""];
    for (NSString *p in self.shown) {
        NSDictionary *d = self.meta[p];
        [sig appendFormat:@"|%@:%@:%lld:%lld:%lld", p, d[@"state"] ?: @"",
         [d[@"created"] longLongValue], [d[@"rtotal"] longLongValue], [d[@"rday"] longLongValue]];
    }
    [sig appendFormat:@"|cur=%@|run=%d%d|t=%lld", cur, running ? 1 : 0, paused ? 1 : 0, now / 60000];
    if (![sig isEqualToString:self.lastSig]) {
        self.lastSig = [sig copy];
        [self.table reloadData];
    }
}

- (void)alertMsg:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"WX手机号助手" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmTitle:(NSString *)title msg:(NSString *)msg okTitle:(NSString *)okTitle handler:(void (^)(void))handler {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { if (handler) handler(); }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark 弹窗自动暂停（运行中打开输入弹窗时临时暂停，关闭后自动继续）

- (void)beginModalAutoPause {
    NSString *ctl = trimWS(readText(BP(@"control")));
    self.autoPausedForModal = [ctl isEqualToString:@"run"];
    if (self.autoPausedForModal) writeText(BP(@"control"), @"pause");
}
- (void)endModalAutoPause {
    if (self.autoPausedForModal) {
        self.autoPausedForModal = NO;
        writeText(BP(@"control"), @"run");
    }
    [self refresh];
}

#pragma mark 按钮

- (void)showAddDialog {
    [self beginModalAutoPause];
    NumbersInputVC *vc = [NumbersInputVC new];
    vc.titleText = @"添加手机号";
    vc.hintText = @"一行一个手机号（支持粘贴，重复的会自动去掉）";
    vc.submitTitle = @"添加";
    __weak typeof(self) ws = self;
    vc.onSubmit = ^(NSString *text) { [ws addNumbersText:text]; };
    vc.onCancel = ^{ [ws endModalAutoPause]; };
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)showBatchDelete {
    [self beginModalAutoPause];
    NumbersInputVC *vc = [NumbersInputVC new];
    vc.titleText = @"批量删除";
    vc.hintText = @"一行一个手机号（支持粘贴），这些号码将从列表删除";
    vc.submitTitle = @"删除";
    __weak typeof(self) ws = self;
    vc.onSubmit = ^(NSString *text) { [ws batchDeleteText:text]; };
    vc.onCancel = ^{ [ws endModalAutoPause]; };
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)addNumbersText:(NSString *)text {
    if (!trimWS(text).length) { [self endModalAutoPause]; [self alertMsg:@"请输入手机号"]; return; }
    NSDictionary *res = wxphParsePhones(text);
    NSArray<NSString *> *phones = res[@"phones"];
    if (!phones.count) { [self endModalAutoPause]; [self alertMsg:@"没有识别到有效手机号"]; return; }
    NSMutableArray *cur = [[self loadNumbers] mutableCopy];
    NSMutableDictionary *meta = [[self loadMeta] mutableCopy];
    long long now = nowMs();
    NSUInteger added = 0, existing = 0;
    for (NSString *p in phones) {
        if ([cur containsObject:p]) {
            NSMutableDictionary *d = meta[p] ? [meta[p] mutableCopy] : [NSMutableDictionary dictionary];
            if ([d[@"state"] isEqualToString:@"expired"]) {
                d[@"state"] = @"pending"; d[@"created"] = @(now); d[@"note"] = @"";
                d[@"rpass"] = @(0); d[@"rtotal"] = @(0); d[@"rday"] = @(0);
                meta[p] = d;
                added++;
            } else {
                existing++;
            }
        } else {
            [cur addObject:p];
            meta[p] = [@{@"state": @"pending", @"note": @"", @"created": @(now), @"rpass": @(0), @"rtotal": @(0), @"rday": @(0)} mutableCopy];
            added++;
        }
    }
    [self saveNumbers:cur];
    [self saveMeta:meta numbers:cur];
    NSUInteger deduped = [res[@"dupes"] unsignedIntegerValue] + existing;
    appLog([NSString stringWithFormat:@"添加手机号: 去重 %lu  添加 %lu  无效 %@", (unsigned long)deduped, (unsigned long)added, res[@"invalid"]]);
    if (added > 0) {
        NSString *ctlNow = trimWS(readText(BP(@"control")));
        BOOL runningNow = [ctlNow isEqualToString:@"run"] || [ctlNow isEqualToString:@"pause"];
        if (!runningNow) writeText(BP(@"control"), @"run");   // 停止状态下：添加完自动开跑（和安卓一样）
    }
    [self endModalAutoPause];
    [self alertMsg:[NSString stringWithFormat:@"去重 %lu  添加 %lu", (unsigned long)deduped, (unsigned long)added]];
}

// 批量删除：粘贴的号码中，在列表里的就删掉；不在列表里的忽略
- (void)batchDeleteText:(NSString *)text {
    if (!trimWS(text).length) { [self endModalAutoPause]; [self alertMsg:@"请输入要删除的手机号"]; return; }
    NSDictionary *res = wxphParsePhones(text);
    NSArray<NSString *> *phones = res[@"phones"];
    if (!phones.count) { [self endModalAutoPause]; [self alertMsg:@"没有识别到有效手机号"]; return; }
    NSArray<NSString *> *cur = [self loadNumbers];
    NSMutableArray<NSString *> *matched = [NSMutableArray array];
    NSUInteger notFound = 0;
    for (NSString *p in phones) {
        if ([cur containsObject:p]) [matched addObject:p];
        else notFound++;
    }
    __weak typeof(self) ws = self;
    [self endModalAutoPause];
    if (!matched.count) {
        [self alertMsg:[NSString stringWithFormat:@"这些号码都不在列表里（%lu 个未找到）", (unsigned long)notFound]];
        return;
    }
    NSString *msg = [NSString stringWithFormat:@"将从列表删除 %lu 个号码%@", (unsigned long)matched.count, notFound ? [NSString stringWithFormat:@"\n另有 %lu 个不在列表里，忽略", (unsigned long)notFound] : @""];
    [self confirmTitle:@"批量删除" msg:msg okTitle:@"删除" handler:^{ [ws deletePhones:matched reason:@"批量删除"]; }];
}

// 删除搜到的所有号码（搜索结果批量删）
- (void)confirmDeleteFound {
    NSArray<NSString *> *toDel = self.shown;
    if (!toDel.count) return;
    __weak typeof(self) ws = self;
    [self confirmTitle:@"删除搜到的号码" msg:[NSString stringWithFormat:@"将从列表删除搜到的 %lu 个号码", (unsigned long)toDel.count] okTitle:@"删除" handler:^{
        [ws deletePhones:toDel reason:[NSString stringWithFormat:@"删除搜到(%@)", ws.keyword]];
    }];
}

- (void)deletePhones:(NSArray<NSString *> *)list reason:(NSString *)reason {
    NSMutableArray *cur = [[self loadNumbers] mutableCopy];
    NSUInteger n = 0;
    for (NSString *p in list) {
        if ([cur containsObject:p]) { [cur removeObject:p]; n++; }
    }
    [self saveNumbers:cur];
    appLog([NSString stringWithFormat:@"%@: 已删除 %lu 个号码", reason, (unsigned long)n]);
    [self refresh];
}

- (void)doStart {
    writeText(BP(@"control"), @"run");
    appLog(@"开始");
    [self refresh];
}
- (void)doStop {
    writeText(BP(@"control"), @"stop");
    appLog(@"停止");
    [self refresh];
}
- (void)searchChanged {
    self.keyword = trimWS(self.etSearch.text ?: @"");
    [self refresh];
}
- (void)doClearSearch {
    self.etSearch.text = @"";
    self.keyword = @"";
    [self.etSearch resignFirstResponder];
    [self refresh];
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}
- (void)showSettings {
    LogVC *vc = [LogVC new];
    [self presentViewController:vc animated:YES completion:nil];
}

#pragma mark UITableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.shown.count;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 64;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PhoneCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
    NSString *phone = self.shown[indexPath.row];
    cell.phone = phone;
    cell.lblPhone.text = phone;
    NSDictionary *d = self.meta[phone] ?: @{};
    NSString *state = d[@"state"] ?: @"pending";
    NSString *label;
    if ([state isEqualToString:@"pending"]) label = @"等待中";
    else if ([state isEqualToString:@"running"]) label = @"正在跑…";
    else if ([state isEqualToString:@"abnormal"]) label = @"异常（200次未频繁，已跳过）";
    else label = @"已完成";
    cell.lblState.textColor = [state isEqualToString:@"abnormal"] ? [UIColor systemRedColor] : [UIColor darkGrayColor];
    NSString *rateText = @"";
    if ([d[@"rday"] longLongValue] == dayKeyNow() && [d[@"rtotal"] longLongValue] > 0) {
        rateText = [NSString stringWithFormat:@"  ·  首次频繁 %.1f 秒", [d[@"rtotal"] longLongValue] / 1000.0];
    }
    cell.lblState.text = [label stringByAppendingString:rateText];
    return cell;
}

@end
