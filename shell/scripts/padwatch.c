/* Game controller activity for the Island's idle timers (Hyprland doesn't count controllers as input).
 *
 * Reads the Linux joystick devices (/dev/input/js*, readable by the logged-in user, no root) and prints
 * "active" when a button is pressed or a stick/trigger really moves, at most once every THROTTLE seconds,
 * so the shell gets a handful of lines while you play and none while the controller lies still.
 * Controllers plugged in later are picked up (looked for every RESCAN seconds). Only reads devices.
 * A small C program instead of Python: ~2 MB of memory instead of ~12 MB.
 *
 * build: cc -O2 -s -o padwatch padwatch.c
 * usage: padwatch [device glob]   (default /dev/input/js*; another glob is for testing)
 */
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/joystick.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define THROTTLE 10.0   /* seconds between "active" lines while in use */
#define RESCAN 5.0      /* seconds between looks for new controllers */
#define AXIS_MOVE 4000  /* of 32767: smaller axis changes are drift / noise, not someone using the stick */
#define MAXDEV 16
#define MAXAXES 64

struct dev {
    int fd;                     /* -1 = free slot */
    char path[256];
    short axis[MAXAXES];        /* value each axis was last counted at */
    unsigned char seen[MAXAXES];
};
static struct dev devs[MAXDEV];

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static void drop(struct dev *d) {
    close(d->fd);
    d->fd = -1;
}

static void rescan(const char *pattern) {
    glob_t g;
    if (glob(pattern, 0, NULL, &g) != 0)
        return;
    for (size_t i = 0; i < g.gl_pathc; i++) {
        const char *p = g.gl_pathv[i];
        int known = 0, slot = -1;
        for (int j = 0; j < MAXDEV; j++) {
            if (devs[j].fd >= 0 && strcmp(devs[j].path, p) == 0)
                known = 1;
            else if (devs[j].fd < 0 && slot < 0)
                slot = j;
        }
        if (known || slot < 0 || strlen(p) >= sizeof devs[slot].path)
            continue;
        int fd = open(p, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0)
            continue;
        memset(&devs[slot], 0, sizeof devs[slot]);
        devs[slot].fd = fd;
        strcpy(devs[slot].path, p);
    }
    globfree(&g);
}

/* 1 when these events are someone using the controller */
static int handle(struct dev *d, const struct js_event *e, size_t n) {
    int used = 0;
    for (size_t i = 0; i < n; i++) {
        int init = e[i].type & JS_EVENT_INIT;      /* the state reported on open: not activity */
        int type = e[i].type & ~JS_EVENT_INIT;
        if (type == JS_EVENT_BUTTON) {
            if (e[i].value && !init)
                used = 1;
        } else if (type == JS_EVENT_AXIS && e[i].number < MAXAXES) {
            int a = e[i].number;
            if (init || !d->seen[a]) {
                d->axis[a] = e[i].value;
                d->seen[a] = 1;
            } else if (abs(e[i].value - d->axis[a]) >= AXIS_MOVE) {
                d->axis[a] = e[i].value;
                used = 1;
            }
        }
    }
    return used;
}

int main(int argc, char **argv) {
    const char *pattern = argc > 1 ? argv[1] : "/dev/input/js*";
    double last_out = -THROTTLE, next_scan = 0;
    for (int i = 0; i < MAXDEV; i++)
        devs[i].fd = -1;
    /* run from the shell, stdout is a pipe: when the shell is gone its write end turns "readable" (an
       error), so we exit then instead of only at the next controller use */
    struct stat st;
    int watch_out = fstat(STDOUT_FILENO, &st) == 0 && S_ISFIFO(st.st_mode);

    for (;;) {
        if (now() >= next_scan) {
            rescan(pattern);
            next_scan = now() + RESCAN;
        }
        fd_set rd;
        FD_ZERO(&rd);
        int maxfd = -1;
        if (watch_out) {
            FD_SET(STDOUT_FILENO, &rd);
            maxfd = STDOUT_FILENO;
        }
        for (int i = 0; i < MAXDEV; i++)
            if (devs[i].fd >= 0) {
                FD_SET(devs[i].fd, &rd);
                if (devs[i].fd > maxfd)
                    maxfd = devs[i].fd;
            }
        struct timeval tv = { (time_t)RESCAN, 0 };
        if (select(maxfd + 1, &rd, NULL, NULL, &tv) < 0) {
            if (errno == EINTR)
                continue;
            return 1;
        }
        if (watch_out && FD_ISSET(STDOUT_FILENO, &rd))
            return 0;                    /* the shell is gone */
        for (int i = 0; i < MAXDEV; i++) {
            if (devs[i].fd < 0 || !FD_ISSET(devs[i].fd, &rd))
                continue;
            struct js_event ev[64];
            ssize_t r = read(devs[i].fd, ev, sizeof ev);
            if (r < 0) {
                if (errno != EAGAIN && errno != EINTR)
                    drop(&devs[i]);      /* unplugged */
                continue;
            }
            if (r == 0) {
                drop(&devs[i]);
                continue;
            }
            if (handle(&devs[i], ev, (size_t)r / sizeof ev[0]) && now() - last_out >= THROTTLE) {
                last_out = now();
                if (fputs("active\n", stdout) == EOF || fflush(stdout) == EOF)
                    return 0;            /* the shell is gone */
            }
        }
    }
}
