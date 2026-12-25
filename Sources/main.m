#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Carbon/Carbon.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <ServiceManagement/ServiceManagement.h>
#import <dlfcn.h>

// Public AppKit Touch Bars only work while their app is active. The system-modal
// API lets this input helper stay visible without taking keyboard focus.
@interface NSTouchBar (SystemModal)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)bar
                         placement:(NSInteger)placement
           systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)bar;
@end

@interface NSTouchBarItem (SystemTray)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

static NSTouchBarItemIdentifier const UpItemID = @"io.touchbarcursor.arrows.up";
static NSTouchBarItemIdentifier const DownItemID = @"io.touchbarcursor.arrows.down";
static NSTouchBarItemIdentifier const BrightnessDownItemID = @"io.touchbarcursor.brightness.down";
static NSTouchBarItemIdentifier const BrightnessUpItemID = @"io.touchbarcursor.brightness.up";
static NSTouchBarItemIdentifier const VolumeDownItemID = @"io.touchbarcursor.volume.down";
static NSTouchBarItemIdentifier const VolumeUpItemID = @"io.touchbarcursor.volume.up";
static NSTouchBarItemIdentifier const MuteItemID = @"io.touchbarcursor.volume.mute";
static NSTouchBarItemIdentifier const TrayItemID = @"io.touchbarcursor.arrows.tray";
static const NSInteger AppControlsPlacement = 1;

typedef void (*SetControlStripPresence)(CFStringRef identifier, BOOL visible);
typedef void (*SetModalCloseBox)(BOOL visible);

static CGEventRef CreateArrowEvent(CGEventSourceRef source, CGKeyCode key,
                                   BOOL keyDown, CGEventFlags flags) CF_RETURNS_RETAINED {
    CGEventRef event = CGEventCreateKeyboardEvent(source, key, keyDown);
    if (event) {
        // Keep the flags Quartz assigns to an arrow key, and add only held shortcut modifiers.
        CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl |
                                 kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
        CGEventSetFlags(event, (CGEventGetFlags(event) & ~modifiers) | (flags & modifiers));
    }
    return event;
}

static CGEventRef CreateSystemKeyEvent(unsigned short key, int state) CF_RETURNS_RETAINED {
    // Brightness and volume use macOS's auxiliary keys, not regular keyboard key codes.
    NSInteger stateBits = state << 8;
    __attribute__((objc_precise_lifetime)) NSEvent *event =
        [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
                     modifierFlags:stateBits timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:0 context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS
                             data1:((NSInteger)key << 16) | stateBits data2:-1];
    CGEventRef cgEvent = event.CGEvent;
    return cgEvent ? (CGEventRef)CFRetain(cgEvent) : NULL;
}

static void PostAndReleaseKeyPair(CGEventTapLocation tap, CGEventRef down, CGEventRef up) {
    if (down && up) {
        CGEventPost(tap, down);
        CGEventPost(tap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
}

@interface ArrowsApp : NSObject <NSApplicationDelegate, NSMenuItemValidation> {
    NSStatusItem *_statusItem;
    NSTouchBar *_arrowBar;
    NSCustomTouchBarItem *_trayItem;
    void *_dfr;
    SetControlStripPresence _setControlStripPresence;
    SetModalCloseBox _setModalCloseBox;
    BOOL _requestedKeyboardAccess;
}
@end

@implementation ArrowsApp

- (NSCustomTouchBarItem *)arrowItem:(NSTouchBarItemIdentifier)identifier
                             title:(NSString *)title
                             label:(NSString *)label
                               key:(CGKeyCode)key {
    NSCustomTouchBarItem *item = [[NSCustomTouchBarItem alloc] initWithIdentifier:identifier];
    NSButton *button = [NSButton buttonWithTitle:title target:self action:@selector(sendArrow:)];
    button.tag = key;
    button.font = [NSFont systemFontOfSize:19 weight:NSFontWeightMedium];
    button.accessibilityLabel = label;
    item.customizationLabel = label;
    item.view = button;
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:76].active = YES;
    return item;
}

- (NSCustomTouchBarItem *)systemKeyItem:(NSTouchBarItemIdentifier)identifier
                                 symbol:(NSString *)symbol
                          fallbackTitle:(NSString *)title
                                  label:(NSString *)label
                                    key:(unsigned short)key {
    NSCustomTouchBarItem *item = [[NSCustomTouchBarItem alloc] initWithIdentifier:identifier];
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    NSButton *button = image ? [NSButton buttonWithImage:image target:self action:@selector(sendSystemKey:)]
                             : [NSButton buttonWithTitle:title target:self action:@selector(sendSystemKey:)];
    button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightMedium];
    button.tag = key;
    button.accessibilityLabel = label;
    item.customizationLabel = label;
    item.view = button;
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return item;
}

- (NSTouchBar *)makeArrowBar {
    NSArray<NSTouchBarItem *> *items = @[
        [self arrowItem:UpItemID title:@"↑" label:@"Up Arrow" key:kVK_UpArrow],
        [self arrowItem:DownItemID title:@"↓" label:@"Down Arrow" key:kVK_DownArrow],
        [self systemKeyItem:BrightnessDownItemID symbol:@"sun.min" fallbackTitle:@"☀−"
                      label:@"Decrease Display Brightness" key:NX_KEYTYPE_BRIGHTNESS_DOWN],
        [self systemKeyItem:BrightnessUpItemID symbol:@"sun.max" fallbackTitle:@"☀+"
                      label:@"Increase Display Brightness" key:NX_KEYTYPE_BRIGHTNESS_UP],
        [self systemKeyItem:VolumeDownItemID symbol:@"speaker.wave.1" fallbackTitle:@"Vol −"
                      label:@"Decrease Volume" key:NX_KEYTYPE_SOUND_DOWN],
        [self systemKeyItem:VolumeUpItemID symbol:@"speaker.wave.3" fallbackTitle:@"Vol +"
                      label:@"Increase Volume" key:NX_KEYTYPE_SOUND_UP],
        [self systemKeyItem:MuteItemID symbol:@"speaker.slash" fallbackTitle:@"Mute"
                      label:@"Toggle Mute" key:NX_KEYTYPE_MUTE],
    ];
    NSTouchBar *bar = [NSTouchBar new];
    bar.templateItems = [NSSet setWithArray:items];
    bar.defaultItemIdentifiers = @[UpItemID, DownItemID, NSTouchBarItemIdentifierFlexibleSpace,
                                   BrightnessDownItemID, BrightnessUpItemID, NSTouchBarItemIdentifierFixedSpaceSmall,
                                   VolumeDownItemID, VolumeUpItemID, MuteItemID];
    return bar;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if ([NSTouchBar respondsToSelector:@selector(presentSystemModalTouchBar:placement:systemTrayItemIdentifier:)] &&
        [NSTouchBar respondsToSelector:@selector(dismissSystemModalTouchBar:)]) {
        _arrowBar = [self makeArrowBar];
        [self installControlStripLauncher];
    } else {
        NSLog(@"System-wide Touch Bar controls are unavailable on this version of macOS.");
    }
    [self installMenu];
    [self showArrows:nil];
}

- (void)installControlStripLauncher {
    _dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY | RTLD_LOCAL);
    if (!_dfr) return;

    _setModalCloseBox = (SetModalCloseBox)dlsym(_dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    _setControlStripPresence = (SetControlStripPresence)dlsym(_dfr, "DFRElementSetControlStripPresenceForIdentifier");
    if (!_setControlStripPresence ||
        ![NSTouchBarItem respondsToSelector:@selector(addSystemTrayItem:)] ||
        ![NSTouchBarItem respondsToSelector:@selector(removeSystemTrayItem:)]) return;

    _trayItem = [[NSCustomTouchBarItem alloc] initWithIdentifier:TrayItemID];
    NSButton *button = [NSButton buttonWithTitle:@"↑↓" target:self action:@selector(showArrows:)];
    button.accessibilityLabel = @"Show Arrow Keys";
    _trayItem.view = button;
    [NSTouchBarItem addSystemTrayItem:_trayItem];
    _setControlStripPresence((__bridge CFStringRef)TrayItemID, YES);
}

- (void)installMenu {
    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _statusItem.button.title = @"↑↓";
    _statusItem.button.toolTip = @"Touch Bar Arrows";
    _statusItem.button.accessibilityLabel = @"Touch Bar Arrows";

    NSMenu *menu = [NSMenu new];
    if (_arrowBar) {
        [menu addItemWithTitle:@"Show Arrow Keys" action:@selector(showArrows:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"Hide Arrow Keys" action:@selector(hideArrows:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"Open Accessibility Settings…" action:@selector(openKeyboardAccess:) keyEquivalent:@""].target = self;
    } else {
        [menu addItemWithTitle:@"System-wide Touch Bar unavailable" action:NULL keyEquivalent:@""];
    }
    [menu addItem:NSMenuItem.separatorItem];
    if (@available(macOS 13.0, *)) {
        [menu addItemWithTitle:@"Open at Login" action:@selector(toggleOpenAtLogin:) keyEquivalent:@""].target = self;
    }
    [menu addItemWithTitle:@"Quit Touch Bar Arrows" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
    _statusItem.menu = menu;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(openKeyboardAccess:)) {
        item.title = CGPreflightPostEventAccess() ? @"Open Accessibility Settings…" : @"Enable Keyboard Access…";
    }
    if (@available(macOS 13.0, *)) {
        if (item.action == @selector(toggleOpenAtLogin:)) {
            SMAppServiceStatus status = SMAppService.mainAppService.status;
            item.state = status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
            item.title = status == SMAppServiceStatusRequiresApproval ? @"Allow Open at Login…" : @"Open at Login";
        }
    }
    return YES;
}

- (void)toggleOpenAtLogin:(id)sender {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = SMAppService.mainAppService;
        SMAppServiceStatus status = service.status;
        if (status == SMAppServiceStatusRequiresApproval) {
            [SMAppService openSystemSettingsLoginItems];
            return;
        }

        NSError *error = nil;
        BOOL enabled = status == SMAppServiceStatusEnabled;
        BOOL changed = enabled ? [service unregisterAndReturnError:&error] : [service registerAndReturnError:&error];
        if (service.status == SMAppServiceStatusRequiresApproval) {
            [SMAppService openSystemSettingsLoginItems];
        } else if (!changed && error) {
            [[NSAlert alertWithError:error] runModal];
        }
    }
}

- (void)showArrows:(id)sender {
    if (!_arrowBar) return;
    if (_setModalCloseBox) _setModalCloseBox(YES);
    [NSTouchBar presentSystemModalTouchBar:_arrowBar placement:AppControlsPlacement
                  systemTrayItemIdentifier:_trayItem.identifier];
}

- (void)hideArrows:(id)sender {
    if (_arrowBar) [NSTouchBar dismissSystemModalTouchBar:_arrowBar];
}

- (void)openKeyboardAccess:(id)sender {
    _requestedKeyboardAccess = YES;
    if (!CGPreflightPostEventAccess()) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Touch Bar Arrows can’t send keystrokes";
        alert.informativeText = [NSString stringWithFormat:
            @"In Accessibility settings, enable the installed app. If it’s already enabled, remove the old entry, then click + to add this copy and turn it on:\n\n%@",
            NSBundle.mainBundle.bundlePath];
        [alert addButtonWithTitle:@"Open Settings"];
        [alert addButtonWithTitle:@"Later"];
        if ([alert runModal] != NSAlertFirstButtonReturn) return;
    }
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (BOOL)canSendKeys {
    if (CGPreflightPostEventAccess()) return YES;
    NSBeep();
    if (!_requestedKeyboardAccess) [self openKeyboardAccess:nil];
    return NO;
}

- (void)sendArrow:(NSButton *)sender {
    if (![self canSendKeys]) return;

    CGKeyCode key = (CGKeyCode)sender.tag;
    CGEventFlags flags = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    CGEventRef down = CreateArrowEvent(NULL, key, YES, flags);
    CGEventRef up = CreateArrowEvent(NULL, key, NO, flags);
    PostAndReleaseKeyPair(kCGHIDEventTap, down, up);
}

- (void)sendSystemKey:(NSButton *)sender {
    if (![self canSendKeys]) return;

    unsigned short key = (unsigned short)sender.tag;
    CGEventRef down = CreateSystemKeyEvent(key, NX_KEYDOWN);
    CGEventRef up = CreateSystemKeyEvent(key, NX_KEYUP);
    PostAndReleaseKeyPair(kCGHIDEventTap, down, up);
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self hideArrows:nil];
    if (_trayItem) {
        _setControlStripPresence((__bridge CFStringRef)TrayItemID, NO);
        [NSTouchBarItem removeSystemTrayItem:_trayItem];
    }
    if (_dfr) dlclose(_dfr);
}

@end

static int ConfigureLoginItem(BOOL enable) {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = SMAppService.mainAppService;
        SMAppServiceStatus status = service.status;
        if (enable && status != SMAppServiceStatusEnabled && status != SMAppServiceStatusRequiresApproval) {
            NSError *error = nil;
            if (![service registerAndReturnError:&error] && service.status != SMAppServiceStatusRequiresApproval) {
                fprintf(stderr, "Could not register login item: %s\n", error.localizedDescription.UTF8String ?: "Unknown error");
                return 1;
            }
        }
        switch (service.status) {
            case SMAppServiceStatusEnabled:
                puts("Open at Login: enabled");
                return 0;
            case SMAppServiceStatusRequiresApproval:
                puts("Open at Login: requires approval in System Settings > General > Login Items");
                return 2;
            case SMAppServiceStatusNotRegistered:
                puts("Open at Login: not registered");
                return 1;
            case SMAppServiceStatusNotFound:
                puts("Open at Login: app not found");
                return 1;
        }
    }
    fputs("Open at Login requires macOS 13 or later.\n", stderr);
    return 1;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--enable-login") == 0) return ConfigureLoginItem(YES);
        if (argc == 2 && strcmp(argv[1], "--login-status") == 0) return ConfigureLoginItem(NO);

        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) ArrowsApp *delegate = [ArrowsApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
