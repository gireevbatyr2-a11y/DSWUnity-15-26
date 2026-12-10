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
    if (argc > 1 && strcmp(argv[1], "-hud") == 0) {
        return hud_process_main(argc, argv);
    }
    NSString * appDelegateClassName;
    @autoreleasepool {
        // Setup code that might create autoreleased objects goes here.
        appDelegateClassName = NSStringFromClass([AppDelegate class]);
    }
    return UIApplicationMain(argc, argv, nil, appDelegateClassName);
}
