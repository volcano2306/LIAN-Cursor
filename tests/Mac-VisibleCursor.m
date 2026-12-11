// Observe the WindowServer's displayed cursor in a separate foreground AppKit app.
// Run only on a disposable hosted Mac. Exit 77 means this session cannot observe it.
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdio.h>

enum { SampleSide = 40 };
static NSArray<NSString *> *Roles(void) {
    return @[@"Arrow", @"IBeam", @"Pointing", @"Grab", @"Grabbing"];
}
static NSArray<NSString *> *Keys(void) {
    return @[@"com.apple.coregraphics.Arrow", @"com.apple.coregraphics.IBeam",
             @"com.apple.cursor.13", @"com.apple.cursor.12", @"com.apple.cursor.11"];
}

// Compare pixels in premultiplied sRGB. Trim padding, keeping the hotspot
// relative to the visible image. Transparent RGB and Retina storage scale
// therefore do not disguise either a stock pointer or a shifted hotspot.
static CGContextRef Bitmap(void *bytes, size_t w, size_t h) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(bytes, w, h, 8, w * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    return ctx;
}

static NSDictionary *Sample(NSCursor *cursor) {
    NSImage *img = cursor.image;
    if (!img || img.size.width <= 0 || img.size.height <= 0) return nil;
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (!w || !h || w > 1024 || h > 1024) return nil;
    NSMutableData *raw = [NSMutableData dataWithLength:w*h*4];
    CGContextRef base = Bitmap(raw.mutableBytes, w, h);
    if (!base) return nil;
    CGContextDrawImage(base, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(base);
    const uint8_t *pixels = raw.bytes;
    size_t left = w, top = h, right = 0, bottom = 0;
    for (size_t y = 0; y < h; y++) {
        for (size_t x = 0; x < w; x++) {
            if (pixels[4*(y*w+x)+3] <= 32) continue;
            left = MIN(left, x); right = MAX(right, x);
            top = MIN(top, y); bottom = MAX(bottom, y);
        }
    }
    if (left > right || top > bottom) return nil;
    size_t aw = right-left+1, ah = bottom-top+1;
    CGImageRef trimmed = CGImageCreateWithImageInRect(cg, CGRectMake(left, top, aw, ah));
    if (!trimmed) return nil;
    NSMutableData *thumb = [NSMutableData dataWithLength:SampleSide*SampleSide*4];
    CGContextRef canvas = Bitmap(thumb.mutableBytes, SampleSide, SampleSide);
    if (!canvas) { CGImageRelease(trimmed); return nil; }
    CGContextSetInterpolationQuality(canvas, kCGInterpolationHigh);
    CGContextDrawImage(canvas, CGRectMake(0, 0, SampleSide, SampleSide), trimmed);
    CGContextRelease(canvas); CGImageRelease(trimmed);
    return @{@"pixels": thumb, @"hx": @((cursor.hotSpot.x*w/img.size.width - left)/aw),
             @"hy": @((cursor.hotSpot.y*h/img.size.height - top)/ah),
             @"width": @(img.size.width), @"height": @(img.size.height),
             @"hotX": @(cursor.hotSpot.x), @"hotY": @(cursor.hotSpot.y)};
}

static double Distance(NSDictionary *a, NSDictionary *b) {
    NSData *lhs = a[@"pixels"], *rhs = b[@"pixels"];
    if (lhs.length != SampleSide*SampleSide*4 || rhs.length != lhs.length) return INFINITY;
    const uint8_t *p = lhs.bytes, *q = rhs.bytes;
    unsigned total = 0;
    for (NSUInteger i = 0; i < lhs.length; i++) total += abs((int)p[i] - q[i]);
    return total/(255.0*lhs.length);
}

static double HotspotError(NSDictionary *a, NSDictionary *b) {
    return fmax(fabs([a[@"hx"] doubleValue]-[b[@"hx"] doubleValue]),
                fabs([a[@"hy"] doubleValue]-[b[@"hy"] doubleValue]));
}

static NSCursor *CalibrationCursor(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(24, 24) flipped:YES drawingHandler:^BOOL(NSRect r) {
        [NSColor.magentaColor setFill]; NSRectFill(NSMakeRect(0, 0, 24, 24));
        [NSColor.cyanColor setFill]; NSRectFill(NSMakeRect(3, 9, 15, 12));
        [NSColor.yellowColor setFill]; NSRectFill(NSMakeRect(16, 1, 7, 8));
        return YES;
    }];
    return [[NSCursor alloc] initWithImage:image hotSpot:NSMakePoint(3, 5)];
}

@interface TestView : NSView
@property(copy) NSArray<NSCursor *> *roles;
@property NSInteger receivedRole;
@end
@implementation TestView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)resetCursorRects {
    [super resetCursorRects];
    CGFloat width = NSWidth(self.bounds)/self.roles.count;
    for (NSUInteger n=0; n<self.roles.count; n++)
        [self addCursorRect:NSMakeRect(width*n, 0, width, NSHeight(self.bounds)) cursor:self.roles[n]];
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (!NSPointInRect(local, self.bounds)) return;
    NSInteger role = floor(local.x / (NSWidth(self.bounds)/self.roles.count));
    if (role < 0 || role >= (NSInteger)self.roles.count) return;
    [self.roles[(NSUInteger)role] set];
    self.receivedRole = role;
}
@end

static void Pump(NSTimeInterval seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    }
}

static NSDictionary *Observe(TestView *view, NSInteger index) {
    NSWindow *window = view.window;
    NSPoint local = NSMakePoint((index + 0.5)*NSWidth(view.bounds)/view.roles.count, NSMidY(view.bounds));
    NSPoint windowPoint = [view convertPoint:local toView:nil];
    NSPoint screenPoint = [window convertPointToScreen:windowPoint];
    CGPoint cg = CGPointMake(screenPoint.x, NSMaxY(NSScreen.screens.firstObject.frame)-screenPoint.y);
    CGError warp = CGWarpMouseCursorPosition(cg);
    if (warp != kCGErrorSuccess) { fprintf(stderr,"Role %ld: cursor move failed (%d).\n", (long)index, warp); return nil; }
    Pump(.10);
    NSPoint actual = NSEvent.mouseLocation;
    if (hypot(actual.x-screenPoint.x, actual.y-screenPoint.y) > 2) {
        fprintf(stderr, "Role %ld: mouse did not reach the test window.\n", (long)index); return nil;
    }
    if (!NSApp.isActive || !window.isKeyWindow || !(window.occlusionState & NSWindowOcclusionStateVisible)) {
        fprintf(stderr, "Role %ld: application active=%d key=%d window visible=%d.\n", (long)index,
            NSApp.isActive, window.isKeyWindow, !!(window.occlusionState & NSWindowOcclusionStateVisible));
        return nil;
    }
    // Warping creates no motion event. Deliver an ordinary mouseMoved event
    // only to this app. The shape is selected by its normal AppKit view.
    view.receivedRole = -1;
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:windowPoint modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil eventNumber:1 clickCount:0 pressure:0];
    [NSApp postEvent:event atStart:NO];
    Pump(.20);
    if (view.receivedRole != index) {
        fprintf(stderr, "Role %ld: view received role %ld.\n", (long)index, (long)view.receivedRole); return nil;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // Apple's currentSystemCursor returns the WindowServer's displayed
    // image and hotspot. NSCursor.currentCursor only reports the app's stack.
    NSDictionary *first = Sample(NSCursor.currentSystemCursor);
    Pump(.12);
    NSDictionary *second = Sample(NSCursor.currentSystemCursor);
#pragma clang diagnostic pop
    if (first && second && Distance(first, second) < .012 && HotspotError(first, second) < .025) return second;
    fprintf(stderr, "Role %ld: currentSystemCursor samples readable=%d/%d, image distance=%.3f.\n",
        (long)index, first != nil, second != nil, Distance(first, second));
    return nil;
}

static int Probe(NSArray<NSString *> *args) {
    NSString *mode = args[1];
    BOOL baseline = [mode isEqualToString:@"baseline"], themed = [mode isEqualToString:@"themed"];
    if ((!baseline && !themed && ![mode isEqualToString:@"restored"]) || args.count != (themed ? 4 : 3)) return 2;
    NSDictionary *original = baseline ? nil : [NSDictionary dictionaryWithContentsOfFile:args[2]];
    NSDictionary *cape = themed ? [NSDictionary dictionaryWithContentsOfFile:args[3]][@"Cursors"] : nil;
    if ((!baseline && original.count != Roles().count) || (themed && !cape)) return 2;
    [NSApplication sharedApplication];
    if (!NSScreen.screens.count) return 77;
    NSRunningApplication *previous = NSWorkspace.sharedWorkspace.frontmostApplication;
    CGEventRef location = CGEventCreate(NULL);
    if (!location) return 77;
    CGPoint oldMouse = CGEventGetLocation(location); CFRelease(location);
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 120) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:NO];
    window.title = @"LIAN-Cursor cursor test";
    window.releasedWhenClosed = NO;
    TestView *view = [[TestView alloc] initWithFrame:window.contentView.bounds];
    NSCursor *sentinel = CalibrationCursor();
    view.roles = @[NSCursor.arrowCursor, NSCursor.IBeamCursor, NSCursor.pointingHandCursor,
                   NSCursor.openHandCursor, NSCursor.closedHandCursor, sentinel];
    window.contentView = view;
    window.acceptsMouseMovedEvents = YES;
    [window makeFirstResponder:view];
    [window center]; [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    @try {
        Pump(1.2);
        NSInteger last = (NSInteger)view.roles.count-1;
        NSDictionary *control = Sample(sentinel), *observedControl = Observe(view, last);
        if (!observedControl || !control || Distance(control, observedControl) > .085 || HotspotError(control, observedControl) > .08) {
            fprintf(stderr, "Cannot observe foreground calibration cursor (image error %.3f).\n", Distance(control, observedControl)); return 77;
        }
        NSMutableDictionary *captured = [NSMutableDictionary dictionary];
        BOOL match = YES;
        for (NSUInteger i=0; i<Roles().count; i++) {
            NSString *role=Roles()[i];
            NSDictionary *live = Observe(view, (NSInteger)i);
            if (!live || Distance(live, control) < .08) {
                fprintf(stderr, "Cannot observe a stable %s cursor.\n",role.UTF8String); return 77;
            }
            captured[role] = live;
            if (baseline) continue;
            double oldDifference = Distance(original[role], live);
            if (themed) {
                NSDictionary *spec=cape[Keys()[i]];
                NSData *png = [spec[@"Representations"] firstObject];
                if (!png) return 2;
                NSImage *art = [[NSImage alloc] initWithData:png];
                art.size = NSMakeSize([spec[@"PointsWide"] doubleValue], [spec[@"PointsHigh"] doubleValue]);
                NSPoint hot = NSMakePoint([spec[@"HotSpotX"] doubleValue],[spec[@"HotSpotY"] doubleValue]);
                NSDictionary *expected = Sample([[NSCursor alloc] initWithImage:art hotSpot:hot]);
                if (!expected) return 2;
                double imageError = Distance(expected, live), hotspotError = HotspotError(expected, live);
                BOOL ok = oldDifference > .045 && imageError < .13 && imageError < .65*oldDifference && hotspotError < .12;
                printf("%s %s: system %.0fx%.0f hotspot (%.1f,%.1f), artwork error %.3f, original distance %.3f, hotspot error %.3f\n",
                    role.UTF8String, ok ? "matched" : "MISMATCH", [live[@"width"] doubleValue],[live[@"height"] doubleValue],
                    [live[@"hotX"] doubleValue],[live[@"hotY"] doubleValue], imageError, oldDifference, hotspotError);
                if (!ok) match = NO;
            } else {
                double hotspotError = HotspotError(original[role], live);
                BOOL ok = oldDifference < .02 && hotspotError < .035 &&
                    fabs([original[role][@"width"] doubleValue]-[live[@"width"] doubleValue]) <= 1 &&
                    fabs([original[role][@"height"] doubleValue]-[live[@"height"] doubleValue]) <= 1;
                printf("%s %s: original error %.3f, hotspot error %.3f\n", role.UTF8String, ok ? "restored" : "MISMATCH", oldDifference, hotspotError);
                if (!ok) match = NO;
            }
        }
        // Rules out a sensor that returned one stale image for every system role.
        if (Distance(captured[@"Arrow"], captured[@"IBeam"]) < .025 ||
            Distance(captured[@"IBeam"],captured[@"Pointing"]) < .025) {
            fprintf(stderr, "WindowServer did not expose distinct foreground cursor roles.\n"); return baseline ? 77 : 1;
        }
        observedControl = Observe(view, last);
        if (!observedControl || Distance(control, observedControl) > .085 || HotspotError(control, observedControl) > .08) return 77;
        if (baseline && ![captured writeToFile:args[2] atomically:YES]) return 1;
        return match ? 0 : 1;
    } @finally {
        CGWarpMouseCursorPosition(oldMouse);
        [window orderOut:nil];
        if (previous && ![previous isEqual:NSRunningApplication.currentApplication]) [previous activateWithOptions:0];
    }
}

int main(void) {
    @autoreleasepool {
        NSDictionary *env=NSProcessInfo.processInfo.environment;
        if (![env[@"GITHUB_ACTIONS"] isEqual:@"true"] || ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]) {
            fputs("This probe moves the pointer. Use a disposable hosted Mac.\n", stderr); return 2;
        }
        NSArray *args=NSProcessInfo.processInfo.arguments;
        if (args.count < 3) return 2;
        return Probe(args);
    }
}
