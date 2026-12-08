//
//  main.m
//  BlackSword
//
//  Created by seo on 3/24/26.
//

#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "ESP/HUDChildProcess.h"

int main(int argc, char * argv[]) {
    if (argc > 1 && strcmp(argv[1], "--hud-child") == 0)
        return blacks_hud_child_main(argc, argv);
    NSString * appDelegateClassName;
    @autoreleasepool {
        // Setup code that might create autoreleased objects goes here.
        appDelegateClassName = NSStringFromClass([AppDelegate class]);
    }
    return UIApplicationMain(argc, argv, nil, appDelegateClassName);
}
