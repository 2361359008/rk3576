#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include <linux/fb.h>
#include <linux/input.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <unistd.h>

#define STATUS_FILE_DEFAULT  "/run/factory_reset_ui.status"
#define REQUEST_FILE_DEFAULT "/run/factory_reset_ui.request"
#define CHOICE_FILE_DEFAULT  "/run/factory_reset_ui.choice"
#define FONT_FILE_DEFAULT    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"

#define COLOR_BG       0x202020
#define COLOR_TEXT     0xFFFFFF
#define COLOR_MUTED    0xD8EEEE
#define COLOR_GREEN    0x00D040
#define COLOR_BLUE     0x5DA9FF
#define COLOR_YELLOW   0xFFE600
#define COLOR_BUTTON   0x303030
#define COLOR_BUTTON_H 0x2F80ED
#define COLOR_BORDER   0x7DB7FF

static int fb_fd = -1;
static unsigned char *fb = NULL;
static unsigned char *backbuf = NULL;
static int sw, sh, bpp, stride;
static long fb_size;

static FT_Library ft;
static FT_Face face;

static const char *status_file;
static const char *request_file;
static const char *choice_file;

static char title[256] = "FACTORY RESET";
static char message[512] = "Preparing...";
static int progress_value = 0;

static int select_mode = 0;
static int selected = 0;
static int timeout_left = 30;
static int default_timeout = 30;

static int last_select_mode = -1;
static int last_selected = -1;
static int last_timeout_left = -1;
static int last_progress_value = -1;
static char last_title[256] = {0};
static char last_message[512] = {0};

static int touch_x = -1;
static int touch_y = -1;
static int touch_down = 0;

static const char *choice_values[3] = {
    "rootfs",
    "userdata",
    "all"
};

static const char *button_labels[3] = {
    "恢复系统",
    "恢复用户数据",
    "恢复所有"
};

static void put_pixel(int x, int y, uint32_t rgb)
{
    if (!backbuf || x < 0 || y < 0 || x >= sw || y >= sh)
        return;

    unsigned char *p = backbuf + y * stride + x * (bpp / 8);

    if (bpp == 32) {
        p[0] = rgb & 0xff;
        p[1] = (rgb >> 8) & 0xff;
        p[2] = (rgb >> 16) & 0xff;
        p[3] = 0xff;
    } else if (bpp == 24) {
        p[0] = rgb & 0xff;
        p[1] = (rgb >> 8) & 0xff;
        p[2] = (rgb >> 16) & 0xff;
    } else if (bpp == 16) {
        uint16_t r = (rgb >> 19) & 0x1f;
        uint16_t g = (rgb >> 10) & 0x3f;
        uint16_t b = (rgb >> 3) & 0x1f;
        *(uint16_t *)p = (r << 11) | (g << 5) | b;
    }
}

static void fill_rect(int x, int y, int w, int h, uint32_t color)
{
    for (int yy = y; yy < y + h; yy++)
        for (int xx = x; xx < x + w; xx++)
            put_pixel(xx, yy, color);
}

static void draw_rect(int x, int y, int w, int h, uint32_t color)
{
    fill_rect(x, y, w, 2, color);
    fill_rect(x, y + h - 2, w, 2, color);
    fill_rect(x, y, 2, h, color);
    fill_rect(x + w - 2, y, 2, h, color);
}

static uint32_t blend(uint32_t dst, uint32_t src, unsigned char a)
{
    unsigned int sr = (src >> 16) & 0xff;
    unsigned int sg = (src >> 8) & 0xff;
    unsigned int sb = src & 0xff;

    unsigned int dr = (dst >> 16) & 0xff;
    unsigned int dg = (dst >> 8) & 0xff;
    unsigned int db = dst & 0xff;

    unsigned int r = (sr * a + dr * (255 - a)) / 255;
    unsigned int g = (sg * a + dg * (255 - a)) / 255;
    unsigned int b = (sb * a + db * (255 - a)) / 255;

    return (r << 16) | (g << 8) | b;
}

static uint32_t get_pixel_rgb(int x, int y)
{
    if (!backbuf || x < 0 || y < 0 || x >= sw || y >= sh)
        return COLOR_BG;

    unsigned char *p = backbuf + y * stride + x * (bpp / 8);

    if (bpp == 32 || bpp == 24)
        return (p[2] << 16) | (p[1] << 8) | p[0];

    if (bpp == 16) {
        uint16_t v = *(uint16_t *)p;
        unsigned int r = ((v >> 11) & 0x1f) << 3;
        unsigned int g = ((v >> 5) & 0x3f) << 2;
        unsigned int b = (v & 0x1f) << 3;
        return (r << 16) | (g << 8) | b;
    }

    return COLOR_BG;
}

static int utf8_next(const char **s)
{
    const unsigned char *p = (const unsigned char *)(*s);
    int c;

    if (p[0] < 0x80) {
        c = p[0];
        *s += 1;
    } else if ((p[0] & 0xe0) == 0xc0) {
        c = ((p[0] & 0x1f) << 6) | (p[1] & 0x3f);
        *s += 2;
    } else if ((p[0] & 0xf0) == 0xe0) {
        c = ((p[0] & 0x0f) << 12) | ((p[1] & 0x3f) << 6) | (p[2] & 0x3f);
        *s += 3;
    } else if ((p[0] & 0xf8) == 0xf0) {
        c = ((p[0] & 0x07) << 18) | ((p[1] & 0x3f) << 12) |
            ((p[2] & 0x3f) << 6) | (p[3] & 0x3f);
        *s += 4;
    } else {
        c = '?';
        *s += 1;
    }

    return c;
}

static int text_width(const char *text, int size)
{
    const char *p = text;
    int width = 0;

    FT_Set_Pixel_Sizes(face, 0, size);

    while (*p) {
        int code = utf8_next(&p);
        if (FT_Load_Char(face, code, FT_LOAD_RENDER))
            continue;
        width += face->glyph->advance.x >> 6;
    }

    return width;
}

static void draw_text(int x, int y, const char *text, int size, uint32_t color)
{
    const char *p = text;
    int pen_x = x;
    int baseline = y;

    FT_Set_Pixel_Sizes(face, 0, size);

    while (*p) {
        int code = utf8_next(&p);

        if (FT_Load_Char(face, code, FT_LOAD_RENDER))
            continue;

        FT_GlyphSlot g = face->glyph;

        for (int row = 0; row < g->bitmap.rows; row++) {
            for (int col = 0; col < g->bitmap.width; col++) {
                int px = pen_x + g->bitmap_left + col;
                int py = baseline - g->bitmap_top + row;
                unsigned char a = g->bitmap.buffer[row * g->bitmap.pitch + col];

                if (a) {
                    uint32_t old = get_pixel_rgb(px, py);
                    put_pixel(px, py, blend(old, color, a));
                }
            }
        }

        pen_x += g->advance.x >> 6;
    }
}

static void draw_center_text(int y, const char *text, int size, uint32_t color)
{
    int w = text_width(text, size);
    int x = (sw - w) / 2;
    if (x < 0)
        x = 10;
    draw_text(x, y, text, size, color);
}

static void draw_progress_bar(int x, int y, int w, int h, int percent)
{
    if (percent < 0)
        percent = 0;
    if (percent > 100)
        percent = 100;

    fill_rect(x, y, w, h, 0x303030);
    draw_rect(x, y, w, h, COLOR_BLUE);
    fill_rect(x + 2, y + 2, (w - 4) * percent / 100, h - 4, COLOR_GREEN);

    char buf[32];
    snprintf(buf, sizeof(buf), "%d%%", percent);
    draw_center_text(y + h + 28, buf, 22, COLOR_TEXT);
}


static void present(void)
{
    if (fb && backbuf && fb_size > 0)
        memcpy(fb, backbuf, fb_size);
}

static int need_redraw(void)
{
    if (select_mode != last_select_mode)
        return 1;
    if (selected != last_selected)
        return 1;
    if (timeout_left != last_timeout_left)
        return 1;
    if (progress_value != last_progress_value)
        return 1;
    if (strcmp(title, last_title))
        return 1;
    if (strcmp(message, last_message))
        return 1;
    return 0;
}

static void save_draw_state(void)
{
    last_select_mode = select_mode;
    last_selected = selected;
    last_timeout_left = timeout_left;
    last_progress_value = progress_value;
    snprintf(last_title, sizeof(last_title), "%s", title);
    snprintf(last_message, sizeof(last_message), "%s", message);
}

static void read_status_file(void)
{
    FILE *fp = fopen(status_file, "r");
    char buf[512];

    if (!fp)
        return;

    if (fgets(buf, sizeof(buf), fp)) {
        buf[strcspn(buf, "\r\n")] = 0;
        if (buf[0])
            snprintf(title, sizeof(title), "%s", buf);
    }

    if (fgets(buf, sizeof(buf), fp)) {
        buf[strcspn(buf, "\r\n")] = 0;
        if (buf[0])
            snprintf(message, sizeof(message), "%s", buf);
    }

    if (fgets(buf, sizeof(buf), fp))
        progress_value = atoi(buf);

    fclose(fp);
}

static void read_request_file(void)
{
    FILE *fp = fopen(request_file, "r");
    char buf[128];

    select_mode = 0;

    if (!fp)
        return;

    if (fgets(buf, sizeof(buf), fp)) {
        buf[strcspn(buf, "\r\n")] = 0;
        if (!strcmp(buf, "select_mode"))
            select_mode = 1;
    }

    fclose(fp);
}

static void write_choice(const char *choice)
{
    FILE *fp = fopen(choice_file, "w");

    if (!fp)
        return;

    fprintf(fp, "%s\n", choice);
    fclose(fp);
    sync();
}

static void draw_progress_screen(void)
{
    fill_rect(0, 0, sw, sh, COLOR_BG);

    int title_y = sh / 2 - 150;
    int msg_y = title_y + 75;
    int bar_y = msg_y + 70;

    draw_center_text(title_y, title, 52, COLOR_TEXT);
    draw_center_text(msg_y, message, 32, COLOR_MUTED);

    draw_progress_bar(sw / 10, bar_y, sw * 8 / 10, 34, progress_value);

    draw_center_text(bar_y + 110, "DO NOT POWER OFF", 42, COLOR_YELLOW);
}

static void draw_select_screen(void)
{
    fill_rect(0, 0, sw, sh, COLOR_BG);

    int title_y = sh / 2 - 210;
    int msg_y = title_y + 70;
    int btn_y = msg_y + 100;
    int btn_w = sw / 4;
    int btn_h = 92;
    int gap = sw / 30;
    int start_x = (sw - btn_w * 3 - gap * 2) / 2;

    char msg[256];
    snprintf(msg, sizeof(msg), "请选择恢复方式，%d 秒后默认恢复系统", timeout_left);

    draw_center_text(title_y, "恢复出厂设置", 54, COLOR_TEXT);
    draw_center_text(msg_y, msg, 30, COLOR_MUTED);

    for (int i = 0; i < 3; i++) {
        int x = start_x + i * (btn_w + gap);
        uint32_t bg = (i == selected) ? COLOR_BUTTON_H : COLOR_BUTTON;

        fill_rect(x, btn_y, btn_w, btn_h, bg);
        draw_rect(x, btn_y, btn_w, btn_h, COLOR_BORDER);

        int tw = text_width(button_labels[i], 30);
        draw_text(x + (btn_w - tw) / 2, btn_y + 58, button_labels[i], 30, COLOR_TEXT);
    }

    draw_center_text(btn_y + 170, "DO NOT POWER OFF", 42, COLOR_YELLOW);
}

static int open_fb(void)
{
    struct fb_fix_screeninfo finfo;
    struct fb_var_screeninfo vinfo;

    fb_fd = open("/dev/fb0", O_RDWR);
    if (fb_fd < 0)
        return -1;

    if (ioctl(fb_fd, FBIOGET_FSCREENINFO, &finfo) < 0)
        return -1;

    if (ioctl(fb_fd, FBIOGET_VSCREENINFO, &vinfo) < 0)
        return -1;

    sw = vinfo.xres;
    sh = vinfo.yres;
    bpp = vinfo.bits_per_pixel;
    stride = finfo.line_length;
    fb_size = stride * sh;

    fb = mmap(NULL, fb_size, PROT_READ | PROT_WRITE, MAP_SHARED, fb_fd, 0);
    if (fb == MAP_FAILED) {
        fb = NULL;
        return -1;
    }

    backbuf = malloc(fb_size);
    if (!backbuf)
        return -1;

    memcpy(backbuf, fb, fb_size);

    return 0;
}

static int init_font(void)
{
    const char *font = getenv("FACTORY_RESET_FONT");
    if (!font)
        font = FONT_FILE_DEFAULT;

    if (FT_Init_FreeType(&ft))
        return -1;

    if (FT_New_Face(ft, font, 0, &face)) {
        fprintf(stderr, "Cannot open font: %s\n", font);
        return -1;
    }

    return 0;
}

static int open_inputs(int fds[], int max)
{
    int n = 0;
    char path[64];

    for (int i = 0; i < 32 && n < max; i++) {
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK);
        if (fd >= 0)
            fds[n++] = fd;
    }

    return n;
}

static void handle_button_click(int x, int y)
{
    int msg_y = sh / 2 - 210 + 70;
    int btn_y = msg_y + 100;
    int btn_w = sw / 4;
    int btn_h = 92;
    int gap = sw / 30;
    int start_x = (sw - btn_w * 3 - gap * 2) / 2;

    for (int i = 0; i < 3; i++) {
        int bx = start_x + i * (btn_w + gap);

        if (x >= bx && x <= bx + btn_w && y >= btn_y && y <= btn_y + btn_h) {
            selected = i;
            write_choice(choice_values[i]);
            return;
        }
    }
}

static void handle_key(int code, int value)
{
    if (!select_mode || value != 1)
        return;

    if (code == KEY_1) {
        selected = 0;
        write_choice("rootfs");
    } else if (code == KEY_2) {
        selected = 1;
        write_choice("userdata");
    } else if (code == KEY_3) {
        selected = 2;
        write_choice("all");
    } else if (code == KEY_LEFT || code == KEY_UP || code == KEY_VOLUMEUP) {
        selected = (selected + 2) % 3;
    } else if (code == KEY_RIGHT || code == KEY_DOWN || code == KEY_VOLUMEDOWN) {
        selected = (selected + 1) % 3;
    } else if (code == KEY_ENTER || code == KEY_POWER) {
        write_choice(choice_values[selected]);
    }
}

int main(int argc, char **argv)
{
    status_file = argc >= 6 ? argv[5] : STATUS_FILE_DEFAULT;

    request_file = getenv("FACTORY_RESET_UI_REQUEST");
    choice_file = getenv("FACTORY_RESET_UI_CHOICE");

    if (!request_file)
        request_file = REQUEST_FILE_DEFAULT;
    if (!choice_file)
        choice_file = CHOICE_FILE_DEFAULT;

    const char *timeout_env = getenv("FACTORY_RESET_UI_TIMEOUT");
    if (timeout_env && atoi(timeout_env) > 0) {
        default_timeout = atoi(timeout_env);
        timeout_left = default_timeout;
    }

    if (argc >= 2 && argv[1][0])
        snprintf(title, sizeof(title), "%s", argv[1]);
    if (argc >= 3 && argv[2][0])
        snprintf(message, sizeof(message), "%s", argv[2]);
    if (argc >= 4)
        progress_value = atoi(argv[3]);

    if (open_fb() < 0) {
        fprintf(stderr, "Cannot open framebuffer /dev/fb0: %s\n", strerror(errno));
        return 1;
    }

    if (init_font() < 0) {
        fprintf(stderr, "Cannot initialize font\n");
        return 1;
    }

    int fds[32];
    int nfd = open_inputs(fds, 32);

    int old_select = -1;
    int tick = 0;

    while (1) {
        read_status_file();
        read_request_file();

        if (select_mode != old_select) {
            tick = 0;
            old_select = select_mode;
            if (select_mode) {
                timeout_left = default_timeout;
            } else {
                timeout_left = default_timeout;
            }
        }

        if (need_redraw()) {
            if (select_mode)
                draw_select_screen();
            else
                draw_progress_screen();
            present();
            save_draw_state();
        }

        fd_set rfds;
        FD_ZERO(&rfds);

        int maxfd = -1;
        for (int i = 0; i < nfd; i++) {
            FD_SET(fds[i], &rfds);
            if (fds[i] > maxfd)
                maxfd = fds[i];
        }

        struct timeval tv;
        tv.tv_sec = 0;
        tv.tv_usec = 200000;

        int ret = select(maxfd + 1, &rfds, NULL, NULL, &tv);

        if (ret > 0) {
            for (int i = 0; i < nfd; i++) {
                if (!FD_ISSET(fds[i], &rfds))
                    continue;

                struct input_event ev;

                while (read(fds[i], &ev, sizeof(ev)) == sizeof(ev)) {
                    if (ev.type == EV_KEY) {
                        if (ev.code == BTN_TOUCH || ev.code == BTN_LEFT) {
                            touch_down = ev.value;
                            if (touch_down && touch_x >= 0 && touch_y >= 0)
                                handle_button_click(touch_x, touch_y);
                        } else {
                            handle_key(ev.code, ev.value);
                        }
                    } else if (ev.type == EV_ABS) {
                        if (ev.code == ABS_X || ev.code == ABS_MT_POSITION_X)
                            touch_x = ev.value;
                        else if (ev.code == ABS_Y || ev.code == ABS_MT_POSITION_Y)
                            touch_y = ev.value;
                    }
                }
            }
        }

        if (select_mode) {
            tick++;
            if (tick % 5 == 0 && timeout_left > 0)
                timeout_left--;

            if (timeout_left <= 0) {
                selected = 0;
                write_choice("rootfs");
                timeout_left = default_timeout;
            }
        }
    }

    return 0;
}
