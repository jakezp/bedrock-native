// Copyright (C) 2026 the Blockintosh contributors (https://github.com/multision/BedrockOnMacOS)
// Modified 2026-12-08 by Bedrock Native contributors (https://github.com/jakezp/bedrock-native):
//   - Immediate _exit(0) on terminate/scene-disconnect to avoid unhandled teardown exceptions.
//   - 700 ms post-UIApplicationDidEnterBackgroundNotification clean exit for Mac Catalyst red-X close,
//     preserving Cmd+Tab, Cmd+H hide, yellow minimize, and 400 ms resize-recovery cycles.
// Licensed under the GNU Affero General Public License, version 3 (AGPL-3.0-only).
//
// Blockintosh Native: let Minecraft for iOS quit cleanly and promptly.
//
// When the game exits on macOS (red close button, Cmd+W, Cmd+Q, launcher Stop, SIGTERM):
// 1. On Mac Catalyst, clicking the red close button on a single-scene app hides the app and immediately
//    transitions UIApplication to UIApplicationStateBackground (saving worlds in ~15 ms), then idles for
//    ~35 seconds before macOS sends terminate:.
// 2. Entering minecraftpe's terminate:/exit() teardown throws an unhandled exception
//    ("** Unknown exception behavior: 0") or deadlocks a destroyed static mutex.
//
// This interposes exit(), exits immediately on terminate/scene-disconnect, and exits cleanly 700 ms after
// UIApplicationDidEnterBackgroundNotification whenever the app stays in UIApplicationStateBackground and was
// neither minimized (yellow button) nor explicitly hidden via Cmd+H nor in a 400 ms resize-recovery cycle.
//
// On by default; BOM_CLEAN_EXIT=0 disables it for comparison.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <atomic>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#import "PearRuntime.h"

static std::atomic<bool> gBOMShuttingDown{false};
static BOOL gBOMExplicitHide = NO;
static NSUInteger gBOMBackgroundGeneration = 0;

static bool BOMCleanExitDisabled(void) {
    const char *setting = getenv("BOM_CLEAN_EXIT");
    return setting && strcmp(setting, "0") == 0;
}

__attribute__((noreturn)) static void BOMCleanExit(int status) {
    // exit() called from inside this library is the system's own: interposing does not apply to the interposer.
    if (BOMCleanExitDisabled()) exit(status);
    fflush(NULL);
    _exit(status);
}

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} kBOMInterposeExit __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&BOMCleanExit,
    (const void *)(uintptr_t)&exit,
};

static void BOMExitNow(const char *reason) {
    if (BOMCleanExitDisabled()) return;
    bool expected = false;
    if (!gBOMShuttingDown.compare_exchange_strong(expected, true)) return;
    PearLog(@"[Blockintosh][exit] %s -> exiting cleanly now", reason);
    fflush(NULL);
    _exit(0);
}

static id BOMSharedNSApp(void) {
    Class appCls = NSClassFromString(@"NSApplication");
    return [appCls respondsToSelector:@selector(sharedApplication)]
        ? ((id (*)(id, SEL))objc_msgSend)(appCls, @selector(sharedApplication)) : nil;
}

static BOOL BOMIsMainGameNSWindow(id window) {
    if (!window) return NO;
    for (Class cls = [window class]; cls; cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (strcmp(name, "UINSWindow") == 0 || strcmp(name, "UINSSceneWindow") == 0) return YES;
    }
    return NO;
}

static BOOL BOMAnyGameWindowMiniaturized(id app) {
    if (!app || ![app respondsToSelector:@selector(windows)]) return NO;
    NSArray *windows = ((NSArray *(*)(id, SEL))objc_msgSend)(app, @selector(windows));
    for (id w in windows) {
        if (!BOMIsMainGameNSWindow(w)) continue;
        BOOL mini = ((BOOL (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"isMiniaturized"));
        if (mini) return YES;
    }
    return NO;
}

static BOOL BOMAnyGameWindowVisible(id app) {
    if (!app || ![app respondsToSelector:@selector(windows)]) return YES;
    NSArray *windows = ((NSArray *(*)(id, SEL))objc_msgSend)(app, @selector(windows));
    for (id w in windows) {
        if (!BOMIsMainGameNSWindow(w)) continue;
        BOOL visible = ((BOOL (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"isVisible"));
        if (visible) return YES;
    }
    return NO;
}

static void BOMHookExplicitHide(void) {
    Class appCls = NSClassFromString(@"NSApplication");
    SEL hideSel = NSSelectorFromString(@"hide:");
    Method m = appCls ? class_getInstanceMethod(appCls, hideSel) : NULL;
    if (!m) return;
    IMP orig = method_getImplementation(m);
    IMP repl = imp_implementationWithBlock(^(id self, id sender) {
        // Only treat as an intentional Hide if triggered by Cmd+H or a menu item (not Catalyst red-X close).
        id event = [self respondsToSelector:NSSelectorFromString(@"currentEvent")]
            ? ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"currentEvent")) : nil;
        BOOL fromKey = NO;
        if (event) {
            NSUInteger type = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"type"));
            NSUInteger mods = ((NSUInteger (*)(id, SEL))objc_msgSend)(event, NSSelectorFromString(@"modifierFlags"));
            if (type == 10 && (mods & (1UL << 20))) fromKey = YES; // NSEventTypeKeyDown + Command
        }
        BOOL fromMenu = sender && [NSStringFromClass([sender class]) containsString:@"MenuItem"];
        if (fromKey || fromMenu) {
            gBOMExplicitHide = YES;
        }
        ((void (*)(id, SEL, id))orig)(self, hideSel, sender);
    });
    method_setImplementation(m, repl);
}

__attribute__((constructor)) static void BOMCleanExitInit(void) {
    if (BOMCleanExitDisabled()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOMHookExplicitHide();

        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;

        [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification *note) {
            gBOMExplicitHide = NO;
            gBOMBackgroundGeneration++;
        }];

        // On Catalyst, clicking the red X transitions immediately to UIApplicationStateBackground
        // (~15 ms after resign-active saves complete) and otherwise idles for 35s before terminate:.
        // Wait 700 ms (past BlockintoshResizeRecovery's 400 ms cycle) and exit cleanly if still backgrounded.
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification *note) {
            NSUInteger gen = ++gBOMBackgroundGeneration;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (gen != gBOMBackgroundGeneration) return;
                if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
                if (gBOMExplicitHide) return;
                id app = BOMSharedNSApp();
                if (!app) return;
                if (BOMAnyGameWindowMiniaturized(app)) return;
                // Only exit if the game window was actually closed/ordered out (red X).
                // Opening Xbox sign-in (Safari / ASWebAuthenticationSession), switching Spaces,
                // or covering the window can also fire DidEnterBackground while the window stays visible.
                if (BOMAnyGameWindowVisible(app)) return;
                BOMExitNow("red X / background close");
            });
        }];

        // Synchronous observers (queue:nil) for Cmd+Q / system termination / scene disconnect.
        for (NSString *name in @[ @"NSApplicationWillTerminateNotification", UIApplicationWillTerminateNotification ]) {
            [nc addObserverForName:name
                            object:nil
                             queue:nil
                        usingBlock:^(__unused NSNotification *note) {
                BOMExitNow("appWillTerminate");
            }];
        }

        [nc addObserverForName:UISceneDidDisconnectNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification *note) {
            BOMExitNow("UISceneDidDisconnect");
        }];
    });
}
