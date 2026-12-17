// Copyright (C) 2026 Bedrock Native contributors (https://github.com/jakezp/bedrock-native)
// Licensed under the GNU Affero General Public License, version 3 (AGPL-3.0-only).
//
// Bedrock Native: keep Minecraft connected to worlds and multiplayer servers when another macOS window takes focus.
//
// On iOS, losing focus means the user switched apps and the OS is about to suspend the process, so Minecraft's
// UIApplicationDelegate (-applicationWillResignActive: / -applicationDidEnterBackground:) tears down the Metal
// graphics context and disconnects from active worlds, Realms, and multiplayer servers. On Mac Catalyst, macOS
// delivers those same iOS lifecycle events whenever ANY other window takes focus (Cmd+Tab, clicking a browser or
// Discord, opening Xbox sign-in, or swiping Spaces).
//
// While the main game window is still open/visible (and not in an intentional resize-recovery cycle), this shim:
//   1. Suppresses UIApplicationDelegate resign-active / enter-background callbacks on the game's app delegate
//      (and suppresses the paired foreground/active callbacks on return so Minecraft never sees an unmatched transition).
//   2. Keeps -[UIApplication applicationState] reporting UIApplicationStateActive.
//   3. Suppresses UIApplicationWillResignActiveNotification / UIApplicationDidEnterBackgroundNotification delivery.
//
// AppKit notifications (NSApplicationWillResignActiveNotification, NSWindowDidResignKeyNotification) remain
// untouched so BlockintoshInput still releases pointer lock and unhides the cursor immediately when unfocused.
// When the user actually closes the window (red X), minimizes, or hides via Cmd+H, the game window is no longer
// visible, so normal lifecycle delivery runs (allowing world saves to flush before BlockintoshCleanExit exits).
//
// On by default; BOM_KEEP_ACTIVE=0 disables it.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>
#import "PearRuntime.h"

extern "C" BOOL BOMIsInResizeRecovery(void);

static BOOL gBOMKeepActiveHasActivated = NO;
static BOOL gBOMSuppressedResign = NO;
static BOOL gBOMSuppressedBackground = NO;
static BOOL gBOMSuppressedResignNotif = NO;
static BOOL gBOMSuppressedBackgroundNotif = NO;

static bool BOMKeepActiveDisabled(void) {
    const char *setting = getenv("BOM_KEEP_ACTIVE");
    return setting && strcmp(setting, "0") == 0;
}

static id BOMKeepActiveNSApp(void) {
    Class appCls = NSClassFromString(@"NSApplication");
    return [appCls respondsToSelector:@selector(sharedApplication)]
        ? ((id (*)(id, SEL))objc_msgSend)(appCls, @selector(sharedApplication)) : nil;
}

static BOOL BOMKeepActiveIsGameWindow(id window) {
    if (!window) return NO;
    for (Class cls = [window class]; cls; cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (strcmp(name, "UINSWindow") == 0 || strcmp(name, "UINSSceneWindow") == 0) return YES;
    }
    return NO;
}

static BOOL BOMKeepActiveShouldStayActive(void) {
    if (BOMKeepActiveDisabled()) return NO;
    if (!gBOMKeepActiveHasActivated) return NO;
    if (BOMIsInResizeRecovery()) return NO;

    id app = BOMKeepActiveNSApp();
    if (!app) return NO;
    if ([app respondsToSelector:NSSelectorFromString(@"isHidden")]) {
        BOOL hidden = ((BOOL (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"isHidden"));
        if (hidden) return NO;
    }
    if (![app respondsToSelector:@selector(windows)]) return NO;
    NSArray *windows = ((NSArray *(*)(id, SEL))objc_msgSend)(app, @selector(windows));
    for (id w in windows) {
        if (!BOMKeepActiveIsGameWindow(w)) continue;
        BOOL visible = ((BOOL (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"isVisible"));
        BOOL mini = ((BOOL (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"isMiniaturized"));
        if (visible && !mini) return YES;
    }
    return NO;
}

static void BOMHookApplicationStateForKeepActive(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method method = class_getInstanceMethod(UIApplication.class, @selector(applicationState));
        if (!method) return;
        IMP original = method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^UIApplicationState(id self) {
            UIApplicationState state = ((UIApplicationState (*)(id, SEL))original)(self, @selector(applicationState));
            if (state != UIApplicationStateActive && BOMKeepActiveShouldStayActive()) {
                return UIApplicationStateActive;
            }
            return state;
        }));
    });
}

static void BOMHookAppDelegateLifecycle(id<UIApplicationDelegate> delegate) {
    if (!delegate) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = object_getClass(delegate);

        if (Method m = class_getInstanceMethod(cls, @selector(applicationDidBecomeActive:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, UIApplication *app) {
                if (!gBOMKeepActiveHasActivated) {
                    gBOMKeepActiveHasActivated = YES;
                    ((void (*)(id, SEL, UIApplication *))orig)(self, @selector(applicationDidBecomeActive:), app);
                    return;
                }
                if (gBOMSuppressedResign && !BOMIsInResizeRecovery()) {
                    gBOMSuppressedResign = NO;
                    return;
                }
                gBOMSuppressedResign = NO;
                ((void (*)(id, SEL, UIApplication *))orig)(self, @selector(applicationDidBecomeActive:), app);
            }));
        }

        if (Method m = class_getInstanceMethod(cls, @selector(applicationWillResignActive:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, UIApplication *app) {
                if (BOMKeepActiveShouldStayActive()) {
                    gBOMSuppressedResign = YES;
                    return;
                }
                gBOMSuppressedResign = NO;
                ((void (*)(id, SEL, UIApplication *))orig)(self, @selector(applicationWillResignActive:), app);
            }));
        }

        if (Method m = class_getInstanceMethod(cls, @selector(applicationDidEnterBackground:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, UIApplication *app) {
                if (BOMKeepActiveShouldStayActive()) {
                    gBOMSuppressedBackground = YES;
                    return;
                }
                gBOMSuppressedBackground = NO;
                ((void (*)(id, SEL, UIApplication *))orig)(self, @selector(applicationDidEnterBackground:), app);
            }));
        }

        if (Method m = class_getInstanceMethod(cls, @selector(applicationWillEnterForeground:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, UIApplication *app) {
                if (gBOMSuppressedBackground && !BOMIsInResizeRecovery()) {
                    gBOMSuppressedBackground = NO;
                    return;
                }
                gBOMSuppressedBackground = NO;
                ((void (*)(id, SEL, UIApplication *))orig)(self, @selector(applicationWillEnterForeground:), app);
            }));
        }

        PearLog(@"[Blockintosh][keep-active] hooked %@ lifecycle (stay connected in background)", NSStringFromClass(cls));
    });
}

static BOOL BOMShouldSuppressLifecycleNotification(NSNotificationName name) {
    if (!name) return NO;
    if ([name isEqualToString:UIApplicationWillResignActiveNotification]) {
        if (BOMKeepActiveShouldStayActive()) {
            gBOMSuppressedResignNotif = YES;
            return YES;
        }
        gBOMSuppressedResignNotif = NO;
        return NO;
    }
    if ([name isEqualToString:UIApplicationDidEnterBackgroundNotification]) {
        if (BOMKeepActiveShouldStayActive()) {
            gBOMSuppressedBackgroundNotif = YES;
            return YES;
        }
        gBOMSuppressedBackgroundNotif = NO;
        return NO;
    }
    if ([name isEqualToString:UIApplicationWillEnterForegroundNotification]) {
        if (gBOMSuppressedBackgroundNotif && !BOMIsInResizeRecovery()) {
            gBOMSuppressedBackgroundNotif = NO;
            return YES;
        }
        gBOMSuppressedBackgroundNotif = NO;
        return NO;
    }
    if ([name isEqualToString:UIApplicationDidBecomeActiveNotification]) {
        if (!gBOMKeepActiveHasActivated) {
            gBOMKeepActiveHasActivated = YES;
            return NO;
        }
        if (gBOMSuppressedResignNotif && !BOMIsInResizeRecovery()) {
            gBOMSuppressedResignNotif = NO;
            return YES;
        }
        gBOMSuppressedResignNotif = NO;
        return NO;
    }
    return NO;
}

static void BOMHookNotificationCenterForKeepActive(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = NSNotificationCenter.class;

        if (Method m = class_getInstanceMethod(cls, @selector(postNotificationName:object:userInfo:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, NSNotificationName name, id object, NSDictionary *userInfo) {
                if (self == NSNotificationCenter.defaultCenter && BOMShouldSuppressLifecycleNotification(name)) {
                    return;
                }
                ((void (*)(id, SEL, NSNotificationName, id, NSDictionary *))orig)(
                    self, @selector(postNotificationName:object:userInfo:), name, object, userInfo);
            }));
        }

        if (Method m = class_getInstanceMethod(cls, @selector(postNotification:))) {
            IMP orig = method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id self, NSNotification *note) {
                if (self == NSNotificationCenter.defaultCenter && BOMShouldSuppressLifecycleNotification(note.name)) {
                    return;
                }
                ((void (*)(id, SEL, NSNotification *))orig)(self, @selector(postNotification:), note);
            }));
        }
    });
}

__attribute__((constructor)) static void BOMKeepActiveInit(void) {
    if (BOMKeepActiveDisabled()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOMHookApplicationStateForKeepActive();
        BOMHookNotificationCenterForKeepActive();

        // Hook the app delegate as soon as it is attached.
        if (UIApplication.sharedApplication.delegate) {
            BOMHookAppDelegateLifecycle(UIApplication.sharedApplication.delegate);
        }
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(__unused NSNotification *note) {
            BOMHookAppDelegateLifecycle(UIApplication.sharedApplication.delegate);
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(__unused NSNotification *note) {
            gBOMKeepActiveHasActivated = YES;
            BOMHookAppDelegateLifecycle(UIApplication.sharedApplication.delegate);
        }];
    });
}
