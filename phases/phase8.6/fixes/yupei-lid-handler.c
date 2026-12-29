// yupei-lid-handler: watch the xiaomi-hall input device and blank/unblank the
// panel when the magnetic lid switch changes state.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <unistd.h>

static int find_hall(void)
{
    char path[64], name[128];
    for (int i = 0; i < 64; i++) {
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0)
            continue;
        memset(name, 0, sizeof(name));
        if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) >= 0 &&
            strcmp(name, "xiaomi-hall") == 0)
            return fd;
        close(fd);
    }
    return -1;
}

static void run_action(const char *action)
{
    pid_t pid = fork();
    if (pid == 0) {
        execl("/usr/local/sbin/yupei-lid-screen", "yupei-lid-screen",
              action, (char *)NULL);
        _exit(127);
    }
    if (pid > 0) {
        int st;
        while (waitpid(pid, &st, 0) < 0 && errno == EINTR)
            ;
    }
}

int main(void)
{
    int fd = -1;
    while (fd < 0) {
        fd = find_hall();
        if (fd < 0)
            usleep(500000);
    }

    unsigned long sw = 0;
    if (ioctl(fd, EVIOCGSW(sizeof(sw)), &sw) >= 0) {
        fprintf(stderr, "yupei-lid: initial SW_LID=%d SW_TABLET_MODE=%d\n",
                (int)((sw >> SW_LID) & 1UL),
                (int)((sw >> SW_TABLET_MODE) & 1UL));
        if ((sw >> SW_LID) & 1UL)
            run_action("off");
    }

    struct input_event ev;
    for (;;) {
        ssize_t n = read(fd, &ev, sizeof(ev));
        if (n != (ssize_t)sizeof(ev)) {
            if (n < 0 && errno == EINTR)
                continue;
            usleep(200000);
            continue;
        }
        if (ev.type == EV_SW && ev.code == SW_LID) {
            fprintf(stderr, "yupei-lid: SW_LID=%d -> screen %s\n",
                    ev.value, ev.value ? "off" : "on");
            run_action(ev.value ? "off" : "on");
        }
    }
}
