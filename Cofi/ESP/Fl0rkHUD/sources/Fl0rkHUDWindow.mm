//
//  Fl0rkHUDWindow.mm
//  TrollSpeed
//
//  Created by Lessica on 2024/1/24.
//

#import "Fl0rkHUDWindow.h"

@implementation Fl0rkHUDWindow

+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }

@end
