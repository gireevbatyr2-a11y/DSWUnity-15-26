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
#import <UIKit/UIKit.h>

extern char **environ;
int posix_spawnattr_set_persona_np(const posix_spawnattr_t *attr, uid_t persona, uint32_t flags);
int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *attr, uid_t uid);
int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *attr, gid_t gid);

static int gShmFd = -1;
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
    if (ftruncate(gShmFd, sizeof(ESPDrawPacket)) != 0) {
        close(gShmFd); gShmFd = -1; return NO;
    }
    void *p = mmap(NULL, sizeof(ESPDrawPacket), PROT_READ | PROT_WRITE, MAP_SHARED, gShmFd, 0);
    if (p == MAP_FAILED) {
        close(gShmFd); gShmFd = -1; return NO;
    }
    gShmPacket = (ESPDrawPacket *)p;
    return YES;
}

BOOL blacks_hud_spawn(void)
{
    if (gHudPid > 0) return YES;
    if (!blacks_hud_map()) {
        log_user("[HUDChild] shared packet map failed\n");
        return NO;
    }
    setenv("BLACKS_HUD_SHM", blacks_hud_shm_path().fileSystemRepresentation, 1);

    uint32_t len = 0;
    _NSGetExecutablePath(NULL, &len);
    char *exe = calloc(1, len);
    if (_NSGetExecutablePath(exe, &len) != 0) { free(exe); return NO; }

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

void blacks_hud_stop(void)
{
    if (gHudPid > 0) {
        kill(gHudPid, SIGTERM);
        gHudPid = 0;
    }
    if (gShmPacket) {
        munmap(gShmPacket, sizeof(ESPDrawPacket));
        gShmPacket = NULL;
    }
    if (gShmFd >= 0) { close(gShmFd); gShmFd = -1; }
}

#pragma mark - Child

@interface HUDChildAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) dispatch_source_t timer;
@end

@implementation HUDChildAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    (void)application; (void)launchOptions;
    log_user("[HUDChild] launched, overlay init\n");
    esp_draw_overlay_initialize_in_session();

    if (!blacks_hud_map()) {
        log_user("[HUDChild] shared packet map failed\n");
        return YES;
    }
    dispatch_queue_t q = dispatch_queue_create("blacks.hud.child", DISPATCH_QUEUE_SERIAL);
    self.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(self.timer, dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(NSEC_PER_SEC / 30), (uint64_t)(NSEC_PER_MSEC * 2));
    dispatch_source_set_event_handler(self.timer, ^{
        ESPDrawPacket pkt;
        memcpy(&pkt, gShmPacket, sizeof(pkt));
        if (pkt.magic == ESP_DRAW_MAGIC)
            esp_draw_overlay_update_packet(&pkt);
    });
    dispatch_resume(self.timer);
    return YES;
}

@end

int blacks_hud_child_main(int argc, char *argv[])
{
    (void)argc; (void)argv;
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([HUDChildAppDelegate class]));
}
