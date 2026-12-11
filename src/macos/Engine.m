// Cursor registration uses the WindowServer interfaces documented by Mousecape
// (Alex Zielenski). The upstream license is included with this application.
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

typedef CGError (*CopyNamed)(int, const char *, CGSize *, CGPoint *, NSUInteger *, CGFloat *, CFArrayRef *);
typedef CGError (*CopyNumber)(int, int, CFArrayRef *, CGSize *, CGPoint *, NSUInteger *, CGFloat *);
typedef CGError (*Register)(int, const char *, bool, bool, CGSize, CGPoint, NSUInteger, CGFloat, CFArrayRef, int *);
static CopyNamed copyNamed;
static CopyNumber copyNumber;
static Register registerCursor;
static CGError (*removeNamed)(int,const char *,bool);
static int connection;

static void fail(NSString *message) __attribute__((noreturn));
static void fail(NSString *message) {
    @throw [NSException exceptionWithName:@"LIAN-Cursor" reason:message userInfo:nil];
}

static void connectToDesktop(void) {
    // These functions are private and may disappear on a future macOS release.
    // Resolve at run time so the app can still show a useful compatibility error.
    dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_GLOBAL);
    dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_LAZY | RTLD_GLOBAL);
    int (*mainConnection)(void) = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    copyNamed = dlsym(RTLD_DEFAULT, "CGSCopyRegisteredCursorImages");
    copyNumber = dlsym(RTLD_DEFAULT, "CoreCursorCopyImages");
    registerCursor = dlsym(RTLD_DEFAULT, "CGSRegisterCursorWithImages");
    removeNamed = dlsym(RTLD_DEFAULT, "CGSRemoveRegisteredCursor");
    if (!mainConnection || !copyNamed || !registerCursor)
        fail(@"此 macOS 版本缺少读取或设置系统光标所需的接口。");
    [NSApplication sharedApplication];
    connection = mainConnection();
    if (!connection || !NSScreen.screens.count) fail(@"请在已登录的 Mac 图形桌面中打开 LIAN-Cursor。");
    // Ask AppKit to initialize common lazily created system cursors.
    (void)NSCursor.arrowCursor.image;
    (void)NSCursor.IBeamCursor.image;
    (void)NSCursor.openHandCursor.image;
    (void)NSCursor.closedHandCursor.image;
    (void)NSCursor.pointingHandCursor.image;
    (void)NSCursor.crosshairCursor.image;
}

static NSData *png(CGImageRef image) {
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, CFSTR("public.png"), 1, NULL);
    if (!dest) fail(@"无法保存原光标图像。");
    CGImageDestinationAddImage(dest, image, NULL);
    bool ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    if (!ok) fail(@"系统光标图像编码失败。");
    return out;
}

static id decode(NSData *data) {
    if (![data isKindOfClass:NSData.class] || !data.length) fail(@"光标图像缺失。");
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    if (!image) fail(@"无法解码光标图像。");
    return CFBridgingRelease(image);
}

static NSArray<NSString *> *ordered(NSDictionary *map) {
    return [map.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

static NSDictionary *readRole(NSString *name) {
    CGSize size = CGSizeZero;
    CGPoint hotspot = CGPointZero;
    NSUInteger frames = 0;
    CGFloat duration = 0;
    CFArrayRef reps = NULL;
    CGError result = copyNamed(connection, name.UTF8String, &size, &hotspot, &frames, &duration, &reps);
    if ((result || !reps || !CFArrayGetCount(reps)) && copyNumber && [name hasPrefix:@"com.apple.cursor."]) {
        if (reps) CFRelease(reps);
        reps = NULL;
        result = copyNumber(connection, name.pathExtension.intValue, &reps, &size, &hotspot, &frames, &duration);
    }
    NSArray *items = CFBridgingRelease(reps);
    if (result || !items.count || !frames || !isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0 || size.height <= 0 || !isfinite(hotspot.x) || !isfinite(hotspot.y) || !isfinite(duration)) return nil;
    NSMutableArray *images = [NSMutableArray array];
    for (id item in items) {
        CGImageRef image = [item isKindOfClass:NSBitmapImageRep.class] ? [(NSBitmapImageRep *)item CGImage] : (__bridge CGImageRef)item;
        if (!image || CFGetTypeID(image) != CGImageGetTypeID()) return nil;
        [images addObject:png(image)];
    }
    return @{@"PointsWide":@(size.width), @"PointsHigh":@(size.height), @"HotSpotX":@(hotspot.x), @"HotSpotY":@(hotspot.y),
             @"FrameCount":@(frames), @"FrameDuration":@(duration), @"Representations":images};
}

static CGContextRef canvas(size_t width, size_t height, void *bytes) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(bytes, width, height, 8, width * 4, space,
                                                   kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) fail(@"无法创建光标图像。");
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    return context;
}

// Compatibility for explicitly supplied legacy Mousecape files that only have
// a default size. The installed application's own artwork never uses this path.
static NSDictionary *legacyCapeRole(NSDictionary *role, double points) {
    if (![role isKindOfClass:NSDictionary.class]) fail(@"旧主题的光标定义无效。");
    double original = [role[@"PointsWide"] doubleValue];
    NSInteger frames = [role[@"FrameCount"] integerValue];
    if (original <= 0 || !isfinite(original) ||
        [role[@"PointsHigh"] doubleValue] != original || frames < 1 || frames > 24 ||
        ![role[@"Representations"] isKindOfClass:NSArray.class] || ![role[@"Representations"] count]) fail(@"光标尺寸、帧数或图像无效。");
    double x = [role[@"HotSpotX"] doubleValue], y = [role[@"HotSpotY"] doubleValue];
    double duration = [role[@"FrameDuration"] doubleValue];
    if (!isfinite(x) || !isfinite(y) || x < 0 || y < 0 || x >= original || y >= original ||
        !isfinite(duration) || duration < 0 || (frames > 1 && duration <= 0)) fail(@"光标热点或播放速度无效。");
    NSMutableArray *sources = [NSMutableArray array];
    for (NSData *data in role[@"Representations"]) {
        id object = decode(data);
        CGImageRef image = (__bridge CGImageRef)object;
        size_t width = CGImageGetWidth(image);
        if (!width || width > 2048 || CGImageGetHeight(image) != width * frames) fail(@"光标帧图像尺寸不一致。");
        [sources addObject:object];
    }
    if (points == original) return role;
    NSMutableArray *masters = [sources mutableCopy];
    if (role[@"LIANSource256"]) {
        id master = decode(role[@"LIANSource256"]);
        CGImageRef image = (__bridge CGImageRef)master;
        if (CGImageGetWidth(image) != 256 || CGImageGetHeight(image) != 256 * frames) fail(@"高分辨率光标帧尺寸无效。");
        [masters addObject:master];
    }
    NSMutableArray *outputs = [NSMutableArray array];
    for (id representation in sources) {
        size_t width = MAX(1L,lround(CGImageGetWidth((__bridge CGImageRef)representation) * points / original));
        // Produce the size requested for this density from the nearest sufficiently
        // large original. A 2x or 4x source preserves detail when enlarging 1x.
        CGImageRef best = NULL;
        for (id candidate in masters) {
            CGImageRef image = (__bridge CGImageRef)candidate;
            size_t w = CGImageGetWidth(image), prior = best ? CGImageGetWidth(best) : 0;
            if (!best || (prior < width && w > prior) || (w >= width && w < prior)) best = image;
        }
        if (CGImageGetWidth(best) == width) { [outputs addObject:png(best)]; continue; }
        CGContextRef ctx = canvas(width,width*frames,NULL);
        size_t side = CGImageGetWidth(best);
        for (NSInteger f = 0; f < frames; f++) {
            CGImageRef frame = CGImageCreateWithImageInRect(best,CGRectMake(0,f*side,side,side));
            if (!frame) { CGContextRelease(ctx); fail(@"无法读取动画帧。"); }
            CGContextDrawImage(ctx,CGRectMake(0,(frames-1-f)*width,width,width),frame);
            CGImageRelease(frame);
        }
        CGImageRef output = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        if (!output) fail(@"无法缩放光标图像。");
        [outputs addObject:png(output)];
        CGImageRelease(output);
    }
    NSMutableDictionary *resized = [role mutableCopy];
    resized[@"PointsWide"] = resized[@"PointsHigh"] = @(points);
    resized[@"HotSpotX"] = @(x * points / original);
    resized[@"HotSpotY"] = @(y * points / original);
    resized[@"Representations"] = outputs;
    return resized;
}

static NSArray<NSNumber *> *pointSizes(void) {
    return @[@16,@20,@24,@28,@32,@36,@40,@44,@48,@52,@56,@60,@64,@72,@80,@96,@112,@128];
}

// Locate the resources relative to Contents/Helpers/engine. A second copy of
// a .cape outside the application remains a normal standalone Mousecape file.
static NSURL *nativeDirectory(NSString *path) {
    if (!path.isAbsolutePath) fail(@"请提供主题文件的绝对路径。");
    NSURL *engine = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject].URLByResolvingSymlinksInPath;
    NSURL *helpers = engine.URLByDeletingLastPathComponent;
    if (![helpers.lastPathComponent isEqualToString:@"Helpers"]) return nil;
    NSURL *resources = [helpers.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Resources" isDirectory:YES];
    NSURL *bundledCape = [resources URLByAppendingPathComponent:@"LIAN-Cursor.cape"];
    if (![[NSURL fileURLWithPath:path].URLByResolvingSymlinksInPath.path isEqualToString:bundledCape.URLByResolvingSymlinksInPath.path]) return nil;
    return [resources URLByAppendingPathComponent:@"CursorSizes" isDirectory:YES];
}

static NSDictionary *nativeRole(NSDictionary *role, NSURL *directory, NSInteger points) {
    if (![role isKindOfClass:NSDictionary.class]) fail(@"光标定义无效。");
    for (NSString *field in @[@"PointsWide",@"PointsHigh",@"HotSpotX",@"HotSpotY",@"FrameCount",@"FrameDuration"])
        if (![role[field] isKindOfClass:NSNumber.class]) fail(@"光标缺少尺寸、热点或帧信息。");
    double x = [role[@"HotSpotX"] doubleValue], y = [role[@"HotSpotY"] doubleValue];
    NSInteger frames = [role[@"FrameCount"] integerValue];
    double duration = [role[@"FrameDuration"] doubleValue];
    if ([role[@"PointsWide"] doubleValue] != points || [role[@"PointsHigh"] doubleValue] != points ||
        !isfinite(x) || !isfinite(y) || x < 0 || y < 0 || x >= points || y >= points ||
        frames < 1 || frames > 24 || [role[@"FrameCount"] doubleValue] != frames ||
        !isfinite(duration) || duration < 0 || (frames > 1 && duration <= 0)) fail(@"光标尺寸、热点或播放速度无效。");
    NSArray *paths = role[@"Representations"];
    if (![paths isKindOfClass:NSArray.class] || paths.count != 2) fail(@"光标缺少标准或 Retina 原图。");
    NSMutableArray *images = [NSMutableArray arrayWithCapacity:2];
    for (NSUInteger index = 0; index < paths.count; index++) {
        NSInteger width = points * (NSInteger)(index + 1);
        NSString *relative = paths[index];
        if (![relative isKindOfClass:NSString.class] || relative.pathComponents.count != 2 ||
            ![relative.pathComponents.firstObject isEqualToString:[@(width) stringValue]] ||
            ![relative.pathExtension isEqualToString:@"png"]) fail(@"光标原图路径无效。");
        NSURL *file = [directory URLByAppendingPathComponent:relative].URLByResolvingSymlinksInPath;
        if (![file.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent.path isEqualToString:directory.path]) fail(@"光标原图路径无效。");
        NSData *image = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:NULL];
        if (!image.length) fail([NSString stringWithFormat:@"无法读取光标原图 %@。",relative]);
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)image,NULL);
        NSDictionary *meta = nil;
        if (source) {
            if (CGImageSourceGetCount(source) == 1 && [(__bridge NSString *)CGImageSourceGetType(source) isEqualToString:@"public.png"])
                meta = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,0,NULL));
            CFRelease(source);
        }
        if ([meta[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue] != width ||
            [meta[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue] != width * frames)
            fail(@"光标原图与所选尺寸或动画帧数不一致。");
        [images addObject:image];
    }
    NSMutableDictionary *result = [role mutableCopy];
    result[@"Representations"] = images;
    return result;
}

static NSDictionary *themeAt(NSString *path, NSURL *nativeDir, NSInteger points) {
    NSURL *file = nativeDir ? [nativeDir URLByAppendingPathComponent:[NSString stringWithFormat:@"%ld.plist",(long)points]] :
                              [NSURL fileURLWithPath:path];
    NSDictionary *theme = [NSDictionary dictionaryWithContentsOfURL:file error:NULL];
    if (nativeDir && (![theme[@"FormatVersion"] isEqual:@1] || ![theme[@"PointSize"] isEqual:@(points)]))
        fail([NSString stringWithFormat:@"无法读取 %ld 点光标原图，请重新复制完整的应用。",(long)points]);
    NSDictionary *cursors = theme[@"Cursors"];
    if (![cursors isKindOfClass:NSDictionary.class] || !cursors[@"com.apple.coregraphics.Arrow"] || cursors.count > 100) fail(@"无法打开 LIAN-Cursor 光标主题。");
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:cursors.count];
    NSMutableDictionary *loaded = [NSMutableDictionary dictionary];
    for (NSString *key in cursors) {
        if (![key isKindOfClass:NSString.class] || (![key hasPrefix:@"com.apple.coregraphics."] && ![key hasPrefix:@"com.apple.cursor."])) fail(@"未知的系统光标标识。");
        NSDictionary *role = cursors[key];
        if (!loaded[role]) {
            loaded[role] = nativeDir ? nativeRole(role,nativeDir,points) : legacyCapeRole(role,points);
        }
        result[key] = loaded[role];
    }
    return result;
}

// Render the first representation to a common colour space, for a stable
// fingerprint independent of lossless compression or PNG metadata.
static NSData *sample(NSDictionary *role) {
    id bitmap = decode([role[@"Representations"] firstObject]);
    size_t frames = [role[@"FrameCount"] unsignedIntegerValue], height = 16 * MIN(frames,128UL);
    NSMutableData *data = [NSMutableData dataWithLength:16*height*4];
    CGContextRef ctx = canvas(16,height,data.mutableBytes);
    CGContextDrawImage(ctx,CGRectMake(0,0,16,height),(__bridge CGImageRef)bitmap);
    CGContextRelease(ctx);
    return data;
}

static NSString *fingerprint(NSDictionary *role) {
    if (!role) return @"";
    NSMutableData *basis = [sample(role) mutableCopy];
    for (NSString *key in @[@"PointsWide",@"PointsHigh",@"HotSpotX",@"HotSpotY",@"FrameCount",@"FrameDuration"]) {
        double value = [role[key] doubleValue];
        [basis appendBytes:&value length:sizeof(value)];
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(basis.bytes,(CC_LONG)basis.length,digest);
    return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
}

static NSString *geometry(NSDictionary *role) {
    if (!role) return @"无";
    return [NSString stringWithFormat:@"%@×%@，热点 (%@,%@)，%@ 帧/%@ 秒，%lu 个图像",role[@"PointsWide"],role[@"PointsHigh"],role[@"HotSpotX"],role[@"HotSpotY"],role[@"FrameCount"],role[@"FrameDuration"],(unsigned long)[role[@"Representations"] count]];
}

static NSDictionary *registerRole(NSString *key, NSDictionary *role, BOOL globally) {
    NSMutableArray *images = [NSMutableArray array];
    for (NSData *data in role[@"Representations"]) [images addObject:decode(data)];
    CGSize size = CGSizeMake([role[@"PointsWide"] doubleValue],[role[@"PointsHigh"] doubleValue]);
    CGPoint hot = CGPointMake([role[@"HotSpotX"] doubleValue],[role[@"HotSpotY"] doubleValue]);
    NSUInteger frames = [role[@"FrameCount"] unsignedIntegerValue];
    int seed = 0;
    CGError err = registerCursor(connection,key.UTF8String,globally,true,size,hot,frames,[role[@"FrameDuration"] doubleValue],(__bridge CFArrayRef)images,&seed);
    if (err) fail([NSString stringWithFormat:@"macOS 拒绝设置 %@（%d；%@）。",key,(int)err,geometry(role)]);
    NSDictionary *live = readRole(key);
    if (!live || [live[@"FrameCount"] unsignedIntegerValue] != frames || fabs([live[@"PointsWide"] doubleValue]-size.width) > .51 ||
        fabs([live[@"PointsHigh"] doubleValue]-size.height) > .51 || fabs([live[@"HotSpotX"] doubleValue]-hot.x) > 1 ||
        fabs([live[@"HotSpotY"] doubleValue]-hot.y) > 1) fail([NSString stringWithFormat:@"%@ 读回应为 %@，实际为 %@。",key,geometry(role),geometry(live)]);
    NSData *actual = sample(live), *expected = sample(role);
    const unsigned char *a = actual.bytes, *b = expected.bytes;
    NSUInteger difference = 0;
    for (NSUInteger i=0; i<actual.length; i++) difference += abs((int)a[i]-(int)b[i]);
    if (difference > 8 * actual.length) fail([NSString stringWithFormat:@"系统读回的 %@ 图案与设置不符。",key]);
    return live;
}

// Some macOS beach balls can be read but cannot be registered again, even
// using their own original data. Prove restoration under a private name on
// this connection before allowing any change to the system beach ball.
static BOOL canRestoreWait(NSDictionary *role) {
    if (!role || [role[@"FrameCount"] integerValue] > 24 || !removeNamed) return NO;
    NSString *name = [@"com.volcano2306.lian-cursor.probe." stringByAppendingString:NSUUID.UUID.UUIDString];
    @try { registerRole(name,role,NO); return YES; }
    @catch (NSException *error) { return NO; }
    @finally { removeNamed(connection,name.UTF8String,false); }
}

static NSURL *stateFile;
static NSDictionary *loadState(void) {
    if (![NSFileManager.defaultManager fileExistsAtPath:stateFile.path]) return @{};
    NSError *error = nil;
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfURL:stateFile error:&error];
    if (!state || [state[@"version"] intValue] != 1) fail(@"无法读取原光标备份，已停止修改。");
    return state;
}

static void saveState(NSDictionary *state) {
    NSMutableDictionary *disk = [state mutableCopy]; disk[@"version"] = @1;
    NSError *error = nil;
    NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:disk format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    if (!bytes || ![bytes writeToURL:stateFile options:NSDataWritingAtomic error:&error]) fail(error.localizedDescription ?: @"无法保存恢复信息。");
}

static void putBack(NSDictionary *roles) {
    NSMutableArray *errors = [NSMutableArray array];
    for (NSString *key in ordered(roles)) {
        @try {
            if (![fingerprint(readRole(key)) isEqual:fingerprint(roles[key])]) registerRole(key,roles[key],YES);
        }
        @catch (NSException *e) { [errors addObject:e.reason]; }
    }
    if (errors.count) fail([errors componentsJoinedByString:@"\n"]);
}

static NSDictionary *recover(NSDictionary *state) {
    if (!state[@"pending"]) return state;
    putBack(state[@"pending"]);
    NSMutableDictionary *clean = [state mutableCopy];
    [clean removeObjectForKey:@"pending"];
    saveState(clean);
    return clean;
}

static BOOL arrowPresent(NSDictionary *roles) {
    return roles[@"com.apple.coregraphics.Arrow"] || roles[@"com.apple.coregraphics.ArrowS"];
}

static void change(NSDictionary *state, NSDictionary *theme, double points) {
    NSDictionary *owned = state[@"owned"] ?: @{};
    NSMutableDictionary *before = [NSMutableDictionary dictionary], *originals = [NSMutableDictionary dictionary];
    NSMutableDictionary *desired = [NSMutableDictionary dictionary], *installed = [NSMutableDictionary dictionary];
    if (theme) {
        NSMutableDictionary *available = [theme mutableCopy];
        // On Tahoe the older names remain readable but can be immutable. Only
        // the S variants supply AppKit's live arrow and text cursor there.
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
            if (theme[@"com.apple.coregraphics.ArrowS"] && readRole(@"com.apple.coregraphics.ArrowS"))
                [available removeObjectForKey:@"com.apple.coregraphics.Arrow"];
            if (theme[@"com.apple.coregraphics.IBeamS"] && readRole(@"com.apple.coregraphics.IBeamS"))
                [available removeObjectsForKeys:@[@"com.apple.coregraphics.IBeam",@"com.apple.coregraphics.IBeamXOR"]];
        }
        NSString *wait = @"com.apple.coregraphics.Wait";
        if (theme[wait] && !canRestoreWait(state[@"originals"][wait] ?: readRole(wait))) {
            // Keep the protected system beach ball and display the monkey on
            // the application's busy role, which supports animated artwork.
            available[@"com.apple.cursor.4"] = theme[wait];
            [available removeObjectForKey:wait];
        }
        theme = available;
    }
    // Leave an externally replaced role untouched on restore. On a new apply
    // it becomes that role's new baseline. An unreadable role is never changed.
    NSSet *keys = [NSSet setWithArray:[owned.allKeys arrayByAddingObjectsFromArray:theme.allKeys ?: @[]]];
    for (NSString *key in keys) {
        NSDictionary *live = readRole(key);
        if (!live) {
            if (owned[key]) fail([NSString stringWithFormat:@"无法读取 %@，已保留恢复信息。",key]);
            continue;
        }
        BOOL ours = [owned[key] isEqual:fingerprint(live)];
        if (theme[key]) {
            originals[key] = ours ? state[@"originals"][key] : live;
            desired[key] = theme[key];
        } else if (ours) {
            desired[key] = state[@"originals"][key];
        } else continue;
        before[key] = live;
    }
    if (theme && !arrowPresent(originals)) fail(@"无法备份当前系统箭头，请在已登录的 Mac 桌面再试。");
    NSMutableDictionary *journal = [state mutableCopy]; journal[@"pending"] = before;
    saveState(journal);
    @try {
        for (NSString *key in ordered(desired)) {
            NSDictionary *live = registerRole(key,desired[key],YES);
            if (theme[key]) installed[key] = fingerprint(live);
        }
        saveState(@{@"owned":installed, @"originals":originals, @"size":@(points)});
    } @catch (NSException *failure) {
        @try { recover(journal); }
        @catch (NSException *undo) { fail([NSString stringWithFormat:@"%@\n原光标备份已保留，恢复遇到问题：%@",failure.reason,undo.reason]); }
        @throw failure;
    }
    if (theme) printf("已设置 %lu 个系统光标，尺寸为 %.0f 点。\n",(unsigned long)installed.count,points);
    else puts("已恢复原光标。");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        @try {
            NSString *action = argc > 1 ? @(argv[1]) : @"";
            BOOL apply = [action isEqual:@"apply"], restore = [action isEqual:@"restore"], test = [action isEqual:@"test"];
            BOOL status = [action isEqual:@"status"];
            if (!(apply && (argc == 3 || argc == 4)) && !(restore && argc == 2) && !(test && argc == 3) && !(status && argc == 2))
                fail(@"用法：apply 主题文件 [点数] / restore / status / test 主题文件");
            NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
            // Both names share the original restore journal and lock across upgrades.
            NSURL *folder = [library URLByAppendingPathComponent:@"LIAN-MOUSE" isDirectory:YES];
            stateFile = [folder URLByAppendingPathComponent:@"cursor-state.plist"];
            NSInteger points = 40;
            if (argc == 4) {
                NSScanner *scanner = [NSScanner scannerWithString:@(argv[3])];
                if (![scanner scanInteger:&points] || !scanner.isAtEnd || points < 16 || points > 128) fail(@"请选择 16 至 128 点。");
            }
            NSString *path = apply || test ? @(argv[2]) : nil;
            NSURL *nativeDir = path ? nativeDirectory(path) : nil;
            if (nativeDir && ![pointSizes() containsObject:@(points)]) fail(@"请选择应用支持的 18 档尺寸之一。");
            NSDictionary *theme = path ? themeAt(path,nativeDir,points) : nil;
            if (status) {
                NSDictionary *state = loadState();
                BOOL enabled = NO;
                if ([state[@"owned"] count]) {
                    connectToDesktop();
                    for (NSString *key in @[@"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.Arrow"]) {
                        if ([state[@"owned"][key] isEqual:fingerprint(readRole(key))]) { enabled = YES; break; }
                    }
                }
                printf("{\"enabled\":%s,\"size\":%ld,\"recovery\":%s}\n",enabled?"true":"false",(long)([state[@"size"] integerValue] ?: 40),state[@"pending"]?"true":"false");
                return 0;
            }
            connectToDesktop();
            if (test) {
                if (nativeDir) {
                    NSSet *roles = [NSSet setWithArray:theme.allKeys];
                    for (NSNumber *size in pointSizes()) if (size.integerValue != points) {
                        @autoreleasepool {
                            NSDictionary *other = themeAt(path,nativeDir,size.integerValue);
                            if (![roles isEqualToSet:[NSSet setWithArray:other.allKeys]]) fail(@"部分尺寸缺少光标角色。");
                        }
                    }
                }
                NSMutableDictionary *readable = [NSMutableDictionary dictionary];
                for (NSString *key in ordered(theme)) if (readRole(key)) readable[key] = @YES;
                if (!arrowPresent(readable)) fail(@"系统未提供可读取的主箭头；光标主题文件已通过检查。");
                printf("主题校验通过，可读取 %lu/%lu 个系统标识。\n",(unsigned long)readable.count,(unsigned long)theme.count);
                return 0;
            }
            NSError *error = nil;
            if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error]) fail(error.localizedDescription);
            int lock = open([folder URLByAppendingPathComponent:@"cursor.lock"].fileSystemRepresentation,O_CREAT|O_RDWR|O_NOFOLLOW,0600);
            if (lock < 0 || flock(lock,LOCK_EX|LOCK_NB)) fail(@"另一项光标操作正在进行，或无法锁定恢复目录。");
            NSDictionary *state = recover(loadState());
            if (restore && ![state[@"owned"] count]) { puts("当前没有需要恢复的光标。"); return 0; }
            change(state,theme,restore ? ([state[@"size"] doubleValue] ?: 40) : points);
            close(lock);
            return 0;
        } @catch (NSException *error) {
            fprintf(stderr,"%s\n",error.reason.UTF8String ?: "Cursor operation failed");
            return 1;
        }
    }
}
