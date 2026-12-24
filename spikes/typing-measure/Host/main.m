// Plain text view. Commands come from the test through a file plus a Darwin notification.
#import <UIKit/UIKit.h>
#import <notify.h>

@interface VC : UIViewController <UITextViewDelegate>
@property UITextView *tv; @property NSMutableArray *log; @property CFAbsoluteTime t0; @property NSString *dir;
@end
@implementation VC
- (UITextView *)makeField {
    UITextView *t = [[UITextView alloc] initWithFrame:CGRectMake(12, 70, self.view.bounds.size.width - 24, 260)];
    t.font = [UIFont systemFontOfSize:20];
    t.accessibilityIdentifier = @"field";
    t.autocorrectionType = UITextAutocorrectionTypeYes;
    t.spellCheckingType = UITextSpellCheckingTypeYes;
    t.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    t.smartQuotesType = UITextSmartQuotesTypeNo;
    t.smartDashesType = UITextSmartDashesTypeNo;
    t.layer.borderWidth = 1; t.layer.borderColor = UIColor.lightGrayColor.CGColor;
    // HOST_NOLEARN=1: the private trait a private-browsing field uses, so the keyboard does not learn.
    if ([NSProcessInfo.processInfo.environment[@"HOST_NOLEARN"] boolValue]) {
        @try { [[t valueForKey:@"textInputTraits"] setValue:@NO forKey:@"learnsCorrections"]; }
        @catch (NSException *e) { NSLog(@"PFT nolearn failed %@", e); }
    }
    t.delegate = self;
    return t;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.dir = NSProcessInfo.processInfo.environment[@"PFT_DIR"];
    self.log = [NSMutableArray array]; self.t0 = CFAbsoluteTimeGetCurrent();
    self.tv = [self makeField]; [self.view addSubview:self.tv];
    int tok; notify_register_dispatch("pf.typing.cmd", &tok, dispatch_get_main_queue(), ^(int t) { [self command]; });
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; [self.tv becomeFirstResponder]; }
- (void)command {
    NSData *d = [NSData dataWithContentsOfFile:[self.dir stringByAppendingPathComponent:@"cmd.json"]];
    NSDictionary *c = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil; if (!c) return;
    NSString *op = c[@"op"];
    if ([op isEqual:@"reset"]) {
        self.tv.delegate = nil; [self.tv removeFromSuperview];
        self.tv = [self makeField]; [self.view addSubview:self.tv]; [self.tv becomeFirstResponder];
        self.log = [NSMutableArray array]; self.t0 = CFAbsoluteTimeGetCurrent();
    }
    NSArray *point = @[];
    if ([op isEqual:@"rect"]) {
        __block int n = 0; __block NSRange hit = NSMakeRange(NSNotFound, 0); int want = [c[@"word"] intValue]; NSString *s = self.tv.text;
        [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByWords usingBlock:^(NSString *w, NSRange r, NSRange e, BOOL *stop) {
            if (n++ == want) { hit = r; *stop = YES; } }];
        if (hit.location != NSNotFound) {
            UITextPosition *a = [self.tv positionFromPosition:self.tv.beginningOfDocument offset:hit.location], *b = [self.tv positionFromPosition:a offset:hit.length];
            CGRect q = [self.tv convertRect:[self.tv firstRectForRange:[self.tv textRangeFromPosition:a toPosition:b]] toView:nil];
            point = @[@(CGRectGetMidX(q)), @(CGRectGetMidY(q))];
        }
    }
    NSDictionary *ack = @{@"point": point,@"seq": c[@"seq"], @"text": self.tv.text ?: @"", @"log": self.log,
                          @"lang": self.tv.textInputMode.primaryLanguage ?: @""};
    [[NSJSONSerialization dataWithJSONObject:ack options:0 error:nil] writeToFile:[self.dir stringByAppendingPathComponent:@"ack.json"] atomically:YES];
}
- (void)textViewDidChange:(UITextView *)t {
    [self.log addObject:@[@((int)((CFAbsoluteTimeGetCurrent() - self.t0) * 1000)), t.text ?: @""]];
}
@end

@interface SD : UIResponder <UIWindowSceneDelegate> @property (strong) UIWindow *window; @end
@implementation SD
- (void)scene:(UIScene *)s willConnectToSession:(UISceneSession *)x options:(UISceneConnectionOptions *)o {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)s];
    self.window.rootViewController = [VC new]; [self.window makeKeyAndVisible];
}
@end
@interface AD : UIResponder <UIApplicationDelegate> @end
@implementation AD
- (UISceneConfiguration *)application:(UIApplication *)a configurationForConnectingSceneSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:nil sessionRole:s.role]; c.delegateClass = SD.class; return c;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AD.class)); } }
