/* Minimal NBD newstyle fixed client (ioctl based) for yupeilinux Phase 3.0.
 * Usage: nbd-client <host> <port> <export> <dev>
 * Performs newstyle fixed negotiation (NBD_OPT_GO) then configures kernel nbd
 * via ioctls and blocks in NBD_DO_IT. Runs in background from /deb-init.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <netinet/tcp.h>
#include <linux/nbd.h>

#define NBDMAGIC "NBDMAGIC"
#define IHAVEOPT 0x49484156454F5054ULL
#define NBD_REP_MAGIC 0x0003e889045565a9ULL
#define NBD_OPT_GO 7
#define NBD_REP_ACK 1
#define NBD_REP_INFO 3
#define NBD_INFO_EXPORT 0

static int read_full(int fd, void *buf, size_t n) {
    char *p = buf;
    while (n) {
        ssize_t r = read(fd, p, n);
        if (r <= 0) { if (r < 0 && errno == EINTR) continue; return -1; }
        p += r; n -= r;
    }
    return 0;
}
static int write_full(int fd, const void *buf, size_t n) {
    const char *p = buf;
    while (n) {
        ssize_t r = write(fd, p, n);
        if (r <= 0) { if (r < 0 && errno == EINTR) continue; return -1; }
        p += r; n -= r;
    }
    return 0;
}
static uint16_t be16(const unsigned char *p){ return ((uint16_t)p[0]<<8)|p[1]; }
static uint32_t be32(const unsigned char *p){ return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3]; }
static uint64_t be64(const unsigned char *p){ return ((uint64_t)be32(p)<<32)|be32(p+4); }

int main(int argc, char **argv) {
    if (argc != 5) { fprintf(stderr, "usage: %s host port export dev\n", argv[0]); return 2; }
    const char *host = argv[1];
    int port = atoi(argv[2]);
    const char *exp = argv[3];
    const char *dev = argv[4];

    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) { perror("socket"); return 1; }
    int one = 1; setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    struct sockaddr_in sa; memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET; sa.sin_port = htons(port);
    if (inet_pton(AF_INET, host, &sa.sin_addr) != 1) { fprintf(stderr, "bad host\n"); return 1; }
    if (connect(s, (struct sockaddr *)&sa, sizeof(sa)) < 0) { perror("connect"); return 1; }

    unsigned char hs[18];
    if (read_full(s, hs, 18) < 0) { perror("handshake read"); return 1; }
    if (memcmp(hs, NBDMAGIC, 8) != 0 || be64(hs+8) != IHAVEOPT) { fprintf(stderr, "bad server handshake\n"); return 1; }
    uint16_t sflags = be16(hs+16);
    fprintf(stderr, "server flags=0x%x\n", sflags);
    uint32_t cflags = htonl(3); /* FIXED_NEWSTYLE | NO_ZEROES */
    if (write_full(s, &cflags, 4) < 0) { perror("client flags"); return 1; }

    /* NBD_OPT_GO */
    size_t elen = strlen(exp);
    size_t dlen = 4 + elen + 2;
    unsigned char *opt = calloc(1, 16 + dlen);
    uint64_t optmagic = htobe64(IHAVEOPT);
    memcpy(opt, &optmagic, 8);
    uint32_t optid = htonl(NBD_OPT_GO); memcpy(opt+8, &optid, 4);
    uint32_t dlen_be = htonl((uint32_t)dlen); memcpy(opt+12, &dlen_be, 4);
    uint32_t nlen = htonl((uint32_t)elen); memcpy(opt+16, &nlen, 4);
    memcpy(opt+20, exp, elen);
    /* n_info_requests = 0 at opt+20+elen (already zero) */
    if (write_full(s, opt, 16 + dlen) < 0) { perror("opt go"); return 1; }
    free(opt);

    uint64_t size = 0; uint16_t tflags = 0; int got = 0;
    for (;;) {
        unsigned char rh[20];
        if (read_full(s, rh, 20) < 0) { perror("opt reply"); return 1; }
        if (be64(rh) != NBD_REP_MAGIC) { fprintf(stderr, "bad rep magic\n"); return 1; }
        uint32_t ropt = be32(rh+8); uint32_t rtype = be32(rh+12); uint32_t rlen = be32(rh+16);
        (void)ropt;
        unsigned char *data = NULL;
        if (rlen) { data = malloc(rlen); if (read_full(s, data, rlen) < 0) { perror("rep data"); return 1; } }
        fprintf(stderr, "reply type=%u len=%u\n", rtype, rlen);
        if (rtype == NBD_REP_INFO && rlen >= 12 && be16(data) == NBD_INFO_EXPORT) {
            size = be64(data+2); tflags = be16(data+10); got = 1;
            fprintf(stderr, "export size=%llu flags=0x%x\n", (unsigned long long)size, tflags);
        } else if (rtype == NBD_REP_ACK) {
            free(data); break;
        } else if (rtype & 0x80000000U) {
            fprintf(stderr, "server error reply type=0x%x msg=%.*s\n", rtype, rlen, data ? (char*)data : "");
            return 1;
        }
        free(data);
    }
    if (!got || size == 0) { fprintf(stderr, "no export info\n"); return 1; }

    int fd = open(dev, O_RDWR);
    if (fd < 0) { perror("open nbd dev"); return 1; }
    if (ioctl(fd, NBD_SET_SOCK, s) < 0) { perror("NBD_SET_SOCK"); return 1; }
    if (ioctl(fd, NBD_SET_BLKSIZE, 4096UL) < 0) { perror("NBD_SET_BLKSIZE"); return 1; }
    if (ioctl(fd, NBD_SET_SIZE_BLOCKS, (unsigned long)(size / 4096)) < 0) { perror("NBD_SET_SIZE_BLOCKS"); return 1; }
    if (ioctl(fd, NBD_SET_FLAGS, (unsigned long)tflags) < 0) { perror("NBD_SET_FLAGS"); return 1; }
    ioctl(fd, NBD_SET_TIMEOUT, 30UL);
    fprintf(stderr, "NBD configured, entering NBD_DO_IT\n");
    if (ioctl(fd, NBD_DO_IT) < 0) { perror("NBD_DO_IT"); ioctl(fd, NBD_CLEAR_SOCK); return 1; }
    ioctl(fd, NBD_CLEAR_SOCK);
    close(fd);
    return 0;
}
