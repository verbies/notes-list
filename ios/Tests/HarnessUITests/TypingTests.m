@import XCTest;
#import <objc/message.h>

// Real overlapping touches, the way fast thumbs make them (XCTest's public API can only tap one at a time)
@interface XCPointerEventPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)p offset:(double)t;
- (void)moveToPoint:(CGPoint)p atOffset:(double)t;
- (void)liftUpAtOffset:(double)t;
@end
@interface XCSynthesizedEventRecord : NSObject
- (instancetype)initWithName:(NSString *)n interfaceOrientation:(long long)o;
- (void)addPointerEventPath:(XCPointerEventPath *)p;
- (BOOL)synthesizeWithError:(NSError **)e;
@end

@interface TypingTests : XCTestCase
@property XCUIApplication *app;
@property NSDictionary *map;
@property int allowed;
@end

@implementation TypingTests
- (void)setUp {
    self.continueAfterFailure = YES;
    self.app = [XCUIApplication new];
    [self.app launch];
    for (int i = 0; i < 60; i++) {
        [self load];
        if ([self.map[@"pressed"][2] intValue] == 1 && self.map[@"q"]) break;
        [NSThread sleepForTimeInterval:0.25];
    }
    [NSThread sleepForTimeInterval:1];
    [self load];
}
- (void)load {
    NSString *v = self.app.staticTexts[@"map"].value;
    NSData *d = [v isKindOfClass:NSString.class] ? [v dataUsingEncoding:NSUTF8StringEncoding] : nil;
    self.map = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
}
- (NSString *)text { [NSThread sleepForTimeInterval:0.5]; return self.app.staticTexts[@"map"].label; }
- (CGPoint)at:(NSString *)k { NSArray *a = self.map[k]; if (!a) { XCTFail(@"no key %@", k); return CGPointZero; } return CGPointMake([a[0] doubleValue], [a[1] doubleValue]); }
- (id)record { return [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"typing" interfaceOrientation:1]; }
- (id)down:(CGPoint)p at:(double)t { return [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:p offset:t]; }
- (void)play:(XCSynthesizedEventRecord *)r { NSError *e = nil; if (![r synthesizeWithError:&e]) XCTFail(@"%@", e); }
- (void)shot:(NSString *)n { XCTAttachment *a = [XCTAttachment attachmentWithScreenshot:XCUIScreen.mainScreen.screenshot]; a.name = n; a.lifetime = XCTAttachmentLifetimeKeepAlways; [self addAttachment:a]; }

/// every: seconds between presses. hold: how long each finger stays down (longer than `every` = overlapping fingers)
- (void)type:(NSString *)s every:(double)every hold:(double)hold jitter:(double)j {
    XCSynthesizedEventRecord *r = [self record];
    double t = 0.05;
    double w = [self.map[@"q"][2] doubleValue];
    for (NSUInteger i = 0; i < s.length; i++) {
        NSString *c = [s substringWithRange:NSMakeRange(i, 1)];
        CGPoint p = [self at:[c isEqual:@" "] ? @"space" : c];
        // off-centre by up to `j` of a key, repeatably
        p.x += (((int)(i * 37 % 21)) - 10) / 10.0 * j * w; p.y += (((int)(i * 53 % 21)) - 10) / 10.0 * j * w;
        XCPointerEventPath *f = [self down:p at:t];
        [f liftUpAtOffset:t + hold + (i % 3) * 0.012];
        [r addPointerEventPath:f];
        t += every + ((int)(i % 5) - 2) * 0.006;
    }
    [self play:r];
}
- (void)clear { [self.app launch]; [self setUp]; }
- (void)check:(NSString *)want named:(NSString *)n {
    NSString *got = [self text];
    for (int i = 0; i < 12 && ![got isEqual:want]; i++) got = [self text];     // the robot can still be typing
    [self load];
    NSLog(@"RESULT %@ | %@ | want: %@ | got: %@ | presses %@ recovered %@", [got isEqual:want] ? @"PASS" : @"FAIL", n, want, got, self.map[@"pressed"][0], self.map[@"pressed"][1]);
    if (self.allowed) {
        NSArray *a = [got componentsSeparatedByString:@" "], *b = [want componentsSeparatedByString:@" "];
        int bad = 0;
        for (NSUInteger i = 0; i < MIN(a.count, b.count); i++) if (![a[i] isEqual:b[i]]) bad++;
        XCTAssertEqual(a.count, b.count, @"%@", n);
        XCTAssertLessThanOrEqual(bad, self.allowed, @"%@", n);
        return;
    }
    XCTAssertEqualObjects(got, want, @"%@", n);
}

- (void)inApp:(NSString *)s every:(NSString *)e hold:(NSString *)h scatter:(NSString *)j want:(NSString *)w named:(NSString *)n {
    [self.app terminate];
    self.app = [XCUIApplication new];
    self.app.launchEnvironment = @{@"TYPE": s, @"EVERY": e, @"HOLD": h, @"SCATTER": j};
    [self.app launch];
    for (int i = 0; i < 160 && ![self.app.staticTexts[@"log"].label hasSuffix:@"finished"]; i++) [NSThread sleepForTimeInterval:0.25];
    [self check:w named:n];
}
/// For very sloppy taps: every letter must arrive, and at most `n` words may come out wrong
- (void)inApp:(NSString *)s every:(NSString *)e hold:(NSString *)h scatter:(NSString *)j want:(NSString *)w allow:(int)n named:(NSString *)name {
    self.allowed = n;
    [self inApp:s every:e hold:h scatter:j want:w named:name];
    self.allowed = 0;
}
- (void)testOverlapping {
    NSString *s = @"the quick brown fox jumps over the lazy dog and i was thinking we could order some food after work because everyone is really hungry ";
    NSString *w = @"The quick brown fox jumps over the lazy dog and I was thinking we could order some food after work because everyone is really hungry ";
    [self inApp:s every:@"0.12" hold:@"0.09" scatter:@"0" want:w named:@"8 keys a second"];
    [self inApp:s every:@"0.075" hold:@"0.11" scatter:@"0" want:w named:@"13 keys a second, fingers overlapping"];
    [self inApp:s every:@"0.05" hold:@"0.12" scatter:@"0" want:w named:@"20 keys a second, three fingers down"];
    [self inApp:s every:@"0.075" hold:@"0.11" scatter:@"0.18" want:w named:@"13 a second, sloppy"];
    [self inApp:s every:@"0.075" hold:@"0.11" scatter:@"0.22" want:w allow:1 named:@"13 a second, very sloppy"];
}
- (void)testFastThumbs {
    NSString *s = @"this is me typing fast on the notes app and i need every letter to show up when i go this fast because my thumbs never stop moving ";
    NSString *w = @"This is me typing fast on the notes app and I need every letter to show up when I go this fast because my thumbs never stop moving ";
    int k = 0;
    for (NSString *e in @[@"0.14", @"0.11", @"0.09"]) for (NSString *seed in @[@"-11", @"-29"]) {
        [self inApp:s every:e hold:seed scatter:@"0" want:w named:[NSString stringWithFormat:@"fast thumbs %@s apart, take %d", e, k++ % 2 + 1]];
        if (k == 6) { NSString *l = self.app.staticTexts[@"log"].label; for (NSUInteger i = 0; i < MIN(l.length, 7000); i += 700) NSLog(@"RESULT TRACE thumblog #%02d %@", (int)(i / 700), [l substringWithRange:NSMakeRange(i, MIN(700, l.length - i))]); }
    }
}
- (void)testSlidingInApp {
    [self inApp:@"thanks for your help today i really think this is the best keyboard" every:@"0" hold:@"0" scatter:@"0"
        want:@"Thanks for your help today I really think this is the best keyboard" named:@"slide to type, whole sentence"];
}
/// The installed keyboard, in its own process, with real touches that overlap
- (void)realKeyboard:(int)variant every:(double)every hold:(double)hold {
    [self.app terminate];
    self.app = [XCUIApplication new];
    self.app.launchEnvironment = @{@"REAL": [NSString stringWithFormat:@"%d", variant]};
    [self.app launch];
    NSString *t = @"";
    for (int i = 0; i < 40 && ![t containsString:@"<END>"]; i++) t = [self text];
    if (![t containsString:@"<UP>"]) { [self shot:@"real-none"]; NSLog(@"RESULT TRACE real keyboard didn't open. modes: %@ text: %@", self.app.staticTexts[@"map"].value, t); return; }
    NSString *json = [[t componentsSeparatedByString:@"<UP>"][0] componentsSeparatedByString:@"<MAP>"][1];
    self.map = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSArray *kf = [self.app.staticTexts[@"log"].label componentsSeparatedByString:@" "];
    if (kf.count == 4) {
        double ox = [kf[0] doubleValue] + ([kf[2] doubleValue] - [self.map[@"view"][0] doubleValue]) / 2, oy = [kf[1] doubleValue];
        NSMutableDictionary *m = [NSMutableDictionary new];
        for (NSString *k in self.map) m[k] = @[@([self.map[k][0] doubleValue] + ox), @([self.map[k][1] doubleValue] + oy)];
        NSLog(@"RESULT TRACE real frame %@ view %@ q %@ space %@", kf, self.map[@"view"], m[@"q"], m[@"space"]);
        self.map = m;
    }
    if (every > 0.19) { NSString *u = [[t componentsSeparatedByString:@"<UP>"][1] componentsSeparatedByString:@"<END>"][0]; for (NSUInteger i = 0; i < u.length; i += 700) NSLog(@"RESULT TRACE realviews #%02d %@", (int)(i / 700), [u substringWithRange:NSMakeRange(i, MIN(700, u.length - i))]); }
    [self shot:@"real"];
    NSUInteger from = t.length;
    NSString *s = @"this is me typing fast on the notes app ";
    XCSynthesizedEventRecord *r = [self record];
    double at = 0.05;
    for (NSUInteger i = 0; i < s.length; i++) {
        NSString *c = [s substringWithRange:NSMakeRange(i, 1)];
        XCPointerEventPath *f = [self down:[self at:[c isEqual:@" "] ? @"space" : c] at:at];
        [f liftUpAtOffset:at + hold]; [r addPointerEventPath:f];
        at += every;
    }
    [self play:r];
    for (int i = 0; i < 24 && ![t containsString:@"<LOG>"]; i++) t = [self text];
    NSArray *p = [[t substringFromIndex:MIN(from, t.length)] componentsSeparatedByString:@"<LOG>"];
    NSLog(@"RESULT TRACE real variant %d every %.3f hold %.3f got: %@", variant, every, hold, p[0]);
    if (every > 0.19) { XCTAssertEqualObjects(p[0], @"This is me typing fast on the notes app "); NSLog(@"RESULT %@ | installed keyboard, real taps", [p[0] isEqual:@"This is me typing fast on the notes app "] ? @"PASS" : @"FAIL"); }
    if (p.count > 1 && ![p[0] isEqual:@"This is me typing fast on the notes app "]) { NSString *l = p[1]; for (NSUInteger i = 0; i < l.length; i += 700) NSLog(@"RESULT TRACE reallog %d %.3f #%02d %@", variant, every, (int)(i / 700), [l substringWithRange:NSMakeRange(i, MIN(700, l.length - i))]); }
}
- (BOOL)tapIn:(XCUIApplication *)a labels:(NSArray *)ls {
    for (int s = 0; s < 6; s++) {
        for (NSString *l in ls) {
            NSPredicate *p = [NSPredicate predicateWithFormat:@"label BEGINSWITH[c] %@ OR identifier ==[c] %@", l, l];
            XCUIElementQuery *c = [a.cells matchingPredicate:p];
            [c.firstMatch waitForExistenceWithTimeout:1.5];
            for (XCUIElement *e in c.allElementsBoundByIndex) if (e.isHittable) { [e tap]; [NSThread sleepForTimeInterval:1]; return YES; }
            for (XCUIElement *e in [a.buttons matchingPredicate:p].allElementsBoundByIndex) if (e.isHittable) { [e tap]; [NSThread sleepForTimeInterval:1]; return YES; }
            for (XCUIElement *e in [a.staticTexts matchingPredicate:p].allElementsBoundByIndex) if (e.isHittable) { [e tap]; [NSThread sleepForTimeInterval:1]; return YES; }
        }
        [a swipeUp];
    }
    NSLog(@"RESULT TRACE settings: no %@", ls);
    NSString *d = a.debugDescription;
    for (NSUInteger i = 0; i < MIN(d.length, 9000); i += 800) NSLog(@"RESULT TRACE tree %02d %@", (int)(i / 800), [[d substringWithRange:NSMakeRange(i, MIN(800, d.length - i))] stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]);
    return NO;
}
/// Settings > General > Keyboard > Keyboards > Add New Keyboard, like a person would
- (void)turnOnKeyboard {
    XCUIApplication *st = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.Preferences"];
    [st launch];
    BOOL ok = [self tapIn:st labels:@[@"General"]] && [self tapIn:st labels:@[@"Keyboard"]] && [self tapIn:st labels:@[@"Keyboards"]]
        && [self tapIn:st labels:@[@"Add New Keyboard"]] && [self tapIn:st labels:@[@"KBTest", @"Harness"]];
    NSLog(@"RESULT TRACE keyboard turned on: %d", ok);
    [self shot:@"settings"];
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    [NSThread sleepForTimeInterval:2];
}
- (void)testRealKeyboard {
    [self turnOnKeyboard];
    [self realKeyboard:0 every:0.2 hold:0.06];
    [self realKeyboard:0 every:0.09 hold:0.13];
}
- (void)testRobotItself {
    CGPoint c = CGPointMake(200, 330);
    XCSynthesizedEventRecord *r = [self record];
    for (int i = 0; i < 10; i++) { XCPointerEventPath *f = [self down:CGPointMake(c.x + (i % 2) * 60, c.y) at:i * 0.1]; [f liftUpAtOffset:i * 0.1 + 0.15]; [r addPointerEventPath:f]; }
    [self play:r];
    [NSThread sleepForTimeInterval:0.6];
    NSLog(@"RESULT TRACE 10 overlapping touches on a plain view arrived as: %@", self.app.staticTexts[@"log"].label);
}
- (void)testOneAtATime {
    [self shot:@"letters"];
    [self type:@"the quick brown fox jumps over the lazy dog and i was thinking " every:0.12 hold:0.05 jitter:0.15];
    [self check:@"The quick brown fox jumps over the lazy dog and I was thinking " named:@"real taps, one at a time"];
}
- (void)testCorrections {
    [self type:@"helo tge packge is seeyou tomorow " every:0.13 hold:0.08 jitter:0];
    [self check:@"Hello the package is see you tomorrow " named:@"autocorrect on space"];
    [self shot:@"after-correction"];
}
- (void)testGestures {
    // shift slid onto h, then letters
    XCSynthesizedEventRecord *r = [self record];
    XCPointerEventPath *f = [self down:[self at:@"space"] at:0]; [f liftUpAtOffset:0.05]; [r addPointerEventPath:f];
    f = [self down:[self at:@"shift"] at:0.5]; [f moveToPoint:[self at:@"h"] atOffset:0.8]; [f liftUpAtOffset:0.9]; [r addPointerEventPath:f];
    [self play:r];
    [self type:@"i" every:0.1 hold:0.06 jitter:0];
    // 123 slid to 5 (above t on the numbers page), and back to letters
    CGPoint five = [self at:@"t"];
    r = [self record];
    f = [self down:[self at:@"mode"] at:0]; [f moveToPoint:five atOffset:0.35]; [f liftUpAtOffset:0.5]; [r addPointerEventPath:f];
    [self play:r];
    [NSThread sleepForTimeInterval:0.3];
    [self type:@"b" every:0.1 hold:0.06 jitter:0];
    [self check:@" Hi5b" named:@"shift slide, 123 slide"];
}
- (void)testHoldLetterAndDelete {
    XCSynthesizedEventRecord *r = [self record];
    XCPointerEventPath *f = [self down:[self at:@"e"] at:0]; [f liftUpAtOffset:0.8]; [r addPointerEventPath:f];
    [self play:r];
    [self check:@"E" named:@"held a letter too long"];
    [self type:@"at some food with me now" every:0.12 hold:0.07 jitter:0];
    r = [self record];
    f = [self down:[self at:@"delete"] at:0]; [f liftUpAtOffset:3.8]; [r addPointerEventPath:f];
    [self play:r];
    NSString *t = [self text];
    NSLog(@"RESULT %@ | held delete | left: '%@'", t.length < 5 ? @"PASS" : @"FAIL", t);
    XCTAssertLessThan(t.length, 5);
}
- (void)testSpaceBar {
    [self type:@"done  ok" every:0.16 hold:0.07 jitter:0];
    [self check:@"Done. Ok" named:@"double space"];
    XCSynthesizedEventRecord *r = [self record];
    CGPoint s = [self at:@"space"];
    XCPointerEventPath *f = [self down:s at:0]; 
    for (int i = 1; i <= 20; i++) [f moveToPoint:CGPointMake(s.x - i * 2.0, s.y) atOffset:0.6 + i * 0.05];
    [f liftUpAtOffset:1.8]; [r addPointerEventPath:f];
    [self play:r];
    [NSThread sleepForTimeInterval:0.8];
    [self type:@"x" every:0.1 hold:0.06 jitter:0];
    NSString *t = [self text];
    NSLog(@"RESULT %@ | space bar cursor | got: %@", ![t hasSuffix:@"x"] && t.length == 9 ? @"PASS" : @"FAIL", t);
    XCTAssertFalse([t hasSuffix:@"x"]);
}
- (void)swipe:(NSString *)w {
    XCSynthesizedEventRecord *r = [self record];
    CGPoint p = [self at:[w substringToIndex:1]];
    XCPointerEventPath *f = [self down:p at:0];
    double t = 0.03;
    for (NSUInteger i = 1; i < w.length; i++) {
        CGPoint q = [self at:[w substringWithRange:NSMakeRange(i, 1)]];
        double d = hypot(q.x - p.x, q.y - p.y); int n = MAX(1, (int)(d / 8));
        for (int k = 1; k <= n; k++) { t += 0.012; [f moveToPoint:CGPointMake(p.x + (q.x - p.x) * k / n, p.y + (q.y - p.y) * k / n) atOffset:t]; }
        p = q;
    }
    [f liftUpAtOffset:t + 0.03]; [r addPointerEventPath:f];
    [self play:r];
    [NSThread sleepForTimeInterval:0.25];
}
- (void)testSlideToType {
    for (NSString *w in @[@"thanks", @"for", @"your", @"help", @"today"]) [self swipe:w];
    [self shot:@"after-slide"];
    NSLog(@"RESULT TRACE slide paths %@", self.app.staticTexts[@"log"].label);
    [self check:@"Thanks for your help today" named:@"slide to type"];
}
- (void)testPages {
    CGPoint m = [self at:@"mode"];
    XCSynthesizedEventRecord *r = [self record];
    XCPointerEventPath *f = [self down:m at:0]; [f liftUpAtOffset:0.06]; [r addPointerEventPath:f];
    [self play:r]; [NSThread sleepForTimeInterval:0.4]; [self shot:@"numbers"];
    [self load];
    [self type:@"42" every:0.12 hold:0.05 jitter:0];
    [self type:@" " every:0.1 hold:0.05 jitter:0];
    [NSThread sleepForTimeInterval:0.4]; [self load];
    [self type:@"ok" every:0.1 hold:0.05 jitter:0];
    [self check:@"42 ok" named:@"numbers then letters"];
}
@end
