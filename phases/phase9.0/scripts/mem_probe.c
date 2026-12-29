/* mem_probe: allocate text-like anonymous memory, sleep, then touch every page
 * and report first-touch latency. Used only for recovery-latency validation. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}

int main(int argc, char **argv) {
    size_t mb = argc > 1 ? strtoull(argv[1], NULL, 10) : 64;
    int seconds = argc > 2 ? atoi(argv[2]) : 100;
    if (mb < 8) mb = 8;
    size_t size = mb * 1024 * 1024;
    unsigned char *buf = malloc(size);
    if (!buf) { perror("malloc"); return 1; }

    const char *srcpath = "/usr/share/common-licenses/GPL-3";
    unsigned char *src = malloc(1 << 20);
    size_t srclen = 0;
    int fd = open(srcpath, O_RDONLY);
    if (fd >= 0) {
        ssize_t n = read(fd, src, 1 << 20);
        close(fd);
        if (n > 0) srclen = (size_t)n;
    }
    if (srclen == 0) {
        static const char fallback[] = "The quick brown fox jumps over the lazy dog. ";
        memcpy(src, fallback, sizeof(fallback));
        srclen = sizeof(fallback) - 1;
    }
    for (size_t off = 0; off < size; off += srclen) {
        size_t n = size - off < srclen ? size - off : srclen;
        memcpy(buf + off, src, n);
    }
    volatile uint64_t sum = 0;
    for (size_t off = 0; off < size; off += 4096) sum += buf[off];
    printf("pid=%d size_mib=%zu sleep_s=%d ready_ms=%.1f\n", getpid(), mb, seconds, now_ms());
    fflush(stdout);
    sleep((unsigned)seconds);
    double t0 = now_ms();
    for (size_t off = 0; off < size; off += 4096) sum += buf[off] + buf[off + 2048];
    double t1 = now_ms();
    printf("resume_touch_ms=%.1f checksum=%llu\n", t1 - t0, (unsigned long long)sum);
    fflush(stdout);
    return 0;
}
