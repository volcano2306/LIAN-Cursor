#import <Cocoa/Cocoa.h>
#include <math.h>
#include <stdio.h>

static NSArray<NSNumber *> *Sizes(void) {
    return @[@16, @20, @24, @28, @32, @36, @40, @44, @48, @52, @56, @60, @64, @72, @80, @96, @112, @128];
}

static NSString *const SizeKey = @"LastAppliedPoints";

static NSNumber *PreferredSize(void) {
    NSNumber *saved = [NSUserDefaults.standardUserDefaults objectForKey:SizeKey];
    return [Sizes() containsObject:saved ?: @0] ? saved : @40;
}

static NSString *CapePath(void) {
    return [NSBundle.mainBundle pathForResource:@"LIAN-Cursor" ofType:@"cape"];
}

static NSTask *Engine(NSArray<NSString *> *arguments) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/engine"];
    task.arguments = arguments;
    return task;
}

// Called off the UI thread. Drain the pipe before waiting, including long diagnostics.
static BOOL ReadEngine(NSArray<NSString *> *arguments, NSString **output) {
    NSTask *task = Engine(arguments);
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        *output = error.localizedDescription;
        return NO;
    }
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    *output = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    return task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0;
}

static int CommandLine(NSArray<NSString *> *args) {
    NSString *command = args.firstObject;
    NSString *cape = CapePath();
    NSArray<NSString *> *arguments = nil;
    NSNumber *size = nil;
    if ([command isEqualToString:@"--apply"] && args.count <= 2) {
        size = PreferredSize();
        if (args.count == 2) {
            NSArray<NSString *> *labels = [Sizes() valueForKey:@"stringValue"];
            NSUInteger index = [labels indexOfObject:args[1]];
            if (index == NSNotFound) {
                fprintf(stderr, "Point sizes: %s\n", [labels componentsJoinedByString:@", "].UTF8String);
                return 2;
            }
            size = Sizes()[index];
        }
        if (cape) arguments = @[@"apply", cape, size.stringValue];
    } else if ([command isEqualToString:@"--restore"] && args.count == 1) {
        arguments = @[@"restore"];
    } else if ([command isEqualToString:@"--status"] && args.count == 1) {
        arguments = @[@"status"];
    } else if ([command isEqualToString:@"--check"] && args.count == 1) {
        if (cape) arguments = @[@"test", cape];
    } else {
        BOOL help = [command isEqualToString:@"--help"] && args.count == 1;
        fprintf(help ? stdout : stderr, "LIAN-Cursor  --apply [points] | --restore | --status | --check | --check-ui\n");
        return help ? 0 : 2;
    }
    if (!arguments) {
        fputs("应用内缺少 LIAN-Cursor.cape。\n", stderr);
        return 1;
    }
    NSTask *task = Engine(arguments);
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
        return 1;
    }
    [task waitUntilExit];
    if (task.terminationReason != NSTaskTerminationReasonExit) return 1;
    if (task.terminationStatus == 0 && size) {
        [NSUserDefaults.standardUserDefaults setObject:size forKey:SizeKey];
    }
    return task.terminationStatus;
}

@interface LianPanel : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(strong) NSWindow *window;
@property(strong) NSTextField *statusLabel;
@property(strong) NSTextField *sizeLabel;
@property(strong) NSSlider *slider;
@property(strong) NSButton *applyButton;
@property(strong) NSButton *restoreButton;
@property(strong) NSButton *aliasButton;
@property(strong) NSButton *previewButton;
@property(strong) NSNumber *activeSize;
@property BOOL busy;
@property BOOL enabled;
@property BOOL needsRecovery;
@property BOOL quitAfterTask;
@property BOOL closeAfterTask;
@property BOOL checkingUI;
@end

static NSStackView *Row(NSArray<NSView *> *views) {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 10;
    return row;
}

static NSView *Spacer(void) {
    NSView *view = [[NSView alloc] init];
    [view setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

@implementation LianPanel

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *item = [[NSMenuItem alloc] init];
    [bar addItem:item];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"LIAN-Cursor"];
    [menu addItemWithTitle:@"退出 LIAN-Cursor" action:@selector(terminate:) keyEquivalent:@"q"];
    item.submenu = menu;
    NSApp.mainMenu = bar;

    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 454, 262)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"LIAN-Cursor";
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    NSView *content = self.window.contentView;

    NSTextField *title = [NSTextField labelWithString:@"LIAN-Cursor"];
    title.font = [NSFont systemFontOfSize:24 weight:NSFontWeightSemibold];
    self.statusLabel = [NSTextField labelWithString:@"正在读取光标状态…"];
    self.statusLabel.textColor = NSColor.secondaryLabelColor;
    NSStackView *titles = [NSStackView stackViewWithViews:@[title, self.statusLabel]];
    titles.orientation = NSUserInterfaceLayoutOrientationVertical;
    titles.alignment = NSLayoutAttributeLeading;
    titles.spacing = 3;
    self.previewButton = [NSButton buttonWithTitle:@"预览光标" target:self action:@selector(openPreview:)];
    self.previewButton.bezelStyle = NSBezelStyleInline;
    NSStackView *header = Row(@[titles, Spacer(), self.previewButton]);
    NSString *preview = [NSBundle.mainBundle pathForResource:@"Preview" ofType:@"png"];
    NSImage *image = preview ? [[NSImage alloc] initWithContentsOfFile:preview] : nil;
    if (image) {
        NSImageView *portrait = [NSImageView imageViewWithImage:image];
        portrait.imageScaling = NSImageScaleProportionallyUpOrDown;
        [portrait.widthAnchor constraintEqualToConstant:60].active = YES;
        [portrait.heightAnchor constraintEqualToConstant:60].active = YES;
        [header addArrangedSubview:portrait];
    }
    NSTextField *label = [NSTextField labelWithString:@"光标大小"];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    self.sizeLabel = [NSTextField labelWithString:@""];
    self.sizeLabel.textColor = NSColor.secondaryLabelColor;
    self.sizeLabel.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    NSStackView *sizeRow = Row(@[label, Spacer(), self.sizeLabel]);
    self.slider = [NSSlider sliderWithValue:[Sizes() indexOfObject:PreferredSize()] minValue:0 maxValue:Sizes().count - 1
                                    target:self action:@selector(sliderChanged:)];
    self.slider.continuous = YES;
    self.slider.trackFillColor = NSColor.secondaryLabelColor;
    self.slider.accessibilityLabel = @"光标大小";
    NSStackView *sizing = [NSStackView stackViewWithViews:@[sizeRow, self.slider]];
    sizing.orientation = NSUserInterfaceLayoutOrientationVertical;
    sizing.alignment = NSLayoutAttributeLeading;
    sizing.spacing = 4;
    self.applyButton = [NSButton buttonWithTitle:@"启用光标" target:self action:@selector(apply:)];
    self.applyButton.keyEquivalent = @"\r";
    self.restoreButton = [NSButton buttonWithTitle:@"恢复原光标" target:self action:@selector(restore:)];
    self.aliasButton = [NSButton buttonWithTitle:@"创建桌面替身" target:self action:@selector(createAlias:)];
    NSStackView *actions = Row(@[self.applyButton, self.restoreButton, Spacer(), self.aliasButton]);
    NSStackView *body = [NSStackView stackViewWithViews:@[header, sizing, actions]];
    body.translatesAutoresizingMaskIntoConstraints = NO;
    body.orientation = NSUserInterfaceLayoutOrientationVertical;
    body.alignment = NSLayoutAttributeLeading;
    body.spacing = 24;
    [content addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:25],
        [body.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-25],
        [body.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [header.widthAnchor constraintEqualToAnchor:body.widthAnchor],
        [sizing.widthAnchor constraintEqualToAnchor:body.widthAnchor],
        [sizeRow.widthAnchor constraintEqualToAnchor:body.widthAnchor],
        [self.slider.widthAnchor constraintEqualToAnchor:body.widthAnchor],
        [actions.widthAnchor constraintEqualToAnchor:body.widthAnchor]
    ]];
    [self updateControls];
    if (self.checkingUI) return;
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self runAction:nil size:nil];
}

- (NSNumber *)selectedSize {
    return Sizes()[(NSUInteger)self.slider.integerValue];
}

- (void)updateControls {
    NSNumber *size = [self selectedSize];
    self.sizeLabel.stringValue = [NSString stringWithFormat:@"%@ 点 · 2× 图像 %ld 像素", size, (long)size.integerValue * 2];
    self.slider.enabled = !self.busy;
    self.applyButton.title = !self.enabled ? @"启用光标" : [size isEqual:self.activeSize] ? @"重新应用" : @"应用大小";
    self.applyButton.enabled = !self.busy && !self.needsRecovery;
    self.restoreButton.enabled = !self.busy && (self.enabled || self.needsRecovery);
    self.aliasButton.enabled = !self.busy;
}

- (void)sliderChanged:(NSSlider *)sender {
    sender.integerValue = (NSInteger)llround(sender.doubleValue);
    [self updateControls];
}

- (void)apply:(id)sender {
    NSString *path = CapePath();
    if (!path) {
        [self alert:@"光标文件缺失" detail:@"请重新复制完整的 LIAN-Cursor 应用。"];
        return;
    }
    NSNumber *size = [self selectedSize];
    [self runAction:@[@"apply", path, size.stringValue] size:size];
}

- (void)restore:(id)sender { [self runAction:@[@"restore"] size:nil]; }

- (void)openPreview:(id)sender {
    NSURL *file = [NSBundle.mainBundle URLForResource:@"Preview" withExtension:@"html"];
    NSURLComponents *preview = file ? [NSURLComponents componentsWithURL:file resolvingAgainstBaseURL:NO] : nil;
    preview.fragment = self.selectedSize.stringValue;
    if (!preview.URL || ![NSWorkspace.sharedWorkspace openURL:preview.URL])
        [self alert:@"未能打开光标预览" detail:@"请确认已复制完整的 LIAN-Cursor 应用，并已设置默认浏览器。"];
}

- (void)runAction:(NSArray<NSString *> *)action size:(NSNumber *)size {
    if (self.busy) return;
    self.busy = YES;
    if (action) self.statusLabel.stringValue = size ? @"正在应用光标…" : @"正在恢复原光标…";
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *actionText = nil;
        BOOL success = !action || ReadEngine(action, &actionText);
        NSString *stateText = nil;
        BOOL canRead = ReadEngine(@[@"status"], &stateText);
        id state = canRead ? [NSJSONSerialization JSONObjectWithData:[stateText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
        BOOL valid = [state isKindOfClass:NSDictionary.class] && [state[@"enabled"] isKindOfClass:NSNumber.class] && [state[@"size"] isKindOfClass:NSNumber.class];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            if (success && size) [NSUserDefaults.standardUserDefaults setObject:size forKey:SizeKey];
            if (valid) {
                self.enabled = [state[@"enabled"] boolValue];
                self.needsRecovery = [state[@"recovery"] boolValue];
                self.activeSize = state[@"size"];
                if (self.enabled && (success || !action)) {
                    NSUInteger index = [Sizes() indexOfObject:self.activeSize];
                    if (index != NSNotFound) self.slider.integerValue = (NSInteger)index;
                }
                self.statusLabel.stringValue = self.needsRecovery ? @"需要恢复原光标" : self.enabled ?
                    [NSString stringWithFormat:@"光标已启用 · %@ 点", self.activeSize] : @"正在使用原光标";
            } else {
                self.statusLabel.stringValue = @"无法读取当前光标状态";
            }
            [self updateControls];
            if (self.quitAfterTask) {
                [NSApp replyToApplicationShouldTerminate:YES];
            } else if (self.closeAfterTask) {
                [self.window close];
            } else if (!success || !valid) {
                [self alert:!success ? @"本次操作未完成" : @"无法读取光标状态"
                     detail:!success ? actionText : stateText];
            }
        });
    });
}

- (void)alert:(NSString *)title detail:(NSString *)detail {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = detail.length ? detail : @"请确认在已登录的 Mac 桌面中运行，再试一次。";
    [alert addButtonWithTitle:@"好"];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)createAlias:(id)sender {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *app = NSBundle.mainBundle.bundleURL;
    NSNumber *readOnly = nil;
    [app getResourceValue:&readOnly forKey:NSURLVolumeIsReadOnlyKey error:NULL];
    if (readOnly.boolValue || [app.pathComponents containsObject:@"AppTranslocation"]) {
        [self alert:@"请先复制应用" detail:@"把 LIAN-Cursor 拖入“应用程序”或你选择的文件夹，从那里打开，再创建桌面替身。"];
        return;
    }
    NSURL *desktop = [manager URLsForDirectory:NSDesktopDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *target = [desktop URLByAppendingPathComponent:@"LIAN-Cursor"];
    if ([manager fileExistsAtPath:target.path]) {
        NSURL *existing = [NSURL URLByResolvingAliasFileAtURL:target options:NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting error:NULL];
        if (existing && [existing.URLByStandardizingPath.URLByResolvingSymlinksInPath isEqual:app.URLByStandardizingPath.URLByResolvingSymlinksInPath]) {
            [self alert:@"桌面替身已就绪" detail:@"桌面的 LIAN-Cursor 已指向这个应用。"];
            return;
        }
        [self alert:@"桌面已有同名项目" detail:@"如需创建新的替身，请先移动或重命名桌面的 LIAN-Cursor。"];
        return;
    }
    NSError *error = nil;
    NSURL *stage = [manager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:desktop create:YES error:&error];
    NSURL *file = [stage URLByAppendingPathComponent:@"LIAN-Cursor"];
    NSData *bookmark = file ? [app bookmarkDataWithOptions:NSURLBookmarkCreationSuitableForBookmarkFile includingResourceValuesForKeys:nil relativeToURL:nil error:&error] : nil;
    BOOL saved = bookmark && [NSURL writeBookmarkData:bookmark toURL:file options:0 error:&error] && [manager moveItemAtURL:file toURL:target error:&error];
    if (stage) [manager removeItemAtURL:stage error:NULL];
    [self alert:saved ? @"已创建桌面替身" : @"未能创建桌面替身"
          detail:saved ? @"双击桌面的 LIAN-Cursor，即可调节光标或恢复原光标。" : error.localizedDescription];
}

- (BOOL)windowShouldClose:(NSWindow *)window {
    self.closeAfterTask = self.busy;
    return !self.busy;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    self.quitAfterTask = self.busy;
    return self.busy ? NSTerminateLater : NSTerminateNow;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray *args = NSProcessInfo.processInfo.arguments;
        if (argc == 2 && [args[1] isEqualToString:@"--check-ui"]) {
            [NSApplication sharedApplication];
            LianPanel *panel = [[LianPanel alloc] init];
            panel.checkingUI = YES;
            [panel applicationDidFinishLaunching:nil];
            [panel.window.contentView layoutSubtreeIfNeeded];
            NSNumber *saved = PreferredSize();
            BOOL ready = panel.window && panel.applyButton.enabled && !panel.restoreButton.enabled &&
                panel.aliasButton.enabled && panel.previewButton.enabled && panel.slider.enabled && [Sizes() count] == 18 &&
                panel.slider.maxValue == 17 && [[panel selectedSize] isEqual:saved] &&
                panel.applyButton.action == @selector(apply:) && panel.restoreButton.action == @selector(restore:) &&
                panel.aliasButton.action == @selector(createAlias:) && panel.previewButton.action == @selector(openPreview:) &&
                [NSBundle.mainBundle URLForResource:@"Preview" withExtension:@"html"] && panel.slider.frame.size.width > 100;
            panel.enabled = YES;
            panel.activeSize = saved;
            [panel updateControls];
            ready = ready && panel.applyButton.enabled && [panel.applyButton.title isEqualToString:@"重新应用"];
            puts(ready ? "Mac settings window and 18 size stops verified." : "Mac settings window test failed.");
            return ready ? 0 : 1;
        }
        if (argc > 1 && ![args[1] hasPrefix:@"-psn_"]) {
            return CommandLine([args subarrayWithRange:NSMakeRange(1, args.count - 1)]);
        }
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        static LianPanel *panel;
        panel = [[LianPanel alloc] init];
        app.delegate = panel;
        [app run];
    }
    return 0;
}
