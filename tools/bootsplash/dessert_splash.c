/* dessert-splash: the full-screen "Installing update" screen of stage0, when Toolbox > Settings > Boot options > Display >
 * "Legacy boot screen" is off (LEGACY_BOOT_SCREEN=0 in dessert.cfg). usb/sysupdate.sh starts it while it installs, undoes or
 * refuses an update and tells it what to show through a small status file; it draws on the framebuffer simpledrm gives stage0
 * (/dev/fb0) and puts the console in graphics mode meanwhile. Look: docs/bootscreen-preview.html (the owner's Gemini design in
 * the Dessert dark palette). Built static by tools/build_splash.sh into usb/installer/bin/dessert-splash; tested by
 * tools/test_splash.sh.
 *
 *   dessert-splash version                                  the sha256 of the sources it was built from
 *   dessert-splash run STATUS                               draw until SIGTERM/SIGINT (SPLASH_FB, SPLASH_TTY override the devices)
 *   dessert-splash render STATUS OUT.ppm WIDTH HEIGHT SECS  one frame, SECS after start, as a PPM (tests and previews)
 *
 * STATUS: key=value lines, rewritten whole (written to STATUS.part and renamed), read again when it changes:
 *   mode=progress|done|error   title=  text=  footer=  from=N  to=N   (percent: the bar creeps from `from` towards `to`, never
 *   past it, while a step runs; from=to=N is an exact value). done fills the bar, then shows a check and title/text; error
 *   shows a mark and title/text at once. Anything it cannot use is ignored: a broken status file never stops an update. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "assets.h"

#ifndef DESSERT_SRC_SHA
#define DESSERT_SRC_SHA "unknown"
#endif

enum { F_TITLE, F_BODY, F_STATUS, F_SMALL };
typedef struct { float r, g, b; } rgb;
static const rgb C_BG = {18, 22, 20}, C_INK = {230, 236, 233}, C_MUT = {159, 176, 170}, C_ACC = {163, 208, 190},
                 C_ACC2 = {191, 236, 217}, C_CHERRY = {232, 131, 138}, C_PALE = {220, 239, 229}, C_WHITE = {255, 255, 255};

/* ------------------------------------------------------------------------------------------------ canvas */
static int W, H;
static uint32_t *bg, *cv;        /* background (drawn once) and the frame being drawn, 0x00RRGGBB */
static float GA = 1;             /* global alpha: the view being faded */
static const scale_t *SC;
static float S;

static inline float clampf(float v, float a, float b) { return v < a ? a : v > b ? b : v; }
static inline rgb mix(rgb a, rgb b, float t) { return (rgb){a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t}; }

static inline void put(int x, int y, rgb c, float a) {
    if ((unsigned)x >= (unsigned)W || (unsigned)y >= (unsigned)H) return;
    a *= GA;
    if (a <= 0.002f) return;
    if (a > 1) a = 1;
    uint32_t *p = &cv[y * W + x], d = *p;
    float dr = d >> 16 & 255, dg = d >> 8 & 255, db = d & 255;
    int r = (int)(dr + (c.r - dr) * a + .5f), g = (int)(dg + (c.g - dg) * a + .5f), b = (int)(db + (c.b - db) * a + .5f);
    *p = (uint32_t)(r << 16 | g << 8 | b);
}

static void draw_img(const img_t *im, int x0, int y0, float alpha) {
    for (int y = 0; y < im->h; y++)
        for (int x = 0; x < im->w; x++) {
            uint32_t s = img_pool[im->off + (unsigned)(y * im->w + x)];
            float sa = (s >> 24) / 255.f;
            if (sa <= 0) continue;
            /* premultiplied: un-premultiply and blend */
            rgb c = {(s >> 16 & 255) / sa, (s >> 8 & 255) / sa, (s & 255) / sa};
            put(x0 + x, y0 + y, c, sa * alpha);
        }
}

static float text_w(int f, const char *t, float track) {
    const font_t *fo = &SC->font[f];
    float w = 0;
    int n = 0;
    for (; *t; t++, n++) {
        unsigned ch = (unsigned char)*t;
        if (ch < 32 || ch > 126) ch = '?';
        w += fo->g[ch - 32].adv64 / 64.f;
    }
    return n ? w + track * (n - 1) : 0;
}

static void draw_text(int f, const char *t, float x, int base, rgb c, float alpha, float track) {
    const font_t *fo = &SC->font[f];
    for (; *t; t++) {
        unsigned ch = (unsigned char)*t;
        if (ch < 32 || ch > 126) ch = '?';
        const glyph_t *g = &fo->g[ch - 32];
        int gx = (int)lroundf(x) + g->left, gy = base + g->top;
        for (int y = 0; y < g->h; y++)
            for (int i = 0; i < g->w; i++) {
                unsigned char cov = glyph_pool[g->off + (unsigned)(y * g->w + i)];
                if (cov) put(gx + i, gy + y, c, alpha * cov / 255.f);
            }
        x += g->adv64 / 64.f + track;
    }
}

/* text cut to fit `maxw` with "..." */
static void fit(char *out, size_t n, int f, const char *t, float maxw) {
    if (out != t) snprintf(out, n, "%s", t);
    if (text_w(f, out, 0) <= maxw) return;
    size_t l = strlen(out);
    if (n < 4) return;
    if (l > n - 4) l = n - 4;
    while (l > 0) {
        l--;
        while (l > 0 && out[l - 1] == ' ') l--;
        memcpy(out + l, "...", 4);
        if (text_w(f, out, 0) <= maxw) return;
    }
}

/* soft round glow */
static void glow(float cx, float cy, float sigma, rgb c, float a) {
    int r = (int)(sigma * 3);
    for (int y = (int)cy - r; y <= (int)cy + r; y++)
        for (int x = (int)cx - r; x <= (int)cx + r; x++) {
            float dx = x + .5f - cx, dy = y + .5f - cy;
            put(x, y, c, a * expf(-(dx * dx + dy * dy) / (2 * sigma * sigma)));
        }
}

/* distance from a pixel centre to a horizontal capsule (x0..x1, centre cy, radius r), minus r */
static inline float capsule_d(float px, float py, float x0, float x1, float cy, float r) {
    float ax = x0 + r, bx = x1 - r;
    if (bx < ax) ax = bx = (x0 + x1) / 2;
    float qx = px < ax ? ax : px > bx ? bx : px;
    float dx = px - qx, dy = py - cy;
    return sqrtf(dx * dx + dy * dy) - r;
}

/* ------------------------------------------------------------------------------------------------ background */
static void make_bg(void) {
    static const float bayer[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};
    float g1x = W / 2.f, g1y = 60 * S, g1s = 300 * S;
    float g2x = W * .82f - 260 * S, g2y = H + 20 * S, g2s = 250 * S;
    float vx = W / 2.f, vy = H / 2.f, vmax = sqrtf(vx * vx + vy * vy);
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            float d1 = ((x - g1x) * (x - g1x) + (y - g1y) * (y - g1y)) / (g1s * g1s);
            float d2 = ((x - g2x) * (x - g2x) + (y - g2y) * (y - g2y)) / (g2s * g2s);
            float a1 = .30f * expf(-d1), a2 = .20f * expf(-d2);
            rgb c = mix(C_BG, C_ACC, a1);
            c = mix(c, C_CHERRY, a2);
            float v = sqrtf((x - vx) * (x - vx) + (y - vy) * (y - vy)) / vmax;
            float t = clampf((v - .3f) / .7f, 0, 1);
            float k = 1 - .55f * t * t * (3 - 2 * t);
            float dth = bayer[y & 3][x & 3] / 16.f;
            int r = (int)clampf(c.r * k + dth, 0, 255), g = (int)clampf(c.g * k + dth, 0, 255), b = (int)clampf(c.b * k + dth, 0, 255);
            bg[y * W + x] = (uint32_t)(r << 16 | g << 8 | b);
        }
}

/* ------------------------------------------------------------------------------------------------ state */
typedef struct {
    char mode[16], title[160], text[400], footer[120];
    float from, to;
} status_t;
static status_t st;
static float t_status;           /* time the status was read */
static float disp;               /* the bar as drawn, 0..100 */
static float t_done = -1;        /* time the done/error view started fading in */
static char shown_text[400], old_text[400];
static float t_text = -10;       /* time the status line last changed */

static void parse_status(const char *path, float now) {
    FILE *f = fopen(path, "r");
    if (!f) return;
    status_t n = {"progress", "Installing update", "", "", 0, 0};
    char line[600];
    while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\r\n")] = 0;
        char *v = strchr(line, '=');
        if (!v) continue;
        *v++ = 0;
        if (!strcmp(line, "mode")) snprintf(n.mode, sizeof n.mode, "%s", v);
        else if (!strcmp(line, "title")) snprintf(n.title, sizeof n.title, "%s", v);
        else if (!strcmp(line, "text")) snprintf(n.text, sizeof n.text, "%s", v);
        else if (!strcmp(line, "footer")) snprintf(n.footer, sizeof n.footer, "%s", v);
        else if (!strcmp(line, "from")) n.from = clampf(strtof(v, 0), 0, 100);
        else if (!strcmp(line, "to")) n.to = clampf(strtof(v, 0), 0, 100);
    }
    fclose(f);
    if (n.to < n.from) n.to = n.from;
    int was_final = !strcmp(st.mode, "done") || !strcmp(st.mode, "error");
    int final = !strcmp(n.mode, "done") || !strcmp(n.mode, "error");
    if (!final && was_final) t_done = -1;   /* a new step after a result: back to the progress view */
    if (strcmp(n.text, shown_text) && !final) {
        snprintf(old_text, sizeof old_text, "%s", shown_text);
        snprintf(shown_text, sizeof shown_text, "%s", n.text);
        t_text = now;
    }
    if (!strcmp(n.mode, "error") && t_done < 0) t_done = now;
    st = n;
    t_status = now;
}

static void step(float now, float dt) {
    float target;
    if (!strcmp(st.mode, "done")) target = 100;
    else if (!strcmp(st.mode, "error")) target = disp;
    else {
        float tau = 15;   /* seconds: a step reaches 98 % of its span after a minute */
        target = st.from + (st.to - st.from) * (1 - expf(-(now - t_status) / tau));
    }
    if (target < disp && strcmp(st.mode, "progress")) target = disp;
    disp += (target - disp) * clampf(dt * 5, 0, 1);
    if (fabsf(target - disp) < .05f) disp = target;
    if (!strcmp(st.mode, "done") && disp >= 99.5f && t_done < 0) t_done = now + .45f;
}

/* ------------------------------------------------------------------------------------------------ views */
static int L(float v) { return (int)lroundf(v * S); }

static void spinner(float cx, float cy, float now) {
    float R = 7 * S - .75f * S, hw = .75f * S;
    float ang = fmodf(now / 1.4f, 1) * 2 * (float)M_PI;
    int r = (int)(R + hw + 2);
    for (int y = (int)cy - r; y <= (int)cy + r; y++)
        for (int x = (int)cx - r; x <= (int)cx + r; x++) {
            float dx = x + .5f - cx, dy = y + .5f - cy, d = sqrtf(dx * dx + dy * dy);
            float cov = clampf(hw + .5f - fabsf(d - R), 0, 1);
            if (cov <= 0) continue;
            float a = atan2f(dx, -dy) - ang;   /* 0 = straight up, then turned */
            a = fmodf(a + 3 * (float)M_PI, 2 * (float)M_PI) - (float)M_PI;
            float strong = clampf((.785f - fabsf(a)) / .2f + .5f, 0, 1);
            put(x, y, C_ACC, cov * (.25f + .75f * strong));
        }
}

static void bar(float x0, float y0, float w, float h, float pct, float now) {
    float r = h / 2, cy = y0 + h / 2;
    float fw = w * pct / 100;
    float sig = 8 * S;
    if (fw > .5f) {   /* glow around the fill */
        int pad = (int)(sig * 3);
        for (int y = (int)(y0 - pad); y <= (int)(y0 + h + pad); y++)
            for (int x = (int)(x0 - pad); x <= (int)(x0 + fw + pad); x++) {
                float d = capsule_d(x + .5f, y + .5f, x0, x0 + fw, cy, r);
                if (d > 0) put(x, y, C_ACC, .45f * expf(-d * d / (2 * sig * sig)));
            }
    }
    float bw = .45f * fw, p = fmodf(now, 2.2f) / 2.2f;
    p = p < .5f ? 2 * p * p : 1 - 2 * (1 - p) * (1 - p);   /* ease-in-out */
    float bx = x0 + bw * (-1 + 3.5f * p);
    for (int y = (int)y0 - 1; y <= (int)(y0 + h) + 1; y++)
        for (int x = (int)x0 - 1; x <= (int)(x0 + w) + 1; x++) {
            float px = x + .5f, py = y + .5f;
            float ct = clampf(.5f - capsule_d(px, py, x0, x0 + w, cy, r), 0, 1);
            if (ct <= 0) continue;
            put(x, y, C_WHITE, ct * .08f);
            if (fw <= 0) continue;
            float cf = clampf(.5f - capsule_d(px, py, x0, x0 + fw, cy, r), 0, 1);
            if (cf <= 0) continue;
            float t = clampf((px - x0) / fw, 0, 1);
            rgb c = t < .55f ? mix(C_PALE, C_ACC, t / .55f) : mix(C_ACC, C_CHERRY, (t - .55f) / .45f);
            put(x, y, c, cf);
            if (bw > 1) {
                float u = (px - bx) / bw;
                if (u > 0 && u < 1) put(x, y, (rgb){240, 255, 248}, cf * .55f * (1 - fabsf(2 * u - 1)));
            }
        }
}

static void view_progress(float now, float alpha) {
    GA = alpha;
    int cx = W / 2, colw = L(440);
    if (colw > W - L(48)) colw = W - L(48);
    int x0 = cx - colw / 2, y = H / 2 - L(379) / 2;
    float pulse = (1 - cosf(now / 4.5f * 2 * (float)M_PI)) / 2;
    glow(cx, y + L(48), 36 * S, mix(C_ACC, C_CHERRY, pulse), .16f + .10f * pulse);
    draw_img(&SC->logo, cx - SC->logo.w / 2, y, 1);
    y += L(96 + 34);
    const char *title = "Project Dessert";
    draw_text(F_TITLE, title, cx - text_w(F_TITLE, title, -.5f * S) / 2, y + SC->font[F_TITLE].ascent - L(4), C_INK, 1, -.5f * S);
    y += L(36 + 8);
    char sub[160];
    fit(sub, sizeof sub, F_BODY, st.title[0] ? st.title : "Installing update", colw - L(30));
    float sw = L(14) + L(8) + text_w(F_BODY, sub, 0), sx = cx - sw / 2;
    spinner(sx + L(7), y + L(10.5f), now);
    draw_text(F_BODY, sub, sx + L(22), y + L(15), C_MUT, 1, 0);
    y += L(21 + 44);
    bar(x0, y, colw, L(6), disp, now);
    y += L(6 + 14);
    char pct[8], line[400];
    snprintf(pct, sizeof pct, "%d%%", (int)disp);
    float pw = text_w(F_STATUS, pct, 0);
    draw_text(F_STATUS, pct, x0 + colw - pw, y + L(14), C_ACC2, 1, 0);
    float tt = now - t_text;   /* status line: the old one fades out, the new one in */
    const char *msg = tt < .15f ? old_text : shown_text;
    float ma = tt < .15f ? 1 - tt / .15f : clampf((tt - .15f) / .15f, 0, 1);
    fit(line, sizeof line, F_STATUS, msg, colw - pw - L(16));
    draw_text(F_STATUS, line, x0, y + L(14), C_MUT, ma, 0);
    y += L(20 + 56);
    if (st.footer[0]) {
        char up[120];
        size_t i = 0;
        for (; st.footer[i] && i < sizeof up - 1; i++) up[i] = (st.footer[i] >= 'a' && st.footer[i] <= 'z') ? st.footer[i] - 32 : st.footer[i];
        up[i] = 0;
        fit(up, sizeof up, F_SMALL, up, colw);
        float tr = 2.4f * S;
        draw_text(F_SMALL, up, cx - text_w(F_SMALL, up, tr) / 2, y + L(12), C_WHITE, .25f, tr);
    }
    y += L(16 + 10);
    const char *warn = "Keep the laptop plugged in. It continues by itself.";
    draw_text(F_STATUS, warn, cx - text_w(F_STATUS, warn, 0) / 2, y + L(13), C_WHITE, .4f, 0);
}

/* up to 3 centred lines of `t`, wrapped at spaces */
static int wrap(char lines[3][200], int f, const char *t, float maxw) {
    int n = 0;
    const char *p = t;
    while (*p && n < 3) {
        while (*p == ' ') p++;
        if (!*p) break;
        char cur[200] = "";
        const char *best = NULL;
        const char *q = p;
        while (*q) {
            const char *e = strchr(q, ' ');
            if (!e) e = q + strlen(q);
            char tmp[200];
            snprintf(tmp, sizeof tmp, "%.*s", (int)(e - p), p);
            if (text_w(f, tmp, 0) > maxw && best) break;
            snprintf(cur, sizeof cur, "%s", tmp);
            best = e;
            q = *e ? e + 1 : e;
            if (!*e) break;
        }
        if (n == 2 && best && *best) {   /* last line: whatever is left, cut */
            fit(lines[n++], 200, f, p, maxw);
            break;
        }
        fit(lines[n++], 200, f, cur, maxw);
        p = best ? best : p + strlen(p);
    }
    return n;
}

static void view_result(float alpha) {
    GA = alpha;
    int err = !strcmp(st.mode, "error");
    int cx = W / 2, colw = L(440);
    if (colw > W - L(48)) colw = W - L(48);
    char lines[3][200];
    int n = wrap(lines, F_BODY, st.text, colw);
    int y = H / 2 - L(177 + 21 * (n > 1 ? n - 1 : 0)) / 2;
    const img_t *ic = err ? &SC->bad : &SC->ok;
    glow(cx, y + L(40), 20 * S, err ? C_CHERRY : C_ACC, .22f);
    draw_img(ic, cx - ic->w / 2, y, 1);
    y += L(80 + 30);
    char t[160];
    fit(t, sizeof t, F_TITLE, st.title[0] ? st.title : (err ? "Update not installed" : "Update installed"), colw);
    draw_text(F_TITLE, t, cx - text_w(F_TITLE, t, -.5f * S) / 2, y + SC->font[F_TITLE].ascent - L(4), C_INK, 1, -.5f * S);
    y += L(36 + 10);
    for (int i = 0; i < n; i++, y += L(21)) draw_text(F_BODY, lines[i], cx - text_w(F_BODY, lines[i], 0) / 2, y + L(15), C_MUT, 1, 0);
}

/* draw the frame into cv; returns the rows it touched */
static void frame(float now, int *ry0, int *ry1) {
    int y0 = H / 2 - L(260), y1 = H / 2 + L(260);
    if (y0 < 0) y0 = 0;
    if (y1 > H) y1 = H;
    memcpy(cv + (size_t)y0 * W, bg + (size_t)y0 * W, (size_t)(y1 - y0) * W * 4);
    float v = t_done < 0 || now < t_done ? 0 : clampf((now - t_done) / .7f, 0, 1);
    if (v < 1) view_progress(now, 1 - v);
    if (v > 0) view_result(v);
    GA = 1;
    *ry0 = y0;
    *ry1 = y1;
}

/* ------------------------------------------------------------------------------------------------ main */
static void pick_scale(void) {
    float want = (float)H / 1080 < (float)W / 1920 ? (float)H / 1080 : (float)W / 1920;
    SC = &scales[0];
    for (int i = 0; i < NSCALES; i++)
        if (scales[i].scale <= want * 1.1f) SC = &scales[i];
    S = SC->scale;
}

static int canvas(int w, int h) {
    W = w;
    H = h;
    bg = malloc((size_t)W * H * 4);
    cv = malloc((size_t)W * H * 4);
    if (!bg || !cv) return -1;
    pick_scale();
    make_bg();
    memcpy(cv, bg, (size_t)W * H * 4);
    return 0;
}

static float mono(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9f;
}

static volatile sig_atomic_t stop;
static void on_sig(int s) { (void)s; stop = 1; }

static int cmd_render(const char *status, const char *out, int w, int h, float secs) {
    if (canvas(w, h)) return 1;
    parse_status(status, 0);
    int a, b;
    for (float t = 0; t < secs; t += 1 / 30.f) step(t, 1 / 30.f);
    frame(secs, &a, &b);
    FILE *f = fopen(out, "wb");
    if (!f) return 1;
    fprintf(f, "P6\n%d %d\n255\n", W, H);
    for (int i = 0; i < W * H; i++) {
        unsigned char px[3] = {cv[i] >> 16 & 255, cv[i] >> 8 & 255, cv[i] & 255};
        fwrite(px, 1, 3, f);
    }
    return fclose(f) ? 1 : 0;
}

static int cmd_run(const char *status) {
    const char *fbp = getenv("SPLASH_FB") ? getenv("SPLASH_FB") : "/dev/fb0";
    const char *ttyp = getenv("SPLASH_TTY") ? getenv("SPLASH_TTY") : "/dev/tty1";
    int fb = open(fbp, O_RDWR);
    if (fb < 0) { fprintf(stderr, "dessert-splash: %s: %s\n", fbp, strerror(errno)); return 1; }
    struct fb_var_screeninfo vi;
    struct fb_fix_screeninfo fi;
    if (ioctl(fb, FBIOGET_VSCREENINFO, &vi) || ioctl(fb, FBIOGET_FSCREENINFO, &fi)) { fprintf(stderr, "dessert-splash: not a framebuffer\n"); return 1; }
    if (vi.bits_per_pixel != 32) { fprintf(stderr, "dessert-splash: %u bits per pixel, only 32 is drawn\n", vi.bits_per_pixel); return 1; }
    uint8_t *mem = mmap(NULL, fi.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fb, 0);
    if (mem == MAP_FAILED) { fprintf(stderr, "dessert-splash: mmap: %s\n", strerror(errno)); return 1; }
    if (canvas((int)vi.xres, (int)vi.yres)) return 1;
    int swap = vi.red.offset == 0;   /* XBGR */
    int tty = open(ttyp, O_RDWR);
    if (tty >= 0) ioctl(tty, KDSETMODE, KD_GRAPHICS);
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);
    signal(SIGHUP, on_sig);
    fprintf(stderr, "dessert-splash: %dx%d, scale %.1f\n", W, H, S);
    struct stat last = {0};
    float t0 = mono(), prev = 0;
    int full = 1;
    while (!stop) {
        float now = mono() - t0;
        struct stat sb;
        if (!stat(status, &sb) && (sb.st_mtim.tv_sec != last.st_mtim.tv_sec || sb.st_mtim.tv_nsec != last.st_mtim.tv_nsec ||
                                   sb.st_ino != last.st_ino || sb.st_size != last.st_size)) {
            last = sb;
            parse_status(status, now);
        }
        step(now, now - prev);
        prev = now;
        int a, b;
        frame(now, &a, &b);
        if (full) { a = 0; b = H; full = 0; }
        for (int y = a; y < b; y++) {
            uint32_t *dst = (uint32_t *)(mem + (size_t)(y + vi.yoffset) * fi.line_length) + vi.xoffset, *src = cv + (size_t)y * W;
            if (!swap) memcpy(dst, src, (size_t)W * 4);
            else for (int x = 0; x < W; x++) { uint32_t p = src[x]; dst[x] = (p & 0xff00) | (p >> 16 & 255) | (p & 255) << 16; }
        }
        struct timespec ts = {0, 33 * 1000 * 1000};
        nanosleep(&ts, NULL);
    }
    for (int y = 0; y < H; y++) memset(mem + (size_t)(y + vi.yoffset) * fi.line_length + vi.xoffset * 4, 0, (size_t)W * 4);
    if (tty >= 0) ioctl(tty, KDSETMODE, KD_TEXT);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "version")) { puts(DESSERT_SRC_SHA); return 0; }
    if (argc == 3 && !strcmp(argv[1], "run")) return cmd_run(argv[2]);
    if (argc == 7 && !strcmp(argv[1], "render")) return cmd_render(argv[2], argv[3], atoi(argv[4]), atoi(argv[5]), strtof(argv[6], 0));
    fprintf(stderr, "usage: dessert-splash version | run STATUS | render STATUS OUT.ppm WIDTH HEIGHT SECS\n");
    return 2;
}
