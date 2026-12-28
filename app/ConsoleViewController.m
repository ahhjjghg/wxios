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
@property (nonatomic, strong) UIButton *btnCheck;
@property (nonatomic, strong) UILabel *lblPhone;
@property (nonatomic, strong) UILabel *lblState;
@property (nonatomic, strong) UIButton *btnDelete;
@property (nonatomic, copy) NSString *phone;
@property (nonatomic, copy) void (^onCheck)(NSString *phone);
@property (nonatomic, copy) void (^onDelete)(NSString *phone);
@end

@implementation PhoneCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _btnCheck = [UIButton buttonWithType:UIButtonTypeSystem];
        _btnCheck.titleLabel.font = [UIFont systemFontOfSize:22];
        [_btnCheck addTarget:self action:@selector(tapCheck) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_btnCheck];
        _lblPhone = [UILabel new];
        _lblPhone.font = [UIFont boldSystemFontOfSize:16];
        [self.contentView addSubview:_lblPhone];
        _lblState = [UILabel new];
        _lblState.font = [UIFont systemFontOfSize:11];
        _lblState.textColor = [UIColor darkGrayColor];
        [self.contentView addSubview:_lblState];
        _btnDelete = [UIButton buttonWithType:UIButtonTypeSystem];
        [_btnDelete setTitle:@"删除" forState:UIControlStateNormal];
        _btnDelete.titleLabel.font = [UIFont systemFontOfSize:12];
        [_btnDelete setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        [_btnDelete addTarget:self action:@selector(tapDelete) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_btnDelete];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.btnCheck.frame = CGRectMake(4, (h - 40) / 2, 40, 40);
    self.btnDelete.frame = CGRectMake(w - 64, (h - 32) / 2, 56, 32);
    CGFloat tx = 48, tw = w - 48 - 68;
    self.lblPhone.frame = CGRectMake(tx, 10, tw, 22);
    self.lblState.frame = CGRectMake(tx, 34, tw, 16);
}
- (void)tapCheck { if (self.onCheck) self.onCheck(self.phone); }
- (void)tapDelete { if (self.onDelete) self.onDelete(self.phone); }
@end

#pragma mark - 添加手机号

@interface AddNumbersVC : UIViewController
@property (nonatomic, copy) void (^onSubmit)(NSString *text);
@property (nonatomic, copy) void (^onCancel)(void);
@property (nonatomic, strong) UITextView *tv;
@end

@implementation AddNumbersVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, w, 26)];
    title.text = @"添加手机号";
    title.font = [UIFont boldSystemFontOfSize:18];
    title.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:title];
    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(8, 54, w - 16, 18)];
    hint.text = @"一行一个手机号（支持粘贴，重复的会自动去掉）";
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
    UIButton *bAdd = makeBtn(@"添加", 15);
    bAdd.frame = CGRectMake(8, h - 60, (w - 24) / 2, 44);
    [bAdd addTarget:self action:@selector(tapAdd) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:bAdd];
    UIButton *bCancel = makeBtn(@"取消", 15);
    bCancel.frame = CGRectMake(16 + (w - 24) / 2, h - 60, (w - 24) / 2, 44);
    [bCancel addTarget:self action:@selector(tapCancel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:bCancel];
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
    self.tv = [[UITextView alloc] initWithFrame:CGRectMake(8, 58, w - 16, h - 58 - 160)];
    self.tv.editable = NO;
    self.tv.font = [UIFont systemFontOfSize:11];
    self.tv.layer.borderColor = [UIColor lightGrayColor].CGColor;
    self.tv.layer.borderWidth = 0.5;
    [self.view addSubview:self.tv];
    NSArray *titles = @[@"刷新", @"重置未成功", @"清空全部号码", @"关闭"];
    CGFloat bw = (w - 16 - 18) / 4.0;
    for (int i = 0; i < titles.count; i++) {
        UIButton *b = makeBtn(titles[i], 12);
        b.frame = CGRectMake(8 + i * (bw + 6), h - 130, bw, 40);
        b.tag = i;
        [b addTarget:self action:@selector(tapBtn:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(8, h - 86, w - 16, 52)];
    tip.numberOfLines = 3;
    tip.font = [UIFont systemFontOfSize:11];
    tip.textColor = [UIColor grayColor];
    tip.text = @"重置未成功：把没成功的号码重新排队；清空全部号码会同时停止。\n号码满 10 天自动从列表里移除（重新添加该号码会重新计时）。";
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
        // 重置未成功：非「成功」且非「已满10天」的号码重新排队；保留创建时间/频繁统计
        NSMutableString *out = [NSMutableString string];
        NSUInteger n = 0;
        NSString *txt = readText(BP(@"statuses.txt"));
        for (NSString *line in [txt componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if (!line.length) continue;
            NSMutableArray *p = [[line componentsSeparatedByString:@"|"] mutableCopy];
            if (p.count < 2) continue;
            NSString *st = trimWS(p[1]);
            if (![st isEqualToString:@"success"] && ![st isEqualToString:@"expired"]) {
                p[1] = @"pending";
                if (p.count > 2) p[2] = @"";
                n++;
            }
            while (p.count < 7) [p addObject:@"0"];
            [out appendFormat:@"%@\n", [p componentsJoinedByString:@"|"]];
        }
        writeText(BP(@"statuses.txt"), out);
        appLog([NSString stringWithFormat:@"重置未成功：%lu 个号码重新排队（从头开始）", (unsigned long)n]);
        [self reloadLog];
    } else if (b.tag == 2) {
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
@property (nonatomic, strong) UIButton *btnAdd, *btnStart, *btnStop, *btnSearch, *btnClear;
@property (nonatomic, strong) UIButton *btnSelAll, *btnUnsel, *btnDelSel, *btnOverlay, *btnSettings;
@property (nonatomic, strong) UITextField *etSearch;
@property (nonatomic, strong) UILabel *lblSearchInfo;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, copy) NSArray<NSString *> *numbers;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary *> *meta;
@property (nonatomic, copy) NSArray<NSString *> *shown;
@property (nonatomic, strong) NSMutableSet<NSString *> *selected;
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, copy) NSString *lastSig;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) BOOL autoPausedForAdd;
@end

@implementation ConsoleViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.selected = [NSMutableSet set];
    self.keyword = @"";
    self.numbers = @[];
    self.meta = @{};
    self.shown = @[];

    self.lblStatus = [UILabel new];
    self.lblStatus.numberOfLines = 3;
    self.lblStatus.font = [UIFont systemFontOfSize:15];
    [self.view addSubview:self.lblStatus];

    self.btnAdd = makeBtn(@"添加手机号", 14);
    [self.btnAdd addTarget:self action:@selector(showAddDialog) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnAdd];
    self.btnStart = makeBtn(@"开始", 15);
    [self.btnStart addTarget:self action:@selector(doStart) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnStart];
    self.btnStop = makeBtn(@"停止", 15);
    [self.btnStop addTarget:self action:@selector(doStop) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnStop];

    self.etSearch = [UITextField new];
    self.etSearch.placeholder = @"搜索号码";
    self.etSearch.font = [UIFont systemFontOfSize:14];
    self.etSearch.borderStyle = UITextBorderStyleRoundedRect;
    self.etSearch.keyboardType = UIKeyboardTypeNumberPad;
    self.etSearch.delegate = self;
    [self.view addSubview:self.etSearch];
    self.btnSearch = makeBtn(@"搜索", 13);
    [self.btnSearch addTarget:self action:@selector(doSearch) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnSearch];
    self.btnClear = makeBtn(@"清除", 13);
    [self.btnClear addTarget:self action:@selector(doClearSearch) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnClear];

    self.btnSelAll = makeBtn(@"全选", 12);
    [self.btnSelAll addTarget:self action:@selector(doSelectAll) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnSelAll];
    self.btnUnsel = makeBtn(@"取消全选", 12);
    [self.btnUnsel addTarget:self action:@selector(doDeselectAll) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnUnsel];
    self.btnDelSel = makeBtn(@"删除选中", 12);
    [self.btnDelSel addTarget:self action:@selector(doDeleteSelected) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnDelSel];
    self.lblSearchInfo = [UILabel new];
    self.lblSearchInfo.font = [UIFont systemFontOfSize:12];
    self.lblSearchInfo.textAlignment = NSTextAlignmentRight;
    [self.view addSubview:self.lblSearchInfo];

    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 64;
    self.table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    [self.table registerClass:[PhoneCell class] forCellReuseIdentifier:@"cell"];
    [self.view addSubview:self.table];

    self.btnOverlay = makeBtn(@"悬浮窗", 13);
    [self.btnOverlay addTarget:self action:@selector(showOverlayInfo) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.btnOverlay];
    self.btnSettings = makeBtn(@"设置 / 日志", 13);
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
    self.lblStatus.frame = CGRectMake(10, y, w - 20, 66); y += 70;
    CGFloat gap = 6, bw3 = (w - 20 - 2 * gap) / 3.0;
    self.btnAdd.frame = CGRectMake(10, y, bw3, 46);
    self.btnStart.frame = CGRectMake(10 + bw3 + gap, y, bw3, 46);
    self.btnStop.frame = CGRectMake(10 + 2 * (bw3 + gap), y, bw3, 46); y += 52;
    CGFloat sbw = 52;
    self.etSearch.frame = CGRectMake(10, y, w - 20 - 2 * (sbw + 4), 34);
    self.btnSearch.frame = CGRectMake(w - 10 - 2 * sbw - 4, y, sbw, 34);
    self.btnClear.frame = CGRectMake(w - 10 - sbw, y, sbw, 34); y += 38;
    CGFloat s3w = 66;
    self.btnSelAll.frame = CGRectMake(10, y, s3w, 32);
    self.btnUnsel.frame = CGRectMake(10 + s3w + 4, y, s3w + 14, 32);
    self.btnDelSel.frame = CGRectMake(10 + 2 * s3w + 22, y, s3w + 14, 32);
    self.lblSearchInfo.frame = CGRectMake(10 + 3 * s3w + 60, y, w - (10 + 3 * s3w + 60) - 10, 32); y += 36;
    CGFloat bottomBarH = 44 + bottom;
    self.table.frame = CGRectMake(0, y, w, h - y - bottomBarH - 6);
    self.btnOverlay.frame = CGRectMake(10, h - bottomBarH + 6, (w - 26) * 0.38, 38);
    self.btnSettings.frame = CGRectMake(10 + (w - 26) * 0.38 + 6, h - bottomBarH + 6, (w - 26) * 0.62, 38);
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
- (NSString *)effStateFor:(NSString *)phone now:(long long)now {
    NSDictionary *d = self.meta[phone];
    return d[@"state"] ?: @"pending";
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
    for (NSString *s in [self.selected copy]) {
        if (![self.numbers containsObject:s]) [self.selected removeObject:s];
    }
    NSDictionary<NSString *, NSString *> *st = [self statusKV];
    BOOL running = [st[@"running"] isEqualToString:@"1"];
    BOOL paused = [st[@"paused"] isEqualToString:@"1"];
    NSString *cur = st[@"current"] ?: @"";
    long long now = nowMs();
    NSUInteger total = self.numbers.count, succ = 0, failed = 0, blocked = 0, pendingCnt = 0, expired = 0;
    for (NSString *p in self.numbers) {
        NSString *s = [self effStateFor:p now:now];
        if ([s isEqualToString:@"success"]) succ++;
        else if ([s isEqualToString:@"failed"]) failed++;
        else if ([s isEqualToString:@"blocked"]) blocked++;
        else if ([s isEqualToString:@"expired"]) expired++;
        else pendingCnt++;
    }
    NSMutableString *txt = [NSMutableString stringWithFormat:@"共 %lu 个号码\n已完成 %lu  ·  等待 %lu",
                            (unsigned long)total, (unsigned long)(succ + failed + blocked), (unsigned long)pendingCnt];
    if (expired > 0) [txt appendFormat:@"  ·  已满10天 %lu", (unsigned long)expired];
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
    NSMutableString *info = [NSMutableString string];
    if (self.keyword.length) [info appendFormat:@"搜到 %lu 个", (unsigned long)self.shown.count];
    else [info appendFormat:@"共 %lu 个", (unsigned long)total];
    [info appendFormat:@"  已选 %lu", (unsigned long)self.selected.count];
    self.lblSearchInfo.text = info;

    NSMutableString *sig = [NSMutableString string];
    [sig appendString:self.keyword ?: @""];
    for (NSString *p in self.shown) {
        NSDictionary *d = self.meta[p];
        [sig appendFormat:@"|%@:%@:%@:%lld:%d:%lld:%lld:%d", p,
         [self effStateFor:p now:now], d[@"note"] ?: @"", [d[@"created"] longLongValue],
         [d[@"rpass"] intValue], [d[@"rtotal"] longLongValue], [d[@"rday"] longLongValue],
         [self.selected containsObject:p] ? 1 : 0];
    }
    [sig appendFormat:@"|cur=%@|run=%d%d", cur, running ? 1 : 0, paused ? 1 : 0];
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

#pragma mark 按钮

- (void)showAddDialog {
    // 运行中打开添加弹窗：自动临时暂停（避免键盘和自动操作抢焦点），添加完/取消后自动继续
    NSString *ctl = trimWS(readText(BP(@"control")));
    self.autoPausedForAdd = [ctl isEqualToString:@"run"];
    if (self.autoPausedForAdd) writeText(BP(@"control"), @"pause");
    AddNumbersVC *vc = [AddNumbersVC new];
    __weak typeof(self) ws = self;
    vc.onSubmit = ^(NSString *text) { [ws addNumbersText:text]; };
    vc.onCancel = ^{
        if (ws.autoPausedForAdd) { ws.autoPausedForAdd = NO; writeText(BP(@"control"), @"run"); }
        [ws refresh];
    };
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)addNumbersText:(NSString *)text {
    if (!trimWS(text).length) { [self alertMsg:@"请输入手机号"]; return; }
    NSDictionary *res = wxphParsePhones(text);
    NSArray<NSString *> *phones = res[@"phones"];
    if (!phones.count) { [self alertMsg:@"没有识别到有效手机号"]; return; }
    NSMutableArray *cur = [[self loadNumbers] mutableCopy];
    NSMutableDictionary *meta = [[self loadMeta] mutableCopy];
    long long now = nowMs();
    NSUInteger added = 0, existing = 0;
    for (NSString *p in phones) {
        if ([cur containsObject:p]) {
            NSMutableDictionary *d = meta[p] ? [meta[p] mutableCopy] : [NSMutableDictionary dictionary];
            if ([d[@"state"] isEqualToString:@"expired"]) {
                // 已满 10 天被移出的号码：重新导入 = 重新开始，计时从现在算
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
    if (self.autoPausedForAdd) { self.autoPausedForAdd = NO; writeText(BP(@"control"), @"run"); } // 之前因弹窗临时暂停 → 恢复
    [self refresh];
    [self alertMsg:[NSString stringWithFormat:@"去重 %lu  添加 %lu", (unsigned long)deduped, (unsigned long)added]];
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
- (void)doSearch {
    self.keyword = trimWS(self.etSearch.text ?: @"");
    [self.etSearch resignFirstResponder];
    [self refresh];
}
- (void)doClearSearch {
    self.etSearch.text = @"";
    self.keyword = @"";
    [self refresh];
}
- (void)textFieldDidEndEditing:(UITextField *)textField {
    self.keyword = trimWS(textField.text ?: @"");
    [self refresh];
}
- (void)doSelectAll {
    for (NSString *p in self.shown) [self.selected addObject:p];
    [self refresh];
}
- (void)doDeselectAll {
    [self.selected removeAllObjects];
    [self refresh];
}
- (void)doDeleteSelected {
    if (!self.selected.count) { [self alertMsg:@"请先勾选要删除的号码"]; return; }
    NSMutableArray *cur = [[self loadNumbers] mutableCopy];
    NSUInteger n = 0;
    for (NSString *p in [self.selected copy]) {
        if ([cur containsObject:p]) { [cur removeObject:p]; n++; }
    }
    [self saveNumbers:cur];
    appLog([NSString stringWithFormat:@"删除选中: 已删除 %lu 个号码", (unsigned long)n]);
    [self.selected removeAllObjects];
    [self refresh];
}
- (void)toggleSelect:(NSString *)phone {
    if ([self.selected containsObject:phone]) [self.selected removeObject:phone];
    else [self.selected addObject:phone];
    [self refresh];
}
- (void)deletePhone:(NSString *)phone {
    NSMutableArray *cur = [[self loadNumbers] mutableCopy];
    [cur removeObject:phone];
    [self saveNumbers:cur];
    [self.selected removeObject:phone];
    appLog([NSString stringWithFormat:@"删除 %@", phone]);
    [self refresh];
}
- (void)showOverlayInfo {
    [self alertMsg:@"点「开始」后，微信界面左上角会出现小浮窗：\n暂停 / 继续、＋号码、× 隐藏。"];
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
    BOOL sel = [self.selected containsObject:phone];
    [cell.btnCheck setTitle:(sel ? @"☑" : @"☐") forState:UIControlStateNormal];
    cell.lblPhone.text = phone;
    long long now = nowMs();
    NSString *state = [self effStateFor:phone now:now];
    NSDictionary *d = self.meta[phone] ?: @{};
    // 与安卓一致：等待中 / 正在跑… / 已满10天 / 已完成，当天首次频繁时后面跟「· 首次频繁 N 遍 / X.X 秒」
    NSString *label;
    if ([state isEqualToString:@"pending"]) label = @"等待中";
    else if ([state isEqualToString:@"running"]) label = @"正在跑…";
    else if ([state isEqualToString:@"expired"]) label = @"已满10天";
    else label = @"已完成";
    NSString *rateText = @"";
    if ([d[@"rday"] longLongValue] == dayKeyNow() && [d[@"rtotal"] longLongValue] > 0) {
        rateText = [NSString stringWithFormat:@"  ·  首次频繁 %.1f 秒", [d[@"rtotal"] longLongValue] / 1000.0];
    }
    cell.lblState.text = [label stringByAppendingString:rateText];
    __weak typeof(self) ws = self;
    cell.onCheck = ^(NSString *p) { [ws toggleSelect:p]; };
    cell.onDelete = ^(NSString *p) { [ws deletePhone:p]; };
    return cell;
}

@end
