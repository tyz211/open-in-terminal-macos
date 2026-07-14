#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>

static NSString *const RouteHistoryKey = @"recentFolderPaths";
static NSString *const RouteShortcutKeyCodeKey = @"shortcutKeyCode";
static NSString *const RouteShortcutModifiersKey = @"shortcutModifiers";
static NSString *const RouteShortcutLabelKey = @"shortcutKeyLabel";
static const NSInteger RouteMaximumHistoryCount = 6;

/// 把 Cocoa 修饰键转换为 Carbon 全局热键使用的标志位。
static UInt32 RouteCarbonModifiers(NSEventModifierFlags modifiers) {
    UInt32 result = 0;
    if (modifiers & NSEventModifierFlagCommand) result |= cmdKey;
    if (modifiers & NSEventModifierFlagOption) result |= optionKey;
    if (modifiers & NSEventModifierFlagControl) result |= controlKey;
    if (modifiers & NSEventModifierFlagShift) result |= shiftKey;
    return result;
}

/// 生成符合 macOS 习惯的快捷键符号文本。
static NSString *RouteShortcutDisplay(NSEventModifierFlags modifiers, NSString *keyLabel) {
    NSMutableString *display = [NSMutableString string];
    if (modifiers & NSEventModifierFlagControl) [display appendString:@"⌃"];
    if (modifiers & NSEventModifierFlagOption) [display appendString:@"⌥"];
    if (modifiers & NSEventModifierFlagShift) [display appendString:@"⇧"];
    if (modifiers & NSEventModifierFlagCommand) [display appendString:@"⌘"];
    [display appendString:keyLabel.length > 0 ? keyLabel : @"?"];
    return display;
}

/// 管理 Carbon 全局热键，无需申请辅助功能权限。
@interface RouteHotKeyManager : NSObject
@property(nonatomic, copy) void (^handler)(void);
@property(nonatomic, assign) EventHotKeyRef hotKeyRef;
@property(nonatomic, assign) EventHandlerRef eventHandlerRef;
- (BOOL)registerKeyCode:(UInt32)keyCode modifiers:(NSEventModifierFlags)modifiers error:(NSError **)error;
- (void)invokeHandler;
@end

/// 将 Carbon 热键事件转回 Objective-C 对象处理。
static OSStatus RouteHandleHotKey(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    (void)nextHandler;
    (void)event;
    RouteHotKeyManager *manager = (__bridge RouteHotKeyManager *)userData;
    [manager invokeHandler];
    return noErr;
}

@implementation RouteHotKeyManager

- (instancetype)init {
    self = [super init];
    if (self) {
        EventTypeSpec eventType = {kEventClassKeyboard, kEventHotKeyPressed};
        OSStatus status = InstallEventHandler(GetApplicationEventTarget(), RouteHandleHotKey, 1, &eventType, (__bridge void *)self, &_eventHandlerRef);
        NSLog(@"全局快捷键事件监听状态：%d", status);
    }
    return self;
}

- (void)dealloc {
    if (_hotKeyRef) UnregisterEventHotKey(_hotKeyRef);
    if (_eventHandlerRef) RemoveEventHandler(_eventHandlerRef);
}

/// 注册新的组合前先释放旧组合，并把系统冲突转成错误信息。
- (BOOL)registerKeyCode:(UInt32)keyCode modifiers:(NSEventModifierFlags)modifiers error:(NSError **)error {
    if (self.hotKeyRef) {
        UnregisterEventHotKey(self.hotKeyRef);
        self.hotKeyRef = NULL;
    }

    EventHotKeyID hotKeyID = {0x526F7574, 1};
    OSStatus status = RegisterEventHotKey(
        keyCode,
        RouteCarbonModifiers(modifiers),
        hotKeyID,
        GetApplicationEventTarget(),
        0,
        &_hotKeyRef
    );
    if (status != noErr) {
        if (error) {
            *error = [NSError errorWithDomain:@"RouteHotKeyError"
                                         code:status
                                     userInfo:@{NSLocalizedDescriptionKey: @"这个快捷键已被系统或其他应用占用，请换一个组合。"}];
        }
        return NO;
    }
    return YES;
}

- (void)invokeHandler {
    NSLog(@"收到全局快捷键事件");
    void (^handler)(void) = self.handler;
    if (handler) {
        // 延迟到下一轮主事件循环，避免文件选择器阻塞 Carbon 回调。
        dispatch_async(dispatch_get_main_queue(), handler);
    }
}

@end

@class RouteShortcutRecorderButton;

/// 接收用户刚刚录制的快捷键组合。
@protocol RouteShortcutRecorderDelegate <NSObject>
- (void)shortcutRecorder:(RouteShortcutRecorderButton *)recorder
         didRecordKeyCode:(UInt32)keyCode
                modifiers:(NSEventModifierFlags)modifiers
                 keyLabel:(NSString *)keyLabel;
@end

/// 一个轻量的原生快捷键录制按钮，点击后捕获下一次组合键。
@interface RouteShortcutRecorderButton : NSButton
@property(nonatomic, weak) id<RouteShortcutRecorderDelegate> recorderDelegate;
@property(nonatomic, assign) BOOL recordingShortcut;
@property(nonatomic, copy) NSString *titleBeforeRecording;
- (void)beginRecording;
- (void)showShortcutWithModifiers:(NSEventModifierFlags)modifiers keyLabel:(NSString *)keyLabel;
@end

@implementation RouteShortcutRecorderButton

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (void)beginRecording {
    if (self.recordingShortcut) return;
    self.recordingShortcut = YES;
    self.titleBeforeRecording = self.title;
    self.title = @"请按快捷键…";
    [self.window makeFirstResponder:self];
}

/// Escape 取消录制；其余按键必须至少搭配一个修饰键。
- (void)keyDown:(NSEvent *)event {
    if (!self.recordingShortcut) {
        [super keyDown:event];
        return;
    }
    if (event.keyCode == kVK_Escape) {
        self.recordingShortcut = NO;
        self.title = self.titleBeforeRecording;
        [self.window makeFirstResponder:nil];
        return;
    }

    NSEventModifierFlags allowedMask = NSEventModifierFlagCommand | NSEventModifierFlagOption |
        NSEventModifierFlagControl | NSEventModifierFlagShift;
    NSEventModifierFlags modifiers = event.modifierFlags & allowedMask;
    if (modifiers == 0) {
        NSBeep();
        return;
    }

    NSString *keyLabel = event.charactersIgnoringModifiers.uppercaseString;
    if (event.keyCode == kVK_Space) keyLabel = @"Space";
    if (event.keyCode == kVK_Return) keyLabel = @"↩";
    if (event.keyCode == kVK_Tab) keyLabel = @"⇥";
    if (event.keyCode == kVK_Delete) keyLabel = @"⌫";
    if (keyLabel.length == 0) keyLabel = [NSString stringWithFormat:@"键%hu", event.keyCode];

    self.recordingShortcut = NO;
    [self.recorderDelegate shortcutRecorder:self
                           didRecordKeyCode:event.keyCode
                                  modifiers:modifiers
                                   keyLabel:keyLabel];
    [self.window makeFirstResponder:nil];
}

- (BOOL)resignFirstResponder {
    if (self.recordingShortcut) {
        self.recordingShortcut = NO;
        self.title = self.titleBeforeRecording;
    }
    return [super resignFirstResponder];
}

- (void)showShortcutWithModifiers:(NSEventModifierFlags)modifiers keyLabel:(NSString *)keyLabel {
    self.title = RouteShortcutDisplay(modifiers, keyLabel);
}

@end

@class RouteDropView;

/// 接收拖放视图传回的文件夹地址。
@protocol RouteDropViewDelegate <NSObject>
- (void)dropView:(RouteDropView *)dropView didReceiveFolderURL:(NSURL *)folderURL;
@end

/// 提供带虚线边框的文件夹拖放区域。
@interface RouteDropView : NSView <NSDraggingDestination>
@property(nonatomic, weak) id<RouteDropViewDelegate> delegate;
@property(nonatomic, strong) NSTextField *hintLabel;
@property(nonatomic, assign) BOOL targeted;
@end

@implementation RouteDropView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;

        _hintLabel = [NSTextField labelWithString:@"⇩  也可以把文件夹拖到这里"];
        _hintLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
        _hintLabel.textColor = NSColor.secondaryLabelColor;
        _hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_hintLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_hintLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
            [_hintLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
        [self updateAppearance];
    }
    return self;
}

/// 根据拖入状态切换提示文字与边框颜色。
- (void)updateAppearance {
    NSColor *accent = NSColor.controlAccentColor;
    self.hintLabel.stringValue = self.targeted ? @"⇩  松开以在终端中打开" : @"⇩  也可以把文件夹拖到这里";
    self.hintLabel.textColor = self.targeted ? accent : NSColor.secondaryLabelColor;
    self.layer.backgroundColor = (self.targeted ? [accent colorWithAlphaComponent:0.10] : [NSColor.secondaryLabelColor colorWithAlphaComponent:0.06]).CGColor;
    self.layer.borderWidth = 1.0;
    self.layer.borderColor = (self.targeted ? [accent colorWithAlphaComponent:0.65] : [NSColor.separatorColor colorWithAlphaComponent:0.70]).CGColor;
}

/// 读取拖放数据中的第一个文件夹。
- (NSURL *)folderURLFromDraggingInfo:(id<NSDraggingInfo>)sender {
    NSDictionary *options = @{NSPasteboardURLReadingFileURLsOnlyKey: @YES};
    NSArray<NSURL *> *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:options];
    for (NSURL *url in urls) {
        NSNumber *isDirectory = nil;
        [url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue) {
            return url;
        }
    }
    return nil;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    self.targeted = [self folderURLFromDraggingInfo:sender] != nil;
    [self updateAppearance];
    return self.targeted ? NSDragOperationCopy : NSDragOperationNone;
}

- (void)draggingExited:(nullable id<NSDraggingInfo>)sender {
    self.targeted = NO;
    [self updateAppearance];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSURL *folderURL = [self folderURLFromDraggingInfo:sender];
    self.targeted = NO;
    [self updateAppearance];
    if (!folderURL) {
        return NO;
    }
    [self.delegate dropView:self didReceiveFolderURL:folderURL];
    return YES;
}

@end

/// 菜单栏弹窗的内容控制器，管理选择、打开和最近记录。
@interface RouteViewController : NSViewController <RouteDropViewDelegate, RouteShortcutRecorderDelegate>
@property(nonatomic, strong) NSMutableArray<NSString *> *recentPaths;
@property(nonatomic, strong) RouteHotKeyManager *hotKeyManager;
@property(nonatomic, assign) UInt32 shortcutKeyCode;
@property(nonatomic, assign) NSEventModifierFlags shortcutModifiers;
@property(nonatomic, copy) NSString *shortcutKeyLabel;
@property(nonatomic, strong) NSStackView *rootStack;
@property(nonatomic, strong) NSStackView *recentStack;
@property(nonatomic, strong) NSView *recentSection;
@property(nonatomic, strong) NSLayoutConstraint *recentHeightConstraint;
@property(nonatomic, strong) NSButton *chooseButton;
@property(nonatomic, strong) RouteShortcutRecorderButton *shortcutButton;
@end

@implementation RouteViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        NSArray<NSString *> *storedPaths = [NSUserDefaults.standardUserDefaults stringArrayForKey:RouteHistoryKey] ?: @[];
        _recentPaths = [storedPaths mutableCopy];
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        _shortcutKeyCode = [defaults objectForKey:RouteShortcutKeyCodeKey] ? (UInt32)[defaults integerForKey:RouteShortcutKeyCodeKey] : kVK_ANSI_O;
        _shortcutModifiers = [defaults objectForKey:RouteShortcutModifiersKey] ? (NSEventModifierFlags)[defaults integerForKey:RouteShortcutModifiersKey] : (NSEventModifierFlagCommand | NSEventModifierFlagOption);
        _shortcutKeyLabel = [defaults stringForKey:RouteShortcutLabelKey] ?: @"O";

        _hotKeyManager = [[RouteHotKeyManager alloc] init];
        __weak typeof(self) weakSelf = self;
        _hotKeyManager.handler = ^{
            __strong typeof(weakSelf) self = weakSelf;
            [NSApplication.sharedApplication activateIgnoringOtherApps:YES];
            [self chooseFolder:nil];
        };
        NSError *shortcutError = nil;
        BOOL registered = [_hotKeyManager registerKeyCode:_shortcutKeyCode modifiers:_shortcutModifiers error:&shortcutError];
        NSLog(@"全局快捷键注册%@：%@", registered ? @"成功" : @"失败", shortcutError.localizedDescription ?: @"无错误");
        self.preferredContentSize = NSMakeSize(380.0, [self preferredHeight]);
    }
    return self;
}

- (void)loadView {
    NSVisualEffectView *effectView = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 380, [self preferredHeight])];
    effectView.material = NSVisualEffectMaterialPopover;
    effectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    effectView.state = NSVisualEffectStateActive;
    self.view = effectView;

    self.rootStack = [[NSStackView alloc] init];
    self.rootStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.rootStack.alignment = NSLayoutAttributeWidth;
    self.rootStack.distribution = NSStackViewDistributionFill;
    self.rootStack.spacing = 0.0;
    self.rootStack.translatesAutoresizingMaskIntoConstraints = NO;
    [effectView addSubview:self.rootStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.rootStack.leadingAnchor constraintEqualToAnchor:effectView.leadingAnchor],
        [self.rootStack.trailingAnchor constraintEqualToAnchor:effectView.trailingAnchor],
        [self.rootStack.topAnchor constraintEqualToAnchor:effectView.topAnchor],
        [self.rootStack.bottomAnchor constraintEqualToAnchor:effectView.bottomAnchor]
    ]];

    [self.rootStack addArrangedSubview:[self buildHeader]];
    [self.rootStack addArrangedSubview:[self separator]];
    [self.rootStack addArrangedSubview:[self buildActionSection]];
    [self.rootStack addArrangedSubview:[self separator]];
    [self.rootStack addArrangedSubview:[self buildShortcutSection]];
    [self.rootStack addArrangedSubview:[self separator]];

    self.recentSection = [self buildRecentSection];
    self.recentHeightConstraint = [self.recentSection.heightAnchor constraintEqualToConstant:40.0];
    self.recentHeightConstraint.active = YES;
    [self.rootStack addArrangedSubview:self.recentSection];
    [self.rootStack addArrangedSubview:[self separator]];
    [self.rootStack addArrangedSubview:[self buildFooter]];
    [self refreshRecentRows];
}

/// 构造顶部品牌与就绪状态区域。
- (NSView *)buildHeader {
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container.heightAnchor constraintEqualToConstant:64.0].active = YES;

    NSImageView *iconView = [[NSImageView alloc] init];
    iconView.image = [NSImage imageWithSystemSymbolName:@"terminal.fill" accessibilityDescription:@"终端"];
    iconView.contentTintColor = NSColor.controlAccentColor;
    iconView.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:18.0 weight:NSFontWeightSemibold];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *title = [NSTextField labelWithString:@"路径终端"];
    title.font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightSemibold];
    NSTextField *subtitle = [NSTextField labelWithString:@"把文件夹送到 Terminal"];
    subtitle.font = [NSFont systemFontOfSize:11.0];
    subtitle.textColor = NSColor.secondaryLabelColor;

    NSStackView *labels = [NSStackView stackViewWithViews:@[title, subtitle]];
    labels.orientation = NSUserInterfaceLayoutOrientationVertical;
    labels.alignment = NSLayoutAttributeLeading;
    labels.spacing = 2.0;
    labels.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *readyDot = [[NSView alloc] init];
    readyDot.wantsLayer = YES;
    readyDot.layer.cornerRadius = 3.5;
    readyDot.layer.backgroundColor = NSColor.systemGreenColor.CGColor;
    readyDot.toolTip = @"应用已就绪";
    readyDot.translatesAutoresizingMaskIntoConstraints = NO;

    [container addSubview:iconView];
    [container addSubview:labels];
    [container addSubview:readyDot];
    [NSLayoutConstraint activateConstraints:@[
        [iconView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:18.0],
        [iconView.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [iconView.widthAnchor constraintEqualToConstant:34.0],
        [iconView.heightAnchor constraintEqualToConstant:34.0],
        [labels.leadingAnchor constraintEqualToAnchor:iconView.trailingAnchor constant:10.0],
        [labels.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [readyDot.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-18.0],
        [readyDot.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [readyDot.widthAnchor constraintEqualToConstant:7.0],
        [readyDot.heightAnchor constraintEqualToConstant:7.0]
    ]];
    return container;
}

/// 构造选择按钮与拖放区域。
- (NSView *)buildActionSection {
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container.heightAnchor constraintEqualToConstant:126.0].active = YES;

    self.chooseButton = [NSButton buttonWithTitle:@"选择文件夹     ⌘O" target:self action:@selector(chooseFolder:)];
    self.chooseButton.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    self.chooseButton.image = [NSImage imageWithSystemSymbolName:@"folder.badge.plus" accessibilityDescription:nil];
    self.chooseButton.imagePosition = NSImageLeft;
    self.chooseButton.bezelStyle = NSBezelStyleRounded;
    self.chooseButton.controlSize = NSControlSizeLarge;
    self.chooseButton.keyEquivalent = @"o";
    self.chooseButton.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    self.chooseButton.translatesAutoresizingMaskIntoConstraints = NO;

    RouteDropView *dropView = [[RouteDropView alloc] init];
    dropView.delegate = self;
    dropView.translatesAutoresizingMaskIntoConstraints = NO;

    [container addSubview:self.chooseButton];
    [container addSubview:dropView];
    [NSLayoutConstraint activateConstraints:@[
        [self.chooseButton.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
        [self.chooseButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16.0],
        [self.chooseButton.topAnchor constraintEqualToAnchor:container.topAnchor constant:15.0],
        [self.chooseButton.heightAnchor constraintEqualToConstant:42.0],
        [dropView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
        [dropView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16.0],
        [dropView.topAnchor constraintEqualToAnchor:self.chooseButton.bottomAnchor constant:12.0],
        [dropView.heightAnchor constraintEqualToConstant:36.0]
    ]];
    return container;
}

/// 构造始终可见的快捷键设置行，让设置入口无需进入二级页面。
- (NSView *)buildShortcutSection {
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container.heightAnchor constraintEqualToConstant:58.0].active = YES;

    NSImageView *keyboardIcon = [[NSImageView alloc] init];
    keyboardIcon.image = [NSImage imageWithSystemSymbolName:@"keyboard" accessibilityDescription:@"全局快捷键"];
    keyboardIcon.contentTintColor = NSColor.secondaryLabelColor;
    keyboardIcon.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *title = [NSTextField labelWithString:@"全局快捷键"];
    title.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    NSTextField *subtitle = [NSTextField labelWithString:@"在任意 App 中快速选择文件夹"];
    subtitle.font = [NSFont systemFontOfSize:10.0];
    subtitle.textColor = NSColor.secondaryLabelColor;
    NSStackView *labels = [NSStackView stackViewWithViews:@[title, subtitle]];
    labels.orientation = NSUserInterfaceLayoutOrientationVertical;
    labels.alignment = NSLayoutAttributeLeading;
    labels.spacing = 2.0;
    labels.translatesAutoresizingMaskIntoConstraints = NO;

    self.shortcutButton = [RouteShortcutRecorderButton buttonWithTitle:@"" target:self action:@selector(beginShortcutRecording:)];
    self.shortcutButton.recorderDelegate = self;
    self.shortcutButton.bezelStyle = NSBezelStyleRounded;
    self.shortcutButton.font = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.shortcutButton.toolTip = @"点击后按下新的快捷键，按 Escape 取消";
    self.shortcutButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.shortcutButton showShortcutWithModifiers:self.shortcutModifiers keyLabel:self.shortcutKeyLabel];

    [container addSubview:keyboardIcon];
    [container addSubview:labels];
    [container addSubview:self.shortcutButton];
    [NSLayoutConstraint activateConstraints:@[
        [keyboardIcon.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:17.0],
        [keyboardIcon.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [keyboardIcon.widthAnchor constraintEqualToConstant:20.0],
        [keyboardIcon.heightAnchor constraintEqualToConstant:20.0],
        [labels.leadingAnchor constraintEqualToAnchor:keyboardIcon.trailingAnchor constant:10.0],
        [labels.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [self.shortcutButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-14.0],
        [self.shortcutButton.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [self.shortcutButton.widthAnchor constraintGreaterThanOrEqualToConstant:82.0],
        [self.shortcutButton.heightAnchor constraintEqualToConstant:28.0]
    ]];
    return container;
}

/// 构造最近文件夹区域，内容会在打开成功后刷新。
- (NSView *)buildRecentSection {
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *heading = [NSTextField labelWithString:@"最近使用"];
    heading.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
    heading.textColor = NSColor.secondaryLabelColor;
    heading.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton *clearButton = [NSButton buttonWithTitle:@"清除" target:self action:@selector(clearHistory:)];
    clearButton.bordered = NO;
    clearButton.font = [NSFont systemFontOfSize:10.0];
    clearButton.contentTintColor = NSColor.secondaryLabelColor;
    clearButton.translatesAutoresizingMaskIntoConstraints = NO;

    self.recentStack = [[NSStackView alloc] init];
    self.recentStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.recentStack.alignment = NSLayoutAttributeWidth;
    self.recentStack.spacing = 0.0;
    self.recentStack.translatesAutoresizingMaskIntoConstraints = NO;

    [container addSubview:heading];
    [container addSubview:clearButton];
    [container addSubview:self.recentStack];
    [NSLayoutConstraint activateConstraints:@[
        [heading.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
        [heading.topAnchor constraintEqualToAnchor:container.topAnchor constant:12.0],
        [clearButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-12.0],
        [clearButton.centerYAnchor constraintEqualToAnchor:heading.centerYAnchor],
        [self.recentStack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:10.0],
        [self.recentStack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-10.0],
        [self.recentStack.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:6.0],
        [self.recentStack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-8.0]
    ]];
    return container;
}

/// 构造底部终端标记与退出操作。
- (NSView *)buildFooter {
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container.heightAnchor constraintEqualToConstant:36.0].active = YES;

    NSTextField *terminalLabel = [NSTextField labelWithString:@"Terminal.app"];
    terminalLabel.font = [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightRegular];
    terminalLabel.textColor = NSColor.tertiaryLabelColor;
    terminalLabel.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton *quitButton = [NSButton buttonWithTitle:@"退出" target:NSApplication.sharedApplication action:@selector(terminate:)];
    quitButton.bordered = NO;
    quitButton.font = [NSFont systemFontOfSize:11.0];
    quitButton.contentTintColor = NSColor.secondaryLabelColor;
    quitButton.translatesAutoresizingMaskIntoConstraints = NO;

    [container addSubview:terminalLabel];
    [container addSubview:quitButton];
    [NSLayoutConstraint activateConstraints:@[
        [terminalLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
        [terminalLabel.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [quitButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-12.0],
        [quitButton.centerYAnchor constraintEqualToAnchor:container.centerYAnchor]
    ]];
    return container;
}

/// 创建细分隔线，使界面层级与系统弹窗一致。
- (NSView *)separator {
    NSBox *separator = [[NSBox alloc] init];
    separator.boxType = NSBoxSeparator;
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    [separator.heightAnchor constraintEqualToConstant:1.0].active = YES;
    return separator;
}

/// 重新创建最近文件夹按钮，并同步弹窗高度。
- (void)refreshRecentRows {
    for (NSView *view in self.recentStack.arrangedSubviews.copy) {
        [self.recentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }

    for (NSString *path in self.recentPaths) {
        NSString *name = path.lastPathComponent.length > 0 ? path.lastPathComponent : path;
        NSString *home = NSHomeDirectory();
        NSString *shortPath = [path hasPrefix:home] ? [path stringByReplacingCharactersInRange:NSMakeRange(0, home.length) withString:@"~"] : path;
        NSString *title = [NSString stringWithFormat:@"%@    %@", name, shortPath];

        NSButton *row = [NSButton buttonWithTitle:title target:self action:@selector(openRecentFolder:)];
        row.bordered = NO;
        row.alignment = NSTextAlignmentLeft;
        row.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
        row.image = [NSImage imageWithSystemSymbolName:@"folder.fill" accessibilityDescription:nil];
        row.imagePosition = NSImageLeft;
        row.contentTintColor = NSColor.controlAccentColor;
        row.toolTip = path;
        row.identifier = path;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [row.heightAnchor constraintEqualToConstant:42.0].active = YES;
        [self.recentStack addArrangedSubview:row];
    }

    self.recentSection.hidden = self.recentPaths.count == 0;
    self.recentHeightConstraint.constant = 40.0 + self.recentPaths.count * 42.0;
    self.preferredContentSize = NSMakeSize(380.0, [self preferredHeight]);
}

/// 根据最近记录数量计算紧凑但不拥挤的弹窗高度。
- (CGFloat)preferredHeight {
    CGFloat baseHeight = 287.0;
    return self.recentPaths.count == 0 ? baseHeight : baseHeight + 40.0 + self.recentPaths.count * 42.0;
}

- (void)chooseFolder:(id)sender {
    (void)sender;
    [NSApplication.sharedApplication activateIgnoringOtherApps:YES];
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.title = @"选择要在终端中打开的文件夹";
    panel.prompt = @"在终端中打开";
    panel.message = @"选择一个文件夹，路径终端会为它打开新的 Terminal 窗口。";
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.canCreateDirectories = YES;
    if (self.recentPaths.firstObject) {
        panel.directoryURL = [NSURL fileURLWithPath:self.recentPaths.firstObject isDirectory:YES];
    }

    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        [self openFolderURL:panel.URL];
    }
}

- (void)beginShortcutRecording:(RouteShortcutRecorderButton *)sender {
    [sender beginRecording];
}

/// 尝试注册新组合；发生冲突时恢复旧快捷键并明确提示用户。
- (void)shortcutRecorder:(RouteShortcutRecorderButton *)recorder
         didRecordKeyCode:(UInt32)keyCode
                modifiers:(NSEventModifierFlags)modifiers
                 keyLabel:(NSString *)keyLabel {
    UInt32 oldKeyCode = self.shortcutKeyCode;
    NSEventModifierFlags oldModifiers = self.shortcutModifiers;
    NSString *oldKeyLabel = self.shortcutKeyLabel;

    NSError *error = nil;
    if (![self.hotKeyManager registerKeyCode:keyCode modifiers:modifiers error:&error]) {
        [self.hotKeyManager registerKeyCode:oldKeyCode modifiers:oldModifiers error:nil];
        [recorder showShortcutWithModifiers:oldModifiers keyLabel:oldKeyLabel];
        [self showErrorWithTitle:@"快捷键不可用" message:error.localizedDescription];
        return;
    }

    self.shortcutKeyCode = keyCode;
    self.shortcutModifiers = modifiers;
    self.shortcutKeyLabel = keyLabel;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setInteger:keyCode forKey:RouteShortcutKeyCodeKey];
    [defaults setInteger:(NSInteger)modifiers forKey:RouteShortcutModifiersKey];
    [defaults setObject:keyLabel forKey:RouteShortcutLabelKey];
    [recorder showShortcutWithModifiers:modifiers keyLabel:keyLabel];
}

- (void)openRecentFolder:(NSButton *)sender {
    NSString *path = sender.identifier;
    if (path) {
        [self openFolderURL:[NSURL fileURLWithPath:path isDirectory:YES]];
    }
}

- (void)clearHistory:(id)sender {
    [self.recentPaths removeAllObjects];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:RouteHistoryKey];
    [self refreshRecentRows];
}

- (void)dropView:(RouteDropView *)dropView didReceiveFolderURL:(NSURL *)folderURL {
    [self openFolderURL:folderURL];
}

/// 使用工作区 API 把文件夹交给系统自带 Terminal，并处理失败状态。
- (void)openFolderURL:(NSURL *)folderURL {
    NSNumber *isDirectory = nil;
    BOOL reachable = [folderURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
    if (!reachable || !isDirectory.boolValue) {
        [self showErrorWithTitle:@"无法打开终端" message:@"这个文件夹已被移动、删除或当前不可访问。"];
        return;
    }

    NSURL *terminalURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.Terminal"];
    if (!terminalURL) {
        [self showErrorWithTitle:@"无法打开终端" message:@"系统中没有找到 Terminal.app。"];
        return;
    }

    self.chooseButton.enabled = NO;
    self.chooseButton.title = @"正在打开…";
    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = YES;

    __weak typeof(self) weakSelf = self;
    [NSWorkspace.sharedWorkspace openURLs:@[folderURL]
                     withApplicationAtURL:terminalURL
                            configuration:configuration
                        completionHandler:^(NSRunningApplication * _Nullable app, NSError * _Nullable error) {
        (void)app;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            self.chooseButton.enabled = YES;
            self.chooseButton.title = @"选择文件夹     ⌘O";
            if (error) {
                [self showErrorWithTitle:@"无法打开终端" message:error.localizedDescription];
            } else {
                [self rememberFolderURL:folderURL];
            }
        });
    }];
}

/// 将成功打开的路径去重后置顶，并最多保留六条。
- (void)rememberFolderURL:(NSURL *)folderURL {
    NSString *path = folderURL.URLByStandardizingPath.path;
    [self.recentPaths removeObject:path];
    [self.recentPaths insertObject:path atIndex:0];
    if (self.recentPaths.count > RouteMaximumHistoryCount) {
        [self.recentPaths removeObjectsInRange:NSMakeRange(RouteMaximumHistoryCount, self.recentPaths.count - RouteMaximumHistoryCount)];
    }
    [NSUserDefaults.standardUserDefaults setObject:self.recentPaths forKey:RouteHistoryKey];
    [self refreshRecentRows];
}

/// 使用系统警告框呈现可恢复的错误。
- (void)showErrorWithTitle:(NSString *)title message:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"知道了"];
    [alert runModal];
}

@end

/// 管理菜单栏图标、弹窗显示与应用生命周期。
@interface RouteAppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) NSPopover *popover;
@end

@implementation RouteAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    button.image = [NSImage imageWithSystemSymbolName:@"terminal" accessibilityDescription:@"路径终端"];
    button.imagePosition = NSImageOnly;
    button.toolTip = @"路径终端";
    button.target = self;
    button.action = @selector(togglePopover:);

    self.popover = [[NSPopover alloc] init];
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.animates = YES;
    self.popover.contentViewController = [[RouteViewController alloc] init];
}

- (void)togglePopover:(id)sender {
    if (self.popover.shown) {
        [self.popover performClose:sender];
        return;
    }
    NSStatusBarButton *button = self.statusItem.button;
    if (button) {
        [self.popover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMinY];
        [self.popover.contentViewController.view.window makeKeyWindow];
    }
}

@end

/// 创建无主窗口的原生菜单栏应用。
int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        RouteAppDelegate *delegate = [[RouteAppDelegate alloc] init];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
