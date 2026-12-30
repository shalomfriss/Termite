#include "GhosttyBridge.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <pthread.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

typedef void *GhosttyTerminal;
typedef void *GhosttyRenderState;
typedef void *GhosttyRenderStateRowIterator;
typedef void *GhosttyRenderStateRowCells;
typedef void *GhosttyRenderStateImageIterator;
typedef void *GhosttyKittyGraphics;
typedef void *GhosttyKittyGraphicsImage;
typedef void *GhosttyMouseEncoder;
typedef void *GhosttyMouseEvent;
typedef int GhosttyResult;
typedef uint64_t GhosttyCellRaw;
typedef uint64_t GhosttyRowRaw;

typedef struct { uint8_t r, g, b; } GhosttyColorRgb;
typedef struct { uint8_t tag; union { uint8_t palette; GhosttyColorRgb rgb; } value; } GhosttyStyleColor;
typedef struct {
    GhosttyStyleColor fg_color;
    GhosttyStyleColor bg_color;
    GhosttyStyleColor underline_color;
    uint16_t flags;
    uint16_t reserved;
} GhosttyStyle;
typedef struct { uint8_t *ptr; size_t cap, len; } GhosttyBuffer;
typedef struct { const uint8_t *ptr; size_t len; } GhosttyString;
typedef struct { uint64_t total, offset, len; } GhosttyTerminalScrollbar;
typedef struct { float x, y; } GhosttyMousePosition;
typedef struct {
    size_t size;
    uint32_t screen_width, screen_height;
    uint32_t cell_width, cell_height;
    uint32_t padding_top, padding_bottom, padding_right, padding_left;
} GhosttyMouseEncoderSize;
typedef struct {
    uint16_t mode;
    bool value;
} GhosttyTerminalModeConfig;
typedef union {
    intptr_t delta;
    size_t row;
    intptr_t delta_prompt;
    uint64_t padding[2];
} GhosttyTerminalScrollViewportValue;
typedef struct {
    int tag;
    GhosttyTerminalScrollViewportValue value;
} GhosttyTerminalScrollViewport;
typedef struct {
    size_t size;
    bool viewport_has_value;
    uint16_t viewport_x, viewport_y;
    bool wide_tail, visible, blinking, password_input;
    int visual_style;
} GhosttyRenderStateCursor;
typedef struct {
    size_t size;
    GhosttyColorRgb background, foreground, cursor;
    bool cursor_has_value;
    GhosttyColorRgb palette[256];
} GhosttyRenderStateColors;

enum {
    GHOSTTY_SUCCESS = 0,
    GHOSTTY_NO_VALUE = -4,
    GHOSTTY_RENDER_STATE_DATA_COLS = 1,
    GHOSTTY_RENDER_STATE_DATA_ROWS = 2,
    GHOSTTY_RENDER_STATE_DATA_DIRTY = 3,
    GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR = 4,
    GHOSTTY_RENDER_STATE_DATA_CURSOR = 18,
    GHOSTTY_RENDER_STATE_DATA_COLORS = 19,
    GHOSTTY_RENDER_STATE_DATA_IMAGE_ITERATOR = 22,
    GHOSTTY_RENDER_STATE_DIRTY_FULL = 2,
    GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY = 1,
    GHOSTTY_RENDER_STATE_ROW_DATA_CELLS = 3,
    GHOSTTY_RENDER_STATE_ROW_DATA_RAW = 2,
    GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW = 1,
    GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE = 2,
    GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR = 5,
    GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR = 6,
    GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8 = 9,
    GHOSTTY_TERMINAL_DATA_TITLE = 12,
    GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN = 6,
    GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING = 11,
    GHOSTTY_TERMINAL_DATA_SCROLLBAR = 9,
    GHOSTTY_TERMINAL_DATA_MODE = 37,
    GHOSTTY_TERMINAL_DATA_CURSOR_AT_PROMPT = 39,
    GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS = 30,
    GHOSTTY_ROW_DATA_SEMANTIC_PROMPT = 6,
    GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM = 1,
    GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA = 2,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_PROTOCOL = 1,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_ID = 2,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_LAYER = 4,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_Z = 5,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_COL = 6,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW = 7,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X = 10,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y = 11,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH = 12,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT = 13,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_X = 14,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_Y = 15,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH = 16,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT = 17,
    GHOSTTY_RENDER_STATE_IMAGE_DATA_KITTY_PLACEMENT_ID = 18,
    GHOSTTY_IMAGE_PROTOCOL_KITTY = 0,
    GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH = 3,
    GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT = 4,
    GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_FORMAT = 5,
    GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_PIXELS = 7,
    GHOSTTY_TERMINAL_SCREEN_ALTERNATE = 1,
    GHOSTTY_MOUSE_ENCODER_OPT_SIZE = 3,
    GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED = 4,
    GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL = 5,
    GHOSTTY_MODE_FOCUS_EVENT = 1004,
    GHOSTTY_MODE_BRACKETED_PASTE = 2004,
};

typedef struct {
    GhosttyResult (*terminal_new)(const void *, GhosttyTerminal *, uint16_t, uint16_t);
    void (*terminal_free)(GhosttyTerminal);
    GhosttyResult (*terminal_resize)(GhosttyTerminal, uint16_t, uint16_t, uint32_t, uint32_t);
    void (*terminal_write)(GhosttyTerminal, const uint8_t *, size_t);
    GhosttyResult (*terminal_get)(GhosttyTerminal, int, void *);
    GhosttyResult (*terminal_set)(GhosttyTerminal, int, const void *);
    GhosttyResult (*render_new)(const void *, GhosttyRenderState *);
    void (*render_free)(GhosttyRenderState);
    GhosttyResult (*render_update)(GhosttyRenderState, GhosttyTerminal);
    GhosttyResult (*render_clean)(GhosttyRenderState);
    GhosttyResult (*render_get)(GhosttyRenderState, int, void *);
    GhosttyResult (*row_new)(const void *, GhosttyRenderStateRowIterator *);
    void (*row_free)(GhosttyRenderStateRowIterator);
    bool (*row_next)(GhosttyRenderStateRowIterator);
    GhosttyResult (*row_get)(GhosttyRenderStateRowIterator, int, void *);
    GhosttyResult (*cells_new)(const void *, GhosttyRenderStateRowCells *);
    void (*cells_free)(GhosttyRenderStateRowCells);
    bool (*cells_next)(GhosttyRenderStateRowCells);
    GhosttyResult (*cells_get)(GhosttyRenderStateRowCells, int, void *);
    GhosttyResult (*cell_get)(GhosttyCellRaw, int, void *);
    GhosttyResult (*screen_row_get)(GhosttyRowRaw, int, void *);
    GhosttyResult (*terminal_scroll_viewport)(GhosttyTerminal, GhosttyTerminalScrollViewport);
    GhosttyResult (*image_iter_new)(const void *, GhosttyRenderStateImageIterator *);
    void (*image_iter_free)(GhosttyRenderStateImageIterator);
    bool (*image_iter_next)(GhosttyRenderStateImageIterator);
    GhosttyResult (*image_get_multi)(GhosttyRenderStateImageIterator, size_t,
                                     const int *, void **, size_t *);
    GhosttyKittyGraphicsImage (*kitty_image)(GhosttyKittyGraphics, uint32_t);
    GhosttyResult (*kitty_image_get_multi)(GhosttyKittyGraphicsImage, size_t,
                                           const int *, void **, size_t *);
    GhosttyResult (*mouse_encoder_new)(const void *, GhosttyMouseEncoder *);
    void (*mouse_encoder_free)(GhosttyMouseEncoder);
    GhosttyResult (*mouse_encoder_set)(GhosttyMouseEncoder, int, const void *);
    GhosttyResult (*mouse_encoder_set_from_terminal)(GhosttyMouseEncoder, GhosttyTerminal);
    GhosttyResult (*mouse_encoder_encode)(GhosttyMouseEncoder, GhosttyMouseEvent,
                                          uint8_t *, size_t, size_t *);
    GhosttyResult (*mouse_event_new)(const void *, GhosttyMouseEvent *);
    void (*mouse_event_free)(GhosttyMouseEvent);
    GhosttyResult (*mouse_event_set_action)(GhosttyMouseEvent, int);
    GhosttyResult (*mouse_event_set_button)(GhosttyMouseEvent, int);
    GhosttyResult (*mouse_event_clear_button)(GhosttyMouseEvent);
    GhosttyResult (*mouse_event_set_mods)(GhosttyMouseEvent, uint16_t);
    GhosttyResult (*mouse_event_set_position)(GhosttyMouseEvent, GhosttyMousePosition);
} GhosttyAPI;

static GhosttyAPI api;
static void *library_handle;
static const char *runtime_error;
static pthread_once_t runtime_once = PTHREAD_ONCE_INIT;

#define LOAD(field, symbol) do { \
    *(void **)(&api.field) = dlsym(library_handle, symbol); \
    if (!api.field) { runtime_error = "libghostty-vt is missing a required symbol"; return; } \
} while (0)

static void load_runtime(void) {
    const char *explicit_path = getenv("LIBGHOSTTY_VT_PATH");
    const char *paths[] = {
        explicit_path,
        "@executable_path/../Frameworks/libghostty-vt.dylib",
        ".build/lib/libghostty-vt.dylib",
        ".deps/ghostty/zig-out/lib/libghostty-vt.dylib",
        "/opt/homebrew/lib/libghostty-vt.dylib",
        "/usr/local/lib/libghostty-vt.dylib",
        "libghostty-vt.dylib",
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        if (paths[i] && paths[i][0]) {
            library_handle = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
            if (library_handle) break;
        }
    }
    if (!library_handle) {
        runtime_error = "libghostty-vt was not found in the application bundle or configured paths.";
        return;
    }
    LOAD(terminal_new, "ghostty_terminal_new");
    LOAD(terminal_free, "ghostty_terminal_free");
    LOAD(terminal_resize, "ghostty_terminal_resize");
    LOAD(terminal_write, "ghostty_terminal_vt_write");
    LOAD(terminal_get, "ghostty_terminal_get");
    LOAD(terminal_set, "ghostty_terminal_set");
    LOAD(render_new, "ghostty_render_state_new");
    LOAD(render_free, "ghostty_render_state_free");
    LOAD(render_update, "ghostty_render_state_update");
    *(void **)(&api.render_clean) = dlsym(library_handle, "ghostty_render_state_clean");
    LOAD(render_get, "ghostty_render_state_get");
    LOAD(row_new, "ghostty_render_state_row_iterator_new");
    LOAD(row_free, "ghostty_render_state_row_iterator_free");
    LOAD(row_next, "ghostty_render_state_row_iterator_next");
    LOAD(row_get, "ghostty_render_state_row_get");
    LOAD(cells_new, "ghostty_render_state_row_cells_new");
    LOAD(cells_free, "ghostty_render_state_row_cells_free");
    LOAD(cells_next, "ghostty_render_state_row_cells_next");
    LOAD(cells_get, "ghostty_render_state_row_cells_get");
    LOAD(cell_get, "ghostty_cell_get");
    LOAD(screen_row_get, "ghostty_row_get");
    LOAD(terminal_scroll_viewport, "ghostty_terminal_scroll_viewport");
    LOAD(image_iter_new, "ghostty_render_state_image_iterator_new");
    LOAD(image_iter_free, "ghostty_render_state_image_iterator_free");
    LOAD(image_iter_next, "ghostty_render_state_image_iterator_next");
    LOAD(image_get_multi, "ghostty_render_state_image_get_multi");
    LOAD(kitty_image, "ghostty_kitty_graphics_image");
    LOAD(kitty_image_get_multi, "ghostty_kitty_graphics_image_get_multi");
    LOAD(mouse_encoder_new, "ghostty_mouse_encoder_new");
    LOAD(mouse_encoder_free, "ghostty_mouse_encoder_free");
    LOAD(mouse_encoder_set, "ghostty_mouse_encoder_set");
    LOAD(mouse_encoder_set_from_terminal, "ghostty_mouse_encoder_set_from_terminal");
    LOAD(mouse_encoder_encode, "ghostty_mouse_encoder_encode");
    LOAD(mouse_event_new, "ghostty_mouse_event_new");
    LOAD(mouse_event_free, "ghostty_mouse_event_free");
    LOAD(mouse_event_set_action, "ghostty_mouse_event_set_action");
    LOAD(mouse_event_set_button, "ghostty_mouse_event_set_button");
    LOAD(mouse_event_clear_button, "ghostty_mouse_event_clear_button");
    LOAD(mouse_event_set_mods, "ghostty_mouse_event_set_mods");
    LOAD(mouse_event_set_position, "ghostty_mouse_event_set_position");
}

const char *gt_runtime_error(void) {
    pthread_once(&runtime_once, load_runtime);
    return runtime_error;
}

struct GTSession {
    int master_fd;
    pid_t child;
    int exit_status;
    bool running;
    bool dirty;
    GhosttyTerminal terminal;
    GhosttyRenderState render;
    GhosttyRenderStateRowIterator rows;
    GhosttyRenderStateRowCells cells;
    GhosttyRenderStateImageIterator images;
    GhosttyMouseEncoder mouse_encoder;
    GhosttyMouseEvent mouse_event;
    GTCell *cell_buffer;
    size_t cell_capacity;
    uint8_t *row_semantics;
    uint64_t *row_versions;
    uint64_t row_version;
    GhosttyColorRgb frame_foreground;
    GhosttyColorRgb frame_background;
    size_t row_capacity;
    GTImage *image_buffer;
    size_t image_capacity;
    uint8_t *command_output;
    size_t command_output_len;
    size_t command_output_capacity;
    bool capturing_command_output;
    char title[256];
    char working_directory[1024];
    GTFrame frame;
};

static void write_pty_reply(GhosttyTerminal terminal, void *userdata,
                            const uint8_t *data, size_t len) {
    (void)terminal;
    GTSession *s = userdata;
    if (!s || s->master_fd < 0 || !data) return;
    size_t sent = 0;
    while (sent < len) {
        ssize_t count = write(s->master_fd, data + sent, len - sent);
        if (count > 0) sent += (size_t)count;
        else if (errno != EINTR) break;
    }
}

static void capture_command_output(GTSession *s, const uint8_t *buffer, size_t count) {
    if (!s || !s->capturing_command_output || !buffer || !count) return;
    size_t needed = s->command_output_len + count;
    if (needed > s->command_output_capacity) {
        size_t capacity = s->command_output_capacity ? s->command_output_capacity : 32768;
        while (capacity < needed) capacity *= 2;
        uint8_t *next = realloc(s->command_output, capacity);
        if (next) {
            s->command_output = next;
            s->command_output_capacity = capacity;
        }
    }
    if (needed <= s->command_output_capacity) {
        memcpy(s->command_output + s->command_output_len, buffer, count);
        s->command_output_len = needed;
    }
}

static void set_error(const char **out, const char *message) {
    if (out) *out = message;
}

GTSession *gt_session_create(uint16_t cols, uint16_t rows, const char **error) {
    return gt_session_create_configured(cols, rows, NULL, NULL, error);
}

GTSession *gt_session_create_at(uint16_t cols, uint16_t rows,
                                const char *working_directory, const char **error) {
    return gt_session_create_configured(cols, rows, working_directory, NULL, error);
}

GTSession *gt_session_create_configured(uint16_t cols, uint16_t rows,
                                        const char *working_directory,
                                        const char *shell_integration_directory,
                                        const char **error) {
    const char *load_error = gt_runtime_error();
    if (load_error) { set_error(error, load_error); return NULL; }
    GTSession *s = calloc(1, sizeof(*s));
    if (!s) { set_error(error, "Could not allocate a terminal session."); return NULL; }
    s->master_fd = -1;
    s->exit_status = -1;
    if (api.terminal_new(NULL, &s->terminal, cols, rows) != GHOSTTY_SUCCESS ||
        api.render_new(NULL, &s->render) != GHOSTTY_SUCCESS ||
        api.row_new(NULL, &s->rows) != GHOSTTY_SUCCESS ||
        api.cells_new(NULL, &s->cells) != GHOSTTY_SUCCESS ||
        api.image_iter_new(NULL, &s->images) != GHOSTTY_SUCCESS ||
        api.mouse_encoder_new(NULL, &s->mouse_encoder) != GHOSTTY_SUCCESS ||
        api.mouse_event_new(NULL, &s->mouse_event) != GHOSTTY_SUCCESS) {
        set_error(error, "Could not initialize libghostty-vt.");
        gt_session_destroy(s);
        return NULL;
    }
    GhosttyColorRgb foreground = {210, 225, 234};
    GhosttyColorRgb background = {6, 17, 24};
    api.terminal_set(s->terminal, 12, &foreground);
    api.terminal_set(s->terminal, 13, &background);
    api.terminal_set(s->terminal, 14, &foreground);
    size_t scrollback_bytes = 64 * 1024 * 1024;
    size_t scrollback_lines = 100000;
    api.terminal_set(s->terminal, 28, &scrollback_bytes);
    api.terminal_set(s->terminal, 29, &scrollback_lines);

    struct winsize ws = {.ws_row = rows, .ws_col = cols, .ws_xpixel = 0, .ws_ypixel = 0};
    s->child = forkpty(&s->master_fd, NULL, NULL, &ws);
    if (s->child < 0) {
        set_error(error, "Could not create a pseudo-terminal.");
        gt_session_destroy(s);
        return NULL;
    }
    if (s->child == 0) {
        if (working_directory) {
            if (chdir(working_directory) != 0) _exit(126);
            setenv("PWD", working_directory, 1);
        }
        const char *shell = getenv("SHELL");
        if (!shell || !shell[0]) shell = "/bin/zsh";
        const char *name = strrchr(shell, '/');
        name = name ? name + 1 : shell;
        if (shell_integration_directory && strcmp(name, "zsh") == 0) {
            const char *original_zdotdir = getenv("ZDOTDIR");
            if (!original_zdotdir || !original_zdotdir[0]) original_zdotdir = getenv("HOME");
            if (original_zdotdir && original_zdotdir[0]) {
                setenv("TERMINAL_TABS_ORIGINAL_ZDOTDIR", original_zdotdir, 1);
            }
            setenv("TERMINAL_TABS_INTEGRATION_ZDOTDIR", shell_integration_directory, 1);
            setenv("ZDOTDIR", shell_integration_directory, 1);
        }
        char login_name[256];
        snprintf(login_name, sizeof(login_name), "-%s", name);
        setenv("TERM", "xterm-256color", 1);
        setenv("COLORTERM", "truecolor", 1);
        execl(shell, login_name, (char *)NULL);
        _exit(127);
    }
    fcntl(s->master_fd, F_SETFL, fcntl(s->master_fd, F_GETFL) | O_NONBLOCK);
    s->running = true;
    s->dirty = true;
    api.terminal_set(s->terminal, 1, s);
    api.terminal_set(s->terminal, 2, (const void *)write_pty_reply);
    api.terminal_resize(s->terminal, cols, rows, 9, 18);
    set_error(error, NULL);
    return s;
}

void gt_session_destroy(GTSession *s) {
    if (!s) return;
    if (s->master_fd >= 0) close(s->master_fd);
    if (s->running && s->child > 0) kill(s->child, SIGHUP);
    if (s->cells) api.cells_free(s->cells);
    if (s->mouse_event) api.mouse_event_free(s->mouse_event);
    if (s->mouse_encoder) api.mouse_encoder_free(s->mouse_encoder);
    if (s->images) api.image_iter_free(s->images);
    if (s->rows) api.row_free(s->rows);
    if (s->render) api.render_free(s->render);
    if (s->terminal) api.terminal_free(s->terminal);
    free(s->cell_buffer);
    free(s->row_semantics);
    free(s->row_versions);
    free(s->image_buffer);
    free(s->command_output);
    free(s);
}

int gt_session_duplicate_pty(GTSession *s) {
    return s ? fcntl(s->master_fd, F_DUPFD_CLOEXEC, 0) : -1;
}

static bool poll_session(GTSession *s, size_t max_bytes) {
    if (!s) return false;
    uint8_t buffer[32768];
    bool changed = false;
    size_t bytes_read = 0;
    while (bytes_read < max_bytes) {
        size_t remaining = max_bytes - bytes_read;
        size_t requested = remaining < sizeof(buffer) ? remaining : sizeof(buffer);
        ssize_t count = read(s->master_fd, buffer, requested);
        if (count > 0) {
            api.terminal_write(s->terminal, buffer, (size_t)count);
            int active_screen = 0;
            if (api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN,
                                 &active_screen) == GHOSTTY_SUCCESS &&
                active_screen != GHOSTTY_TERMINAL_SCREEN_ALTERNATE) {
                capture_command_output(s, buffer, (size_t)count);
            }
            bytes_read += (size_t)count;
            changed = true;
            continue;
        }
        if (count < 0 && errno == EINTR) continue;
        if (count == 0 || (count < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) {
            s->running = false;
        }
        break;
    }
    if (s->child > 0) {
        int status = 0;
        pid_t result = waitpid(s->child, &status, WNOHANG);
        if (result == s->child) {
            s->running = false;
            s->exit_status = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
            s->child = 0;
            changed = true;
        }
    }
    s->dirty |= changed;
    return changed;
}

bool gt_session_poll(GTSession *s) {
    return poll_session(s, SIZE_MAX);
}

bool gt_session_poll_budgeted(GTSession *s, size_t max_bytes) {
    if (max_bytes == 0) return false;
    return poll_session(s, max_bytes);
}

static GhosttyColorRgb fallback_fg(void) { return (GhosttyColorRgb){210, 225, 234}; }
static GhosttyColorRgb fallback_bg(void) { return (GhosttyColorRgb){6, 17, 24}; }

static size_t collect_images(GTSession *s) {
    if (api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_IMAGE_ITERATOR,
                       &s->images) != GHOSTTY_SUCCESS) return 0;
    GhosttyKittyGraphics graphics = NULL;
    if (api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS,
                         &graphics) != GHOSTTY_SUCCESS || !graphics) return 0;

    size_t count = 0;
    while (api.image_iter_next(s->images)) {
        int protocol = -1;
        GTImage image = {0};
        int placement_keys[] = {
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PROTOCOL,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_ID,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_KITTY_PLACEMENT_ID,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_LAYER,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_Z,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_COL,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_X,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_Y,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT,
        };
        void *placement_values[] = {
            &protocol, &image.image_id, &image.placement_id, &image.layer,
            &image.z, &image.viewport_col, &image.viewport_row,
            &image.cell_offset_x, &image.cell_offset_y,
            &image.pixel_width, &image.pixel_height,
            &image.source_x, &image.source_y,
            &image.source_width, &image.source_height,
        };
        size_t placement_count = sizeof(placement_keys) / sizeof(placement_keys[0]);
        if (api.image_get_multi(s->images, placement_count, placement_keys,
                                placement_values, NULL) != GHOSTTY_SUCCESS ||
            protocol != GHOSTTY_IMAGE_PROTOCOL_KITTY) continue;

        GhosttyKittyGraphicsImage handle = api.kitty_image(graphics, image.image_id);
        if (!handle) continue;
        GhosttyString pixels = {0};
        int image_keys[] = {
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_FORMAT,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_PIXELS,
        };
        void *image_values[] = {
            &image.image_width, &image.image_height, &image.pixel_format, &pixels,
        };
        if (api.kitty_image_get_multi(handle, 4, image_keys, image_values, NULL) !=
                GHOSTTY_SUCCESS || !pixels.ptr || !pixels.len) continue;
        image.pixels = pixels.ptr;
        image.pixels_len = pixels.len;

        if (count == s->image_capacity) {
            size_t capacity = s->image_capacity ? s->image_capacity * 2 : 16;
            GTImage *next = realloc(s->image_buffer, capacity * sizeof(GTImage));
            if (!next) break;
            s->image_buffer = next;
            s->image_capacity = capacity;
        }
        s->image_buffer[count++] = image;
    }
    return count;
}

const GTFrame *gt_session_frame(GTSession *s) {
    if (!s) return NULL;
    if (!s->dirty && s->frame.cells) return &s->frame;
    if (api.render_update(s->render, s->terminal) != GHOSTTY_SUCCESS) return NULL;

    uint16_t cols = 0, rows = 0;
    GhosttyRenderStateColors colors = {0}; colors.size = sizeof(colors);
    GhosttyRenderStateCursor cursor = {0}; cursor.size = sizeof(cursor);
    if (api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_COLS, &cols) != GHOSTTY_SUCCESS ||
        api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows) != GHOSTTY_SUCCESS) return NULL;
    if (api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) != GHOSTTY_SUCCESS) {
        colors.foreground = fallback_fg(); colors.background = fallback_bg();
    }
    api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor);
    int active_screen = 0;
    api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &active_screen);
    bool alternate_screen = active_screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE;

    size_t needed = (size_t)cols * rows;
    if (needed > s->cell_capacity) {
        GTCell *next = realloc(s->cell_buffer, needed * sizeof(GTCell));
        if (!next) return NULL;
        s->cell_buffer = next;
        s->cell_capacity = needed;
    }
    if (rows > s->row_capacity) {
        uint8_t *next = realloc(s->row_semantics, rows);
        if (!next) return NULL;
        s->row_semantics = next;
        uint64_t *versions = realloc(s->row_versions, rows * sizeof(uint64_t));
        if (!versions) return NULL;
        s->row_versions = versions;
        s->row_capacity = rows;
    }
    int dirty = GHOSTTY_RENDER_STATE_DIRTY_FULL;
    bool rebuild_all = !api.render_clean || !s->frame.cells ||
        cols != s->frame.cols || rows != s->frame.rows ||
        alternate_screen != s->frame.alternate_screen ||
        memcmp(&colors.foreground, &s->frame_foreground, sizeof(GhosttyColorRgb)) != 0 ||
        memcmp(&colors.background, &s->frame_background, sizeof(GhosttyColorRgb)) != 0 ||
        api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty) != GHOSTTY_SUCCESS ||
        dirty == GHOSTTY_RENDER_STATE_DIRTY_FULL;
    if (api.render_get(s->render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &s->rows) != GHOSTTY_SUCCESS) return NULL;
    for (uint16_t y = 0; y < rows && api.row_next(s->rows); y++) {
        bool row_dirty = true;
        if (!rebuild_all &&
            api.row_get(s->rows, GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &row_dirty) == GHOSTTY_SUCCESS &&
            !row_dirty) continue;

        GTCell *row = &s->cell_buffer[(size_t)y * cols];
        memset(row, 0, cols * sizeof(GTCell));
        s->row_semantics[y] = 0;
        s->row_versions[y] = ++s->row_version;
        if (!alternate_screen) {
            GhosttyRowRaw raw_row = 0;
            if (api.row_get(s->rows, GHOSTTY_RENDER_STATE_ROW_DATA_RAW, &raw_row) == GHOSTTY_SUCCESS) {
                int semantic = 0;
                if (api.screen_row_get(raw_row, GHOSTTY_ROW_DATA_SEMANTIC_PROMPT, &semantic) == GHOSTTY_SUCCESS) {
                    s->row_semantics[y] = (uint8_t)semantic;
                }
            }
        }
        if (api.row_get(s->rows, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &s->cells) != GHOSTTY_SUCCESS) continue;
        for (uint16_t x = 0; x < cols && api.cells_next(s->cells); x++) {
            GTCell *out = &row[x];
            GhosttyBuffer text = {.ptr = out->text, .cap = sizeof(out->text), .len = 0};
            GhosttyStyle style = {0};
            GhosttyColorRgb fg = colors.foreground, bg = colors.background;
            GhosttyCellRaw raw = 0;
            api.cells_get(s->cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &text);
            api.cells_get(s->cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
            if (!alternate_screen &&
                api.cells_get(s->cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) == GHOSTTY_SUCCESS) {
                int semantic = 0;
                if (api.cell_get(raw, 9, &semantic) == GHOSTTY_SUCCESS) {
                    out->semantic_content = (uint8_t)semantic;
                }
            }
            if (api.cells_get(s->cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg) == GHOSTTY_NO_VALUE) fg = colors.foreground;
            if (api.cells_get(s->cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg) == GHOSTTY_NO_VALUE) bg = colors.background;
            if (style.flags & GT_STYLE_INVERSE) {
                GhosttyColorRgb swap = fg; fg = bg; bg = swap;
            }
            out->text_len = (uint8_t)(text.len > sizeof(out->text) ? sizeof(out->text) : text.len);
            out->fg_r = fg.r; out->fg_g = fg.g; out->fg_b = fg.b;
            out->bg_r = bg.r; out->bg_g = bg.g; out->bg_b = bg.b;
            out->style = style.flags;
        }
    }
    if (api.render_clean) api.render_clean(s->render);
    s->frame_foreground = colors.foreground;
    s->frame_background = colors.background;

    GhosttyString title = {0};
    if (api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_TITLE, &title) == GHOSTTY_SUCCESS && title.ptr) {
        size_t count = title.len < sizeof(s->title) - 1 ? title.len : sizeof(s->title) - 1;
        memcpy(s->title, title.ptr, count); s->title[count] = 0;
    } else {
        strcpy(s->title, "Shell");
    }
    if (!alternate_screen) {
        struct proc_vnodepathinfo path_info = {0};
        int path_info_size = proc_pidinfo(s->child, PROC_PIDVNODEPATHINFO, 0,
                                         &path_info, sizeof(path_info));
        if (path_info_size == sizeof(path_info) && path_info.pvi_cdir.vip_path[0]) {
            snprintf(s->working_directory, sizeof(s->working_directory), "%s",
                     path_info.pvi_cdir.vip_path);
        } else {
            GhosttyString working_directory = {0};
            if (api.terminal_get(s->terminal, 13, &working_directory) == GHOSTTY_SUCCESS && working_directory.ptr) {
                size_t count = working_directory.len < sizeof(s->working_directory) - 1
                    ? working_directory.len : sizeof(s->working_directory) - 1;
                memcpy(s->working_directory, working_directory.ptr, count);
                s->working_directory[count] = 0;
            } else {
                s->working_directory[0] = 0;
            }
        }
    }
    GhosttyColorRgb cursor_color = colors.cursor_has_value ? colors.cursor : colors.foreground;
    GhosttyTerminalScrollbar scrollbar = {0};
    api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &scrollbar);
    bool mouse_reporting = false;
    bool cursor_at_prompt = false;
    GhosttyTerminalModeConfig focus_mode = {
        .mode = GHOSTTY_MODE_FOCUS_EVENT,
        .value = false,
    };
    GhosttyTerminalModeConfig paste_mode = {
        .mode = GHOSTTY_MODE_BRACKETED_PASTE,
        .value = false,
    };
    api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &mouse_reporting);
    api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_CURSOR_AT_PROMPT, &cursor_at_prompt);
    bool focus_reporting = api.terminal_get(
        s->terminal,
        GHOSTTY_TERMINAL_DATA_MODE,
        &focus_mode
    ) == GHOSTTY_SUCCESS && focus_mode.value;
    bool bracketed_paste = api.terminal_get(
        s->terminal,
        GHOSTTY_TERMINAL_DATA_MODE,
        &paste_mode
    ) == GHOSTTY_SUCCESS && paste_mode.value;
    size_t image_count = collect_images(s);
    s->frame = (GTFrame){
        .cols = cols, .rows = rows,
        .cursor_x = cursor.viewport_has_value ? cursor.viewport_x : 0,
        .cursor_y = cursor.viewport_has_value ? cursor.viewport_y : 0,
        .cursor_visible = cursor.viewport_has_value && cursor.visible,
        .cursor_r = cursor_color.r, .cursor_g = cursor_color.g, .cursor_b = cursor_color.b,
        .cells = s->cell_buffer, .row_semantics = s->row_semantics, .row_versions = s->row_versions,
        .images = s->image_buffer, .image_count = image_count, .title = s->title,
        .working_directory = s->working_directory,
        .scroll_total = scrollbar.total,
        .scroll_offset = scrollbar.offset,
        .scroll_length = scrollbar.len,
        .alternate_screen = alternate_screen,
        .mouse_reporting = mouse_reporting,
        .focus_reporting = focus_reporting,
        .cursor_at_prompt = cursor_at_prompt,
        .bracketed_paste = bracketed_paste,
    };
    s->dirty = false;
    return &s->frame;
}

bool gt_session_write(GTSession *s, const uint8_t *bytes, size_t len) {
    if (!s || s->master_fd < 0 || !bytes) return false;
    size_t sent = 0;
    while (sent < len) {
        ssize_t count = write(s->master_fd, bytes + sent, len - sent);
        if (count > 0) sent += (size_t)count;
        else if (errno != EINTR) return false;
    }
    return true;
}

bool gt_session_set_echo(GTSession *s, bool enabled) {
    if (!s || s->master_fd < 0) return false;
    struct termios attributes;
    if (tcgetattr(s->master_fd, &attributes) != 0) return false;
    if (enabled) attributes.c_lflag |= ECHO;
    else attributes.c_lflag &= (tcflag_t)~ECHO;
    return tcsetattr(s->master_fd, TCSANOW, &attributes) == 0;
}

bool gt_session_send_mouse(GTSession *s, int action, int button,
                           uint16_t modifiers, float x, float y,
                           uint32_t screen_width, uint32_t screen_height,
                           uint32_t cell_width, uint32_t cell_height,
                           uint32_t padding_left, uint32_t padding_top,
                           bool any_button_pressed) {
    if (!s || !s->terminal || !s->mouse_encoder || !s->mouse_event ||
        !cell_width || !cell_height) return false;

    bool mouse_reporting = false;
    if (api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING,
                         &mouse_reporting) != GHOSTTY_SUCCESS || !mouse_reporting) return false;
    if (api.mouse_encoder_set_from_terminal(s->mouse_encoder, s->terminal) != GHOSTTY_SUCCESS) {
        return false;
    }
    GhosttyMouseEncoderSize size = {
        .size = sizeof(size),
        .screen_width = screen_width,
        .screen_height = screen_height,
        .cell_width = cell_width,
        .cell_height = cell_height,
        .padding_top = padding_top,
        .padding_bottom = 0,
        .padding_right = 0,
        .padding_left = padding_left,
    };
    bool track_last_cell = true;
    if (api.mouse_encoder_set(s->mouse_encoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size) !=
            GHOSTTY_SUCCESS ||
        api.mouse_encoder_set(s->mouse_encoder,
                              GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED,
                              &any_button_pressed) != GHOSTTY_SUCCESS ||
        api.mouse_encoder_set(s->mouse_encoder,
                              GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL,
                              &track_last_cell) != GHOSTTY_SUCCESS ||
        api.mouse_event_set_action(s->mouse_event, action) != GHOSTTY_SUCCESS ||
        api.mouse_event_set_mods(s->mouse_event, modifiers) != GHOSTTY_SUCCESS ||
        api.mouse_event_set_position(s->mouse_event, (GhosttyMousePosition){x, y}) !=
            GHOSTTY_SUCCESS) return false;
    GhosttyResult button_result = button == GT_MOUSE_BUTTON_NONE
        ? api.mouse_event_clear_button(s->mouse_event)
        : api.mouse_event_set_button(s->mouse_event, button);
    if (button_result != GHOSTTY_SUCCESS) return false;

    uint8_t buffer[128];
    size_t written = 0;
    if (api.mouse_encoder_encode(s->mouse_encoder, s->mouse_event, buffer,
                                 sizeof(buffer), &written) != GHOSTTY_SUCCESS) return false;
    return written == 0 || gt_session_write(s, buffer, written);
}

bool gt_session_send_focus(GTSession *s, bool focused) {
    if (!s || !s->terminal) return false;
    GhosttyTerminalModeConfig mode = {
        .mode = GHOSTTY_MODE_FOCUS_EVENT,
        .value = false,
    };
    if (api.terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_MODE, &mode) !=
            GHOSTTY_SUCCESS || !mode.value) return false;
    const uint8_t focus_in[] = "\033[I";
    const uint8_t focus_out[] = "\033[O";
    return focused
        ? gt_session_write(s, focus_in, sizeof(focus_in) - 1)
        : gt_session_write(s, focus_out, sizeof(focus_out) - 1);
}

bool gt_session_feed_output(GTSession *s, const uint8_t *bytes, size_t len) {
    if (!s || !s->terminal || !bytes) return false;
    api.terminal_write(s->terminal, bytes, len);
    s->dirty = true;
    return true;
}

static void write_semantic_marker(GTSession *s, const char *marker) {
    if (!s || !s->terminal || !marker) return;
    api.terminal_write(s->terminal, (const uint8_t *)marker, strlen(marker));
    s->dirty = true;
}

void gt_session_mark_input(GTSession *s) {
    if (s) s->capturing_command_output = false;
    /* P marks the prompt at the current cursor. A would request a fresh line,
       which is only appropriate when emitted by the shell before its prompt. */
    write_semantic_marker(s, "\033]133;D\007\033]133;P\007\033]133;B\007");
}

void gt_session_mark_output(GTSession *s) {
    /* The marker is injected directly into the parser while typed characters
       are echoed asynchronously by the PTY. Drain that echo before changing
       semantic state so the command remains tagged as input. */
    if (s && s->master_fd >= 0) {
        struct pollfd descriptor = {.fd = s->master_fd, .events = POLLIN};
        bool drained_input = false;
        for (int attempt = 0; attempt < 4; attempt++) {
            descriptor.revents = 0;
            if (poll(&descriptor, 1, 15) > 0 && (descriptor.revents & POLLIN)) {
                gt_session_poll(s);
                drained_input = true;
            } else if (drained_input) {
                break;
            }
        }
    }
    if (s) {
        s->command_output_len = 0;
        s->capturing_command_output = true;
    }
    write_semantic_marker(s, "\033]133;C\007");
}

size_t gt_session_command_output(GTSession *s, uint8_t *buffer, size_t capacity) {
    if (!s) return 0;
    if (buffer && capacity) {
        size_t count = s->command_output_len < capacity ? s->command_output_len : capacity;
        memcpy(buffer, s->command_output, count);
    }
    return s->command_output_len;
}

bool gt_session_scroll(GTSession *s, intptr_t rows) {
    if (!s || !rows) return false;
    GhosttyTerminalScrollViewport behavior = {
        .tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA,
        .value = {.delta = rows},
    };
    bool ok = api.terminal_scroll_viewport(s->terminal, behavior) == GHOSTTY_SUCCESS;
    s->dirty |= ok;
    return ok;
}

bool gt_session_scroll_to_bottom(GTSession *s) {
    if (!s) return false;
    GhosttyTerminalScrollViewport behavior = {
        .tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM,
        .value = {.delta = 0},
    };
    bool ok = api.terminal_scroll_viewport(s->terminal, behavior) == GHOSTTY_SUCCESS;
    s->dirty |= ok;
    return ok;
}

bool gt_session_resize(GTSession *s, uint16_t cols, uint16_t rows, uint32_t cw, uint32_t ch) {
    if (!s || !cols || !rows) return false;
    struct winsize ws = {.ws_row = rows, .ws_col = cols,
                         .ws_xpixel = (uint16_t)(cols * cw), .ws_ypixel = (uint16_t)(rows * ch)};
    ioctl(s->master_fd, TIOCSWINSZ, &ws);
    bool ok = api.terminal_resize(s->terminal, cols, rows, cw, ch) == GHOSTTY_SUCCESS;
    s->dirty = true;
    return ok;
}

bool gt_session_is_running(GTSession *s) { return s && s->running; }
int gt_session_exit_status(GTSession *s) { return s ? s->exit_status : -1; }
