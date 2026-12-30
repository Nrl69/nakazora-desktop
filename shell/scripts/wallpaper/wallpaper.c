/* The Island's wallpaper: shows a ready-made picture on each screen and then sleeps.
 *
 * Full-screen Qt windows cost tens of MB of memory and over 100 MB of video memory for a still
 * picture. Here the picture is handed to Hyprland once (shared memory, freed again as soon as it has read it).
 * services/Desktop.qml starts this and talks to it over stdin/stdout, one line each, fields split by tabs:
 *   in   show <output> <width> <height> <file>   file = width*height*4 bytes, BGRX (made by raw.sh)
 *        clicks 1|0                              report clicks on the bare desktop (while a panel is open)
 *        catch <id> <output> <layer> <free>      report clicks anywhere on this screen, except on the areas in
 *                                                <free> ("x,y,w,h;x,y,w,h"); layer = 0 background ... 3 overlay
 *        catch <id>                              no longer
 *   out  shown <output> <file> | failed <output> <file> | click | caught <id>
 * It ends when stdin closes, so it never outlives the shell.
 *
 * build: scripts/wallpaper/build.sh
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sendfile.h>
#include <sys/stat.h>
#include <unistd.h>
#include <wayland-client.h>
#include "cursor-shape.h"
#include "viewporter.h"
#include "wlr-layer-shell.h"

#define MAX 16
#define MAXSIDE 16384

static struct wl_compositor *comp;
static struct wl_shm *shm;
static struct wl_seat *seat;
static struct wl_pointer *pointer;
static struct zwlr_layer_shell_v1 *shell;
static struct wp_viewporter *porter;
static struct wp_cursor_shape_manager_v1 *shapes;
static struct wp_cursor_shape_device_v1 *shape;
static int clicks;

struct out {
    struct wl_output *o;
    uint32_t id;
    char name[64];
    struct wl_surface *s;             /* its wallpaper, and the size of that on the screen */
    struct zwlr_layer_surface_v1 *l;
    struct wp_viewport *v;
    int w, h;
};
static struct out outs[MAX];
static struct want { char name[64], file[4096]; int w, h; } wants[MAX];   /* kept for screens that come back */

/* A see-through surface over a whole screen that catches the clicks. Its picture is a single dot, stretched to the
 * screen's size, so it takes no video memory. */
struct catcher {
    char id[96], output[64], free[1024];
    int layer;
    struct wl_surface *s;
    struct zwlr_layer_surface_v1 *l;
    struct wp_viewport *v;
};
static struct catcher catchers[MAX];
static struct wl_surface *under;      /* the surface the pointer is on */

static struct want *want_for(const char *name) {
    for (int i = 0; i < MAX; i++) if (*name && !strcmp(wants[i].name, name)) return &wants[i];
    return NULL;
}
static void say(const char *what, const struct want *w) { printf("%s\t%s\t%s\n", what, w->name, w->file); fflush(stdout); }

static void buf_release(void *d, struct wl_buffer *b) { (void)d; wl_buffer_destroy(b); }
static const struct wl_buffer_listener buf_l = { buf_release };

/* a buffer whose memory can't shrink or change under the compositor (reading a cut-off file would crash it) */
static struct wl_buffer *make_buffer(int w, int h, const char *file) {
    off_t size = (off_t)w * h * 4, done = 0;
    int in = open(file, O_RDONLY | O_CLOEXEC), fd = memfd_create("island-wallpaper", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    struct stat st;
    struct wl_buffer *b = NULL;
    if (in < 0 || fd < 0 || fstat(in, &st) < 0 || st.st_size != size || ftruncate(fd, size) < 0) goto end;
    while (done < size) {
        ssize_t n = sendfile(fd, in, NULL, size - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) goto end;
        done += n;
    }
    fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL);
    struct wl_shm_pool *p = wl_shm_create_pool(shm, fd, size);
    b = wl_shm_pool_create_buffer(p, 0, w, h, w * 4, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(p);
    wl_buffer_add_listener(b, &buf_l, NULL);
end:
    if (in >= 0) close(in);
    if (fd >= 0) close(fd);
    return b;
}

static void frame_done(void *d, struct wl_callback *cb, uint32_t t) { (void)t; wl_callback_destroy(cb); say("shown", d); free(d); }
static const struct wl_callback_listener frame_l = { frame_done };

static void draw(struct out *o) {
    struct want *w = want_for(o->name);
    if (!w || !o->w) return;
    struct wl_buffer *b = make_buffer(w->w, w->h, w->file);
    struct want *copy = b ? malloc(sizeof *copy) : NULL;
    if (!copy) { if (b) wl_buffer_destroy(b); say("failed", w); return; }
    *copy = *w;
    wp_viewport_set_destination(o->v, o->w, o->h);
    wl_surface_attach(o->s, b, 0, 0);
    wl_surface_damage_buffer(o->s, 0, 0, w->w, w->h);
    wl_callback_add_listener(wl_surface_frame(o->s), &frame_l, copy);
    wl_surface_commit(o->s);
}

static void drop(struct out *o) {
    if (o->v) wp_viewport_destroy(o->v);
    if (o->l) zwlr_layer_surface_v1_destroy(o->l);
    if (o->s) wl_surface_destroy(o->s);
    o->v = NULL; o->l = NULL; o->s = NULL; o->w = o->h = 0;
}
static void configure(void *d, struct zwlr_layer_surface_v1 *l, uint32_t serial, uint32_t w, uint32_t h) {
    struct out *o = d;
    int first = !o->w, changed = o->w != (int)w || o->h != (int)h;
    zwlr_layer_surface_v1_ack_configure(l, serial);
    if (!w || !h) return;
    o->w = w; o->h = h;
    if (first) draw(o);
    else if (changed) { wp_viewport_set_destination(o->v, w, h); wl_surface_commit(o->s); }
}
static void closed(void *d, struct zwlr_layer_surface_v1 *l) { (void)l; drop(d); }
static const struct zwlr_layer_surface_v1_listener layer_l = { configure, closed };

/* mouse input only while clicks are wanted: otherwise moving the mouse over the desktop would wake this up */
static void input(struct out *o) {
    struct wl_region *none = clicks ? NULL : wl_compositor_create_region(comp);
    wl_surface_set_input_region(o->s, none);
    if (none) wl_region_destroy(none);
}
static void sync_out(struct out *o) {
    if (!o->o || o->s || !want_for(o->name)) return;
    o->s = wl_compositor_create_surface(comp);
    o->v = wp_viewporter_get_viewport(porter, o->s);
    o->l = zwlr_layer_shell_v1_get_layer_surface(shell, o->s, o->o, 0, "island-wallpaper");   /* 0 = background */
    zwlr_layer_surface_v1_set_anchor(o->l, 15);          /* all four edges */
    zwlr_layer_surface_v1_set_exclusive_zone(o->l, -1);  /* under the bar too */
    zwlr_layer_surface_v1_add_listener(o->l, &layer_l, o);
    input(o);
    wl_surface_commit(o->s);
}

static struct wl_buffer *clear_dot(void) {
    static struct wl_buffer *dot;
    int fd;
    if (dot || (fd = memfd_create("island-dot", MFD_CLOEXEC)) < 0) return dot;
    if (ftruncate(fd, 4) == 0) {      /* four zero bytes: one see-through dot */
        struct wl_shm_pool *p = wl_shm_create_pool(shm, fd, 4);
        dot = wl_shm_pool_create_buffer(p, 0, 1, 1, 4, WL_SHM_FORMAT_ARGB8888);
        wl_shm_pool_destroy(p);
    }
    close(fd);
    return dot;
}
static void leave_free(struct catcher *c) {
    struct wl_region *r = wl_compositor_create_region(comp);
    int x, y, w, h, n;
    wl_region_add(r, 0, 0, MAXSIDE, MAXSIDE);
    for (const char *p = c->free; sscanf(p, "%d,%d,%d,%d%n", &x, &y, &w, &h, &n) == 4; p += *p == ';') {
        wl_region_subtract(r, x, y, w, h);
        p += n;
    }
    wl_surface_set_input_region(c->s, r);
    wl_region_destroy(r);
}
static void uncatch(struct catcher *c) {
    if (c->s && c->s == under) under = NULL;
    if (c->v) wp_viewport_destroy(c->v);
    if (c->l) zwlr_layer_surface_v1_destroy(c->l);
    if (c->s) wl_surface_destroy(c->s);
    memset(c, 0, sizeof *c);
}
static void c_configure(void *d, struct zwlr_layer_surface_v1 *l, uint32_t serial, uint32_t w, uint32_t h) {
    struct catcher *c = d;
    zwlr_layer_surface_v1_ack_configure(l, serial);
    if (!w || !h || !clear_dot()) return;
    wp_viewport_set_destination(c->v, w, h);
    wl_surface_attach(c->s, clear_dot(), 0, 0);
    wl_surface_damage_buffer(c->s, 0, 0, 1, 1);
    wl_surface_commit(c->s);
}
static void c_closed(void *d, struct zwlr_layer_surface_v1 *l) { (void)l; uncatch(d); }
static const struct zwlr_layer_surface_v1_listener catcher_l = { c_configure, c_closed };

static void catch(const char *id, const char *output, int layer, const char *free) {
    struct catcher *c = NULL, *empty = NULL;
    struct out *o = NULL;
    for (int k = 0; k < MAX; k++) {
        if (catchers[k].s && !strcmp(catchers[k].id, id)) c = &catchers[k];
        else if (!catchers[k].s && !empty) empty = &catchers[k];
        if (output && outs[k].o && !strcmp(outs[k].name, output)) o = &outs[k];
    }
    if (c && (!o || c->layer != layer || strcmp(c->output, output))) { uncatch(c); empty = c; c = NULL; }
    if (!o) return;
    if (c) {      /* only the free areas are new */
        snprintf(c->free, sizeof c->free, "%s", free);
        leave_free(c);
        wl_surface_commit(c->s);
        return;
    }
    if (!(c = empty) || strlen(id) >= sizeof c->id || layer < 0 || layer > 3) { fprintf(stderr, "wallpaper: bad catch command\n"); return; }
    strcpy(c->id, id); strcpy(c->output, output); snprintf(c->free, sizeof c->free, "%s", free);
    c->layer = layer;
    c->s = wl_compositor_create_surface(comp);
    c->v = wp_viewporter_get_viewport(porter, c->s);
    c->l = zwlr_layer_shell_v1_get_layer_surface(shell, c->s, o->o, layer, "island-catcher");
    zwlr_layer_surface_v1_set_anchor(c->l, 15);
    zwlr_layer_surface_v1_set_exclusive_zone(c->l, -1);
    zwlr_layer_surface_v1_add_listener(c->l, &catcher_l, c);
    leave_free(c);
    wl_surface_commit(c->s);
}

static void o_geo(void *d, struct wl_output *o, int32_t x, int32_t y, int32_t w, int32_t h, int32_t s, const char *a, const char *b, int32_t t) { (void)d; (void)o; (void)x; (void)y; (void)w; (void)h; (void)s; (void)a; (void)b; (void)t; }
static void o_mode(void *d, struct wl_output *o, uint32_t f, int32_t w, int32_t h, int32_t r) { (void)d; (void)o; (void)f; (void)w; (void)h; (void)r; }
static void o_done(void *d, struct wl_output *o) { (void)o; sync_out(d); }
static void o_scale(void *d, struct wl_output *o, int32_t s) { (void)d; (void)o; (void)s; }
static void o_name(void *d, struct wl_output *o, const char *n) { (void)o; snprintf(((struct out *)d)->name, 64, "%s", n); }
static void o_desc(void *d, struct wl_output *o, const char *n) { (void)d; (void)o; (void)n; }
static const struct wl_output_listener out_l = { o_geo, o_mode, o_done, o_scale, o_name, o_desc };

static void p_enter(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y) {
    (void)d; (void)p; (void)x; (void)y;
    under = s;
    if (shape) wp_cursor_shape_device_v1_set_shape(shape, serial, WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT);
}
static void p_leave(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s) { (void)d; (void)p; (void)serial; (void)s; under = NULL; }
static void p_motion(void *d, struct wl_pointer *p, uint32_t t, wl_fixed_t x, wl_fixed_t y) { (void)d; (void)p; (void)t; (void)x; (void)y; }
static void p_button(void *d, struct wl_pointer *p, uint32_t serial, uint32_t t, uint32_t b, uint32_t st) {
    (void)d; (void)p; (void)serial; (void)t; (void)b;
    if (st != WL_POINTER_BUTTON_STATE_PRESSED) return;
    for (int k = 0; k < MAX; k++) if (under && catchers[k].s == under) { printf("caught\t%s\n", catchers[k].id); fflush(stdout); return; }
    puts("click"); fflush(stdout);
}
static void p_axis(void *d, struct wl_pointer *p, uint32_t t, uint32_t a, wl_fixed_t v) { (void)d; (void)p; (void)t; (void)a; (void)v; }
static const struct wl_pointer_listener ptr_l = { .enter = p_enter, .leave = p_leave, .motion = p_motion, .button = p_button, .axis = p_axis };
static void s_caps(void *d, struct wl_seat *s, uint32_t caps) {
    (void)d;
    int has = caps & WL_SEAT_CAPABILITY_POINTER;
    if (has && !pointer) {
        pointer = wl_seat_get_pointer(s);
        wl_pointer_add_listener(pointer, &ptr_l, NULL);
        if (shapes) shape = wp_cursor_shape_manager_v1_get_pointer(shapes, pointer);
    } else if (!has && pointer) {
        if (shape) wp_cursor_shape_device_v1_destroy(shape);
        wl_pointer_destroy(pointer);
        shape = NULL; pointer = NULL;
    }
}
static const struct wl_seat_listener seat_l = { .capabilities = s_caps };

static void added(void *d, struct wl_registry *r, uint32_t id, const char *i, uint32_t v) {
    (void)d;
    if (!strcmp(i, wl_compositor_interface.name)) comp = wl_registry_bind(r, id, &wl_compositor_interface, 4);
    else if (!strcmp(i, wl_shm_interface.name)) shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
    else if (!strcmp(i, wl_seat_interface.name) && !seat) seat = wl_registry_bind(r, id, &wl_seat_interface, 1);
    else if (!strcmp(i, zwlr_layer_shell_v1_interface.name)) shell = wl_registry_bind(r, id, &zwlr_layer_shell_v1_interface, 1);
    else if (!strcmp(i, wp_viewporter_interface.name)) porter = wl_registry_bind(r, id, &wp_viewporter_interface, 1);
    else if (!strcmp(i, wp_cursor_shape_manager_v1_interface.name)) shapes = wl_registry_bind(r, id, &wp_cursor_shape_manager_v1_interface, 1);
    else if (!strcmp(i, wl_output_interface.name) && v >= 4)
        for (int k = 0; k < MAX; k++) if (!outs[k].o) {
            outs[k].id = id;
            outs[k].o = wl_registry_bind(r, id, &wl_output_interface, 4);
            wl_output_add_listener(outs[k].o, &out_l, &outs[k]);
            break;
        }
}
static void removed(void *d, struct wl_registry *r, uint32_t id) {
    (void)d; (void)r;
    for (int k = 0; k < MAX; k++) if (outs[k].o && outs[k].id == id) {
        drop(&outs[k]);
        for (int j = 0; j < MAX; j++) if (catchers[j].s && !strcmp(catchers[j].output, outs[k].name)) uncatch(&catchers[j]);
        wl_output_release(outs[k].o);
        memset(&outs[k], 0, sizeof outs[k]);
    }
}
static const struct wl_registry_listener reg_l = { added, removed };

static void command(char *line) {
    char *f[5] = { 0 };
    int n = 0;
    for (char *p = line; p && n < 5; n++) { f[n] = p; if (n < 4 && (p = strchr(p, '\t'))) *p++ = 0; else p = NULL; }
    if (n == 2 && !strcmp(f[0], "clicks")) {
        clicks = atoi(f[1]) != 0;
        for (int k = 0; k < MAX; k++) if (outs[k].s) { input(&outs[k]); wl_surface_commit(outs[k].s); }
    } else if (!strcmp(f[0], "catch") && (n == 2 || n == 5)) {
        catch(f[1], f[2], n == 5 ? atoi(f[3]) : 0, n == 5 ? f[4] : "");
    } else if (n == 5 && !strcmp(f[0], "show")) {
        int w = atoi(f[2]), h = atoi(f[3]);
        struct want *t = want_for(f[1]);
        for (int i = 0; !t && i < MAX; i++) if (!*wants[i].name) t = &wants[i];
        if (!t || !*f[1] || w < 1 || h < 1 || w > MAXSIDE || h > MAXSIDE || strlen(f[1]) >= sizeof t->name || strlen(f[4]) >= sizeof t->file) {
            fprintf(stderr, "wallpaper: bad show command\n");
            return;
        }
        strcpy(t->name, f[1]); strcpy(t->file, f[4]); t->w = w; t->h = h;
        for (int k = 0; k < MAX; k++) if (outs[k].o && !strcmp(outs[k].name, f[1])) { if (outs[k].s) draw(&outs[k]); else sync_out(&outs[k]); }
    } else fprintf(stderr, "wallpaper: unknown command\n");
}

int main(void) {
    struct wl_display *dp = wl_display_connect(NULL);
    if (!dp) { fprintf(stderr, "wallpaper: no Wayland display\n"); return 1; }
    wl_registry_add_listener(wl_display_get_registry(dp), &reg_l, NULL);
    wl_display_roundtrip(dp);
    if (!comp || !shm || !shell || !porter) { fprintf(stderr, "wallpaper: the compositor lacks layer-shell, shm or viewporter\n"); return 1; }
    if (seat) wl_seat_add_listener(seat, &seat_l, NULL);
    wl_display_roundtrip(dp);

    static char buf[16384];
    size_t have = 0;
    struct pollfd p[2] = { { wl_display_get_fd(dp), POLLIN, 0 }, { STDIN_FILENO, POLLIN, 0 } };
    for (;;) {
        while (wl_display_prepare_read(dp)) if (wl_display_dispatch_pending(dp) < 0) return 1;
        p[0].events = POLLIN | (wl_display_flush(dp) < 0 && errno == EAGAIN ? POLLOUT : 0);
        if (poll(p, 2, -1) < 0) { wl_display_cancel_read(dp); if (errno == EINTR) continue; return 1; }
        if (p[0].revents & POLLIN) wl_display_read_events(dp); else wl_display_cancel_read(dp);
        if (wl_display_dispatch_pending(dp) < 0 || p[0].revents & (POLLERR | POLLHUP)) return 1;
        if (p[1].revents) {
            ssize_t n = read(STDIN_FILENO, buf + have, sizeof buf - have);
            if (n <= 0) return 0;   /* the shell is gone */
            have += n;
            char *s = buf, *e;
            while ((e = memchr(s, '\n', have - (s - buf)))) { *e = 0; command(s); s = e + 1; }
            have -= s - buf;
            memmove(buf, s, have);
            if (have == sizeof buf) have = 0;   /* a line this long is not ours */
        }
    }
}
