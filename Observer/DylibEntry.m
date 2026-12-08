#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// Swift 侧入口
extern void observer_dylib_start(void);

__attribute__((constructor))
static void observer_ctor(void) {
    // 等游戏窗口起来再挂我们的面板
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NSLog(@"[Observer] dylib loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);
        observer_dylib_start();
    });
}
