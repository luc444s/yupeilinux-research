/* Auto-reboot watchdog: if userspace does not start recovery within N seconds
 * after switch_root, reboot back to the normal boot slot (Android). */
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/reboot.h>
#include <linux/reboot.h>
int main(int argc, char **argv) {
    int secs = argc > 1 ? atoi(argv[1]) : 120;
    if (secs < 10) secs = 10;
    sleep(secs);
    sync();
    reboot(LINUX_REBOOT_CMD_RESTART);
    return 0;
}
