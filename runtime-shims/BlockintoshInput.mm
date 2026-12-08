// Copyright (C) 2026 the Blockintosh contributors (https://github.com/multision/BedrockOnMacOS)
// Modified 2026-12-07 by Bedrock Native contributors (https://github.com/jakezp/bedrock-native):
//   - Virtual GCMouse / GCKeyboard AppKit NSEvent bridge for headless / Screen Sharing / VNC Macs.
//   - Smooth scroll routing into GCMouse xValue with momentum-tail filter, BOM_INVERT_SCROLL, and
//     NSEvent consumption to prevent UIKit double-scroll.
//   - Fullscreen pointer grab (BOM_FULLSCREEN_GRAB) and per-event center re-warp with outlier guard.
// Licensed under the GNU Affero General Public License, version 3 (AGPL-3.0-only).
//
// Blockintosh Native: Minecraft for iOS's keyboard and mouse on a Mac.
//
// The game reads the keyboard and mouse through the GameController framework (GCKeyboard, GCMouse), not through
// UIKit's key presses. On the Mac every key press also travels the UIKit responder chain, finds no one to handle it
// and returns to AppKit, which beeps, and which leaves full screen on Esc. In the game's window this marks every key
// press as handled, so nothing beeps and Esc stays in the game. Text fields come first in the responder chain and
// still get their keys, and menu shortcuts (Cmd+Q) are AppKit's before any of this.
//
// On headless or remote-controlled Macs (Screen Sharing, VNC, software KVMs) there is no physical USB/Bluetooth HID
// device, so GameController reports GCMouse.current == nil and GCKeyboard.coalescedKeyboard == nil and Minecraft
// never attaches its click/key handlers (hover works via UIKit, but Ore UI clicks and all keys are ignored). When no
// real GCMouse/GCKeyboard is connected, this provides a virtual GCMouse/GCKeyboard proxy fed from AppKit's local
// NSEvent monitor so clicks, scroll, look deltas and keys work seamlessly everywhere.
//
// The game asks to lock the pointer in play (-prefersPointerLocked), which Mac Catalyst doesn't grant in a window.
// While the game asks for it and its window is the key window of the active app, this hides the cursor, holds it in
// the middle of the game's window and detaches it from the mouse; the game keeps reading the mouse's movement from
// GCMouse. It lets go as soon as the game stops asking (a menu, the inventory, Esc) or the window loses focus.
//
// The game marks its buttons as pointer regions (-pointerInteraction:regionForRequest:defaultRegion:) without a pointer
// style, so UIKit gives them its automatic effect, which on the Mac snaps the cursor onto each button like an iPad's.
// This gives the game's view controller a style for its regions: the plain system pointer, which doesn't snap.
//
// On by default; BOM_QUIET_KEYS=0, BOM_POINTER_LOCK=0, BOM_SYSTEM_POINTER=0 and BOM_VIRTUAL_INPUT=0 turn parts off.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <GameController/GameController.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "PearRuntime.h"

static BOOL BOMIsGameWindow(UIWindow *window) {
    Class controller = NSClassFromString(@"minecraftpeViewControllerBase");
    return controller && [window.rootViewController isKindOfClass:controller];
}

static id BOMAppKitApplication(void) {
    Class cls = NSClassFromString(@"NSApplication");
    return [cls respondsToSelector:@selector(sharedApplication)] ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedApplication)) : nil;
}

static BOOL BOMIsUINSWindow(id window) {
    if (!window) return NO;
    for (Class cls = [window class]; cls; cls = class_getSuperclass(cls)) {
        if (strcmp(class_getName(cls), "UINSWindow") == 0) return YES;
    }
    return NO;
}

/// The game's AppKit window, when it is the key window of the active app.
static id BOMKeyGameWindow(void) {
    id app = BOMAppKitApplication();
    if (!app || !((BOOL (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"isActive"))) return nil;
    id window = ((id (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"keyWindow"));
    return BOMIsUINSWindow(window) ? window : nil;
}

#pragma mark Keys

static void BOMQuietKeys(void) {
    for (NSString *name in @[ @"pressesBegan:withEvent:", @"pressesChanged:withEvent:", @"pressesEnded:withEvent:",
                              @"pressesCancelled:withEvent:" ]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod(UIWindow.class, selector);
        if (!method) continue;
        // UIWindow inherits these from UIResponder: add them to UIWindow alone, so every other responder keeps UIKit's.
        IMP original = method_getImplementation(method);
        IMP replacement = imp_implementationWithBlock(^(id self, NSSet *presses, UIPressesEvent *event) {
            if ([self isKindOfClass:UIWindow.class] && BOMIsGameWindow(self)) return;   // handled: the game reads GCKeyboard
            ((void (*)(id, SEL, NSSet *, UIPressesEvent *))original)(self, selector, presses, event);
        });
        if (!class_addMethod(UIWindow.class, selector, replacement, method_getTypeEncoding(method)))
            method_setImplementation(method, replacement);
    }
}

#pragma mark Virtual GCMouse & GCKeyboard Fallback (for Screen Sharing / VNC / Headless Macs)

@interface BOMVirtualAxis : NSObject
@property (nonatomic, assign) float value;
@end
@implementation BOMVirtualAxis
@end

@interface BOMVirtualButton : NSObject
@property (nonatomic, assign) float value;
@property (nonatomic, assign, getter=isPressed) BOOL pressed;
@property (nonatomic, copy) GCControllerButtonValueChangedHandler valueChangedHandler;
@property (nonatomic, copy) GCControllerButtonValueChangedHandler pressedChangedHandler;
- (void)firePressed:(BOOL)pressed;
@end

@implementation BOMVirtualButton
- (void)firePressed:(BOOL)pressed {
    self.pressed = pressed;
    self.value = pressed ? 1.0f : 0.0f;
    if (self.valueChangedHandler) {
        self.valueChangedHandler((GCControllerButtonInput *)self, self.value, pressed);
    }
    if (self.pressedChangedHandler) {
        self.pressedChangedHandler((GCControllerButtonInput *)self, self.value, pressed);
    }
}
@end

@interface BOMVirtualDirectionPad : NSObject
@property (nonatomic, strong) BOMVirtualAxis *xAxis;
@property (nonatomic, strong) BOMVirtualAxis *yAxis;
@property (nonatomic, copy) GCControllerDirectionPadValueChangedHandler valueChangedHandler;
- (void)fireX:(float)x y:(float)y;
@end

@implementation BOMVirtualDirectionPad
- (instancetype)init {
    if ((self = [super init])) {
        _xAxis = [BOMVirtualAxis new];
        _yAxis = [BOMVirtualAxis new];
    }
    return self;
}
- (void)fireX:(float)x y:(float)y {
    self.xAxis.value = x;
    self.yAxis.value = y;
    if (self.valueChangedHandler) {
        self.valueChangedHandler((GCControllerDirectionPad *)self, x, y);
    }
}
@end

@interface BOMVirtualMouseInput : NSObject
@property (nonatomic, strong) BOMVirtualButton *leftButton;
@property (nonatomic, strong) BOMVirtualButton *rightButton;
@property (nonatomic, strong) BOMVirtualButton *middleButton;
@property (nonatomic, strong) BOMVirtualDirectionPad *scroll;
@property (nonatomic, strong) NSArray<BOMVirtualButton *> *auxiliaryButtons;
@property (nonatomic, copy) GCMouseMoved mouseMovedHandler;
@end

@implementation BOMVirtualMouseInput
- (instancetype)init {
    if ((self = [super init])) {
        _leftButton = [BOMVirtualButton new];
        _rightButton = [BOMVirtualButton new];
        _middleButton = [BOMVirtualButton new];
        _scroll = [BOMVirtualDirectionPad new];
        _auxiliaryButtons = @[];
    }
    return self;
}
@end

@interface BOMVirtualMouse : NSObject
@property (nonatomic, strong) BOMVirtualMouseInput *mouseInput;
@property (nonatomic, copy) NSString *vendorName;
@property (nonatomic, copy) NSString *productCategory;
@end

@implementation BOMVirtualMouse
- (instancetype)init {
    if ((self = [super init])) {
        _mouseInput = [BOMVirtualMouseInput new];
        _vendorName = @"Blockintosh Virtual Mouse";
        _productCategory = @"Mouse";
    }
    return self;
}
@end

@interface BOMVirtualKeyboardInput : NSObject
@property (nonatomic, copy) GCKeyboardValueChangedHandler keyChangedHandler;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, BOMVirtualButton *> *buttons;
- (BOMVirtualButton *)buttonForKeyCode:(GCKeyCode)code;
@end

@implementation BOMVirtualKeyboardInput
- (instancetype)init {
    if ((self = [super init])) {
        _buttons = [NSMutableDictionary dictionary];
    }
    return self;
}
- (BOMVirtualButton *)buttonForKeyCode:(GCKeyCode)code {
    NSNumber *key = @(code);
    BOMVirtualButton *btn = self.buttons[key];
    if (!btn) {
        btn = [BOMVirtualButton new];
        self.buttons[key] = btn;
    }
    return btn;
}
@end

@interface BOMVirtualKeyboard : NSObject
@property (nonatomic, strong) BOMVirtualKeyboardInput *keyboardInput;
@property (nonatomic, copy) NSString *vendorName;
@property (nonatomic, copy) NSString *productCategory;
@end

@implementation BOMVirtualKeyboard
- (instancetype)init {
    if ((self = [super init])) {
        _keyboardInput = [BOMVirtualKeyboardInput new];
        _vendorName = @"Blockintosh Virtual Keyboard";
        _productCategory = @"Keyboard";
    }
    return self;
}
@end

static BOMVirtualMouse *gVirtualMouse;
static BOMVirtualKeyboard *gVirtualKeyboard;
static IMP gOrigMouseCurrent;
static IMP gOrigMouseMice;
static IMP gOrigKeyboardCoalesced;
static BOOL gUsingVirtualMouse = NO;
static BOOL gUsingVirtualKeyboard = NO;
static id gEventMonitor;
static NSUInteger gLastModifierFlags = 0;

/// Maps macOS virtual keyCode (Carbon kVK_*) to USB HID GCKeyCode.
static GCKeyCode BOMMacKeyCodeToGCKeyCode(uint16_t vk) {
    switch (vk) {
        case 0x00: return GCKeyCodeKeyA;
        case 0x0B: return GCKeyCodeKeyB;
        case 0x08: return GCKeyCodeKeyC;
        case 0x02: return GCKeyCodeKeyD;
        case 0x0E: return GCKeyCodeKeyE;
        case 0x03: return GCKeyCodeKeyF;
        case 0x05: return GCKeyCodeKeyG;
        case 0x04: return GCKeyCodeKeyH;
        case 0x22: return GCKeyCodeKeyI;
        case 0x26: return GCKeyCodeKeyJ;
        case 0x28: return GCKeyCodeKeyK;
        case 0x25: return GCKeyCodeKeyL;
        case 0x2E: return GCKeyCodeKeyM;
        case 0x2D: return GCKeyCodeKeyN;
        case 0x1F: return GCKeyCodeKeyO;
        case 0x23: return GCKeyCodeKeyP;
        case 0x0C: return GCKeyCodeKeyQ;
        case 0x0F: return GCKeyCodeKeyR;
        case 0x01: return GCKeyCodeKeyS;
        case 0x11: return GCKeyCodeKeyT;
        case 0x20: return GCKeyCodeKeyU;
        case 0x09: return GCKeyCodeKeyV;
        case 0x0D: return GCKeyCodeKeyW;
        case 0x07: return GCKeyCodeKeyX;
        case 0x10: return GCKeyCodeKeyY;
        case 0x06: return GCKeyCodeKeyZ;

        case 0x12: return GCKeyCodeOne;
        case 0x13: return GCKeyCodeTwo;
        case 0x14: return GCKeyCodeThree;
        case 0x15: return GCKeyCodeFour;
        case 0x17: return GCKeyCodeFive;
        case 0x16: return GCKeyCodeSix;
        case 0x1A: return GCKeyCodeSeven;
        case 0x1C: return GCKeyCodeEight;
        case 0x19: return GCKeyCodeNine;
        case 0x1D: return GCKeyCodeZero;

        case 0x24: return GCKeyCodeReturnOrEnter;
        case 0x35: return GCKeyCodeEscape;
        case 0x33: return GCKeyCodeDeleteOrBackspace;
        case 0x30: return GCKeyCodeTab;
        case 0x31: return GCKeyCodeSpacebar;
        case 0x1B: return GCKeyCodeHyphen;
        case 0x18: return GCKeyCodeEqualSign;
        case 0x21: return GCKeyCodeOpenBracket;
        case 0x1E: return GCKeyCodeCloseBracket;
        case 0x2A: return GCKeyCodeBackslash;
        case 0x29: return GCKeyCodeSemicolon;
        case 0x27: return GCKeyCodeQuote;
        case 0x32: return GCKeyCodeGraveAccentAndTilde;
        case 0x2B: return GCKeyCodeComma;
        case 0x2F: return GCKeyCodePeriod;
        case 0x2C: return GCKeyCodeSlash;
        case 0x39: return GCKeyCodeCapsLock;

        case 0x7A: return GCKeyCodeF1;
        case 0x78: return GCKeyCodeF2;
        case 0x63: return GCKeyCodeF3;
        case 0x76: return GCKeyCodeF4;
        case 0x60: return GCKeyCodeF5;
        case 0x61: return GCKeyCodeF6;
        case 0x62: return GCKeyCodeF7;
        case 0x64: return GCKeyCodeF8;
        case 0x65: return GCKeyCodeF9;
        case 0x6D: return GCKeyCodeF10;
        case 0x67: return GCKeyCodeF11;
        case 0x6F: return GCKeyCodeF12;

        case 0x73: return GCKeyCodeHome;
        case 0x74: return GCKeyCodePageUp;
        case 0x75: return GCKeyCodeDeleteForward;
        case 0x77: return GCKeyCodeEnd;
        case 0x79: return GCKeyCodePageDown;
        case 0x7C: return GCKeyCodeRightArrow;
        case 0x7B: return GCKeyCodeLeftArrow;
        case 0x7D: return GCKeyCodeDownArrow;
        case 0x7E: return GCKeyCodeUpArrow;

        case 0x52: return GCKeyCodeKeypad0;
        case 0x53: return GCKeyCodeKeypad1;
        case 0x54: return GCKeyCodeKeypad2;
        case 0x55: return GCKeyCodeKeypad3;
        case 0x56: return GCKeyCodeKeypad4;
        case 0x57: return GCKeyCodeKeypad5;
        case 0x58: return GCKeyCodeKeypad6;
        case 0x59: return GCKeyCodeKeypad7;
        case 0x5B: return GCKeyCodeKeypad8;
        case 0x5C: return GCKeyCodeKeypad9;
        case 0x4C: return GCKeyCodeKeypadEnter;

        case 0x38: return GCKeyCodeLeftShift;
        case 0x3C: return GCKeyCodeRightShift;
        case 0x3B: return GCKeyCodeLeftControl;
        case 0x3E: return GCKeyCodeRightControl;
        case 0x3A: return GCKeyCodeLeftAlt;
        case 0x3D: return GCKeyCodeRightAlt;
        case 0x37: return GCKeyCodeLeftGUI;
        case 0x36: return GCKeyCodeRightGUI;
        default: return 0;
    }
}

static void BOMDispatchVirtualKey(GCKeyCode code, BOOL pressed) {
    if (!code || !gVirtualKeyboard.keyboardInput.keyChangedHandler) return;
    BOMVirtualButton *btn = [gVirtualKeyboard.keyboardInput buttonForKeyCode:code];
    btn.pressed = pressed;
    btn.value = pressed ? 1.0f : 0.0f;
    gVirtualKeyboard.keyboardInput.keyChangedHandler(
        (GCKeyboardInput *)gVirtualKeyboard.keyboardInput,
        (GCControllerButtonInput *)btn,
        code,
        pressed
    );
}

static BOOL BOMInvertScrollEnabled(void) {
    const char *setting = getenv("BOM_INVERT_SCROLL");
    return setting && strcmp(setting, "1") == 0;
}

static BOOL BOMFullscreenGrabEnabled(void) {
    const char *setting = getenv("BOM_FULLSCREEN_GRAB");
    return !(setting && strcmp(setting, "0") == 0);
}

static BOOL BOMWindowIsFullScreen(id window) {
    if (!window) return NO;
    NSUInteger mask = ((NSUInteger (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"styleMask"));
    return (mask & (1UL << 14)) != 0; // NSWindowStyleMaskFullScreen
}

// Forward declarations for pointer lock / fullscreen confine helpers
static BOOL gLocked;
static CGPoint BOMWindowCenter(id window);
static void BOMWarpToCenter(id window);
static void BOMConfineCursorToWindow(id window, id event);
static CFAbsoluteTime gLastWarpTime = 0;
static double gScrollAccum = 0.0;
static CFAbsoluteTime gLastScrollTime = 0;

/// Minecraft iOS's GCMouse scroll block reads xValue (s0) instead of yValue (s1) and clamps any
/// non-zero value to +/-120. Wrap physical GCDeviceCursor handlers so vertical scroll drives s0 cleanly.
static void BOMInstallPhysicalScrollFix(void) {
    Class cursorClass = NSClassFromString(@"GCDeviceCursor");
    if (!cursorClass) cursorClass = GCControllerDirectionPad.class;
    SEL sel = @selector(setValueChangedHandler:);
    Method method = class_getInstanceMethod(cursorClass, sel);
    if (!method) return;
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(id self, GCControllerDirectionPadValueChangedHandler handler) {
        if (!handler) {
            ((void (*)(id, SEL, GCControllerDirectionPadValueChangedHandler))original)(self, sel, nil);
            return;
        }
        GCControllerDirectionPadValueChangedHandler wrapped = ^(GCControllerDirectionPad *dpad, float xValue, float yValue) {
            float v = (fabsf(yValue) >= 0.05f) ? yValue : (fabsf(xValue) >= 0.25f ? xValue : 0.0f);
            if (v == 0.0f) return;
            if (BOMInvertScrollEnabled()) v = -v;
            // Minecraft reads xValue (s0) for vertical scrolling.
            handler(dpad, v, 0.0f);
        };
        ((void (*)(id, SEL, GCControllerDirectionPadValueChangedHandler))original)(self, sel, wrapped);
    });
    if (!class_addMethod(cursorClass, sel, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
}

static BOOL BOMPointInTitlebarChrome(id window, CGPoint loc) {
    if (!window) return NO;
    CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"frame"));
    // Top-left 84x28 region holds the red/yellow/green macOS traffic lights when windowed
    return loc.y >= frame.size.height - 28.0 && loc.x <= 88.0;
}

static void BOMInstallVirtualEventMonitor(void) {
    if (gEventMonitor) return;
    Class nsEvent = NSClassFromString(@"NSEvent");
    SEL monitorSel = NSSelectorFromString(@"addLocalMonitorForEventsMatchingMask:handler:");
    if (!nsEvent || ![nsEvent respondsToSelector:monitorSel]) return;

    // Left/Right/Other mouse down/up, moved/dragged, scroll, key down/up, flags changed
    uint64_t mask = (1ULL << 1) | (1ULL << 2) | (1ULL << 3) | (1ULL << 4) |
                    (1ULL << 5) | (1ULL << 6) | (1ULL << 7) |
                    (1ULL << 10) | (1ULL << 11) | (1ULL << 12) |
                    (1ULL << 22) | (1ULL << 25) | (1ULL << 26) | (1ULL << 27);

    id (^handler)(id) = ^id(id event) {
        id keyWin = BOMKeyGameWindow();
        if (!keyWin) return event;

        NSUInteger type = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"type"));

        // Mouse events (only when using virtual mouse)
        if (gUsingVirtualMouse && gVirtualMouse.mouseInput) {
            id evWin = ((id (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"window"));
            if (evWin && !BOMIsUINSWindow(evWin)) {
                return event;
            }
            switch (type) {
                case 1: { // LeftMouseDown
                    CGPoint loc = ((CGPoint (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"locationInWindow"));
                    if (!BOMPointInTitlebarChrome(evWin ?: keyWin, loc)) {
                        [gVirtualMouse.mouseInput.leftButton firePressed:YES];
                    }
                    break;
                }
                case 2: // LeftMouseUp
                    if (gVirtualMouse.mouseInput.leftButton.isPressed) {
                        [gVirtualMouse.mouseInput.leftButton firePressed:NO];
                    }
                    break;
                case 3: // RightMouseDown
                    [gVirtualMouse.mouseInput.rightButton firePressed:YES];
                    break;
                case 4: // RightMouseUp
                    [gVirtualMouse.mouseInput.rightButton firePressed:NO];
                    break;
                case 25: { // OtherMouseDown
                    NSInteger btn = ((NSInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"buttonNumber"));
                    if (btn == 2) [gVirtualMouse.mouseInput.middleButton firePressed:YES];
                    break;
                }
                case 26: { // OtherMouseUp
                    NSInteger btn = ((NSInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"buttonNumber"));
                    if (btn == 2) [gVirtualMouse.mouseInput.middleButton firePressed:NO];
                    break;
                }
                case 5:  // MouseMoved
                case 6:  // LeftMouseDragged
                case 7:  // RightMouseDragged
                case 27: // OtherMouseDragged
                {
                    if (gVirtualMouse.mouseInput.mouseMovedHandler) {
                        CGFloat dx = ((CGFloat (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"deltaX"));
                        CGFloat dy = ((CGFloat (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"deltaY"));
                        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
                        BOOL warpOutlier = gLocked && (now - gLastWarpTime < 0.025) && (fabs(dx) > 220.0 || fabs(dy) > 220.0);
                        if (!warpOutlier && (dx != 0.0 || dy != 0.0)) {
                            // AppKit deltaY is downward-positive; GCMouseInput deltaY is upward-positive.
                            gVirtualMouse.mouseInput.mouseMovedHandler((GCMouseInput *)gVirtualMouse.mouseInput, (float)dx, (float)(-dy));
                        }
                    }
                    break;
                }
                case 22: { // ScrollWheel
                    // Minecraft's GCMouse scroll handler ignores yValue (s1) and clamps xValue (s0)
                    // to +/-120 per callback. Smooth precise trackpad/Magic Mouse deltas with an
                    // accumulator, feed vertical delta into xValue, and consume the NSEvent so UIKit
                    // does not double-scroll in the opposite direction.
                    if (!gVirtualMouse.mouseInput.scroll.valueChangedHandler) break;
                    NSUInteger phase = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"phase"));
                    NSUInteger momentum = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"momentumPhase"));
                    BOOL precise = ((BOOL (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"hasPreciseScrollingDeltas"));
                    CGFloat dy = ((CGFloat (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"scrollingDeltaY"));
                    CGFloat dx = ((CGFloat (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"scrollingDeltaX"));

                    // Reset accumulator on a new gesture or after an idle pause
                    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
                    if (phase == 1 || (now - gLastScrollTime) > 0.25) {
                        gScrollAccum = 0.0;
                    }
                    gLastScrollTime = now;

                    // Ignore tiny momentum tail jitter
                    if (momentum != 0 && fabs(dy) < 1.5) return nil;

                    // Prefer vertical scroll; only fall back to horizontal if purely horizontal
                    double delta = (fabs(dy) >= 0.01) ? dy : ((fabs(dx) >= 2.0) ? dx : 0.0);
                    if (delta == 0.0) return nil;
                    if (BOMInvertScrollEnabled()) delta = -delta;

                    if (precise) {
                        // Reset if direction reversed so turning around feels instant
                        if ((gScrollAccum > 0 && delta < 0) || (gScrollAccum < 0 && delta > 0)) {
                            gScrollAccum = 0.0;
                        }
                        gScrollAccum += delta;
                        const double stepThreshold = 16.0;
                        while (fabs(gScrollAccum) >= stepThreshold) {
                            float tick = (gScrollAccum > 0) ? 1.0f : -1.0f;
                            gScrollAccum -= tick * stepThreshold;
                            [gVirtualMouse.mouseInput.scroll fireX:tick y:0.0f];
                        }
                    } else {
                        // Stepped physical/remote wheel: fire one crisp notch per wheel event
                        float tick = (delta > 0) ? 1.0f : -1.0f;
                        [gVirtualMouse.mouseInput.scroll fireX:tick y:0.0f];
                    }
                    return nil;
                }
                default:
                    break;
            }
        }

        // Pointer lock instant re-center & fullscreen cursor confinement (works for both physical and virtual mice)
        if (type == 5 || type == 6 || type == 7 || type == 27) {
            if (gLocked) {
                BOMWarpToCenter(keyWin);
            } else if (BOMFullscreenGrabEnabled() && BOMWindowIsFullScreen(keyWin)) {
                BOMConfineCursorToWindow(keyWin, event);
            }
        }

        // Keyboard events (only when using virtual keyboard)
        if (gUsingVirtualKeyboard && gVirtualKeyboard.keyboardInput) {
            if (type == 10 || type == 11) { // KeyDown / KeyUp
                // Don't feed Command-shortcuts (Cmd+Q, Cmd+Tab, Cmd+H, Cmd+M) to the game
                NSUInteger mods = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"modifierFlags"));
                if (mods & (1UL << 20)) return event; // NSEventModifierFlagCommand
                BOOL isRepeat = (type == 10) && ((BOOL (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"isARepeat"));
                if (!isRepeat) {
                    uint16_t vk = ((uint16_t (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"keyCode"));
                    GCKeyCode hid = BOMMacKeyCodeToGCKeyCode(vk);
                    BOMDispatchVirtualKey(hid, type == 10);
                }
            } else if (type == 12) { // FlagsChanged
                NSUInteger mods = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"modifierFlags"));
                uint16_t vk = ((uint16_t (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"keyCode"));
                GCKeyCode hid = BOMMacKeyCodeToGCKeyCode(vk);
                NSUInteger bit = 0;
                if (vk == 0x38 || vk == 0x3C) bit = (1UL << 17);       // Shift
                else if (vk == 0x3B || vk == 0x3E) bit = (1UL << 18);  // Control
                else if (vk == 0x3A || vk == 0x3D) bit = (1UL << 19);  // Option
                else if (vk == 0x37 || vk == 0x36) bit = (1UL << 20);  // Command
                else if (vk == 0x39) bit = (1UL << 16);                // CapsLock
                if (bit && ((mods ^ gLastModifierFlags) & bit)) {
                    BOMDispatchVirtualKey(hid, (mods & bit) != 0);
                }
                gLastModifierFlags = mods;
            }
        }

        return event;
    };

    gEventMonitor = ((id (*)(id, SEL, uint64_t, id (^)(id)))objc_msgSend)(nsEvent, monitorSel, mask, handler);
}

static void BOMEnsureVirtualDevicesConnected(void) {
    id realMouse = gOrigMouseCurrent ? ((id (*)(id, SEL))gOrigMouseCurrent)(GCMouse.class, @selector(current)) : nil;
    id realKb = gOrigKeyboardCoalesced ? ((id (*)(id, SEL))gOrigKeyboardCoalesced)(GCKeyboard.class, @selector(coalescedKeyboard)) : nil;

    if (!realMouse) {
        gUsingVirtualMouse = YES;
        if (!gVirtualMouse.mouseInput.leftButton.valueChangedHandler) {
            [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidConnectNotification object:gVirtualMouse];
            PearLog(@"[Blockintosh][input] no physical GCMouse; bridged virtual mouse via AppKit NSEvent (handlers=%d)",
                    gVirtualMouse.mouseInput.leftButton.valueChangedHandler != nil);
        }
    } else if (gUsingVirtualMouse) {
        gUsingVirtualMouse = NO;
        PearLog(@"[Blockintosh][input] physical GCMouse connected; virtual mouse standby");
    }

    if (!realKb) {
        gUsingVirtualKeyboard = YES;
        if (!gVirtualKeyboard.keyboardInput.keyChangedHandler) {
            [NSNotificationCenter.defaultCenter postNotificationName:GCKeyboardDidConnectNotification object:gVirtualKeyboard];
            PearLog(@"[Blockintosh][input] no physical GCKeyboard; bridged virtual keyboard via AppKit NSEvent (handlers=%d)",
                    gVirtualKeyboard.keyboardInput.keyChangedHandler != nil);
        }
    } else if (gUsingVirtualKeyboard) {
        gUsingVirtualKeyboard = NO;
        PearLog(@"[Blockintosh][input] physical GCKeyboard connected; virtual keyboard standby");
    }

    if (gUsingVirtualMouse || gUsingVirtualKeyboard || BOMFullscreenGrabEnabled()) {
        BOMInstallVirtualEventMonitor();
    }
}

static void BOMInstallVirtualInputBridge(void) {
    gVirtualMouse = [BOMVirtualMouse new];
    gVirtualKeyboard = [BOMVirtualKeyboard new];

    Class mouseMeta = object_getClass(GCMouse.class);
    Method mCurrent = class_getInstanceMethod(mouseMeta, @selector(current));
    if (mCurrent) {
        gOrigMouseCurrent = method_getImplementation(mCurrent);
        method_setImplementation(mCurrent, imp_implementationWithBlock(^id(id self) {
            id real = ((id (*)(id, SEL))gOrigMouseCurrent)(self, @selector(current));
            return real ?: (gUsingVirtualMouse ? (id)gVirtualMouse : nil);
        }));
    }
    Method mMice = class_getInstanceMethod(mouseMeta, @selector(mice));
    if (mMice) {
        gOrigMouseMice = method_getImplementation(mMice);
        method_setImplementation(mMice, imp_implementationWithBlock(^NSArray *(id self) {
            NSArray *real = ((NSArray *(*)(id, SEL))gOrigMouseMice)(self, @selector(mice));
            if (real.count > 0) return real;
            return gUsingVirtualMouse ? @[ gVirtualMouse ] : @[];
        }));
    }

    Class kbMeta = object_getClass(GCKeyboard.class);
    Method kCoalesced = class_getInstanceMethod(kbMeta, @selector(coalescedKeyboard));
    if (kCoalesced) {
        gOrigKeyboardCoalesced = method_getImplementation(kCoalesced);
        method_setImplementation(kCoalesced, imp_implementationWithBlock(^id(id self) {
            id real = ((id (*)(id, SEL))gOrigKeyboardCoalesced)(self, @selector(coalescedKeyboard));
            return real ?: (gUsingVirtualKeyboard ? (id)gVirtualKeyboard : nil);
        }));
    }

    // Trigger virtual connect once KeyboardAndMouseHandler_apple has registered its observers,
    // and re-check on window activation.
    for (int64_t delayMs = 600; delayMs <= 3000; delayMs += 1200) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delayMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            BOMEnsureVirtualDevicesConnected();
        });
    }
    [NSNotificationCenter.defaultCenter addObserverForName:@"NSWindowDidBecomeKeyNotification"
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        BOMEnsureVirtualDevicesConnected();
    }];
}

#pragma mark Pointer lock

typedef CGError (*BOMAssociate)(boolean_t);
typedef CGError (*BOMWarp)(CGPoint);
typedef CGError (*BOMHideDisplayCursor)(CGDirectDisplayID);
static BOMAssociate gAssociate;
static BOMWarp gWarp;
static BOMHideDisplayCursor gDisplayHide;
static BOMHideDisplayCursor gDisplayShow;

static CGFloat BOMPrimaryScreenHeight(void) {
    Class screen = NSClassFromString(@"NSScreen");
    NSArray *screens = ((NSArray *(*)(id, SEL))objc_msgSend)(screen, NSSelectorFromString(@"screens"));
    return screens.count ? ((CGRect (*)(id, SEL))objc_msgSend)(screens.firstObject, NSSelectorFromString(@"frame")).size.height : 0;
}

/// The middle of an AppKit window, in the global display coordinates CGWarpMouseCursorPosition takes (top left).
static CGPoint BOMWindowCenter(id window) {
    CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"frame"));
    CGFloat height = BOMPrimaryScreenHeight();
    return CGPointMake(CGRectGetMidX(frame), height - CGRectGetMidY(frame));
}

static void BOMWarpToCenter(id window) {
    if (!gWarp || !window) return;
    gLastWarpTime = CFAbsoluteTimeGetCurrent();
    gWarp(BOMWindowCenter(window));
}

/// Keeps the cursor confined inside the fullscreen game window (preventing escape to other monitors
/// or accidental macOS menu-bar / Dock edge pop-ins) while in fullscreen menus.
static void BOMConfineCursorToWindow(id window, id event) {
    if (!gWarp || !window) return;
    CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"frame"));
    CGFloat screenH = BOMPrimaryScreenHeight();
    if (screenH <= 0 || frame.size.width < 100 || frame.size.height < 100) return;

    CGPoint loc = ((CGPoint (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"locationInWindow"));
    CGFloat gx = frame.origin.x + loc.x;
    CGFloat gy = screenH - (frame.origin.y + loc.y);

    CGFloat minX = CGRectGetMinX(frame) + 2.0;
    CGFloat maxX = CGRectGetMaxX(frame) - 2.0;
    CGFloat minY = (screenH - CGRectGetMaxY(frame)) + 3.0; // stay 3px below top edge so menu bar doesn't drop down
    CGFloat maxY = (screenH - CGRectGetMinY(frame)) - 3.0; // stay 3px above bottom edge so Dock doesn't pop up

    CGFloat cx = fmin(fmax(gx, minX), maxX);
    CGFloat cy = fmin(fmax(gy, minY), maxY);
    if (cx != gx || cy != gy) {
        gLastWarpTime = CFAbsoluteTimeGetCurrent();
        gWarp(CGPointMake(cx, cy));
    }
}

static void BOMSetLocked(BOOL locked, id window) {
    if (locked == gLocked) return;
    gLocked = locked;
    Class cursor = NSClassFromString(@"NSCursor");
    if (locked) {
        BOMWarpToCenter(window);
        gAssociate(false);
        ((void (*)(id, SEL))objc_msgSend)(cursor, NSSelectorFromString(@"hide"));
        if (gDisplayHide) gDisplayHide(CGMainDisplayID());
    } else {
        gAssociate(true);
        ((void (*)(id, SEL))objc_msgSend)(cursor, NSSelectorFromString(@"unhide"));
        if (gDisplayShow) gDisplayShow(CGMainDisplayID());
    }
    PearLog(@"[Blockintosh][input] pointer %@", locked ? @"locked" : @"released");
}

static void BOMUpdatePointerLock(void) {
    id window = BOMKeyGameWindow();
    BOOL asked = NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (!BOMIsGameWindow(candidate)) continue;
            UIViewController *controller = candidate.rootViewController;
            if ([controller respondsToSelector:@selector(prefersPointerLocked)]) asked = controller.prefersPointerLocked;
        }
    }
    static int lastAsked = -1;
    if (asked != lastAsked) {
        PearLog(@"[Blockintosh][input] the game %@ the pointer (window %@)", asked ? @"asks to lock" : @"releases",
                window ? @"key" : @"not key");
        lastAsked = asked;
    }
    BOOL wanted = window && asked;
    BOMSetLocked(wanted, window);
    if (gLocked) BOMWarpToCenter(window);   // keep the hidden cursor over the game for its clicks
}

static void BOMStartPointerLock(void) {
    gAssociate = (BOMAssociate)dlsym(RTLD_DEFAULT, "CGAssociateMouseAndMouseCursorPosition");
    gWarp = (BOMWarp)dlsym(RTLD_DEFAULT, "CGWarpMouseCursorPosition");
    gDisplayHide = (BOMHideDisplayCursor)dlsym(RTLD_DEFAULT, "CGDisplayHideCursor");
    gDisplayShow = (BOMHideDisplayCursor)dlsym(RTLD_DEFAULT, "CGDisplayShowCursor");
    if (!gAssociate || !gWarp) return;
    CFRunLoopTimerRef timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 0.5, 0.05, 0, 0,
                                                              ^(__unused CFRunLoopTimerRef t) { BOMUpdatePointerLock(); });
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopCommonModes);
    // Let go of the mouse the moment the app goes to the background or another app is chosen.
    for (NSString *name in @[ @"NSApplicationWillResignActiveNotification", @"NSWindowDidResignKeyNotification" ]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *note) { BOMSetLocked(NO, nil); }];
    }
}

#pragma mark Pointer style

/// The plain system pointer for the game's pointer regions: no snapping onto its buttons.
static BOOL BOMSystemPointer(void) {
    Class controller = NSClassFromString(@"minecraftpeViewControllerBase");
    SEL style = @selector(pointerInteraction:styleForRegion:);
    if (!controller || !UIPointerStyle.class || ![UIPointerStyle respondsToSelector:@selector(systemPointerStyle)]) return NO;
    if (class_getInstanceMethod(controller, style)) return NO;   // the game chooses its own style
    IMP implementation = imp_implementationWithBlock(^UIPointerStyle *(__unused id self, __unused UIPointerInteraction *interaction,
                                                                      __unused UIPointerRegion *region) {
        return UIPointerStyle.systemPointerStyle;
    });
    return class_addMethod(controller, style, implementation, "@@:@@");
}

__attribute__((constructor)) static void BOMInputInit(void) {
    const char *keys = getenv("BOM_QUIET_KEYS"), *pointer = getenv("BOM_POINTER_LOCK"), *style = getenv("BOM_SYSTEM_POINTER");
    const char *virtualInput = getenv("BOM_VIRTUAL_INPUT");
    BOOL quietKeys = !(keys && strcmp(keys, "0") == 0), lockPointer = !(pointer && strcmp(pointer, "0") == 0);
    BOOL systemPointer = !(style && strcmp(style, "0") == 0);
    BOOL enableVirtual = !(virtualInput && strcmp(virtualInput, "0") == 0);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (quietKeys) BOMQuietKeys();
        if (enableVirtual) BOMInstallVirtualInputBridge();
        BOMInstallPhysicalScrollFix();
        if (lockPointer) BOMStartPointerLock();
        if (BOMFullscreenGrabEnabled()) BOMInstallVirtualEventMonitor();
        BOOL plain = systemPointer && BOMSystemPointer();
        PearLog(@"[Blockintosh][input] quiet keys %@, pointer lock %@, fullscreen grab %@, system pointer %@, virtual input %@, invert scroll %@",
                quietKeys ? @"on" : @"off",
                lockPointer && gAssociate ? @"on" : @"off",
                BOMFullscreenGrabEnabled() ? @"on" : @"off",
                plain ? @"on" : @"off",
                enableVirtual ? @"on" : @"off",
                BOMInvertScrollEnabled() ? @"on" : @"off");
    });
}
