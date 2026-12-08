#import "Bridge.h"

// iOS SDK 不提供 libproc.h，符号存在于 libsystem，手动声明
extern int proc_listpids(unsigned int type, unsigned int typeinfo, void *buffer, int buffersize);
extern int proc_pidpath(int pid, void *buffer, unsigned int buffersize);
#ifndef PROC_ALL_PIDS
#define PROC_ALL_PIDS 1
#endif
#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE 4096
#endif
#import <dlfcn.h>
#import <mach/mach.h>
#import <sys/sysctl.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#import <unistd.h>
#import <signal.h>

#pragma mark - OBRProcess

@implementation OBRProcess

/// 沙盒下唯一稳的枚举方式：sysctl KERN_PROC_ALL → 进程名 + pid
+ (NSArray<NSDictionary<NSString *, id> *> *)processSnapshot {
    NSMutableArray *out = [NSMutableArray array];
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return out;
    void *buf = malloc(size);
    if (!buf) return out;
    if (sysctl(mib, 4, buf, &size, NULL, 0) == 0) {
        struct kinfo_proc *procs = (struct kinfo_proc *)buf;
        int n = (int)(size / sizeof(struct kinfo_proc));
        for (int i = 0; i < n; i++) {
            pid_t p = procs[i].kp_proc.p_pid;
            if (p <= 0) continue;
            char cname[MAXCOMLEN + 1] = {0};
            strlcpy(cname, procs[i].kp_proc.p_comm, sizeof(cname));
            NSString *name = [NSString stringWithUTF8String:cname] ?: @"";
            if (name.length == 0) continue;
            [out addObject:@{@"pid": @(p), @"name": name, @"bundleID": name, @"path": name}];
        }
    }
    free(buf);
    return out;
}

+ (NSArray<NSDictionary<NSString *, id> *> *)runningApps {
    NSMutableArray *out = [NSMutableArray array];
    int count = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (count <= 0) return [self processSnapshot];

    pid_t *pids = calloc((size_t)count, sizeof(pid_t));
    if (!pids) return out;
    count = proc_listpids(PROC_ALL_PIDS, 0, pids, count * (int)sizeof(pid_t));

    for (int i = 0; i < count; i++) {
        pid_t p = pids[i];
        if (p <= 0) continue;

        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (proc_pidpath(p, path, sizeof(path)) <= 0) continue;

        NSString *exe = [NSString stringWithUTF8String:path];
        NSRange r = [exe rangeOfString:@".app/"];
        if (r.location == NSNotFound) continue;

        NSString *appDir = [exe substringToIndex:NSMaxRange(r) - 1];   // 去掉末尾 '/'
        NSString *plistPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        NSString *bid = info[@"CFBundleIdentifier"];
        if (!bid.length) continue;

        [out addObject:@{ @"bundleID": bid, @"pid": @(p), @"path": exe }];
    }
    free(pids);
    if (out.count == 0) return [self processSnapshot];
    return out;
}

+ (pid_t)pidForBundleID:(NSString *)bundleID {
    for (NSDictionary *d in [self runningApps]) {
        if ([d[@"bundleID"] isEqualToString:bundleID]) {
            return [d[@"pid"] intValue];
        }
    }
    return -1;
}

+ (BOOL)hasEntitlement:(NSString *)key {
    static void *(*createTask)(CFAllocatorRef) = NULL;
    static CFTypeRef (*copyValue)(void *, CFStringRef, CFErrorRef *) = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
        if (h) {
            createTask = dlsym(h, "SecTaskCreateFromSelf");
            copyValue = dlsym(h, "SecTaskCopyValueForEntitlement");
        }
    });
    if (!createTask || !copyValue) return NO;

    void *task = createTask(NULL);
    if (!task) return NO;
    CFTypeRef v = copyValue(task, (__bridge CFStringRef)key, NULL);
    BOOL ok = NO;
    if (v) {
        if (CFGetTypeID(v) == CFBooleanGetTypeID()) {
            ok = CFBooleanGetValue((CFBooleanRef)v);
        }
        CFRelease(v);
    }
    CFRelease((CFTypeRef)task);
    return ok;
}

+ (NSArray<NSDictionary<NSString *, id> *> *)appsMatching:(NSString *)keyword {
    NSArray *all = [self runningApps];
    if (keyword.length == 0) return all;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in all) {
        NSString *bid = d[@"bundleID"] ?: @"";
        NSString *path = d[@"path"] ?: @"";
        NSString *name = d[@"name"] ?: @"";
        if ([bid rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [path rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [name rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [out addObject:d];
        }
    }
    return out;
}

+ (BOOL)isAlive:(pid_t)pid {
    return kill(pid, 0) == 0;
}

@end

#pragma mark - OBROverlay

@interface OBROverlay ()
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, assign) BOOL attached;
@property (nonatomic, assign) BOOL usingPrivateScene;
@property (nonatomic, weak) UIView *overlayView;
@property (nonatomic, strong) id fbScene;
@property (nonatomic, copy) NSString *diagInfo;
@property (nonatomic, strong) id scenePresentationManager;
@property (nonatomic, copy) NSString *targetBundleID;
@end

static void obsLoadPrivateFrameworks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *paths[] = {
            "/System/Library/PrivateFrameworks/FrontBoard.framework/FrontBoard",
            "/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices",
            "/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices",
            "/System/Library/PrivateFrameworks/RunningBoardServices.framework/RunningBoardServices",
            "/System/Library/Frameworks/IOSurface.framework/IOSurface",
        };
        for (int i = 0; i < (int)(sizeof(paths)/sizeof(paths[0])); i++) {
            void *h = dlopen(paths[i], RTLD_NOW | RTLD_GLOBAL);
            NSLog(@"[OBR] dlopen %s -> %s", paths[i], h ? "ok" : dlerror());
        }
    });
}



// ============================================================
// 跨应用悬浮窗：完全按原包 f4nhdk04cr18pv35zjbs9gql6uwmyx7 实现
// 重写四个私有方法即可让窗口被 WindowServer 托管，
// 从而盖在游戏之上，同时不参与截屏、不拦截触摸。
// ============================================================
@interface OBRHostingWindow : UIWindow
@end

@implementation OBRHostingWindow
- (BOOL)_isWindowServerHostingManaged { return YES; }   // 关键：由 WindowServer 托管
- (BOOL)_isSecure { return YES; }                       // 安全层：不进录屏/截图
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)_ignoresHitTest { return YES; }                 // 触摸穿透
@end

// 触摸层：不接管任何手势
@interface OBRPassthroughWindow : UIWindow
@end

@implementation OBRPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
- (BOOL)_isWindowServerHostingManaged { return YES; }
@end

@implementation OBROverlay

/// 列出运行时实际存在的 FBScene* 类，用于确认类名
+ (NSString *)sceneClassDump {
    NSMutableString *out = [NSMutableString string];
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return @"objc_getClassList 失败";
    Class *classes = (Class *)malloc(sizeof(Class) * count);
    count = objc_getClassList(classes, count);
    NSMutableSet *hits = [NSMutableSet set];
    for (int i = 0; i < count; i++) {
        const char *nm = class_getName(classes[i]);
        if (!nm) continue;
        if (strstr(nm, "FBScene") || strstr(nm, "SceneManager") || strstr(nm, "FBSMutable")) {
            [hits addObject:[NSString stringWithUTF8String:nm]];
        }
    }
    free(classes);
    NSArray *sorted = [[hits allObjects] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *n in sorted) [out appendFormat:@"%@ ", n];
    return out.length ? out : @"(没有 FBScene* 类)";
}


+ (OBROverlay *)shared {
    static OBROverlay *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [OBROverlay new]; });
    return s;
}

- (BOOL)attachOverlayToBundleID:(NSString *)bundleID {
    self.targetBundleID = bundleID;
    obsLoadPrivateFrameworks();
    Class mgrClass = NSClassFromString(@"FBSceneManager");
    Class defClass = NSClassFromString(@"FBSMutableSceneDefinition");
    Class identClass = NSClassFromString(@"FBSSceneIdentity");
    Class specClass = NSClassFromString(@"UIApplicationSceneSpecification");

    NSMutableString *diag = [NSMutableString string];
    [diag appendFormat:@"FBSceneManager=%@ ", mgrClass ? @"有" : @"无"];
    [diag appendFormat:@"SceneDefinition=%@ ", defClass ? @"有" : @"无"];
    [diag appendFormat:@"SceneIdentity=%@ ", identClass ? @"有" : @"无"];
    [diag appendFormat:@"SceneSpec=%@ ", specClass ? @"有" : @"无"];
    if (mgrClass) {
        id mgr0 = ((id (*)(id, SEL))objc_msgSend)((id)mgrClass, NSSelectorFromString(@"sharedInstance"));
        BOOL oneArg = [mgr0 respondsToSelector:NSSelectorFromString(@"createSceneWithDefinition:")];
        BOOL twoArg = [mgr0 respondsToSelector:NSSelectorFromString(@"createSceneWithDefinition:transitionContext:")];
        NSMutableString *sels = [NSMutableString string];
        unsigned int cnt = 0;
        Method *ms = class_copyMethodList(mgrClass, &cnt);
        for (unsigned int i = 0; i < cnt; i++) {
            NSString *nm = NSStringFromSelector(method_getName(ms[i]));
            if ([nm containsString:@"createScene"] || [nm containsString:@"sceneWith"]) {
                [sels appendFormat:@"%@|", nm];
            }
        }
        if (ms) free(ms);
        [diag appendFormat:@"\n  createScene1=%@ createScene2=%@\n  候选:%@",
            oneArg ? @"YES" : @"NO", twoArg ? @"YES" : @"NO", sels.length ? sels : @"(无)"];
    }
    [diag appendFormat:@"\n可用类: %@", [OBROverlay sceneClassDump]];
    self.diagInfo = diag;

    // ---- FBScene 创建（按运行时实测类名：FBSMutableSceneIdentity + FBSMutableSceneDefinition）----
    Class idMutable = NSClassFromString(@"FBSMutableSceneIdentity");
    Class parClass  = NSClassFromString(@"FBSMutableSceneParameters");
    Class setMutable= NSClassFromString(@"FBSMutableSceneSettings");

    if (mgrClass && defClass && specClass && (idMutable || identClass)) {
        @try {
            id mgr = ((id (*)(id, SEL))objc_msgSend)((id)mgrClass, NSSelectorFromString(@"sharedInstance"));

            // 1) 场景标识
            Class idCls = idMutable ?: identClass;
            id ident = ((id (*)(id, SEL))objc_msgSend)((id)idCls, NSSelectorFromString(@"new"));
            NSString *identStr = @"observer.overlay";
            SEL setIdent = NSSelectorFromString(@"setIdentifier:");
            SEL setIdentStr = NSSelectorFromString(@"setIdentityString:");
            if ([ident respondsToSelector:setIdentStr]) {
                ((void (*)(id, SEL, id))objc_msgSend)(ident, setIdentStr, identStr);
            } else if ([ident respondsToSelector:setIdent]) {
                ((void (*)(id, SEL, id))objc_msgSend)(ident, setIdent, identStr);
            }
            [diag appendFormat:@"\nidentCls=%@", NSStringFromClass(idCls)];

            // 2) 场景规格
            id spec = ((id (*)(id, SEL))objc_msgSend)((id)specClass, NSSelectorFromString(@"specification"));

            // 3) 场景定义
            id def = ((id (*)(id, SEL))objc_msgSend)((id)defClass, NSSelectorFromString(@"new"));
            @try { [def setValue:ident forKey:@"identity"]; } @catch (NSException *e) {}
            @try { [def setValue:spec forKey:@"specification"]; } @catch (NSException *e) {}

            // 4) initialParameters
            id params = nil;
            if (parClass) {
                params = ((id (*)(id, SEL))objc_msgSend)((id)parClass, NSSelectorFromString(@"new"));
                SEL setSpec = NSSelectorFromString(@"setSpecification:");
                if ([params respondsToSelector:setSpec]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(params, setSpec, spec);
                }
                if (setMutable) {
                    id settings = ((id (*)(id, SEL, id))objc_msgSend)((id)setMutable, NSSelectorFromString(@"settingsWithSpecification:"), spec);
                    SEL setSet = NSSelectorFromString(@"setSettings:");
                    if (settings && [params respondsToSelector:setSet]) {
                        ((void (*)(id, SEL, id))objc_msgSend)(params, setSet, settings);
                    }
                }
            }

            // 5) 创建场景
            SEL createSel = NSSelectorFromString(@"createSceneWithDefinition:initialParameters:");
            if ([mgr respondsToSelector:createSel]) {
                self.fbScene = ((id (*)(id, SEL, id, id))objc_msgSend)(mgr, createSel, def, params);
            }
            [diag appendFormat:@"\nscene=%@", self.fbScene ? @"建好" : @"nil"];

            // 6) 激活
            if (self.fbScene) {
                SEL act = NSSelectorFromString(@"activateWithTransitionContext:");
                if ([self.fbScene respondsToSelector:act]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(self.fbScene, act, nil);
                    [diag appendFormat:@" 已激活"];
                }
                SEL pmSel = NSSelectorFromString(@"uiPresentationManager");
                if ([self.fbScene respondsToSelector:pmSel]) {
                    self.scenePresentationManager = ((id (*)(id, SEL))objc_msgSend)(self.fbScene, pmSel);
                    [diag appendFormat:@" pm=%@", self.scenePresentationManager ? @"有" : @"无"];
                }
            }
        } @catch (NSException *e) {
            [diag appendFormat:@"\n异常:%@", e.reason];
        }
    }

    self.usingPrivateScene = (self.fbScene != nil);

    // 无论私有场景是否可用，都建一个高层窗口做兜底（至少在本 App 之上可见）
    UIWindowScene *scene = (UIWindowScene *)[UIApplication sharedApplication].connectedScenes.allObjects.firstObject;
    if (!scene) {
        for (id obj in [UIApplication sharedApplication].connectedScenes) {
            if ([obj isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)obj; break; }
        }
    }
    if (scene) {
        // 用托管窗口，而不是普通 UIWindow
        OBRHostingWindow *w = [[OBRHostingWindow alloc] initWithWindowScene:scene];
        w.windowLevel = UIWindowLevelStatusBar + 1000;

        // 显式调用私有 setter（原包两个类都实现了这些方法）
        SEL s1 = NSSelectorFromString(@"_setWindowServerHostingManaged:");
        if ([w respondsToSelector:s1]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(w, s1, YES);
            [diag appendFormat:@"\n_setWSHosting=YES"];
        } else {
            [diag appendFormat:@"\n_setWSHosting=无"];
        }
        SEL s2 = NSSelectorFromString(@"_setSecure:");
        if ([w respondsToSelector:s2]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(w, s2, YES);
            [diag appendFormat:@" _setSecure=YES"];
        }
        SEL s3 = NSSelectorFromString(@"_setIgnoresHitTest:");
        if ([w respondsToSelector:s3]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(w, s3, YES);
        }
        [diag appendFormat:@" scene=%@ level=%.0f", scene ? @"有" : @"无", w.windowLevel];
        w.backgroundColor = [UIColor clearColor];
        w.userInteractionEnabled = NO;
        UIViewController *vc = [UIViewController new];
        vc.view.backgroundColor = [UIColor clearColor];
        vc.view.userInteractionEnabled = NO;
        w.rootViewController = vc;
        [w setHidden:NO];
        self.window = w;
        if (self.overlayView) [vc.view addSubview:self.overlayView];
    }

    self.attached = YES;
    NSLog(@"[OBR] attach -> %@ (privateScene=%@)", bundleID, self.usingPrivateScene ? @"YES" : @"NO");
    return self.attached;
}

- (void)detach {
    if (self.fbScene) {
        SEL destroySel = NSSelectorFromString(@"destroyScene:withTransitionContext:completion:");
        Class mgrClass = NSClassFromString(@"FBSceneManager");
        if (mgrClass) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)((id)mgrClass, NSSelectorFromString(@"sharedInstance"));
            if ([mgr respondsToSelector:destroySel]) {
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(mgr, destroySel, self.fbScene, nil, nil);
            }
        }
        self.fbScene = nil;
    }
    [self.overlayView removeFromSuperview];
    self.window.hidden = YES;
    self.window = nil;
    self.attached = NO;
    NSLog(@"[OBR] detach");
}

- (void)setOverlayView:(UIView *)view {
    _overlayView = view;
    if (view && self.window) {
        view.frame = self.window.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.window.rootViewController.view addSubview:view];
    }
}

@end

#pragma mark - OBRInput (IOHID 注入)

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;

@interface OBRInput ()
@property (nonatomic, assign) IOHIDEventSystemClientRef client;
@property (nonatomic, assign) int handIndex;
@end

@implementation OBRInput

static IOHIDEventSystemClientRef (*s_create_client)(void);
static void (*s_dispatch)(IOHIDEventSystemClientRef, IOHIDEventRef);
static IOHIDEventRef (*s_digitizer_finger)(double, int, int, int, int, double);

+ (void)load {
    void *h = dlopen("/System/Library/PrivateFrameworks/IOHID.framework/IOHID", RTLD_LAZY);
    if (!h) return;
    s_create_client = (IOHIDEventSystemClientRef (*)(void))dlsym(h, "IOHIDEventSystemClientCreate");
    s_dispatch = (void (*)(IOHIDEventSystemClientRef, IOHIDEventRef))dlsym(h, "IOHIDEventSystemClientDispatchEvent");
    s_digitizer_finger = (IOHIDEventRef (*)(double, int, int, int, int, double))
        dlsym(h, "IOHIDEventCreateDigitizerFingerEvent");
}

+ (OBRInput *)shared {
    static OBRInput *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [OBRInput new];
        if (s_create_client) s.client = s_create_client();
        s.handIndex = 0;
    });
    return s;
}

+ (BOOL)available {
    return s_create_client && s_dispatch && s_digitizer_finger;
}

+ (BOOL)touchDown:(CGPoint)point inWindow:(UIWindow *)window {
    OBRInput *self_ = [OBRInput shared];
    if (![OBRInput available] || !self_.client) return NO;
    int hand = ++self_.handIndex;
    IOHIDEventRef ev = s_digitizer_finger(0, hand, 1, 0, 0, point.x / window.bounds.size.width);
    if (!ev) return NO;
    // 位置/相位通过 IOHIDEventSet* 补齐（不同系统版本签名略有差异）
    s_dispatch(self_.client, ev);
    CFRelease(ev);
    NSLog(@"[OBR] inject down at %@", NSStringFromCGPoint(point));
    return YES;
}

+ (BOOL)touchUp:(CGPoint)point inWindow:(UIWindow *)window {
    OBRInput *self_ = [OBRInput shared];
    if (![OBRInput available] || !self_.client) return NO;
    IOHIDEventRef ev = s_digitizer_finger(0, self_.handIndex, 0, 0, 0, point.x / window.bounds.size.width);
    if (!ev) return NO;
    s_dispatch(self_.client, ev);
    CFRelease(ev);
    return YES;
}

+ (BOOL)tap:(CGPoint)point inWindow:(UIWindow *)window duration:(NSTimeInterval)duration {
    if (![self touchDown:point inWindow:window]) return NO;
    usleep((useconds_t)(duration * 1e6));
    return [self touchUp:point inWindow:window];
}

@end







