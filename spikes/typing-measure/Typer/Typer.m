// Types trials on the system keyboard as one synthesized touch stream per segment.
#import <XCTest/XCTest.h>
#import <notify.h>

@interface XCPointerEventPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)p offset:(double)o;
- (void)liftUpAtOffset:(double)o;
@end
@interface XCSynthesizedEventRecord : NSObject
- (instancetype)initWithName:(NSString *)n interfaceOrientation:(NSInteger)o;
- (void)addPointerEventPath:(XCPointerEventPath *)p;
@end
@interface XCTRunnerDaemonSession : NSObject
+ (instancetype)sharedSession;
// The completion takes (BOOL, NSError *): checked in the disassembly of XCUIAutomation 27.2.
- (id)synthesizeEvent:(XCSynthesizedEventRecord *)e completion:(void (^)(BOOL, NSError *))c;
@end

@interface Typer : XCTestCase
@property NSMutableDictionary<NSString *, NSValue *> *letters, *numbers;
@property CGFloat pitchX, pitchY; @property int seq; @property NSString *dir; @property double interval, contact;
@end

@implementation Typer
- (NSString *)env:(NSString *)k or:(NSString *)d { return NSProcessInfo.processInfo.environment[k] ?: d; }

// Inside another app's keyboard the frames count from the keyboard's own corner: its first view is as large as the
// view that holds it, but sits at 0,0. `by` is that corner on the screen.
- (void)walk:(id<XCUIElementSnapshot>)s by:(CGPoint)by into:(NSMutableDictionary *)m raw:(NSMutableArray *)raw {
    if (s.elementType == XCUIElementTypeKey || s.elementType == XCUIElementTypeButton || s.elementType == XCUIElementTypeOther || s.elementType == XCUIElementTypeStaticText) {
        CGRect f = CGRectOffset(s.frame, by.x, by.y); NSString *l = s.label.length ? s.label : @"", *i = s.identifier ?: @"";
        [raw addObject:@{@"type": @(s.elementType), @"label": l, @"id": i, @"frame": @[@(f.origin.x), @(f.origin.y), @(f.size.width), @(f.size.height)]}];
        if (s.elementType == XCUIElementTypeKey || s.elementType == XCUIElementTypeButton) {
            NSString *k = (i.length ? i : l).lowercaseString;
            if (l.length == 1) k = l.lowercaseString;
            if (k.length && f.size.width > 1) m[k] = [NSValue valueWithCGRect:f];
        }
    }
    for (id<XCUIElementSnapshot> c in s.children) {
        CGRect a = s.frame, b = c.frame;
        BOOL moved = CGSizeEqualToSize(a.size, b.size) && CGPointEqualToPoint(b.origin, CGPointZero) && !CGPointEqualToPoint(a.origin, CGPointZero);
        [self walk:c by:moved ? CGPointMake(by.x + a.origin.x, by.y + a.origin.y) : by into:m raw:raw];
    }
}
- (NSMutableDictionary *)readKeys:(XCUIApplication *)app raw:(NSMutableArray *)raw {
    NSMutableDictionary *m = [NSMutableDictionary dictionary]; NSError *e;
    BOOL ours = [[self env:@"PFT_OURS" or:@"0"] boolValue];
    id<XCUIElementSnapshot> s = [(ours ? (XCUIElement *)app : app.keyboards.firstMatch) snapshotWithError:&e];
    XCTAssertNotNil(s, @"%@", e); [self walk:s by:CGPointZero into:m raw:raw];
    if (ours) for (NSArray *n in @[@[@"backspace", @"delete"], @[@"123", @"more"], @[@"abc", @"more"]]) if (m[n[0]] && !m[n[1]]) m[n[1]] = m[n[0]];
    return m;
}
- (NSDictionary *)send:(NSString *)op { return [self send:op word:0]; }
- (NSDictionary *)send:(NSString *)op word:(int)word {
    int q = ++self.seq;
    [[NSJSONSerialization dataWithJSONObject:@{@"op": op, @"seq": @(q), @"word": @(word)} options:0 error:nil] writeToFile:[self.dir stringByAppendingPathComponent:@"cmd.json"] atomically:YES];
    for (int tries = 0; tries < 5; tries++) {
        notify_post("pf.typing.cmd");
        for (int i = 0; i < 300; i++) {
            NSData *d = [NSData dataWithContentsOfFile:[self.dir stringByAppendingPathComponent:@"ack.json"]];
            NSDictionary *a = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
            if ([a[@"seq"] intValue] == q) return a;
            usleep(10000);
        }
    }
    XCTFail(@"no answer from the app for %@", op); return nil;
}
- (CGPoint)mid:(NSString *)k in:(NSDictionary *)m {
    XCTAssertNotNil(m[k], @"no key %@", k); CGRect r = [m[k] CGRectValue]; return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
}
// One event per tap, each sent at its own time: a record with many taps ignores the time between them. A tap is
// confirmed about 0.3 s after it is sent, so at a higher speed the next ones go out before that. The app's own log
// shows how fast the letters really came.
- (void)play:(NSArray<NSValue *> *)pts {
    CFAbsoluteTime begin = CFAbsoluteTimeGetCurrent(); NSUInteger n = 0;
    dispatch_group_t open = dispatch_group_create(); __block NSError *failed; NSObject *lock = [NSObject new];
    void (^turn)(double) = ^(double s) { [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:s]]; usleep(500); };
    for (NSValue *v in pts) {
        double at = begin + self.interval * n++;
        while (CFAbsoluteTimeGetCurrent() < at) turn(0.001);
        XCSynthesizedEventRecord *r = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"tap" interfaceOrientation:1];
        XCPointerEventPath *p = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:v.CGPointValue offset:0];
        [p liftUpAtOffset:self.contact]; [r addPointerEventPath:p];
        dispatch_group_enter(open);
        [[NSClassFromString(@"XCTRunnerDaemonSession") sharedSession] synthesizeEvent:r completion:^(BOOL ok, NSError *e) { @synchronized (lock) { if (e) failed = e; } dispatch_group_leave(open); }];
    }
    CFAbsoluteTime give = CFAbsoluteTimeGetCurrent() + 30; BOOL ended = NO;
    while (!(ended = dispatch_group_wait(open, DISPATCH_TIME_NOW) == 0) && CFAbsoluteTimeGetCurrent() < give) turn(0.001);
    XCTAssertTrue(ended, @"a tap was never confirmed"); XCTAssertNil(failed, @"%@", failed);
}
// How many letters of the first word arrived, or -1 when the trial does not start with a plain word and a space.
- (int)missing:(NSArray *)taps log:(NSArray *)log {
    int wanted = 0;
    for (NSArray *t in taps) {
        NSString *k = t[0]; if ([k isEqual:@"space"]) break;
        if (k.length != 1 || !self.letters[k.lowercaseString] || t == taps.lastObject) return -1;
        wanted++;
    }
    NSUInteger most = 0;
    for (NSArray *l in log) { NSString *x = l[1]; if ([x containsString:@" "]) break; most = MAX(most, x.length); }
    return wanted - (int)most;
}
// Waits until the text has not changed for `quiet` seconds.
- (NSDictionary *)settle:(double)quiet {
    NSDictionary *a = [self send:@"get"]; NSString *last = a[@"text"]; double same = 0;
    for (int i = 0; i < 200 && same < quiet; i++) {
        usleep(50000); a = [self send:@"get"];
        if ([a[@"text"] isEqual:last]) same += 0.05; else { same = 0; last = a[@"text"]; }
    }
    return a;
}
- (void)testType {
    self.continueAfterFailure = YES;
    self.dir = [self env:@"PFT_DIR" or:@"/private/tmp"];
    self.interval = [[self env:@"PFT_INTERVAL_MS" or:@"150"] doubleValue] / 1000;
    self.contact = [[self env:@"PFT_CONTACT_MS" or:@"50"] doubleValue] / 1000;
    double interval0 = self.interval, contact0 = self.contact;
    double quiet = [[self env:@"PFT_QUIET_MS" or:@"300"] doubleValue] / 1000;
    NSArray *trials = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[self env:@"PFT_IN" or:@""]] options:0 error:nil];
    XCTAssertTrue(trials.count > 0); if (!trials.count) return;
    NSString *outPath = [self env:@"PFT_OUT" or:@""];
    [NSFileManager.defaultManager createFileAtPath:outPath contents:nil attributes:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:outPath];

    XCUIApplication *app = [XCUIApplication new];
    app.launchEnvironment = @{@"PFT_DIR": self.dir, @"HOST_NOLEARN": [self env:@"PFT_NOLEARN" or:@"0"]};
    [app launch];
    BOOL ours = [[self env:@"PFT_OURS" or:@"0"] boolValue];
    XCUIElement *shown = ours ? app.buttons[@"Space"].firstMatch : app.keyboards.firstMatch;
    BOOL up = [shown waitForExistenceWithTimeout:ours ? 15 : 60];
    for (int i = 0; ours && !up && i < 3; i++) { // Apple's keyboard is in front: go to the next one
        XCUIElement *globe = app.buttons[@"Next keyboard"].firstMatch;
        if (![globe waitForExistenceWithTimeout:10]) break;
        [globe tap]; up = [shown waitForExistenceWithTimeout:20];
    }
    XCTAssertTrue(up, @"on-screen keyboard did not appear"); if (!up) {
        [self shot:@"no-keyboard"];
        [app.debugDescription writeToFile:[outPath stringByAppendingString:@".no-keyboard.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; return;
    }
    sleep(2);
    NSMutableArray *raw = [NSMutableArray array], *raw2 = [NSMutableArray array];
    self.letters = [self readKeys:app raw:raw];
    CGPoint q = [self mid:@"q" in:self.letters], p = [self mid:@"p" in:self.letters], z = [self mid:@"z" in:self.letters];
    self.pitchX = (p.x - q.x) / 9; self.pitchY = (z.y - q.y) / 2;
    [self shot:@"letters"];
    if (![[self env:@"PFT_LETTERS_ONLY" or:@"0"] boolValue]) {
        [self play:@[[NSValue valueWithCGPoint:[self mid:@"more" in:self.letters]]]]; sleep(1);
        self.numbers = [self readKeys:app raw:raw2]; [self shot:@"numbers"];
        [self play:@[[NSValue valueWithCGPoint:[self mid:@"more" in:self.numbers]]]]; usleep(500000); // back to letters
    }
    CGRect sc = app.frame;
    [[NSJSONSerialization dataWithJSONObject:@{@"screen": @[@(sc.size.width), @(sc.size.height)], @"pitchX": @(self.pitchX), @"pitchY": @(self.pitchY), @"letters": raw, @"numbers": raw2} options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil] writeToFile:[outPath stringByAppendingString:@".keys.json"] atomically:YES];

    // The first words after a start load the language model and are slow. Throw them away.
    // A machine that has just started also drops taps: go on until three starts in a row arrive whole.
    int whole = 0, starts = 0;
    for (; starts < (ours ? 60 : 2) && whole < 3; starts++) {
        [self send:@"reset"]; usleep(1500000);
        for (NSString *w in @[@"this", @"is", @"a", @"start"]) {
            NSMutableArray *a = [NSMutableArray array];
            for (NSUInteger c = 0; c < w.length; c++) [a addObject:[NSValue valueWithCGPoint:[self mid:[w substringWithRange:NSMakeRange(c, 1)] in:self.letters]]];
            [a addObject:[NSValue valueWithCGPoint:[self mid:@"space" in:self.letters]]]; [self play:a];
        }
        whole = [[self settle:1][@"text"] caseInsensitiveCompare:@"this is a start "] == NSOrderedSame ? whole + 1 : 0;
    }
    NSLog(@"warm after %d starts, whole %d", starts, whole);
    for (NSDictionary *tr in trials) for (int attempt = 1; attempt <= 3; attempt++) @autoreleasepool {
        [self send:@"reset"]; usleep(900000 * attempt);
        self.interval = tr[@"interval_ms"] ? [tr[@"interval_ms"] doubleValue] / 1000 : interval0;
        self.contact = tr[@"contact_ms"] ? [tr[@"contact_ms"] doubleValue] / 1000 : contact0;
        BOOL num = NO; NSMutableArray *seg = [NSMutableArray array]; int taps = 0; CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(), typing = 0;
        #define FLUSH do { CFAbsoluteTime a_ = CFAbsoluteTimeGetCurrent(); [self play:seg]; typing += CFAbsoluteTimeGetCurrent() - a_; [seg removeAllObjects]; } while (0)
        for (NSArray *tap in tr[@"taps"]) {
            NSString *k = tap[0]; double dx = tap.count > 1 ? [tap[1] doubleValue] : 0, dy = tap.count > 2 ? [tap[2] doubleValue] : 0;
            if ([k hasPrefix:@"shot:"]) { FLUSH; [self settle:quiet]; [self shot:[k substringFromIndex:5]]; continue; }
            if ([k hasPrefix:@"wait:"]) { FLUSH; usleep([[k substringFromIndex:5] doubleValue] * 1e6); continue; }
            if ([k isEqual:@"tree"]) { FLUSH; [app.debugDescription writeToFile:[outPath stringByAppendingFormat:@".%@.tree.txt", tr[@"id"]] atomically:YES encoding:NSUTF8StringEncoding error:nil]; continue; }
            if ([k isEqual:@"pt"]) { [seg addObject:[NSValue valueWithCGPoint:CGPointMake(dx, dy)]]; continue; }
            if ([k hasPrefix:@"bar:"]) { // third 0, 1 or 2 of the suggestion bar; the height is an estimate from the top row
                CGPoint q0 = [self mid:@"q" in:self.letters]; double n = [[k substringFromIndex:4] doubleValue];
                [seg addObject:[NSValue valueWithCGPoint:CGPointMake(sc.size.width * (2 * n + 1) / 6, q0.y - 1.05 * self.pitchY)]]; continue;
            }
            if ([k hasPrefix:@"word:"]) { // tap word n in the text itself
                FLUSH; [self settle:quiet]; NSArray *w = [self send:@"rect" word:[[k substringFromIndex:5] intValue]][@"point"];
                if (w.count == 2) [seg addObject:[NSValue valueWithCGPoint:CGPointMake([w[0] doubleValue], [w[1] doubleValue])]];
                continue;
            }
            k = k.lowercaseString; if ([k isEqual:@" "]) k = @"space";
            BOOL shared = [@[@"space", @"delete", @"return"] containsObject:k];
            BOOL isNum = !shared && !self.letters[k];
            if (!shared && isNum != num) { [seg addObject:[NSValue valueWithCGPoint:[self mid:@"more" in:num ? self.numbers : self.letters]]]; num = isNum; }
            CGPoint c = [self mid:k in:num ? self.numbers : self.letters];
            [seg addObject:[NSValue valueWithCGPoint:CGPointMake(c.x + dx * self.pitchX, c.y + dy * self.pitchY)]]; taps++;
            if ([k isEqual:@"space"] || [k isEqual:@"'"]) num = NO; // the keyboard goes back to letters by itself
        }
        FLUSH;
        NSDictionary *a = [self settle:quiet];
        int lost = [self missing:tr[@"taps"] log:a[@"log"]];
        if (ours && [app.buttons[@"Full-width keyboard"].firstMatch exists]) { // it changed its own layout: show how
            [self shot:[NSString stringWithFormat:@"narrow-%@-%d-%d", tr[@"id"], (int)(interval0 * 1000), attempt]];
            [app.buttons[@"Full-width keyboard"].firstMatch tap]; sleep(1);
        }
        if (lost > 0 && attempt < 3) continue;
        // last state after each space, before the next letter: shows later changes to earlier words
        NSMutableArray *after = [NSMutableArray array]; NSArray *log = a[@"log"];
        for (NSUInteger i = 0; i < log.count; i++) {
            NSString *s = log[i][1]; if (![s hasSuffix:@" "]) continue;
            if (i + 1 < log.count && [log[i + 1][1] hasSuffix:@" "]) continue;
            [after addObject:s];
        }
        NSMutableDictionary *o = [@{@"id": tr[@"id"], @"text": a[@"text"] ?: @"", @"after_space": after, @"taps": @(taps), @"attempt": @(attempt), @"lost": @(lost),
            @"typing_s": @(round(typing * 1000) / 1000), @"trial_s": @(round((CFAbsoluteTimeGetCurrent() - t0) * 1000) / 1000)} mutableCopy];
        if ([[self env:@"PFT_LOG" or:@"0"] boolValue]) o[@"log"] = log;
        NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:o options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil] mutableCopy];
        [line appendBytes:"\n" length:1]; [fh writeData:line]; break;
    }
    [fh closeFile];
}
- (void)shot:(NSString *)name {
    NSString *d = [self env:@"PFT_SHOTS" or:@""]; if (!d.length) return;
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation writeToFile:[d stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}
@end
