#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 目标进程查找
@interface OBRProcess : NSObject
+ (pid_t)pidForBundleID:(NSString *)bundleID;
+ (NSArray<NSDictionary<NSString *, id> *> *)runningApps;   // @{bundleID, pid, path}
+ (BOOL)isAlive:(pid_t)pid;
/// 按关键字（bundleID / 可执行路径，忽略大小写）筛选，keyword 为空返回全部
+ (NSArray<NSDictionary<NSString *, id> *> *)appsMatching:(nullable NSString *)keyword;
// MARK: - 内核读写（kfund / libkfd）
const char *obs_kernel_init(void);
int obs_kernel_read(uint64_t kaddr, void *dst, uint64_t size);
int obs_kernel_write(uint64_t kaddr, const void *src, uint64_t size);
int obs_kernel_ready(void);
uint64_t obs_kernel_base(void);
uint64_t obs_kernel_slide(void);
int obs_offsets_ready(void);
const char *obs_proc_chain(pid_t pid);
uint64_t obs_proc_task(pid_t pid);
uint64_t obs_proc_pmap(pid_t pid);
uint64_t obs_proc_base_probe(pid_t pid);
int obs_proc_read(pid_t pid, uint64_t va, void *dst, uint64_t size);

/// 读取自身 entitlement（SecTask 私有接口，dlsym 调用）
+ (BOOL)hasEntitlement:(NSString *)key;
@end

/// 跨 App 悬浮层（FrontBoard 私有场景，缺失自动降级）
@interface OBROverlay : NSObject
@property (class, nonatomic, readonly) OBROverlay *shared;
@property (nonatomic, readonly) BOOL attached;
@property (nonatomic, readonly) BOOL usingPrivateScene;
@property (nonatomic, readonly, copy) NSString *diagInfo;
+ (NSString *)sceneClassDump;
- (BOOL)attachOverlayToBundleID:(NSString *)bundleID;
- (void)detach;
/// 传入要绘制的视图（通常是 ESP 绘制层）
- (void)setOverlayView:(nullable UIView *)view;
@end

/// 触摸注入（IOHID 私有 API；失败返回 NO）
@interface OBRInput : NSObject
+ (BOOL)touchDown:(CGPoint)point inWindow:(UIWindow *)window;
+ (BOOL)touchUp:(CGPoint)point inWindow:(UIWindow *)window;
+ (BOOL)tap:(CGPoint)point inWindow:(UIWindow *)window duration:(NSTimeInterval)duration;
@end

NS_ASSUME_NONNULL_END





