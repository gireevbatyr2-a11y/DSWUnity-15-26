#import "HUDChildProcess.h"
#import "ESPDrawOverlay.h"
#import "../LogTextView.h"

#import <spawn.h>
#import <mach-o/dyld.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <errno.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>

extern char **environ;
int posix_spawnattr_set_persona_np(const posix_spawnattr_t *attr, uid_t persona, uint32_t flags);
int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *attr, uid_t uid);
int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *attr, gid_t gid);

#pragma pack(push, 4)
typedef struct {
    uint32_t magic;
    uint32_t childPid;
    uint32_t contextId;
    uint32_t frames;
    uint64_t lastFrameMs;
    uint32_t state;      // 0 = not started, 1 = overlay up, 2 = drawing
    uint32_t parentPid;
    char logPath[256];
} HUDSharedHeader;
#pragma pack(pop)

#define HUD_SHARED_MAGIC 0x48554431u /* "HUD1" */
#define HUD_SHARED_BYTES (sizeof(HUDSharedHeader) + sizeof(ESPDrawPacket))

static int gShmFd = -1;
static HUDSharedHeader *gShmHeader = NULL;
static ESPDrawPacket *gShmPacket = NULL;
static pid_t gHudPid = 0;

static NSString *blacks_hud_shm_path(void)
{
    const char *env = getenv("BLACKS_HUD_SHM");
    if (env && env[0]) return [NSString stringWithUTF8String:env];
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"blacks_hud_packet.bin"];
}

static BOOL blacks_hud_map(void)
{
    if (gShmPacket) return YES;
    NSString *path = blacks_hud_shm_path();
    gShmFd = open(path.fileSystemRepresentation, O_CREAT | O_RDWR, 0600);
    if (gShmFd < 0) return NO;
    if (ftruncate(gShmFd, HUD_SHARED_BYTES) != 0) {
        close(gShmFd); gShmFd = -1; return NO;
    }
    void *p = mmap(NULL, HUD_SHARED_BYTES, PROT_READ | PROT_WRITE, MAP_SHARED, gShmFd, 0);
    if (p == MAP_FAILED) {
        close(gShmFd); gShmFd = -1; return NO;
    }
    gShmHeader = (HUDSharedHeader *)p;
    gShmPacket = (ESPDrawPacket *)((char *)p + sizeof(HUDSharedHeader));
    if (gShmHeader->magic == HUD_SHARED_MAGIC && gShmHeader->childPid > 1 &&
        gShmHeader->childPid != (uint32_t)getpid() && kill((pid_t)gShmHeader->childPid, 0) == 0) {
        log_user("[HUDChild] killing stale child pid=%u\n", gShmHeader->childPid);
        kill((pid_t)gShmHeader->childPid, SIGKILL);
    }
    if (gShmHeader->magic != HUD_SHARED_MAGIC) {
        memset(gShmHeader, 0, sizeof(*gShmHeader));
        gShmHeader->magic = HUD_SHARED_MAGIC;
    }
    return YES;
}

// Children from older builds do not know about the shared header and can keep
// relaunching the parent forever; sweep every sibling by executable name.
static void blacks_hud_kill_siblings(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return;
    struct kinfo_proc *procs = calloc(1, size);
    if (!procs) return;
    if (sysctl(mib, 4, procs, &size, NULL, 0) == 0) {
        int count = (int)(size / sizeof(struct kinfo_proc));
        for (int i = 0; i < count; i++) {
            pid_t pid = procs[i].kp_proc.p_pid;
            if (pid <= 1 || pid == getpid()) continue;
            if (strncmp(procs[i].kp_proc.p_comm, "BlackSword", 10) != 0) continue;
            log_user("[HUDChild] killing stale sibling pid=%d\n", pid);
            kill(pid, SIGKILL);
        }
    }
    free(procs);
}

BOOL blacks_hud_spawn(void)
{
    if (gHudPid > 0) return YES;
    if (!blacks_hud_map()) {
        log_user("[HUDChild] shared packet map failed\n");
        return NO;
    }
    blacks_hud_kill_siblings();
    setenv("BLACKS_HUD_SHM", blacks_hud_shm_path().fileSystemRepresentation, 1);

    uint32_t len = 0;
    _NSGetExecutablePath(NULL, &len);
    char *exe = calloc(1, len);
    if (_NSGetExecutablePath(exe, &len) != 0) { free(exe); return NO; }

    gShmHeader->parentPid = (uint32_t)getpid();
    strlcpy(gShmHeader->logPath, log_current_path(), sizeof(gShmHeader->logPath));
    gShmHeader->childPid = 0;
    gShmHeader->state = 0;

    const char *argv[] = { exe, "--hud-child", NULL };
    int err = -1;

    // Persona 99 + root uid/gid is the donor recipe; a plain spawn is the
    // fallback when persona attributes are rejected (EPERM).
    for (int attempt = 0; attempt < 3 && err != 0; attempt++) {
        posix_spawnattr_t attr;
        posix_spawnattr_init(&attr);
        posix_spawnattr_setpgroup(&attr, 0);
        posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
        if (attempt == 1) {
            posix_spawnattr_set_persona_np(&attr, 99, 1);
        } else if (attempt == 2) {
            posix_spawnattr_set_persona_np(&attr, 99, 1);
            posix_spawnattr_set_persona_uid_np(&attr, 0);
            posix_spawnattr_set_persona_gid_np(&attr, 0);
        }
        err = posix_spawn(&gHudPid, exe, NULL, &attr, (char *const *)argv, environ);
        posix_spawnattr_destroy(&attr);
        if (err == 0) log_user("[HUDChild] spawn attempt %d ok\n", attempt);
        else log_user("[HUDChild] spawn attempt %d err=%d\n", attempt, err);
    }
    free(exe);
    if (err != 0) {
        gHudPid = 0;
        log_user("[HUDChild] posix_spawn failed err=%d\n", err);
        return NO;
    }
    log_user("[HUDChild] spawned pid=%d shm=%s\n", gHudPid, blacks_hud_shm_path().UTF8String);
    return YES;
}

void blacks_hud_publish(const ESPDrawPacket *packet)
{
    if (!packet || !gShmPacket) return;
    memcpy(gShmPacket, packet, sizeof(ESPDrawPacket));
}

void blacks_hud_log_status(void)
{
    static uint64_t sLastLogMs = 0;
    if (!gShmHeader) return;
    uint64_t now = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
    if (now - sLastLogMs < 3000) return;
    sLastLogMs = now;
    log_user("[HUDChild] pid=%u state=%u ctx=%u frames=%u age=%llums\n",
             gShmHeader->childPid, gShmHeader->state, gShmHeader->contextId,
             gShmHeader->frames,
             gShmHeader->lastFrameMs ? (unsigned long long)(now - gShmHeader->lastFrameMs) : 0ULL);
}

void blacks_hud_stop(void)
{
    if (gHudPid > 0) {
        kill(gHudPid, SIGTERM);
        gHudPid = 0;
    }
    if (gShmHeader) {
        munmap(gShmHeader, HUD_SHARED_BYTES);
        gShmHeader = NULL;
        gShmPacket = NULL;
    }
    if (gShmFd >= 0) { close(gShmFd); gShmFd = -1; }
}

static void hud_child_diag(const char *fmt, ...) {
    FILE *f = fopen("/var/tmp/blacks_hud_child.log", "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fclose(f);
}

#pragma mark - Child

@interface HUDChildAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) dispatch_source_t timer;
@end

@implementation HUDChildAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    (void)application; (void)launchOptions;
    if (!blacks_hud_map()) {
        return YES;
    }
    if (gShmHeader->logPath[0]) {
        log_attach_external_file(gShmHeader->logPath);
    }
    log_user("[HUDChild] delegate didFinishLaunching\n");
    // Donor HUD trick: install the private event run-loop sources and a
    // UIEventFetcher so the window server treats this process as a full
    // application. Best effort only — a failure must not abort the launch.
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        id dispatcher = [app valueForKey:@"eventDispatcher"];
        SEL installSel = NSSelectorFromString(@"_installEventRunLoopSources:");
        if (dispatcher && [dispatcher respondsToSelector:installSel]) {
            [(id)dispatcher performSelector:installSel
                                 withObject:(__bridge id)CFRunLoopGetMain()];
            Class fetcherCls = objc_getClass("UIEventFetcher");
            if (fetcherCls) {
                id fetcher = [[fetcherCls alloc] init];
                [dispatcher setValue:fetcher forKey:@"eventFetcher"];
                SEL sinkSel = NSSelectorFromString(@"setEventFetcherSink:");
                if ([fetcher respondsToSelector:sinkSel]) {
                    [(id)fetcher performSelector:sinkSel withObject:dispatcher];
                }
                [app setValue:fetcher forKey:@"eventFetcher"];
            }
            log_user("[HUDChild] event fetcher installed\n");
        } else {
            log_user("[HUDChild] event dispatcher unavailable\n");
        }
    } @catch (NSException *e) {
        log_user("[HUDChild] event fetcher failed: %s\n", e.reason.UTF8String);
    }
    esp_draw_overlay_set_hud_child_mode(YES);
    log_user("[HUDChild] launched, overlay init\n");
    int rc = esp_draw_overlay_initialize_in_session();
    log_user("[HUDChild] overlay init rc=%d ctx=%u app=%d\n", rc,
             esp_draw_overlay_context_id(),
             [UIApplication sharedApplication].applicationState);
    hud_child_diag("overlay rc=%d ctx=%u scenes=%lu state=%d\n", rc,
                   esp_draw_overlay_context_id(),
                   (unsigned long)[UIApplication sharedApplication].connectedScenes.count,
                   (int)[UIApplication sharedApplication].applicationState);
    dispatch_queue_t q = dispatch_queue_create("blacks.hud.child", DISPATCH_QUEUE_SERIAL);
    self.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(self.timer, dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(NSEC_PER_SEC / 30), (uint64_t)(NSEC_PER_MSEC * 2));
    gShmHeader->childPid = (uint32_t)getpid();
    gShmHeader->contextId = esp_draw_overlay_context_id();
    gShmHeader->state = 1;
    dispatch_source_set_event_handler(self.timer, ^{
        ESPDrawPacket pkt;
        memcpy(&pkt, gShmPacket, sizeof(pkt));
        if (pkt.magic == ESP_DRAW_MAGIC) {
            esp_draw_overlay_update_packet(&pkt);
            gShmHeader->frames++;
            gShmHeader->state = 2;
            gShmHeader->lastFrameMs = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
        }
        // Auto-relaunch is opt-in. kill(pid, 0) returns EPERM when the parent
        // merely belongs to another user, so the old check relaunched the app
        // while the user was working in a different app.
        static uint64_t sLastReviveMs = 0;
        uint64_t nowMs = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
        uint32_t parentPid = gShmHeader->parentPid;
        BOOL reviveEnabled = [[NSUserDefaults standardUserDefaults]
                              boolForKey:@"blacksAutoRelaunch"];
        if (reviveEnabled && parentPid > 1 && nowMs - sLastReviveMs > 60000) {
            errno = 0;
            if (kill((pid_t)parentPid, 0) != 0 && errno == ESRCH) {
                sLastReviveMs = nowMs;
                log_user("[HUDChild] parent %u is gone, relaunching\n", parentPid);
                id workspace = [NSClassFromString(@"LSApplicationWorkspace")
                                performSelector:NSSelectorFromString(@"defaultWorkspace")];
                if ([workspace respondsToSelector:NSSelectorFromString(@"openApplicationWithBundleID:")]) {
                    [(id)workspace performSelector:NSSelectorFromString(@"openApplicationWithBundleID:")
                                        withObject:@"com.blacksword.esp"];
                }
            }
        }
    });
    dispatch_resume(self.timer);
    return YES;
}

@end

// The donor HUD (sources/HUDMainApplication.mm) is a UIApplication subclass
// that installs the private event run-loop sources and a UIEventFetcher. A
// process started this way is a full application from the window server's
// point of view, which is what lets its window composite over other apps.
@interface HUDApplication : UIApplication
@end

@implementation HUDApplication

- (instancetype)init
{
    if ((self = [super init])) {
        @try {
            id dispatcher = [self valueForKey:@"eventDispatcher"];
            if (dispatcher &&
                [dispatcher respondsToSelector:NSSelectorFromString(@"_installEventRunLoopSources:")]) {
                [(id)dispatcher performSelector:NSSelectorFromString(@"_installEventRunLoopSources:")
                                     withObject:(__bridge id)CFRunLoopGetMain()];
                id fetcher = [[objc_getClass("UIEventFetcher") alloc] init];
                [dispatcher setValue:fetcher forKey:@"eventFetcher"];
                if ([fetcher respondsToSelector:NSSelectorFromString(@"setEventFetcherSink:")]) {
                    [(id)fetcher performSelector:NSSelectorFromString(@"setEventFetcherSink:")
                                      withObject:dispatcher];
                } else {
                    [fetcher setValue:dispatcher forKey:@"eventFetcherSink"];
                }
                [self setValue:fetcher forKey:@"eventFetcher"];
            }
        } @catch (NSException *e) {
            log_user("[HUDChild] event fetcher install failed: %s\n", e.reason.UTF8String);
        }
    }
    return self;
}

@end

int blacks_hud_child_main(int argc, char *argv[])
{
    // Diagnostics that survive a failed log attach: the child runs as another
    // user, so the parent's Documents file may be unreachable.
    FILE *diag = fopen("/var/tmp/blacks_hud_child.log", "a");
    if (diag) {
        fprintf(diag, "child start pid=%d ppid=%d shm=%s\n", getpid(), getppid(),
                getenv("BLACKS_HUD_SHM") ? getenv("BLACKS_HUD_SHM") : "(unset)");
        fclose(diag);
    }
    return UIApplicationMain(argc, argv, nil,
                             NSStringFromClass([HUDChildAppDelegate class]));
}
