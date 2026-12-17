/* yupei-drm-test: minimal DRM/KMS dumb-buffer test pattern renderer for Phase 3.0.
 * No compositor, no GPU: pure KMS + dumb buffer. Draws SMPTE-like bars and a
 * moving white box, keeps the fb displayed until terminated.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/ioctl.h>
#include <xf86drm.h>
#include <xf86drmMode.h>
#include <drm/drm_fourcc.h>

static volatile sig_atomic_t stop = 0;
static void on_sig(int s){ (void)s; stop = 1; }

static const uint32_t bars[8] = {
    0xFFFFFFFF, 0xFFFFFF00, 0xFF00FFFF, 0xFF00FF00,
    0xFFFF00FF, 0xFFFF0000, 0xFF0000FF, 0xFF000000
};

int main(int argc, char **argv) {
    const char *dev = "/dev/dri/card0";
    int anim = 1;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--static")) anim = 0;
        else if (!strcmp(argv[i], "--device") && i+1 < argc) dev = argv[++i];
    }
    signal(SIGTERM, on_sig); signal(SIGINT, on_sig);
    int fd = open(dev, O_RDWR | O_CLOEXEC);
    if (fd < 0) { perror("open card"); return 1; }
    if (drmSetMaster(fd) != 0) fprintf(stderr, "drmSetMaster: %s\n", strerror(errno));
    drmModeRes *res = drmModeGetResources(fd);
    if (!res) { perror("drmModeGetResources"); return 1; }
    drmModeConnector *conn = NULL, *fallback = NULL;
    for (int i = 0; i < res->count_connectors; i++) {
        drmModeConnector *c = drmModeGetConnector(fd, res->connectors[i]);
        if (!c) continue;
        fprintf(stderr, "connector %u type=%d status=%d modes=%d\n", c->connector_id, c->connector_type, c->connection, c->count_modes);
        if (c->connection == DRM_MODE_CONNECTED && c->count_modes > 0) {
            if (c->connector_type == DRM_MODE_CONNECTOR_DSI && !conn) conn = c;
            else if (!fallback) fallback = c;
            else drmModeFreeConnector(c);
        } else drmModeFreeConnector(c);
    }
    if (!conn) conn = fallback;
    if (!conn) { fprintf(stderr, "no connected connector\n"); return 1; }
    drmModeModeInfo mode = conn->modes[0];
    int have_pref = 0;
    for (int i = 0; i < conn->count_modes; i++) {
        fprintf(stderr, "mode[%d] %s %ux%u@%u flags=0x%x\n", i, conn->modes[i].name,
                conn->modes[i].hdisplay, conn->modes[i].vdisplay, conn->modes[i].vrefresh, conn->modes[i].type);
        if (conn->modes[i].type & DRM_MODE_TYPE_PREFERRED) { mode = conn->modes[i]; have_pref = 1; break; }
    }
    if (!have_pref) {
        /* panel boots in its default 120 Hz timing; keep modes[0] */
        mode = conn->modes[0];
    }
    uint32_t w = mode.hdisplay, h = mode.vdisplay;
    fprintf(stderr, "using connector %u mode \"%s\" %ux%u@%u\n", conn->connector_id, mode.name, w, h, mode.vrefresh);

    struct drm_mode_create_dumb creq; memset(&creq, 0, sizeof(creq));
    creq.width = w; creq.height = h; creq.bpp = 32;
    if (drmIoctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &creq) < 0) { perror("CREATE_DUMB"); return 1; }
    uint32_t fb_id = 0;
    if (drmModeAddFB(fd, w, h, 24, 32, creq.pitch, creq.handle, &fb_id) != 0) { perror("AddFB"); return 1; }
    struct drm_mode_map_dumb mreq; memset(&mreq, 0, sizeof(mreq));
    mreq.handle = creq.handle;
    if (drmIoctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &mreq) < 0) { perror("MAP_DUMB"); return 1; }
    uint32_t *fb = mmap(NULL, creq.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, mreq.offset);
    if (fb == MAP_FAILED) { perror("mmap"); return 1; }
    uint32_t crtc = 0;
    drmModeEncoder *enc = conn->encoder_id ? drmModeGetEncoder(fd, conn->encoder_id) : NULL;
    if (enc && enc->crtc_id) crtc = enc->crtc_id;
    if (!crtc && res->count_crtcs) crtc = res->crtcs[0];
    if (enc) drmModeFreeEncoder(enc);
    fprintf(stderr, "crtc=%u pitch=%u size=%llu\n", crtc, creq.pitch, (unsigned long long)creq.size);

    if (drmModeSetCrtc(fd, crtc, fb_id, 0, 0, &conn->connector_id, 1, &mode) != 0) {
        perror("SetCrtc"); return 1;
    }
    int iter = 0;
    while (!stop) {
        int barw = (int)w / 8;
        int boxw = (int)w / 10, boxh = (int)h / 10;
        int bx = anim ? (int)((iter * 37LL) % (w - boxw)) : (int)(w/2 - boxw/2);
        int by = anim ? (int)(h/2 - boxh/2) : (int)(h/2 - boxh/2);
        for (uint32_t y = 0; y < h; y++) {
            uint32_t *row = fb + (size_t)y * (creq.pitch / 4);
            for (uint32_t x = 0; x < w; x++) {
                int b = (int)x / barw; if (b > 7) b = 7;
                uint32_t c = bars[b];
                if (x >= (uint32_t)bx && x < (uint32_t)(bx+boxw) && y >= (uint32_t)by && y < (uint32_t)(by+boxh)) c = 0xFFFFFFFF;
                row[x] = c;
            }
        }
        msync(fb, creq.size, MS_SYNC);
        drmModeClip clip; memset(&clip, 0, sizeof(clip));
        clip.x2 = (uint16_t)w; clip.y2 = (uint16_t)h;
        drmModeDirtyFB(fd, fb_id, &clip, 1);
        if (iter == 0) {
            printf("DRM_DRAW_OK connector=%u crtc=%u mode=%s %ux%u@%u fb=%u handle=%u\n",
                   conn->connector_id, crtc, mode.name, w, h, mode.vrefresh, fb_id, creq.handle);
            fflush(stdout);
        }
        if (!anim) { while (!stop) sleep(1); break; }
        iter++;
        usleep(250000);
    }
    fprintf(stderr, "DRM_DRAW_EXIT iter=%d\n", iter);
    return 0;
}
