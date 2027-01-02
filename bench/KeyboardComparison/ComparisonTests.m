#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>

// XCTest's public drag API only supports one straight segment. Bind the same
// multipoint event interface used by WebDriverAgent in the UI test runner only.
// Never link these declarations into the keyboard or the shipping app.
@protocol Finger
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(NSTimeInterval)time;
- (void)moveToPoint:(CGPoint)point atOffset:(NSTimeInterval)time;
- (void)liftUpAtOffset:(NSTimeInterval)time;
@end
@protocol InputRecord
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(UIInterfaceOrientation)o;
- (instancetype)initWithName:(NSString *)name displayID:(unsigned long long)display interfaceOrientation:(UIInterfaceOrientation)o;
- (void)addPointerEventPath:(id)path;
@end
@protocol EventSink
- (void)synthesizeEvent:(id)record completion:(void (^)(BOOL, NSError *))handler;
@end
@interface XCUIDevice (Comparison)
- (id<EventSink>)eventSynthesizer;
@end
@interface XCUIElement (Comparison)
- (long long)displayID;
@end

static CGPoint center(CGRect frame) {
    return CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
}

@interface ComparisonTests : XCTestCase
@property(nonatomic, strong) XCUIApplication *host;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *keys;
@property(nonatomic, copy) NSString *engine;
@property(nonatomic) NSInteger pace;
@end

@implementation ComparisonTests

- (void)picture:(NSString *)name {
    XCTAttachment *shot = [XCTAttachment attachmentWithScreenshot:XCUIScreen.mainScreen.screenshot];
    shot.name = [NSString stringWithFormat:@"%@-%@", self.engine, name];
    shot.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:shot];
}

- (void)locateKeys:(BOOL)flow {
    self.keys = [NSMutableDictionary dictionary];
    if (flow) {
        XCUIElement *label = self.host.staticTexts[@"keyboardMap"];
        for (int i = 0; i < 15 && self.keys.count < 27; i++) {
            NSString *json = label.value;
            if ([json isKindOfClass:NSString.class] && [json hasPrefix:@"{"]) {
                NSDictionary *map = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                    options:0 error:nil];
                for (NSString *key in map) {
                    NSArray *p = map[key];
                    self.keys[key.lowercaseString] = [NSValue valueWithCGPoint:CGPointMake([p[0] doubleValue], [p[1] doubleValue])];
                }
            }
            if (self.keys.count < 27) [NSThread sleepForTimeInterval:0.3];
        }
    } else {
        XCUIElement *keyboard = self.host.keyboards.firstMatch;
        [keyboard waitForExistenceWithTimeout:15];
        for (NSString *button in @[@"Continue", @"Not Now", @"OK"]) {
            XCUIElement *element = self.host.buttons[button];
            if (element.exists && element.hittable) [element tap];
        }
        XCTAssertTrue(keyboard.exists, @"Software keyboard must be visible");
        // Obtain all centers in one accessibility snapshot, with no guessed coordinates.
        NSMutableArray *nodes = [NSMutableArray arrayWithObject:[keyboard snapshotWithError:nil]];
        while (nodes.count) {
            id<XCUIElementSnapshot> node = nodes.lastObject;
            [nodes removeLastObject];
            [nodes addObjectsFromArray:node.children];
            if (node.elementType != XCUIElementTypeKey) continue;
            for (NSString *key in @[node.label.lowercaseString ?: @"", node.identifier.lowercaseString ?: @""]) {
                if ((key.length == 1 && [@"abcdefghijklmnopqrstuvwxyz" containsString:key]) || [key isEqual:@"space"]) {
                    self.keys[key] = [NSValue valueWithCGPoint:center(node.frame)];
                }
            }
        }
        for (NSString *key in [@"q w e r t y u i o p a s d f g h j k l z x c v b n m space" componentsSeparatedByString:@" "]) {
            if (self.keys[key]) continue;
            XCUIElement *k = keyboard.keys[key];
            if (!k.exists) k = keyboard.keys[key.uppercaseString];
            if (k.exists) self.keys[key] = [NSValue valueWithCGPoint:center(k.frame)];
        }
    }
    NSLog(@"BENCH_KEYS %@ %@", self.engine, [self.keys.description stringByReplacingOccurrencesOfString:@"\n" withString:@" "]);
    [self picture:@"keyboard"];
    XCTAssertEqual(self.keys.count, 27, @"Letters and Space must all be visible");
    XCTAssertGreaterThan(self.keys[@"space"].CGPointValue.y, self.keys[@"b"].CGPointValue.y);
}

- (void)addPath:(NSArray<NSValue *> *)points to:(id<InputRecord>)record at:(double *)time curved:(BOOL)curved {
    id<Finger> path = [(id<Finger>)[NSClassFromString(@"XCPointerEventPath") alloc]
                        initForTouchAtPoint:points.firstObject.CGPointValue offset:*time];
    *time += points.count == 1 ? 0.050 : 0.025;
    for (NSUInteger i = 1; i < points.count; i++) {
        CGPoint a = points[i-1].CGPointValue, b = points[i].CGPointValue;
        double length = hypot(b.x-a.x, b.y-a.y);
        if (length < 1 && !curved) continue;
        // Give the simulator time to render direction changes. A sparse
        // sample variant also checks for dropped events under heavy load.
        double duration;
        switch (self.pace) {
            case 1: duration = 0.105 + length / 820; break;
            case 2: duration = 0.135 + length / 650; break;
            case 3: duration = 0.210 + length / 390; break;
            case 4: duration = 0.025 + length / 2050; break;
            default: duration = 0.045 + length / 1550; break;
        }
        int steps = self.pace == 2 && !curved ? 2 : MAX(3, (int)ceil(duration * 45));
        for (int j = 1; j <= steps; j++) {
            double k = (double)j / steps;
            double pos = self.pace == 2 ? k : k*k*(3-2*k);
            CGPoint p = CGPointMake(a.x+(b.x-a.x)*pos, a.y+(b.y-a.y)*pos);
            if (curved) {
                // A uniform cubic B-spline rounds the turns. Extrapolate
                // one point at each end to keep both endpoints fixed.
                CGPoint prev = i > 1 ? points[i-2].CGPointValue : CGPointMake(2*a.x-b.x, 2*a.y-b.y);
                CGPoint next = i+1 < points.count ? points[i+1].CGPointValue : CGPointMake(2*b.x-a.x, 2*b.y-a.y);
                double u = 1-k, w0 = u*u*u/6, w3 = k*k*k/6;
                double w1 = (4-6*k*k+3*k*k*k)/6, w2 = (4-6*u*u+3*u*u*u)/6;
                p = CGPointMake(prev.x*w0 + a.x*w1 + b.x*w2 + next.x*w3,
                                prev.y*w0 + a.y*w1 + b.y*w2 + next.y*w3);
            }
            [path moveToPoint:p atOffset:*time + duration*k];
        }
        *time += duration;
        if (self.pace == 2 || self.pace == 3) *time += 0.080;
    }
    if (points.count > 1) *time += 0.032;
    [path liftUpAtOffset:*time];
    [record addPointerEventPath:path];
    *time += points.count == 1 ? 0.10 : 0.85;
}

- (void)send:(NSString *)text mode:(NSString *)mode {
    Class cls = NSClassFromString(@"XCSynthesizedEventRecord");
    id<InputRecord> record = (id<InputRecord>)[cls alloc];
    UIInterfaceOrientation portrait = UIInterfaceOrientationPortrait;
    if ([cls instancesRespondToSelector:@selector(initWithName:displayID:interfaceOrientation:)]) {
        long long display = [self.host respondsToSelector:@selector(displayID)] ? self.host.displayID : 0;
        record = [record initWithName:@"Keyboard comparison" displayID:display interfaceOrientation:portrait];
    } else {
        record = [record initWithName:@"Keyboard comparison" interfaceOrientation:portrait];
    }
    double time = 0;
    BOOL swiping = [mode hasPrefix:@"swipe"];
    if (swiping) {
        CGFloat pitch = (self.keys[@"p"].CGPointValue.x - self.keys[@"q"].CGPointValue.x) / 9;
        CGFloat height = (self.keys[@"v"].CGPointValue.y - self.keys[@"r"].CGPointValue.y) / 2;
        NSMutableArray *path = [NSMutableArray array];
        for (NSUInteger i = 0; i < text.length; i++) {
            CGPoint point = self.keys[[text substringWithRange:NSMakeRange(i, 1)]].CGPointValue;
            if ([mode isEqual:@"swipe-offset"]) {
                point.x += pitch * (i % 2 == 0 ? 0.29 : -0.22);
                point.y += height * (i % 3 == 0 ? 0.21 : -0.16);
            }
            [path addObject:[NSValue valueWithCGPoint:point]];
        }
        [self addPath:path to:record at:&time curved:[mode isEqual:@"swipe-curve"]];
    } else {
        NSString *taps = [text stringByAppendingString:@" "];
        for (NSUInteger i = 0; i < taps.length; i++) {
            NSString *letter = [taps substringWithRange:NSMakeRange(i, 1)];
            [self addPath:@[self.keys[[letter isEqual:@" "] ? @"space" : letter]] to:record at:&time curved:NO];
        }
    }
    XCTestExpectation *finished = [self expectationWithDescription:@"All finger paths delivered"];
    __block NSError *problem = nil;
    __block BOOL delivered = NO;
    [XCUIDevice.sharedDevice.eventSynthesizer synthesizeEvent:record completion:^(BOOL ok, NSError *error) {
        problem = error;
        delivered = ok;
        [finished fulfill];
    }];
    [self waitForExpectationsWithTimeout:time+15 handler:nil];
    XCTAssertNil(problem);
    XCTAssertTrue(delivered);
    [NSThread sleepForTimeInterval:swiping ? 0.85 : 0.55];
}

- (NSString *)trial:(NSString *)text mode:(NSString *)mode field:(XCUIElement *)field {
    [self.host.buttons[@"resetField"] tap];
    [NSThread sleepForTimeInterval:0.16];
    XCTAssertEqualObjects(field.value ?: @"", @"", @"Reset did not clear the last trial");
    if ([mode hasPrefix:@"swipe"] && [text containsString:@" "]) {
        // One XCTest event record per finger lift. Read the field between
        // words so a replaced first word can be distinguished from a miss.
        for (NSString *word in [text componentsSeparatedByString:@" "]) {
            [self send:word mode:mode];
            NSLog(@"PF_WORD %@ %@ %@ after %@ -> [%@]", self.engine, mode, text, word, field.value);
        }
    } else {
        [self send:text mode:mode];
    }
    return field.value ?: @"";
}

// Use unscored practice words with different interiors, including two with
// the same endpoints. Select timing on Apple before seeing any scored swipes.
// Repeat the identical practice block on Flow without changing that timing.
- (void)practice:(XCUIElement *)field {
    NSInteger chosen = self.pace, best = -1;
    for (NSInteger pace = 1; pace <= 4; pace++) {
        self.pace = pace;
        NSInteger hits = 0;
        for (NSString *word in @[@"home", @"hope", @"rain", @"test"]) {
            NSString *actual = [self trial:word mode:@"swipe" field:field];
            NSLog(@"PF_PROBE %@ pace=%ld %@ -> [%@]", self.engine, (long)pace, word, actual);
            if ([[actual.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                 isEqualToString:word]) hits++;
        }
        if ([self.engine isEqual:@"Apple"] && hits > best) {
            best = hits;
            chosen = pace;
        }
    }
    self.pace = chosen;
    NSLog(@"PF_PACE %@ %ld", self.engine, (long)chosen);
    for (NSString *word in @[@"we", @"to", @"up", @"or", @"it", @"me"]) {
        NSString *actual = [self trial:word mode:@"swipe" field:field];
        NSLog(@"PF_STRAIGHT %@ %@ -> [%@]", self.engine, word, actual);
    }
}

- (void)compare:(BOOL)flow {
    self.continueAfterFailure = NO;
    self.engine = flow ? @"Flow" : @"Apple";
    self.host = [XCUIApplication new];
    self.host.launchArguments = flow ? @[@"-personalFlow", @"YES"] : @[];
    [self.host launch];
    XCUIElement *field = self.host.textViews[@"sample"];
    XCTAssertTrue([field waitForExistenceWithTimeout:20]);
    [NSThread sleepForTimeInterval:1.8];
    [self locateKeys:flow];
    XCTAssertNotNil(NSClassFromString(@"XCPointerEventPath"));
    XCTAssertNotNil(NSClassFromString(@"XCSynthesizedEventRecord"));
    XCTAssertTrue([XCUIDevice.sharedDevice respondsToSelector:@selector(eventSynthesizer)]);
    NSArray *typos = @[@"teh|the", @"thw|the", @"becuase|because", @"havw|have", @"goign|going",
                       @"tomorow|tomorrow", @"dont|don't", @"thankyou|thank you", @"ineed|i need", @"woudl|would",
                       @"quuet|quiet", @"singel|single", @"wiht|with", @"yuo|you", @"hte|the",
                       @"shoudl|should", @"wrold|world", @"helllo|hello", @"recieve|receive", @"definately|definitely",
                       @"onmyway|on my way", @"letmeknow|let me know", @"pleasr|please", @"alot|a lot",
                       @"imgoing|i'm going", @"seeyou|see you", @"i havw|i have", @"the quuet|the quiet",
                       @"i cant|i can't", @"call tomorow|call tomorrow"];
    NSArray *controls = @[@"morning", @"world", @"ill", @"were", @"well", @"its", @"their", @"notebook",
                           @"already", @"today", @"message", @"someone"];
    NSArray *words = @[@"hello", @"world", @"morning", @"keyboard", @"today", @"message", @"please", @"tomorrow",
                       @"working", @"because", @"meeting", @"left", @"wood", @"water", @"really", @"great",
                       @"phone", @"family", @"quick", @"night", @"thanks", @"going", @"help", @"love",
                       @"good morning", @"take care", @"sounds good", @"call me", @"right now", @"on my way"];
    // New cases absent from the keyboard unit tests. Keep them separate
    // from the original comparison to make the results reproducible.
    NSArray *extra = @[@"adn|and", @"remeber|remember", @"latre|later", @"shcool|school", @"evry|every",
                       @"somthing|something", @"parkinf|parking", @"enogh|enough", @"seperate|separate",
                       @"dinmer|dinner", @"anyting|anything", @"almsot|almost"];
    NSArray *curves = @[@"street", @"school", @"dinner", @"bread", @"train", @"amazing",
                        @"computer", @"course", @"tired", @"listen", @"parking", @"travel"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *mode in @[@"tap", @"keep", @"swipe", @"swipe-offset", @"tap-extra", @"swipe-curve"]) {
        if ([mode isEqual:@"swipe"]) [self practice:field];
        NSArray *group = [mode isEqual:@"tap"] ? typos : ([mode isEqual:@"keep"] ? controls : words);
        if ([mode isEqual:@"tap-extra"]) group = extra;
        if ([mode isEqual:@"swipe-curve"]) group = curves;
        int i = 0;
        for (NSString *fixture in group) {
            NSArray *pair = [fixture componentsSeparatedByString:@"|"];
            NSString *actual = [self trial:pair.firstObject mode:mode field:field];
            NSDictionary *row = @{@"engine":self.engine, @"mode":mode, @"input":pair.firstObject,
                                  @"expected":pair.lastObject, @"actual":actual};
            [rows addObject:row];
            NSData *data = [NSJSONSerialization dataWithJSONObject:row options:0 error:nil];
            NSLog(@"PF_RESULT %@", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]);
            if (i == 0 || i == 25 || ([mode isEqual:@"swipe-offset"] && i == 11)
                || ([mode isEqual:@"tap"] && (i == 8 || i == 17))
                || ([mode isEqual:@"keep"] && i == 2)) [self picture:[NSString stringWithFormat:@"%@-%d", mode, i]];
            i++;
        }
    }
    XCTAttachment *json = [XCTAttachment attachmentWithData:[NSJSONSerialization dataWithJSONObject:rows options:0 error:nil]
                                       uniformTypeIdentifier:@"public.json"];
    json.name = [self.engine stringByAppendingString:@"-scores.json"];
    json.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:json];
    [self.host terminate];
}

- (void)testPairedKeyboards {
    [self compare:NO];
    [self compare:YES];
}
@end
