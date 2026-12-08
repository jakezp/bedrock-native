// Copyright (C) 2026 the Blockintosh contributors (https://github.com/multision/BedrockOnMacOS)
// Licensed under the GNU Affero General Public License, version 3 (AGPL-3.0-only).
//
// Blockintosh Native: PearRuntime is built without its GL/ANGLE module, because Minecraft renders with Metal.
// The input and graphics modules still ask that module two questions; without it the answers are "no change".
#import <UIKit/UIKit.h>

CGPoint PearGLMapTouchPoint(UITouch *touch, UIView *view, CGPoint point) {
    (void)touch;
    (void)view;
    return point;
}

BOOL PearGLCopyFixedLogicalSize(CGSize *size) {
    (void)size;
    return NO;
}
