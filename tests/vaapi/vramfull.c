// LD_PRELOAD shim: "VRAM is full" for nvidia-vaapi-driver only. Its
// backing-image allocations (NV_ESC_RM_ALLOC of class NV01_MEMORY_LOCAL_USER
// made from nvidia_drv_video.so) fail with ENOMEM; everything else (CUDA,
// EGL, the compositor) is untouched, so the real GPU is never filled.
//   VRAMFULL_AFTER=N    fail every allocation after the first N
//   VRAMFULL_FILE=PATH  fail while PATH exists (toggle it mid-run)
// Each allocation is logged to stderr. See tests/vaapi/repro-vram-full.sh.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
struct os64 { uint32_t hRoot, hParent, hNew, hClass; };
static int (*real_ioctl)(int, unsigned long, ...);
static int allowed = -2, seen = 0, failed = 0;
int ioctl(int fd, unsigned long req, ...) {
    va_list ap; va_start(ap, req); void *arg = va_arg(ap, void *); va_end(ap);
    if (!real_ioctl) real_ioctl = dlsym(RTLD_NEXT, "ioctl");
    if (allowed == -2) { const char *e = getenv("VRAMFULL_AFTER"); allowed = e ? atoi(e) : (getenv("VRAMFULL_FILE") ? 1 << 30 : -1); }
    if (allowed >= 0 && _IOC_TYPE(req) == 'F' && _IOC_NR(req) == 0x2B && arg &&
        ((struct os64 *)arg)->hClass == 0x40) {
        Dl_info di;
        if (dladdr(__builtin_return_address(0), &di) && di.dli_fname && strstr(di.dli_fname, "nvidia_drv_video")) {
            const char *ff = getenv("VRAMFULL_FILE");
            int full = ff ? access(ff, F_OK) == 0 : 0;
            seen++;
            fprintf(stderr, "vramfull: backing-image allocation #%d%s\n", seen, full ? " FAILED (VRAM full)" : "");
            if (full || seen > allowed) {
                if (!failed++) fprintf(stderr, "vramfull: failing backing-image allocations from now on (after %d)\n", allowed);
                errno = ENOMEM; return -1;
            }
        }
    }
    return real_ioctl(fd, req, arg);
}
