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
    [self load];
    NSLog(@"RESULT %@ | %@ | want: %@ | got: %@ | presses %@ recovered %@", [got isEqual:want] ? @"PASS" : @"FAIL", n, want, got, self.map[@"pressed"][0], self.map[@"pressed"][1]);
    if (![got isEqual:want]) NSLog(@"RESULT TRACE %@ | %@", n, self.app.staticTexts[@"log"].label);
    XCTAssertEqualObjects(got, want, @"%@", n);
}

- (void)testFastTwoThumbs {
    NSString *s = @"the quick brown fox jumps over the lazy dog and i was thinking we could order some food";
    [self shot:@"letters"];
    [self type:s every:0.12 hold:0.09 jitter:0.15];
    [self check:@"The quick brown fox jumps over the lazy dog and I was thinking we could order some food" named:@"8 keys a second"];
}
- (void)testVeryFastOverlapping {
    NSString *s = @"the quick brown fox jumps over the lazy dog and i was thinking we could order some food";
    [self type:s every:0.075 hold:0.1 jitter:0.2];
    [self check:@"The quick brown fox jumps over the lazy dog and I was thinking we could order some food" named:@"13 keys a second, fingers overlapping"];
}
- (void)testBurst {
    [self type:@"people will really need all of these letters appearing quickly" every:0.05 hold:0.085 jitter:0.1];
    [self check:@"People will really need all of these letters appearing quickly" named:@"20 keys a second"];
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
    // hold shift, tap two letters with the other thumb
    r = [self record];
    f = [self down:[self at:@"shift"] at:0]; [f liftUpAtOffset:1.0]; [r addPointerEventPath:f];
    f = [self down:[self at:@"o"] at:0.4]; [f liftUpAtOffset:0.46]; [r addPointerEventPath:f];
    f = [self down:[self at:@"k"] at:0.7]; [f liftUpAtOffset:0.76]; [r addPointerEventPath:f];
    [self play:r];
    [self type:@"a" every:0.1 hold:0.06 jitter:0];
    // 123 slid to 5 (above t on the numbers page), and back to letters
    CGPoint five = [self at:@"t"];
    r = [self record];
    f = [self down:[self at:@"mode"] at:0]; [f moveToPoint:five atOffset:0.35]; [f liftUpAtOffset:0.5]; [r addPointerEventPath:f];
    [self play:r];
    [NSThread sleepForTimeInterval:0.3];
    [self type:@"b" every:0.1 hold:0.06 jitter:0];
    [self check:@" HiOKa5b" named:@"shift slide, shift hold, 123 slide"];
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
    [self check:@"Thanks for your help today" named:@"slide to type"];
}
- (void)testPages {
    CGPoint m = [self at:@"mode"];
    XCSynthesizedEventRecord *r = [self record];
    XCPointerEventPath *f = [self down:m at:0]; [f liftUpAtOffset:0.06]; [r addPointerEventPath:f];
    [self play:r]; [NSThread sleepForTimeInterval:0.4]; [self shot:@"numbers"];
    [self load];
    [self type:@"42" every:0.09 hold:0.1 jitter:0];
    [self type:@" " every:0.1 hold:0.05 jitter:0];
    [NSThread sleepForTimeInterval:0.4]; [self load];
    [self type:@"ok" every:0.1 hold:0.05 jitter:0];
    [self check:@"42 ok" named:@"numbers then letters"];
}
@end
