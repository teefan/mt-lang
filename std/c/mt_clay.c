/* mt_clay.c — the single translation unit that compiles Clay.
 *
 * This is the only place in the tree that includes clay.h, and the only place
 * that calls Clay's `Clay__*` functions (the bodies behind CLAY(), CLAY_ID()
 * and friends).  Everything it needs from clay.h's implementation section —
 * the two context fields it inspects and the two default-limit globals it
 * sets — is listed in docs/clay.md under "Pin audit"; re-check that list on
 * every pin bump.
 */
#define CLAY_IMPLEMENTATION
#include "clay.h"

#include "mt_clay.h"

#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
#define MT_CLAY_PRINTF(format_index, args_index) __attribute__((format(printf, format_index, args_index)))
#else
#define MT_CLAY_PRINTF(format_index, args_index)
#endif

#define MT_CLAY_MAGIC 0x314C5943u /* "CYL1" */
#define MT_CLAY_DEFAULT_MAX_ELEMENTS 8192
#define MT_CLAY_DEFAULT_MAX_WORDS 16384
#define MT_CLAY_DEFAULT_FRAME_BYTES (1024u * 1024u)
#define MT_CLAY_MIN_MAX_ELEMENTS 8
#define MT_CLAY_MIN_MAX_WORDS 64
#define MT_CLAY_MAX_NAME_LENGTH 65535
#define MT_CLAY_BLOCK_BYTES (16u * 1024u)
#define MT_CLAY_ARENA_ALIGN 64u

/* ── frame store ────────────────────────────────────────────────────────────
 * Text and ID names are copied here for the life of one frame.  Blocks are
 * chained, never resized and never moved, so a slice Clay holds into an
 * earlier copy stays valid while later ones are added.  The store keeps its
 * blocks across frames and rewinds them at mt_clay_begin.
 */
typedef struct MtClayBlock {
    struct MtClayBlock *next;
    uint32_t capacity;
    uint32_t used;
    /* payload follows, 16-byte aligned */
} MtClayBlock;

#define MT_CLAY_BLOCK_HEADER_BYTES (((uint32_t)sizeof(MtClayBlock) + 15u) & ~15u)

typedef struct MtClayStore {
    MtClayBlock *head;
    MtClayBlock *cursor;
    uint32_t limit;
    uint32_t owned;
} MtClayStore;

struct MtClayContext {
    uint32_t magic;
    int32_t state;
    int32_t depth;
    uint32_t generation;
    /* first error of the current or most recent failed frame */
    int32_t error;
    int32_t error_clay_kind;
    int32_t error_text_length;
    char error_text[MT_CLAY_ERROR_TEXT_MAX];
    /* limits, kept for diagnostics */
    int32_t max_elements;
    /* Clay */
    Clay_Context *clay;
    void *arena_memory;
    uint32_t arena_capacity;
    Clay_RenderCommandArray commands;
    float dt;
    uint8_t skip_scroll;
    /* measurement */
    MtClayMeasure measure;
    void *measure_user;
    int32_t in_measure;
    /* frame store */
    MtClayStore store;
};

/* The one live owner.  Compared by address only, never through a stale handle. */
static MtClayContext *mt_clay__owner;

static void mt_clay__discard_frame(MtClayContext *ctx);
static void mt_clay__release_memory(MtClayContext *ctx);

/* ── small helpers ────────────────────────────────────────────────────────── */

/* Finite check without libm: a float is finite unless its exponent bits are
 * all ones (infinity or NaN). */
static int mt_clay__finite(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    return (bits & 0x7F800000u) != 0x7F800000u;
}

static uint8_t *mt_clay__block_bytes(MtClayBlock *block) {
    return (uint8_t *)block + MT_CLAY_BLOCK_HEADER_BYTES;
}

static MtClayBlock *mt_clay__block_new(uint32_t capacity) {
    MtClayBlock *block = (MtClayBlock *)malloc((size_t)MT_CLAY_BLOCK_HEADER_BYTES + capacity);
    if (block == NULL) {
        return NULL;
    }
    block->next = NULL;
    block->capacity = capacity;
    block->used = 0;
    return block;
}

static void mt_clay__store_release(MtClayStore *store) {
    MtClayBlock *block = store->head;
    while (block != NULL) {
        MtClayBlock *next = block->next;
        free(block);
        block = next;
    }
    store->head = NULL;
    store->cursor = NULL;
    store->owned = 0;
}

static void mt_clay__store_rewind(MtClayStore *store) {
    MtClayBlock *block = store->head;
    while (block != NULL) {
        block->used = 0;
        block = block->next;
    }
    store->cursor = store->head;
}

/* Copies `length` bytes into the frame store.  Returns NULL when the store's
 * byte limit would be exceeded (or on allocation failure). */
static const uint8_t *mt_clay__store_copy(MtClayStore *store, const void *source, int32_t length) {
    uint32_t size = (uint32_t)length;
    MtClayBlock *block = store->cursor;
    uint32_t capacity;
    MtClayBlock *fresh;
    while (block != NULL) {
        if (block->capacity - block->used >= size) {
            uint8_t *out = mt_clay__block_bytes(block) + block->used;
            if (size > 0) {
                memcpy(out, source, size);
            }
            block->used += size;
            store->cursor = block;
            return out;
        }
        block = block->next;
    }
    /* No owned block fits: add one after the cursor so the next copy continues
       in it.  Blocks are only ever appended, so live slices never move. */
    capacity = size > MT_CLAY_BLOCK_BYTES ? size : MT_CLAY_BLOCK_BYTES;
    if (capacity > store->limit - store->owned) {
        return NULL;
    }
    fresh = mt_clay__block_new(capacity);
    if (fresh == NULL) {
        return NULL;
    }
    if (store->cursor == NULL) {
        fresh->next = store->head;
        store->head = fresh;
    } else {
        fresh->next = store->cursor->next;
        store->cursor->next = fresh;
    }
    store->owned += capacity;
    store->cursor = fresh;
    if (size > 0) {
        memcpy(mt_clay__block_bytes(fresh), source, size);
    }
    fresh->used = size;
    return mt_clay__block_bytes(fresh);
}

/* Copies `length` bytes into `out`, never more than `capacity`, and reports
 * the full length either way. */
static void mt_clay__copy_out(uint8_t *out, int32_t capacity, const void *source, int32_t length, int32_t *out_length) {
    *out_length = length;
    if (out != NULL && capacity > 0 && length > 0) {
        memcpy(out, source, (size_t)(length < capacity ? length : capacity));
    }
}

static Clay_Color mt_clay__color(MtClayColor color) {
    Clay_Color out = { color.r, color.g, color.b, color.a };
    return out;
}

static MtClayColor mt_clay__take_color(Clay_Color color) {
    MtClayColor out = { color.r, color.g, color.b, color.a };
    return out;
}

static int mt_clay__color_ok(MtClayColor color) {
    return mt_clay__finite(color.r) && mt_clay__finite(color.g) && mt_clay__finite(color.b) && mt_clay__finite(color.a);
}

/* ── errors ───────────────────────────────────────────────────────────────── */

/* Keeps the first error of a frame; later ones are dropped. */
static void mt_clay__record(MtClayContext *ctx, int32_t code, int32_t clay_kind, const char *text, int32_t length) {
    if (ctx->error != MT_CLAY_OK) {
        return;
    }
    ctx->error = code;
    ctx->error_clay_kind = clay_kind;
    mt_clay__copy_out((uint8_t *)ctx->error_text, MT_CLAY_ERROR_TEXT_MAX, text, length, &ctx->error_text_length);
}

static void mt_clay__record_str(MtClayContext *ctx, int32_t code, int32_t clay_kind, const char *text) {
    mt_clay__record(ctx, code, clay_kind, text, (int32_t)strlen(text));
}

/* A frame that did not complete is unusable: mark it failed and reset Clay
   so the next mt_clay_begin starts from a pristine frame. */
static void mt_clay__discard_frame(MtClayContext *ctx) {
    ctx->state = MT_CLAY_STATE_FAILED;
    ctx->depth = 0;
    ctx->commands.length = 0;
    ctx->commands.internalArray = NULL;
    /* A frame that failed before mt_clay_end never ran Clay_EndLayout, so
       Clay's element tree is incomplete: children are counted on elements
       whose child list was never linked, which Clay's pointer walk would
       dereference.  Clay_BeginLayout is the one call that resets that state
       without walking the tree, and it leaves a pristine frame behind. */
    Clay_BeginLayout();
    ctx->skip_scroll = 1;
}

/* Fails the current frame with a formatted diagnostic.  Only called from the
 * adapter's own control flow, never from inside Clay or a callback. */
static int32_t MT_CLAY_PRINTF(4, 5) mt_clay__fail(MtClayContext *ctx, int32_t code, int32_t clay_kind, const char *format, ...) {
    if (ctx->error == MT_CLAY_OK) {
        char text[MT_CLAY_ERROR_TEXT_MAX];
        va_list args;
        int32_t length;
        va_start(args, format);
        length = vsnprintf(text, sizeof text, format, args);
        va_end(args);
        mt_clay__record(ctx, code, clay_kind, text, length < 0 ? 0 : length);
    }
    mt_clay__discard_frame(ctx);
    return code;
}

/* Clay reported an error through the handler while an adapter call was
 * running.  The handler only recorded it (it may run deep inside Clay); the
 * frame is discarded here, back in the adapter's own control flow. */
static int32_t mt_clay__fail_recorded(MtClayContext *ctx) {
    int32_t code = ctx->error;
    mt_clay__discard_frame(ctx);
    return code;
}

static void mt_clay__on_clay_error(Clay_ErrorData data) {
    MtClayContext *ctx = (MtClayContext *)data.userData;
    int32_t kind;
    switch (data.errorType) {
        case CLAY_ERROR_TYPE_TEXT_MEASUREMENT_FUNCTION_NOT_PROVIDED:
            kind = MT_CLAY_CLAY_ERROR_TEXT_MEASUREMENT_FUNCTION_NOT_PROVIDED;
            break;
        case CLAY_ERROR_TYPE_ARENA_CAPACITY_EXCEEDED:
            kind = MT_CLAY_CLAY_ERROR_ARENA_CAPACITY_EXCEEDED;
            break;
        case CLAY_ERROR_TYPE_ELEMENTS_CAPACITY_EXCEEDED:
            kind = MT_CLAY_CLAY_ERROR_ELEMENTS_CAPACITY_EXCEEDED;
            break;
        case CLAY_ERROR_TYPE_TEXT_MEASUREMENT_CAPACITY_EXCEEDED:
            kind = MT_CLAY_CLAY_ERROR_TEXT_MEASUREMENT_CAPACITY_EXCEEDED;
            break;
        case CLAY_ERROR_TYPE_DUPLICATE_ID:
            kind = MT_CLAY_CLAY_ERROR_DUPLICATE_ID;
            break;
        case CLAY_ERROR_TYPE_FLOATING_CONTAINER_PARENT_NOT_FOUND:
            kind = MT_CLAY_CLAY_ERROR_FLOATING_CONTAINER_PARENT_NOT_FOUND;
            break;
        case CLAY_ERROR_TYPE_PERCENTAGE_OVER_1:
            kind = MT_CLAY_CLAY_ERROR_PERCENTAGE_OVER_1;
            break;
        case CLAY_ERROR_TYPE_UNBALANCED_OPEN_CLOSE:
            kind = MT_CLAY_CLAY_ERROR_UNBALANCED_OPEN_CLOSE;
            break;
        case CLAY_ERROR_TYPE_HASH_MAP_CAPACITY_EXCEEDED:
            kind = MT_CLAY_CLAY_ERROR_HASH_MAP_CAPACITY_EXCEEDED;
            break;
        default:
            kind = MT_CLAY_CLAY_ERROR_INTERNAL_ERROR;
            break;
    }
    /* errorText is length-delimited; it is never treated as a C string. */
    mt_clay__record(ctx, MT_CLAY_ERROR_CLAY, kind, data.errorText.chars, data.errorText.length);
}

/* ── entry checks ─────────────────────────────────────────────────────────── */

/* 0 when `ctx` is the live owner and no measure callback is running.  The
 * owner test reads no memory through `ctx`, so a stale copy is harmless. */
static int32_t mt_clay__enter(MtClayContext *ctx) {
    if (ctx == NULL || ctx != mt_clay__owner || ctx->magic != MT_CLAY_MAGIC) {
        return MT_CLAY_ERROR_NOT_OWNER;
    }
    if (ctx->in_measure) {
        /* Only recorded: a Clay call is still on the stack above the callback
           and must not have its frame reset underneath it.  The adapter call
           that invoked the callback sees the error and fails the frame. */
        mt_clay__record_str(ctx, MT_CLAY_ERROR_REENTRY, 0, "a measure callback called back into the Clay adapter");
        return MT_CLAY_ERROR_REENTRY;
    }
    return MT_CLAY_OK;
}

static int32_t mt_clay__require_building(MtClayContext *ctx) {
    if (ctx->state == MT_CLAY_STATE_FAILED) {
        return MT_CLAY_ERROR_FRAME_FAILED;
    }
    if (ctx->state != MT_CLAY_STATE_BUILDING) {
        return MT_CLAY_ERROR_WRONG_STATE;
    }
    return MT_CLAY_OK;
}

static int32_t mt_clay__require_commands(MtClayContext *ctx) {
    if (ctx->state == MT_CLAY_STATE_FAILED) {
        return MT_CLAY_ERROR_FRAME_FAILED;
    }
    if (ctx->state != MT_CLAY_STATE_COMMANDS) {
        return MT_CLAY_ERROR_WRONG_STATE;
    }
    return MT_CLAY_OK;
}

/* Queries answer from the last completed layout, so they work while a frame
 * is being built and after it ends, but not before the first frame. */
static int32_t mt_clay__require_layout(MtClayContext *ctx) {
    if (ctx->state == MT_CLAY_STATE_FAILED) {
        return MT_CLAY_ERROR_FRAME_FAILED;
    }
    if (ctx->state == MT_CLAY_STATE_READY) {
        return MT_CLAY_ERROR_WRONG_STATE;
    }
    return MT_CLAY_OK;
}

static int32_t mt_clay__validate_id(const MtClayId *id) {
    if (id == NULL || id->name == NULL || id->name_length < 0 || id->name_length > MT_CLAY_MAX_NAME_LENGTH) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    return MT_CLAY_OK;
}

/* Resolves the limits a config asks for (0 selects each default). */
static int32_t mt_clay__resolve_limits(int32_t max_elements, int32_t max_words, int32_t *out_elements, int32_t *out_words) {
    int32_t elements = max_elements != 0 ? max_elements : MT_CLAY_DEFAULT_MAX_ELEMENTS;
    int32_t words = max_words != 0 ? max_words : MT_CLAY_DEFAULT_MAX_WORDS;
    if (elements < MT_CLAY_MIN_MAX_ELEMENTS || elements > 1048576) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    /* Clay buckets its measurement cache by max_words / 32. */
    if (words < MT_CLAY_MIN_MAX_WORDS || words > 16777216) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_elements = elements;
    *out_words = words;
    return MT_CLAY_OK;
}

static int32_t mt_clay__validate_element(const MtClayElement *element) {
    const MtClaySizing *width = &element->width;
    const MtClaySizing *height = &element->height;
    if (width->mode < MT_CLAY_SIZING_FIT || width->mode > MT_CLAY_SIZING_FIXED
        || height->mode < MT_CLAY_SIZING_FIT || height->mode > MT_CLAY_SIZING_FIXED) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__finite(width->min) || width->min < 0.0f || !mt_clay__finite(width->max) || width->max < 0.0f
        || !mt_clay__finite(height->min) || height->min < 0.0f || !mt_clay__finite(height->max) || height->max < 0.0f
        || !mt_clay__finite(width->percent) || width->percent < 0.0f || width->percent > 1.0f
        || !mt_clay__finite(height->percent) || height->percent < 0.0f || height->percent > 1.0f) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__finite(element->corner_radius) || element->corner_radius < 0.0f) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (element->direction > MT_CLAY_DIRECTION_TOP_TO_BOTTOM
        || element->align_x > MT_CLAY_ALIGN_END || element->align_y > MT_CLAY_ALIGN_END) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__color_ok(element->background) || !mt_clay__color_ok(element->border_color)) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__finite(element->aspect_ratio) || element->aspect_ratio < 0.0f) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (element->attach_to > MT_CLAY_ATTACH_TO_ROOT || element->attach_element > MT_CLAY_ATTACH_RIGHT_BOTTOM
        || element->attach_parent > MT_CLAY_ATTACH_RIGHT_BOTTOM || element->pointer_passthrough > 1
        || element->clip_to_parent > 1) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (element->attach_to == MT_CLAY_ATTACH_TO_ELEMENT && mt_clay__validate_id(&element->parent) != MT_CLAY_OK) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    return MT_CLAY_OK;
}

/* True when Clay stopped accepting elements.  The pin reports this by
 * planting a placeholder text command instead of calling the error handler. */
static int mt_clay__elements_exceeded(MtClayContext *ctx) {
    return ctx->clay->booleanWarnings.maxElementsExceeded;
}

static int32_t mt_clay__fail_elements_exceeded(MtClayContext *ctx, const char *function) {
    return mt_clay__fail(ctx, MT_CLAY_ERROR_ELEMENTS_EXCEEDED, MT_CLAY_CLAY_ERROR_ELEMENTS_CAPACITY_EXCEEDED,
                         "%s: the layout declares more than the configured %d elements", function, ctx->max_elements);
}

/* ── initialization ───────────────────────────────────────────────────────── */

int32_t mt_clay_abi_version(void) {
    return MT_CLAY_ABI_VERSION;
}

void mt_clay_config_init(MtClayConfig *config, float width, float height) {
    memset(config, 0, sizeof *config);
    config->width = width;
    config->height = height;
}

void mt_clay_input_init(MtClayInput *input) {
    memset(input, 0, sizeof *input);
}

void mt_clay_element_init(MtClayElement *element) {
    memset(element, 0, sizeof *element);
    element->width.mode = MT_CLAY_SIZING_FIT;
    element->height.mode = MT_CLAY_SIZING_FIT;
    element->direction = MT_CLAY_DIRECTION_LEFT_TO_RIGHT;
    element->align_x = MT_CLAY_ALIGN_START;
    element->align_y = MT_CLAY_ALIGN_START;
}

void mt_clay_text_style_init(MtClayTextStyle *style) {
    memset(style, 0, sizeof *style);
    style->color.a = 255.0f;
    style->font_size = 16;
    style->wrap = MT_CLAY_WRAP_WORDS;
    style->align = MT_CLAY_ALIGN_START;
}

void mt_clay_command_init(MtClayCommand *command) {
    memset(command, 0, sizeof *command);
    command->kind = MT_CLAY_COMMAND_UNKNOWN;
    command->raw_kind = -1;
}

#define MT_CLAY_RECORD(type)                                  \
    layout->size = (uint32_t)sizeof(type);                    \
    layout->align = (uint32_t)_Alignof(type)

#define MT_CLAY_FIELD(type, field, field_type)                \
    do {                                                      \
        layout->offsets[count] = (uint32_t)offsetof(type, field); \
        layout->types[count] = (uint32_t)(field_type);        \
        count++;                                              \
    } while (0)

int32_t mt_clay_abi_layout(int32_t record, MtClayAbiLayout *out_layout) {
    uint32_t count = 0;
    MtClayAbiLayout *layout = out_layout;
    if (layout == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    memset(layout, 0, sizeof *layout);
    switch (record) {
        case MT_CLAY_ABI_VEC2:
            MT_CLAY_RECORD(MtClayVec2);
            MT_CLAY_FIELD(MtClayVec2, x, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayVec2, y, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_SIZE:
            MT_CLAY_RECORD(MtClaySize);
            MT_CLAY_FIELD(MtClaySize, width, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClaySize, height, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_RECT:
            MT_CLAY_RECORD(MtClayRect);
            MT_CLAY_FIELD(MtClayRect, x, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayRect, y, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayRect, width, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayRect, height, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_COLOR:
            MT_CLAY_RECORD(MtClayColor);
            MT_CLAY_FIELD(MtClayColor, r, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayColor, g, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayColor, b, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayColor, a, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_SIZING:
            MT_CLAY_RECORD(MtClaySizing);
            MT_CLAY_FIELD(MtClaySizing, mode, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClaySizing, min, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClaySizing, max, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClaySizing, percent, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_PADDING:
            MT_CLAY_RECORD(MtClayPadding);
            MT_CLAY_FIELD(MtClayPadding, left, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayPadding, right, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayPadding, top, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayPadding, bottom, MT_CLAY_TYPE_UINT16);
            break;
        case MT_CLAY_ABI_BORDER:
            MT_CLAY_RECORD(MtClayBorder);
            MT_CLAY_FIELD(MtClayBorder, left, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayBorder, right, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayBorder, top, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayBorder, bottom, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayBorder, between_children, MT_CLAY_TYPE_UINT16);
            break;
        case MT_CLAY_ABI_CONFIG:
            MT_CLAY_RECORD(MtClayConfig);
            MT_CLAY_FIELD(MtClayConfig, width, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayConfig, height, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayConfig, max_elements, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayConfig, max_words, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayConfig, frame_bytes, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayConfig, arena_bytes, MT_CLAY_TYPE_UINT32);
            break;
        case MT_CLAY_ABI_INPUT:
            MT_CLAY_RECORD(MtClayInput);
            MT_CLAY_FIELD(MtClayInput, viewport, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_SIZE);
            MT_CLAY_FIELD(MtClayInput, pointer, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_VEC2);
            MT_CLAY_FIELD(MtClayInput, wheel, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_VEC2);
            MT_CLAY_FIELD(MtClayInput, dt, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayInput, pointer_down, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayInput, drag_scrolling, MT_CLAY_TYPE_UINT8);
            break;
        case MT_CLAY_ABI_ELEMENT:
            MT_CLAY_RECORD(MtClayElement);
            MT_CLAY_FIELD(MtClayElement, background, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_COLOR);
            MT_CLAY_FIELD(MtClayElement, border_color, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_COLOR);
            MT_CLAY_FIELD(MtClayElement, border, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_BORDER);
            MT_CLAY_FIELD(MtClayElement, width, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_SIZING);
            MT_CLAY_FIELD(MtClayElement, height, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_SIZING);
            MT_CLAY_FIELD(MtClayElement, padding, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_PADDING);
            MT_CLAY_FIELD(MtClayElement, image_key, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayElement, user_data, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayElement, corner_radius, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayElement, child_gap, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayElement, direction, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, align_x, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, align_y, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, clip_horizontal, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, clip_vertical, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, attach_to, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, attach_element, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, attach_parent, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, pointer_passthrough, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, clip_to_parent, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayElement, z_index, MT_CLAY_TYPE_INT16);
            MT_CLAY_FIELD(MtClayElement, attach_offset, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_VEC2);
            MT_CLAY_FIELD(MtClayElement, parent, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_ID);
            MT_CLAY_FIELD(MtClayElement, aspect_ratio, MT_CLAY_TYPE_FLOAT32);
            break;
        case MT_CLAY_ABI_TEXT_STYLE:
            MT_CLAY_RECORD(MtClayTextStyle);
            MT_CLAY_FIELD(MtClayTextStyle, color, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_COLOR);
            MT_CLAY_FIELD(MtClayTextStyle, user_data, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayTextStyle, font_id, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayTextStyle, font_size, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayTextStyle, letter_spacing, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayTextStyle, line_height, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayTextStyle, wrap, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayTextStyle, align, MT_CLAY_TYPE_UINT8);
            break;
        case MT_CLAY_ABI_ID:
            MT_CLAY_RECORD(MtClayId);
            MT_CLAY_FIELD(MtClayId, name, MT_CLAY_TYPE_POINTER);
            MT_CLAY_FIELD(MtClayId, name_length, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayId, index, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayId, indexed, MT_CLAY_TYPE_UINT8);
            break;
        case MT_CLAY_ABI_SCROLL:
            MT_CLAY_RECORD(MtClayScroll);
            MT_CLAY_FIELD(MtClayScroll, position, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_VEC2);
            MT_CLAY_FIELD(MtClayScroll, container, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_SIZE);
            MT_CLAY_FIELD(MtClayScroll, content, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_SIZE);
            MT_CLAY_FIELD(MtClayScroll, horizontal, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayScroll, vertical, MT_CLAY_TYPE_UINT8);
            break;
        case MT_CLAY_ABI_COMMAND:
            MT_CLAY_RECORD(MtClayCommand);
            MT_CLAY_FIELD(MtClayCommand, bounds, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_RECT);
            MT_CLAY_FIELD(MtClayCommand, color, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_COLOR);
            MT_CLAY_FIELD(MtClayCommand, border, MT_CLAY_TYPE_NESTED + MT_CLAY_ABI_BORDER);
            MT_CLAY_FIELD(MtClayCommand, id, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayCommand, user_data, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayCommand, image_key, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayCommand, corner_radius, MT_CLAY_TYPE_FLOAT32);
            MT_CLAY_FIELD(MtClayCommand, generation, MT_CLAY_TYPE_UINT32);
            MT_CLAY_FIELD(MtClayCommand, kind, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayCommand, raw_kind, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayCommand, z_index, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayCommand, text_length, MT_CLAY_TYPE_INT32);
            MT_CLAY_FIELD(MtClayCommand, font_id, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayCommand, font_size, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayCommand, letter_spacing, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayCommand, line_height, MT_CLAY_TYPE_UINT16);
            MT_CLAY_FIELD(MtClayCommand, clip_horizontal, MT_CLAY_TYPE_UINT8);
            MT_CLAY_FIELD(MtClayCommand, clip_vertical, MT_CLAY_TYPE_UINT8);
            break;
        default:
            return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    layout->field_count = count;
    return MT_CLAY_OK;
}

#undef MT_CLAY_FIELD
#undef MT_CLAY_RECORD

/* ── lifecycle ────────────────────────────────────────────────────────────── */

/* Undoes a context, after a failed initialization or at destroy.  Clay's
 * current context is cleared before its arena is released. */
static void mt_clay__release_memory(MtClayContext *ctx) {
    Clay_SetCurrentContext(NULL);
    mt_clay__store_release(&ctx->store);
    free(ctx->arena_memory);
    free(ctx);
}

int32_t mt_clay_min_arena_bytes(int32_t max_elements, int32_t max_words, uint32_t *out_bytes) {
    int32_t elements;
    int32_t words;
    int32_t saved_elements;
    int32_t saved_words;
    if (out_bytes == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    /* The minimum is a function of the live limits, which live in the current
       context when one exists; refuse to answer against someone else's. */
    if (mt_clay__owner != NULL) {
        return MT_CLAY_ERROR_ALREADY_OWNED;
    }
    if (Clay_GetCurrentContext() != NULL) {
        return MT_CLAY_ERROR_FOREIGN_CONTEXT;
    }
    if (mt_clay__resolve_limits(max_elements, max_words, &elements, &words) != MT_CLAY_OK) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    /* With no current context both setters write Clay's process defaults,
       which is exactly what Clay_MinMemorySize reads. */
    saved_elements = Clay__defaultMaxElementCount;
    saved_words = Clay__defaultMaxMeasureTextWordCacheCount;
    Clay_SetMaxElementCount(elements);
    Clay_SetMaxMeasureTextCacheWordCount(words);
    *out_bytes = Clay_MinMemorySize();
    Clay__defaultMaxElementCount = saved_elements;
    Clay__defaultMaxMeasureTextWordCacheCount = saved_words;
    return MT_CLAY_OK;
}

int32_t mt_clay_create(const MtClayConfig *config, MtClayContext **out_context) {
    int32_t elements;
    int32_t words;
    uint32_t required;
    uint32_t capacity;
    uint32_t frame_limit;
    uint32_t block_bytes;
    uint8_t *raw;
    uintptr_t aligned;
    Clay_Arena arena;
    Clay_ErrorHandler handler;
    MtClayContext *ctx;

    if (config == NULL || out_context == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_context = NULL;
    if (mt_clay__owner != NULL) {
        return MT_CLAY_ERROR_ALREADY_OWNED;
    }
    /* Clay keeps one current context and one measurement function per
       process.  A context made outside this adapter would have its limits
       inherited and its measurement function replaced here, so refuse it. */
    if (Clay_GetCurrentContext() != NULL) {
        return MT_CLAY_ERROR_FOREIGN_CONTEXT;
    }
    if (!mt_clay__finite(config->width) || config->width <= 0.0f || config->width > 1048576.0f
        || !mt_clay__finite(config->height) || config->height <= 0.0f || config->height > 1048576.0f) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (mt_clay__resolve_limits(config->max_elements, config->max_words, &elements, &words) != MT_CLAY_OK) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }

    /* Limits first, then the minimum for exactly those limits.  With no
       current context, Clay_Initialize takes its limits from the defaults the
       setters write and Clay_MinMemorySize reads. */
    Clay_SetMaxElementCount(elements);
    Clay_SetMaxMeasureTextCacheWordCount(words);
    required = Clay_MinMemorySize();
    capacity = config->arena_bytes != 0 ? config->arena_bytes : required;
    if (capacity < required) {
        return MT_CLAY_ERROR_ARENA_TOO_SMALL;
    }

    ctx = (MtClayContext *)calloc(1, sizeof *ctx);
    if (ctx == NULL) {
        return MT_CLAY_ERROR_OUT_OF_MEMORY;
    }
    ctx->magic = MT_CLAY_MAGIC;
    ctx->max_elements = elements;
    ctx->arena_capacity = capacity;
    /* Over-allocate and align by hand: C11 aligned_alloc and posix_memalign
       are not equally available on every supported target. */
    raw = (uint8_t *)malloc((size_t)capacity + MT_CLAY_ARENA_ALIGN);
    if (raw == NULL) {
        free(ctx);
        return MT_CLAY_ERROR_OUT_OF_MEMORY;
    }
    ctx->arena_memory = raw;
    aligned = ((uintptr_t)raw + (MT_CLAY_ARENA_ALIGN - 1u)) & ~(uintptr_t)(MT_CLAY_ARENA_ALIGN - 1u);
    arena = Clay_CreateArenaWithCapacityAndMemory(capacity, (void *)aligned);

    /* The handler receives this context, which already lives at its final
       heap address, so an initialization failure can be reported through it. */
    handler.errorHandlerFunction = mt_clay__on_clay_error;
    handler.userData = ctx;
    ctx->clay = Clay_Initialize(arena, (Clay_Dimensions){ config->width, config->height }, handler);
    if (ctx->clay == NULL || ctx->error != MT_CLAY_OK) {
        int32_t failed = ctx->error != MT_CLAY_OK ? MT_CLAY_ERROR_CLAY : MT_CLAY_ERROR_INIT_FAILED;
        mt_clay__release_memory(ctx);
        return failed;
    }

    frame_limit = config->frame_bytes != 0 ? config->frame_bytes : MT_CLAY_DEFAULT_FRAME_BYTES;
    block_bytes = frame_limit < MT_CLAY_BLOCK_BYTES ? frame_limit : MT_CLAY_BLOCK_BYTES;
    ctx->store.limit = frame_limit;
    ctx->store.head = mt_clay__block_new(block_bytes);
    if (ctx->store.head == NULL) {
        mt_clay__release_memory(ctx);
        return MT_CLAY_ERROR_OUT_OF_MEMORY;
    }
    ctx->store.owned = block_bytes;
    ctx->store.cursor = ctx->store.head;
    ctx->state = MT_CLAY_STATE_READY;
    mt_clay__owner = ctx;
    *out_context = ctx;
    return MT_CLAY_OK;
}

int32_t mt_clay_destroy(MtClayContext *ctx) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    /* The measurement function pointer is process-global; drop it so no
       callback can be invoked after this context is gone. */
    Clay_SetMeasureTextFunction(NULL, NULL);
    mt_clay__owner = NULL;
    mt_clay__release_memory(ctx);
    return MT_CLAY_OK;
}

int32_t mt_clay_state(MtClayContext *ctx, int32_t *out_state) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_state == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_state = ctx->state;
    return MT_CLAY_OK;
}

/* ── measurement ──────────────────────────────────────────────────────────── */

static Clay_Dimensions mt_clay__measure_trampoline(Clay_StringSlice text, Clay_TextElementConfig *config, void *userData) {
    MtClayContext *ctx = (MtClayContext *)userData;
    MtClaySize size = { 0.0f, 0.0f };
    Clay_Dimensions dimensions = { 0.0f, 0.0f };
    ctx->in_measure = 1;
    ctx->measure(ctx->measure_user, (const uint8_t *)text.chars, text.length,
                 config->fontId, config->fontSize, config->letterSpacing, &size);
    ctx->in_measure = 0;
    if (!(mt_clay__finite(size.width) && mt_clay__finite(size.height) && size.width >= 0.0f && size.height >= 0.0f)) {
        /* Recorded only: Clay is mid-measurement.  The adapter call that
           reached here fails the frame once Clay returns. */
        mt_clay__record_str(ctx, MT_CLAY_ERROR_BAD_MEASUREMENT, 0, "the measure callback returned a negative or non-finite size");
        return dimensions;
    }
    dimensions.width = size.width;
    dimensions.height = size.height;
    return dimensions;
}

int32_t mt_clay_set_measure(MtClayContext *ctx, MtClayMeasure measure, void *user) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    ctx->measure = measure;
    ctx->measure_user = user;
    if (measure == NULL) {
        /* Leave Clay without a function so text reports the real error. */
        Clay_SetMeasureTextFunction(NULL, NULL);
        return MT_CLAY_OK;
    }
    Clay_SetMeasureTextFunction(mt_clay__measure_trampoline, ctx);
    /* Every cached measurement was produced by the previous callback. */
    Clay_ResetMeasureTextCache();
    return MT_CLAY_OK;
}

int32_t mt_clay_reset_measure_cache(MtClayContext *ctx) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    Clay_ResetMeasureTextCache();
    return MT_CLAY_OK;
}

/* ── frame ────────────────────────────────────────────────────────────────── */

int32_t mt_clay_begin(MtClayContext *ctx, const MtClayInput *input) {
    int32_t entered = mt_clay__enter(ctx);
    uint8_t skip_scroll;
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (ctx->state == MT_CLAY_STATE_BUILDING) {
        return MT_CLAY_ERROR_NESTED_BEGIN;
    }
    if (input == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__finite(input->viewport.width) || input->viewport.width <= 0.0f || input->viewport.width > 1048576.0f
        || !mt_clay__finite(input->viewport.height) || input->viewport.height <= 0.0f || input->viewport.height > 1048576.0f
        || !mt_clay__finite(input->pointer.x) || !mt_clay__finite(input->pointer.y)
        || !mt_clay__finite(input->wheel.x) || !mt_clay__finite(input->wheel.y)
        || !mt_clay__finite(input->dt) || input->dt < 0.0f) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    skip_scroll = ctx->skip_scroll;
    ctx->error = MT_CLAY_OK;
    ctx->error_clay_kind = 0;
    ctx->error_text_length = 0;
    ctx->commands.length = 0;
    ctx->commands.internalArray = NULL;
    ctx->depth = 0;
    ctx->dt = input->dt;
    ctx->generation++;
    mt_clay__store_rewind(&ctx->store);
    ctx->state = MT_CLAY_STATE_BUILDING;

    /* Hit testing and scrolling act on the layout the previous frame left
       behind, so they run before the new frame is begun. */
    Clay_SetLayoutDimensions((Clay_Dimensions){ input->viewport.width, input->viewport.height });
    Clay_SetPointerState((Clay_Vector2){ input->pointer.x, input->pointer.y }, input->pointer_down != 0);
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    /* After a failed frame the scroll containers were not all reopened; skip
       the bookkeeping once so none of them is dropped, and the wheel delta of
       this one frame with it. */
    if (!skip_scroll) {
        Clay_UpdateScrollContainers(input->drag_scrolling != 0, (Clay_Vector2){ input->wheel.x, input->wheel.y }, input->dt);
        if (ctx->error != MT_CLAY_OK) {
            return mt_clay__fail_recorded(ctx);
        }
    }
    ctx->skip_scroll = 0;
    Clay_BeginLayout();
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    return MT_CLAY_OK;
}

int32_t mt_clay_end(MtClayContext *ctx) {
    int32_t status;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (ctx->state == MT_CLAY_STATE_FAILED) {
        /* The frame's first error: an end reports what ruined the frame, where
           the calls inside it report that it is already lost. */
        return ctx->error;
    }
    status = mt_clay__require_building(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (ctx->depth != 0) {
        return mt_clay__fail(ctx, MT_CLAY_ERROR_UNCLOSED_END, 0, "mt_clay_end: %d element(s) still open", ctx->depth);
    }
    ctx->commands = Clay_EndLayout(ctx->dt);
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    if (mt_clay__elements_exceeded(ctx)) {
        return mt_clay__fail_elements_exceeded(ctx, "mt_clay_end");
    }
    ctx->state = MT_CLAY_STATE_COMMANDS;
    return MT_CLAY_OK;
}

/* ── building ─────────────────────────────────────────────────────────────── */

static void mt_clay__fill_sizing(Clay_SizingAxis *out, const MtClaySizing *sizing) {
    switch (sizing->mode) {
        case MT_CLAY_SIZING_GROW:
            out->type = CLAY__SIZING_TYPE_GROW;
            break;
        case MT_CLAY_SIZING_PERCENT:
            out->type = CLAY__SIZING_TYPE_PERCENT;
            break;
        case MT_CLAY_SIZING_FIXED:
            out->type = CLAY__SIZING_TYPE_FIXED;
            break;
        default:
            out->type = CLAY__SIZING_TYPE_FIT;
            break;
    }
    if (sizing->mode == MT_CLAY_SIZING_PERCENT) {
        out->size.percent = sizing->percent;
    } else if (sizing->mode == MT_CLAY_SIZING_FIXED) {
        /* Clay's CLAY_SIZING_FIXED pins both bounds; clip and floating
           elements are layout tree roots, which Clay clamps by max. */
        out->size.minMax.min = sizing->min;
        out->size.minMax.max = sizing->min;
    } else {
        out->size.minMax.min = sizing->min;
        out->size.minMax.max = sizing->max;
    }
}

static void mt_clay__fill_declaration(Clay_ElementDeclaration *declaration, const MtClayElement *element, uint32_t parent_id) {
    memset(declaration, 0, sizeof *declaration);
    mt_clay__fill_sizing(&declaration->layout.sizing.width, &element->width);
    mt_clay__fill_sizing(&declaration->layout.sizing.height, &element->height);
    declaration->layout.padding.left = element->padding.left;
    declaration->layout.padding.right = element->padding.right;
    declaration->layout.padding.top = element->padding.top;
    declaration->layout.padding.bottom = element->padding.bottom;
    declaration->layout.childGap = element->child_gap;
    declaration->layout.childAlignment.x = element->align_x == MT_CLAY_ALIGN_CENTER ? CLAY_ALIGN_X_CENTER
        : element->align_x == MT_CLAY_ALIGN_END ? CLAY_ALIGN_X_RIGHT : CLAY_ALIGN_X_LEFT;
    declaration->layout.childAlignment.y = element->align_y == MT_CLAY_ALIGN_CENTER ? CLAY_ALIGN_Y_CENTER
        : element->align_y == MT_CLAY_ALIGN_END ? CLAY_ALIGN_Y_BOTTOM : CLAY_ALIGN_Y_TOP;
    declaration->layout.layoutDirection = element->direction == MT_CLAY_DIRECTION_TOP_TO_BOTTOM
        ? CLAY_TOP_TO_BOTTOM : CLAY_LEFT_TO_RIGHT;
    declaration->backgroundColor = mt_clay__color(element->background);
    declaration->cornerRadius = (Clay_CornerRadius){ element->corner_radius, element->corner_radius, element->corner_radius, element->corner_radius };
    declaration->border.color = mt_clay__color(element->border_color);
    declaration->border.width.left = element->border.left;
    declaration->border.width.right = element->border.right;
    declaration->border.width.top = element->border.top;
    declaration->border.width.bottom = element->border.bottom;
    declaration->border.width.betweenChildren = element->border.between_children;
    declaration->clip.horizontal = element->clip_horizontal != 0;
    declaration->clip.vertical = element->clip_vertical != 0;
    declaration->image.imageData = element->image_key != 0 ? (void *)(uintptr_t)element->image_key : NULL;
    declaration->userData = (void *)(uintptr_t)element->user_data;
    declaration->aspectRatio.aspectRatio = element->aspect_ratio;
    declaration->floating.attachTo = element->attach_to == MT_CLAY_ATTACH_TO_PARENT ? CLAY_ATTACH_TO_PARENT
        : element->attach_to == MT_CLAY_ATTACH_TO_ELEMENT ? CLAY_ATTACH_TO_ELEMENT_WITH_ID
        : element->attach_to == MT_CLAY_ATTACH_TO_ROOT ? CLAY_ATTACH_TO_ROOT : CLAY_ATTACH_TO_NONE;
    declaration->floating.parentId = parent_id;
    declaration->floating.zIndex = element->z_index;
    declaration->floating.offset = (Clay_Vector2){ element->attach_offset.x, element->attach_offset.y };
    declaration->floating.attachPoints.element = (Clay_FloatingAttachPointType)element->attach_element;
    declaration->floating.attachPoints.parent = (Clay_FloatingAttachPointType)element->attach_parent;
    declaration->floating.pointerCaptureMode = element->pointer_passthrough
        ? CLAY_POINTER_CAPTURE_MODE_PASSTHROUGH : CLAY_POINTER_CAPTURE_MODE_CAPTURE;
    declaration->floating.clipTo = element->clip_to_parent ? CLAY_CLIP_TO_ATTACHED_PARENT : CLAY_CLIP_TO_NONE;
}

/* Opens `element`, anonymous when `id` is null.  Depth is counted only once
 * Clay has accepted and configured the element. */
static int32_t mt_clay__open(MtClayContext *ctx, const MtClayElement *element, const MtClayId *id) {
    int32_t status;
    uint32_t parent_id = 0;
    Clay_ElementDeclaration declaration;
    status = mt_clay__require_building(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (element == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    status = mt_clay__validate_element(element);
    if (status != MT_CLAY_OK) {
        return mt_clay__fail(ctx, status, 0, "mt_clay_open: invalid sizing, radius, direction, alignment, color or floating placement");
    }
    if (element->attach_to == MT_CLAY_ATTACH_TO_ELEMENT) {
        /* The anchor's name is retained by Clay for the frame like any id. */
        const uint8_t *parent_name = mt_clay__store_copy(&ctx->store, element->parent.name, element->parent.name_length);
        Clay_String parent_string;
        if (parent_name == NULL) {
            return mt_clay__fail(ctx, MT_CLAY_ERROR_STORAGE_FULL, 0, "mt_clay_open: the %u-byte frame store is full", ctx->store.limit);
        }
        parent_string.isStaticallyAllocated = false;
        parent_string.length = element->parent.name_length;
        parent_string.chars = (const char *)parent_name;
        parent_id = element->parent.indexed != 0
            ? Clay_GetElementIdWithIndex(parent_string, element->parent.index).id
            : Clay_GetElementId(parent_string).id;
    }
    if (id != NULL) {
        const uint8_t *name;
        Clay_String string;
        Clay_ElementId element_id;
        if (mt_clay__validate_id(id) != MT_CLAY_OK) {
            return mt_clay__fail(ctx, MT_CLAY_ERROR_INVALID_ARGUMENT, 0, "mt_clay_open: the element name length is out of range");
        }
        /* Clay keeps the name's pointer for the frame (its duplicate-id
           diagnostics and debug view read it), so it must outlive the call. */
        name = mt_clay__store_copy(&ctx->store, id->name, id->name_length);
        if (name == NULL) {
            return mt_clay__fail(ctx, MT_CLAY_ERROR_STORAGE_FULL, 0, "mt_clay_open: the %u-byte frame store is full", ctx->store.limit);
        }
        string.isStaticallyAllocated = false;
        string.length = id->name_length;
        string.chars = (const char *)name;
        element_id = id->indexed != 0 ? Clay_GetElementIdWithIndex(string, id->index) : Clay_GetElementId(string);
        Clay__OpenElementWithId(element_id);
    } else {
        Clay__OpenElement();
    }
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    if (mt_clay__elements_exceeded(ctx)) {
        return mt_clay__fail_elements_exceeded(ctx, "mt_clay_open");
    }
    mt_clay__fill_declaration(&declaration, element, parent_id);
    if (declaration.clip.horizontal || declaration.clip.vertical) {
        /* The offset belongs to the element just opened: read it before the
           element is configured as its scroll container. */
        declaration.clip.childOffset = Clay_GetScrollOffset();
    }
    Clay__ConfigureOpenElementPtr(&declaration);
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    ctx->depth++;
    return MT_CLAY_OK;
}

int32_t mt_clay_open(MtClayContext *ctx, const MtClayElement *element) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    return mt_clay__open(ctx, element, NULL);
}

int32_t mt_clay_open_id(MtClayContext *ctx, const MtClayElement *element, const MtClayId *id) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (id == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    return mt_clay__open(ctx, element, id);
}

int32_t mt_clay_close(MtClayContext *ctx) {
    int32_t status;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_building(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (ctx->depth == 0) {
        /* Clay does not check this itself: closing the root would index its
           open-element stack below zero. */
        return mt_clay__fail(ctx, MT_CLAY_ERROR_CLOSE_UNDERFLOW, 0, "mt_clay_close: no element is open");
    }
    Clay__CloseElement();
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    ctx->depth--;
    return MT_CLAY_OK;
}

int32_t mt_clay_text(MtClayContext *ctx, const uint8_t *bytes, int32_t length, const MtClayTextStyle *style) {
    int32_t i;
    const uint8_t *copy;
    Clay_String string;
    Clay_TextElementConfig config;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (ctx->state == MT_CLAY_STATE_FAILED) {
        return MT_CLAY_ERROR_FRAME_FAILED;
    }
    if (ctx->state != MT_CLAY_STATE_BUILDING) {
        return MT_CLAY_ERROR_WRONG_STATE;
    }
    if (ctx->depth == 0) {
        /* Text is a child of an element the host opened; with none open it
           would silently land in Clay's hidden root. */
        return MT_CLAY_ERROR_TEXT_OUTSIDE_LAYOUT;
    }
    if (style == NULL || length < 0 || (bytes == NULL && length > 0)) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (length == 0) {
        /* Nothing to lay out or draw.  Clay would otherwise size an empty
           element to minus one letter spacing. */
        return MT_CLAY_OK;
    }
    for (i = 0; i < length; i++) {
        if (bytes[i] == 0) {
            /* Clay measures `length` bytes while a C-string renderer stops at
               the NUL; reject instead of laying out text that draws short. */
            return mt_clay__fail(ctx, MT_CLAY_ERROR_TEXT_HAS_NUL, 0, "mt_clay_text: byte %d is NUL", i);
        }
    }
    if (style->font_size == 0 || style->wrap > MT_CLAY_WRAP_NONE || style->align > MT_CLAY_ALIGN_END
        || !mt_clay__color_ok(style->color)) {
        return mt_clay__fail(ctx, MT_CLAY_ERROR_INVALID_ARGUMENT, 0, "mt_clay_text: font_size must be above 0 and wrap, align and color valid");
    }
    copy = mt_clay__store_copy(&ctx->store, bytes, length);
    if (copy == NULL) {
        return mt_clay__fail(ctx, MT_CLAY_ERROR_STORAGE_FULL, 0, "mt_clay_text: the %u-byte frame store is full", ctx->store.limit);
    }
    string.isStaticallyAllocated = false;
    string.length = length;
    string.chars = (const char *)copy;
    memset(&config, 0, sizeof config);
    config.userData = (void *)(uintptr_t)style->user_data;
    config.textColor = mt_clay__color(style->color);
    config.fontId = style->font_id;
    config.fontSize = style->font_size;
    config.letterSpacing = style->letter_spacing;
    config.lineHeight = style->line_height;
    config.wrapMode = style->wrap == MT_CLAY_WRAP_NEWLINES ? CLAY_TEXT_WRAP_NEWLINES
        : style->wrap == MT_CLAY_WRAP_NONE ? CLAY_TEXT_WRAP_NONE : CLAY_TEXT_WRAP_WORDS;
    config.textAlignment = style->align == MT_CLAY_ALIGN_CENTER ? CLAY_TEXT_ALIGN_CENTER
        : style->align == MT_CLAY_ALIGN_END ? CLAY_TEXT_ALIGN_RIGHT : CLAY_TEXT_ALIGN_LEFT;
    Clay__OpenTextElement(string, config);
    if (ctx->error != MT_CLAY_OK) {
        return mt_clay__fail_recorded(ctx);
    }
    if (mt_clay__elements_exceeded(ctx)) {
        return mt_clay__fail_elements_exceeded(ctx, "mt_clay_text");
    }
    return MT_CLAY_OK;
}

int32_t mt_clay_fail(MtClayContext *ctx, const uint8_t *text, int32_t length) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (ctx->state != MT_CLAY_STATE_BUILDING) {
        return mt_clay__require_building(ctx);
    }
    if (ctx->error == MT_CLAY_OK) {
        if (text == NULL || length < 0 || length > MT_CLAY_MAX_NAME_LENGTH) {
            mt_clay__record_str(ctx, MT_CLAY_ERROR_HOST, 0, "the host rejected a declaration");
        } else {
            mt_clay__record(ctx, MT_CLAY_ERROR_HOST, 0, (const char *)text, length);
        }
    }
    mt_clay__discard_frame(ctx);
    return MT_CLAY_ERROR_HOST;
}

int32_t mt_clay_hovered(MtClayContext *ctx, int32_t *out_hovered) {
    int32_t status;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_building(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (out_hovered == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_hovered = Clay_Hovered() ? 1 : 0;
    return MT_CLAY_OK;
}

int32_t mt_clay_depth(MtClayContext *ctx, int32_t *out_depth) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_depth == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_depth = ctx->depth;
    return MT_CLAY_OK;
}

/* ── queries ──────────────────────────────────────────────────────────────── */

/* Queries never retain the name, so it is hashed in place. */
static Clay_ElementId mt_clay__resolve_id(const MtClayId *id) {
    Clay_String string;
    string.isStaticallyAllocated = false;
    string.length = id->name_length;
    string.chars = (const char *)id->name;
    return id->indexed != 0 ? Clay_GetElementIdWithIndex(string, id->index) : Clay_GetElementId(string);
}

int32_t mt_clay_pointer_over(MtClayContext *ctx, const MtClayId *id, int32_t *out_over) {
    int32_t status;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_layout(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (mt_clay__validate_id(id) != MT_CLAY_OK || out_over == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_over = Clay_PointerOver(mt_clay__resolve_id(id)) ? 1 : 0;
    return MT_CLAY_OK;
}

int32_t mt_clay_bounds(MtClayContext *ctx, const MtClayId *id, MtClayRect *out_bounds, int32_t *out_found) {
    int32_t status;
    Clay_ElementData data;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_layout(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (mt_clay__validate_id(id) != MT_CLAY_OK || out_bounds == NULL || out_found == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    data = Clay_GetElementData(mt_clay__resolve_id(id));
    *out_found = data.found ? 1 : 0;
    out_bounds->x = data.boundingBox.x;
    out_bounds->y = data.boundingBox.y;
    out_bounds->width = data.boundingBox.width;
    out_bounds->height = data.boundingBox.height;
    return MT_CLAY_OK;
}

int32_t mt_clay_scroll(MtClayContext *ctx, const MtClayId *id, MtClayScroll *out_scroll, int32_t *out_found) {
    int32_t status;
    Clay_ScrollContainerData data;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_layout(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (mt_clay__validate_id(id) != MT_CLAY_OK || out_scroll == NULL || out_found == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    data = Clay_GetScrollContainerData(mt_clay__resolve_id(id));
    memset(out_scroll, 0, sizeof *out_scroll);
    *out_found = data.found ? 1 : 0;
    if (data.found) {
        out_scroll->position.x = data.scrollPosition->x;
        out_scroll->position.y = data.scrollPosition->y;
        out_scroll->container.width = data.scrollContainerDimensions.width;
        out_scroll->container.height = data.scrollContainerDimensions.height;
        out_scroll->content.width = data.contentDimensions.width;
        out_scroll->content.height = data.contentDimensions.height;
        out_scroll->horizontal = data.config.horizontal ? 1 : 0;
        out_scroll->vertical = data.config.vertical ? 1 : 0;
    }
    return MT_CLAY_OK;
}

int32_t mt_clay_set_scroll(MtClayContext *ctx, const MtClayId *id, MtClayVec2 position, int32_t *out_found) {
    int32_t status;
    Clay_ScrollContainerData data;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_layout(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (mt_clay__validate_id(id) != MT_CLAY_OK || out_found == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    if (!mt_clay__finite(position.x) || !mt_clay__finite(position.y)) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    data = Clay_GetScrollContainerData(mt_clay__resolve_id(id));
    *out_found = data.found && data.scrollPosition != NULL ? 1 : 0;
    if (*out_found) {
        data.scrollPosition->x = position.x;
        data.scrollPosition->y = position.y;
    }
    return MT_CLAY_OK;
}

int32_t mt_clay_pointer_state(MtClayContext *ctx, int32_t *out_state) {
    int32_t state;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_state == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    switch (Clay_GetPointerState().state) {
        case CLAY_POINTER_DATA_PRESSED_THIS_FRAME:
            state = MT_CLAY_POINTER_PRESSED_THIS_FRAME;
            break;
        case CLAY_POINTER_DATA_PRESSED:
            state = MT_CLAY_POINTER_PRESSED;
            break;
        case CLAY_POINTER_DATA_RELEASED_THIS_FRAME:
            state = MT_CLAY_POINTER_RELEASED_THIS_FRAME;
            break;
        default:
            state = MT_CLAY_POINTER_RELEASED;
            break;
    }
    *out_state = state;
    return MT_CLAY_OK;
}

int32_t mt_clay_layout_size(MtClayContext *ctx, MtClaySize *out_size) {
    Clay_Dimensions dimensions;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_size == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    dimensions = Clay_GetLayoutDimensions();
    out_size->width = dimensions.width;
    out_size->height = dimensions.height;
    return MT_CLAY_OK;
}

/* ── commands ─────────────────────────────────────────────────────────────── */

static Clay_RenderCommand *mt_clay__command(MtClayContext *ctx, int32_t index) {
    if (index < 0 || index >= ctx->commands.length) {
        return NULL;
    }
    return Clay_RenderCommandArray_Get(&ctx->commands, index);
}

int32_t mt_clay_command_count(MtClayContext *ctx, int32_t *out_count) {
    int32_t status;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_commands(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (out_count == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_count = ctx->commands.length;
    return MT_CLAY_OK;
}

int32_t mt_clay_command_at(MtClayContext *ctx, int32_t index, MtClayCommand *out) {
    int32_t status;
    Clay_RenderCommand *command;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_commands(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (out == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    command = mt_clay__command(ctx, index);
    if (command == NULL) {
        return MT_CLAY_ERROR_INDEX_OUT_OF_RANGE;
    }
    mt_clay_command_init(out);
    out->generation = ctx->generation;
    out->raw_kind = (int32_t)command->commandType;
    out->id = command->id;
    out->user_data = (uint32_t)(uintptr_t)command->userData;
    out->z_index = command->zIndex;
    out->bounds.x = command->boundingBox.x;
    out->bounds.y = command->boundingBox.y;
    out->bounds.width = command->boundingBox.width;
    out->bounds.height = command->boundingBox.height;
    switch (command->commandType) {
        case CLAY_RENDER_COMMAND_TYPE_NONE:
            out->kind = MT_CLAY_COMMAND_NONE;
            break;
        case CLAY_RENDER_COMMAND_TYPE_RECTANGLE:
            out->kind = MT_CLAY_COMMAND_RECTANGLE;
            out->color = mt_clay__take_color(command->renderData.rectangle.backgroundColor);
            out->corner_radius = command->renderData.rectangle.cornerRadius.topLeft;
            break;
        case CLAY_RENDER_COMMAND_TYPE_BORDER:
            out->kind = MT_CLAY_COMMAND_BORDER;
            out->color = mt_clay__take_color(command->renderData.border.color);
            out->corner_radius = command->renderData.border.cornerRadius.topLeft;
            out->border.left = command->renderData.border.width.left;
            out->border.right = command->renderData.border.width.right;
            out->border.top = command->renderData.border.width.top;
            out->border.bottom = command->renderData.border.width.bottom;
            break;
        case CLAY_RENDER_COMMAND_TYPE_TEXT:
            out->kind = MT_CLAY_COMMAND_TEXT;
            out->color = mt_clay__take_color(command->renderData.text.textColor);
            out->text_length = command->renderData.text.stringContents.length;
            out->font_id = command->renderData.text.fontId;
            out->font_size = command->renderData.text.fontSize;
            out->letter_spacing = command->renderData.text.letterSpacing;
            out->line_height = command->renderData.text.lineHeight;
            break;
        case CLAY_RENDER_COMMAND_TYPE_IMAGE:
            out->kind = MT_CLAY_COMMAND_IMAGE;
            out->color = mt_clay__take_color(command->renderData.image.backgroundColor);
            out->corner_radius = command->renderData.image.cornerRadius.topLeft;
            out->image_key = (uint32_t)(uintptr_t)command->renderData.image.imageData;
            break;
        case CLAY_RENDER_COMMAND_TYPE_SCISSOR_START:
            out->kind = MT_CLAY_COMMAND_SCISSOR_START;
            out->clip_horizontal = command->renderData.clip.horizontal ? 1 : 0;
            out->clip_vertical = command->renderData.clip.vertical ? 1 : 0;
            break;
        case CLAY_RENDER_COMMAND_TYPE_SCISSOR_END:
            out->kind = MT_CLAY_COMMAND_SCISSOR_END;
            out->clip_horizontal = command->renderData.clip.horizontal ? 1 : 0;
            out->clip_vertical = command->renderData.clip.vertical ? 1 : 0;
            break;
        case CLAY_RENDER_COMMAND_TYPE_OVERLAY_COLOR_START:
            out->kind = MT_CLAY_COMMAND_OVERLAY_START;
            out->color = mt_clay__take_color(command->renderData.overlayColor.color);
            break;
        case CLAY_RENDER_COMMAND_TYPE_OVERLAY_COLOR_END:
            out->kind = MT_CLAY_COMMAND_OVERLAY_END;
            break;
        case CLAY_RENDER_COMMAND_TYPE_CUSTOM:
            out->kind = MT_CLAY_COMMAND_CUSTOM;
            out->color = mt_clay__take_color(command->renderData.custom.backgroundColor);
            out->corner_radius = command->renderData.custom.cornerRadius.topLeft;
            out->image_key = (uint32_t)(uintptr_t)command->renderData.custom.customData;
            break;
        default:
            out->kind = MT_CLAY_COMMAND_UNKNOWN;
            break;
    }
    return MT_CLAY_OK;
}

int32_t mt_clay_command_text(MtClayContext *ctx, int32_t index, uint8_t *out_bytes, int32_t capacity, int32_t *out_length) {
    int32_t status;
    Clay_RenderCommand *command;
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    status = mt_clay__require_commands(ctx);
    if (status != MT_CLAY_OK) {
        return status;
    }
    if (out_length == NULL || capacity < 0) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    command = mt_clay__command(ctx, index);
    if (command == NULL) {
        return MT_CLAY_ERROR_INDEX_OUT_OF_RANGE;
    }
    if (command->commandType != CLAY_RENDER_COMMAND_TYPE_TEXT) {
        return MT_CLAY_ERROR_WRONG_STATE;
    }
    mt_clay__copy_out(out_bytes, capacity, command->renderData.text.stringContents.chars,
                      command->renderData.text.stringContents.length, out_length);
    return MT_CLAY_OK;
}

int32_t mt_clay_generation(MtClayContext *ctx, uint32_t *out_generation) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_generation == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_generation = ctx->generation;
    return MT_CLAY_OK;
}

/* ── errors ───────────────────────────────────────────────────────────────── */

int32_t mt_clay_error(MtClayContext *ctx, int32_t *out_code, int32_t *out_clay_kind) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_code == NULL || out_clay_kind == NULL) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    *out_code = ctx->error;
    *out_clay_kind = ctx->error_clay_kind;
    return MT_CLAY_OK;
}

int32_t mt_clay_error_text(MtClayContext *ctx, uint8_t *out_bytes, int32_t capacity, int32_t *out_length) {
    int32_t entered = mt_clay__enter(ctx);
    if (entered != MT_CLAY_OK) {
        return entered;
    }
    if (out_length == NULL || capacity < 0) {
        return MT_CLAY_ERROR_INVALID_ARGUMENT;
    }
    mt_clay__copy_out(out_bytes, capacity, ctx->error_text, ctx->error_text_length, out_length);
    return MT_CLAY_OK;
}
