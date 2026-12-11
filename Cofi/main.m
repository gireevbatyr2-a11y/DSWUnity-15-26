//
//  main.m
//  BlackSword
//
//  Created by seo on 3/24/26.
//

#import <UIKit/UIKit.h>
#import <string.h>
#import "AppDelegate.h"
#import "ESP/ESPDrawOverlay.h"

int main(int argc, char * argv[]) {
    // Fl0rk "-hud" child entry point removed — the overlay is single-process.
    NSString * appDelegateClassName;
    @autoreleasepool {
        // Setup code that might create autoreleased objects goes here.
        appDelegateClassName = NSStringFromClass([AppDelegate class]);
    }
    return UIApplicationMain(argc, argv, nil, appDelegateClassName);
}
