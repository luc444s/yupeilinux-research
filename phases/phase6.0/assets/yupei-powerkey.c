// yupei-powerkey: short/long power-key handler for the Xiaomi Pad 8 (yupei).
// Reads the PMIC PON power key (input name "pmic_pwrkey", created by qcom-pon +
// pm8941-pwrkey) and runs:
//   short press (<700 ms): /usr/lib/yupei/power-short on|off (panel state before press)
//   long press (>=700 ms): /usr/lib/yupei/power-long (GNOME power menu)
// No suspend, no direct regulator/PMIC writes. Build statically:
//   aarch64-linux-gnu-gcc -O2 -Wall -static -o yupei-powerkey yupei-powerkey.c
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define LONG_MS 700
#define PANEL_DPMS "/sys/class/drm/card0-DSI-1/dpms"

static volatile sig_atomic_t quit;

static void on_signal(int sig)
{
    (void)sig;
    quit = 1;
}

static long now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static const char *env_or(const char *name, const char *def)
{
    const char *v = getenv(name);
    return v && *v ? v : def;
}

static void spawn(const char *cmd, const char *arg)
{
    fprintf(stderr, "yupei-powerkey: run %s%s%s\n", cmd, arg ? " " : "", arg ? arg : "");
    pid_t pid = fork();
    if (pid < 0) {
        fprintf(stderr, "yupei-powerkey: fork failed: %s\n", strerror(errno));
        return;
    }
    if (pid == 0) {
        if (arg)
            execl(cmd, cmd, arg, (char *)NULL);
        else
            execl(cmd, cmd, (char *)NULL);
        fprintf(stderr, "yupei-powerkey: exec %s failed: %s\n", cmd, strerror(errno));
        _exit(127);
    }
}

static int panel_on(void)
{
    char buf[16] = "";
    int f = open(PANEL_DPMS, O_RDONLY | O_CLOEXEC);
    if (f < 0)
        return 1;
    ssize_t n = read(f, buf, sizeof(buf) - 1);
    close(f);
    return n <= 0 || strncmp(buf, "Off", 3) != 0;
}

static int open_input(const char *want)
{
    for (int i = 0; i < 64; i++) {
        char p[32], name[64] = "";
        snprintf(p, sizeof(p), "/dev/input/event%d", i);
        int f = open(p, O_RDONLY | O_CLOEXEC);
        if (f < 0)
            continue;
        if (ioctl(f, EVIOCGNAME(sizeof(name)), name) >= 0 && !strcmp(name, want))
            return f;
        close(f);
    }
    return -1;
}

int main(void)
{
    const char *short_cmd = env_or("YUPEI_POWERKEY_SHORT", "/usr/lib/yupei/power-short");
    const char *long_cmd = env_or("YUPEI_POWERKEY_LONG", "/usr/lib/yupei/power-long");

    int fd = open_input("pmic_pwrkey");
    if (fd < 0) {
        fprintf(stderr, "yupei-powerkey: pmic_pwrkey input device not found\n");
        return 1;
    }
    fprintf(stderr, "yupei-powerkey: ready on %s\n", "pmic_pwrkey");

    struct sigaction sa = {0};
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    signal(SIGCHLD, SIG_IGN);

    long down = -1;
    int long_fired = 0;
    int was_on = 1;

    while (!quit) {
        struct pollfd p = { .fd = fd, .events = POLLIN };
        int timeout = -1;
        if (down >= 0 && !long_fired) {
            long elapsed = now_ms() - down;
            timeout = elapsed >= LONG_MS ? 0 : (int)(LONG_MS - elapsed);
        }
        int r = poll(&p, 1, timeout);
        if (r < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (r == 0 && down >= 0 && !long_fired) {
            long_fired = 1;
            spawn(long_cmd, NULL);
            continue;
        }
        if (r > 0 && (p.revents & POLLIN)) {
            struct input_event e;
            if (read(fd, &e, sizeof(e)) != (ssize_t)sizeof(e))
                continue;
            if (e.type == EV_KEY && e.code == KEY_POWER) {
                if (e.value == 1 && down < 0) {
                    was_on = panel_on();
                    down = now_ms();
                    long_fired = 0;
                } else if (e.value == 0 && down >= 0) {
                    if (!long_fired)
                        spawn(short_cmd, was_on ? "on" : "off");
                    down = -1;
                }
            }
        }
    }
    close(fd);
    return 0;
}
