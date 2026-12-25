/* mt_clay.h — the narrow C boundary between Milk Tea and Clay.
 *
 * Clay (https://github.com/nicbarker/clay, pinned in
 * config/upstream_versions.yml) is a single-header layout library whose public
 * API is a set of C macros over `Clay__*` functions, anonymous unions and
 * packed enums.  None of that is mirrored here.  This header is independent of
 * clay.h and of any renderer: it exposes plain records, fixed-width scalars,
 * status codes and one opaque context.  mt_clay.c is the only file that
 * includes clay.h, and it defines CLAY_IMPLEMENTATION there.
 *
 * Ownership: at most one MtClayContext is live per process.  `mt_clay_create`
 * rejects a second owner; `mt_clay_destroy` clears Clay's current context
 * before freeing the arena, and refuses (without dereferencing) any handle
 * that is not the live owner, so a stale copy can never double-free.
 *
 * Frames: a context moves ready -> building -> commands -> building.  Any
 * failure while building discards the frame: the first error sticks, every
 * later building or read call is rejected until the next `mt_clay_begin`, and
 * partial commands are never readable.  A frame that fails before
 * `mt_clay_end` never reaches Clay_EndLayout, so the adapter resets Clay's
 * frame state itself; the next begin then re-applies the pointer state but
 * skips scroll-container bookkeeping for that one frame (wheel input during a
 * failed frame is dropped, scroll positions of reopened containers are kept).
 *
 * Memory: Clay's arena is separate from the frame store.  Text and element ID
 * names are copied into a non-moving, block-chained store that lives until the
 * next `mt_clay_begin`; nothing borrowed from the caller is retained.  Text is
 * handed back only through bounded copies, so no pointer into the store
 * crosses this boundary.
 */
#ifndef MT_CLAY_H
#define MT_CLAY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Bump when any record layout or function signature below changes. */
#define MT_CLAY_ABI_VERSION 1

/* Longest diagnostic kept from an error (the rest is truncated). */
#define MT_CLAY_ERROR_TEXT_MAX 256

/* Status codes returned by every mt_clay_* function: 0 on success, negative
 * on failure.  MT_CLAY_ERROR_CLAY means Clay itself reported an error; the
 * Clay-side kind is available through mt_clay_error.  MT_CLAY_ERROR_HOST is a
 * rejection the host recorded itself through mt_clay_fail. */
typedef enum MtClayStatus {
    MT_CLAY_OK = 0,
    MT_CLAY_ERROR_INVALID_ARGUMENT = -1,
    MT_CLAY_ERROR_ALREADY_OWNED = -2,
    MT_CLAY_ERROR_FOREIGN_CONTEXT = -3,
    MT_CLAY_ERROR_ARENA_TOO_SMALL = -4,
    MT_CLAY_ERROR_OUT_OF_MEMORY = -5,
    MT_CLAY_ERROR_INIT_FAILED = -6,
    MT_CLAY_ERROR_NOT_OWNER = -7,
    MT_CLAY_ERROR_WRONG_STATE = -8,
    MT_CLAY_ERROR_FRAME_FAILED = -9,
    MT_CLAY_ERROR_NESTED_BEGIN = -10,
    MT_CLAY_ERROR_CLOSE_UNDERFLOW = -11,
    MT_CLAY_ERROR_UNCLOSED_END = -12,
    MT_CLAY_ERROR_TEXT_OUTSIDE_LAYOUT = -13,
    MT_CLAY_ERROR_TEXT_HAS_NUL = -14,
    MT_CLAY_ERROR_STORAGE_FULL = -15,
    MT_CLAY_ERROR_REENTRY = -16,
    MT_CLAY_ERROR_INDEX_OUT_OF_RANGE = -17,
    MT_CLAY_ERROR_BAD_MEASUREMENT = -18,
    MT_CLAY_ERROR_ELEMENTS_EXCEEDED = -19,
    MT_CLAY_ERROR_CLAY = -20,
    MT_CLAY_ERROR_HOST = -21
} MtClayStatus;

/* The kind of error Clay reported, as this adapter's own constants (Clay's
 * enum is packed; its numeric values are not part of this ABI). */
typedef enum MtClayErrorKind {
    MT_CLAY_CLAY_ERROR_NONE = 0,
    MT_CLAY_CLAY_ERROR_TEXT_MEASUREMENT_FUNCTION_NOT_PROVIDED = 1,
    MT_CLAY_CLAY_ERROR_ARENA_CAPACITY_EXCEEDED = 2,
    MT_CLAY_CLAY_ERROR_ELEMENTS_CAPACITY_EXCEEDED = 3,
    MT_CLAY_CLAY_ERROR_TEXT_MEASUREMENT_CAPACITY_EXCEEDED = 4,
    MT_CLAY_CLAY_ERROR_DUPLICATE_ID = 5,
    MT_CLAY_CLAY_ERROR_FLOATING_CONTAINER_PARENT_NOT_FOUND = 6,
    MT_CLAY_CLAY_ERROR_PERCENTAGE_OVER_1 = 7,
    MT_CLAY_CLAY_ERROR_INTERNAL_ERROR = 8,
    MT_CLAY_CLAY_ERROR_UNBALANCED_OPEN_CLOSE = 9,
    MT_CLAY_CLAY_ERROR_HASH_MAP_CAPACITY_EXCEEDED = 10
} MtClayErrorKind;

/* Context lifecycle state. */
typedef enum MtClayState {
    MT_CLAY_STATE_READY = 0,
    MT_CLAY_STATE_BUILDING = 1,
    MT_CLAY_STATE_COMMANDS = 2,
    MT_CLAY_STATE_FAILED = 3
} MtClayState;

/* Pointer interaction for this frame.  Press and release edges come from Clay
 * comparing this frame's held state with the previous one. */
typedef enum MtClayPointer {
    MT_CLAY_POINTER_RELEASED = 0,
    MT_CLAY_POINTER_PRESSED_THIS_FRAME = 1,
    MT_CLAY_POINTER_PRESSED = 2,
    MT_CLAY_POINTER_RELEASED_THIS_FRAME = 3
} MtClayPointer;

/* Render command kinds.  Values outside this set are reported as
 * MT_CLAY_COMMAND_UNKNOWN with the raw number in MtClayCommand.raw_kind. */
typedef enum MtClayCommandKind {
    MT_CLAY_COMMAND_UNKNOWN = -1,
    MT_CLAY_COMMAND_NONE = 0,
    MT_CLAY_COMMAND_RECTANGLE = 1,
    MT_CLAY_COMMAND_BORDER = 2,
    MT_CLAY_COMMAND_TEXT = 3,
    MT_CLAY_COMMAND_IMAGE = 4,
    MT_CLAY_COMMAND_SCISSOR_START = 5,
    MT_CLAY_COMMAND_SCISSOR_END = 6,
    MT_CLAY_COMMAND_OVERLAY_START = 7,
    MT_CLAY_COMMAND_OVERLAY_END = 8,
    MT_CLAY_COMMAND_CUSTOM = 9
} MtClayCommandKind;

typedef enum MtClayDirection {
    MT_CLAY_DIRECTION_LEFT_TO_RIGHT = 0,
    MT_CLAY_DIRECTION_TOP_TO_BOTTOM = 1
} MtClayDirection;

/* Child alignment on an axis. */
typedef enum MtClayAlign {
    MT_CLAY_ALIGN_START = 0,
    MT_CLAY_ALIGN_CENTER = 1,
    MT_CLAY_ALIGN_END = 2
} MtClayAlign;

typedef enum MtClaySizingMode {
    MT_CLAY_SIZING_FIT = 0,
    MT_CLAY_SIZING_GROW = 1,
    MT_CLAY_SIZING_PERCENT = 2,
    MT_CLAY_SIZING_FIXED = 3
} MtClaySizingMode;

typedef enum MtClayTextWrap {
    MT_CLAY_WRAP_WORDS = 0,
    MT_CLAY_WRAP_NEWLINES = 1,
    MT_CLAY_WRAP_NONE = 2
} MtClayTextWrap;

/* What a floating element is anchored to. */
typedef enum MtClayAttachTo {
    MT_CLAY_ATTACH_TO_NONE = 0,
    MT_CLAY_ATTACH_TO_PARENT = 1,
    MT_CLAY_ATTACH_TO_ELEMENT = 2,
    MT_CLAY_ATTACH_TO_ROOT = 3
} MtClayAttachTo;

/* One of nine anchor points, used on a floating element and on its anchor.
 * The order is Clay's own. */
typedef enum MtClayAttachPoint {
    MT_CLAY_ATTACH_LEFT_TOP = 0,
    MT_CLAY_ATTACH_LEFT_CENTER = 1,
    MT_CLAY_ATTACH_LEFT_BOTTOM = 2,
    MT_CLAY_ATTACH_CENTER_TOP = 3,
    MT_CLAY_ATTACH_CENTER_CENTER = 4,
    MT_CLAY_ATTACH_CENTER_BOTTOM = 5,
    MT_CLAY_ATTACH_RIGHT_TOP = 6,
    MT_CLAY_ATTACH_RIGHT_CENTER = 7,
    MT_CLAY_ATTACH_RIGHT_BOTTOM = 8
} MtClayAttachPoint;

/* Field type codes reported by mt_clay_abi_layout.  A code of 100 or more is
 * 100 + the MT_CLAY_ABI_* id of a nested record. */
typedef enum MtClayFieldType {
    MT_CLAY_TYPE_INT32 = 1,
    MT_CLAY_TYPE_UINT32 = 2,
    MT_CLAY_TYPE_UINT16 = 3,
    MT_CLAY_TYPE_UINT8 = 4,
    MT_CLAY_TYPE_FLOAT32 = 5,
    MT_CLAY_TYPE_POINTER = 6,
    MT_CLAY_TYPE_INT16 = 7,
    MT_CLAY_TYPE_NESTED = 100
} MtClayFieldType;

/* Record ids accepted by mt_clay_abi_layout, in header order. */
typedef enum MtClayAbiRecord {
    MT_CLAY_ABI_VEC2 = 0,
    MT_CLAY_ABI_SIZE = 1,
    MT_CLAY_ABI_RECT = 2,
    MT_CLAY_ABI_COLOR = 3,
    MT_CLAY_ABI_SIZING = 4,
    MT_CLAY_ABI_PADDING = 5,
    MT_CLAY_ABI_BORDER = 6,
    MT_CLAY_ABI_CONFIG = 7,
    MT_CLAY_ABI_INPUT = 8,
    MT_CLAY_ABI_ELEMENT = 9,
    MT_CLAY_ABI_TEXT_STYLE = 10,
    MT_CLAY_ABI_ID = 11,
    MT_CLAY_ABI_SCROLL = 12,
    MT_CLAY_ABI_COMMAND = 13,
    MT_CLAY_ABI_RECORD_COUNT = 14
} MtClayAbiRecord;

typedef struct MtClayContext MtClayContext;

typedef struct MtClayVec2 {
    float x;
    float y;
} MtClayVec2;

typedef struct MtClaySize {
    float width;
    float height;
} MtClaySize;

/* An axis-aligned box in layout coordinates. */
typedef struct MtClayRect {
    float x;
    float y;
    float width;
    float height;
} MtClayRect;

/* Channels are 0..255 floats and are passed through to Clay untouched. */
typedef struct MtClayColor {
    float r;
    float g;
    float b;
    float a;
} MtClayColor;

/* Size of one axis.  FIT and GROW keep Clay's zero defaults: `min` 0 means no
 * lower bound and `max` 0 means unbounded.  FIXED uses `min` as the exact
 * size.  PERCENT is a 0..1 fraction of the parent's content box. */
typedef struct MtClaySizing {
    int32_t mode;
    float min;
    float max;
    float percent;
} MtClaySizing;

typedef struct MtClayPadding {
    uint16_t left;
    uint16_t right;
    uint16_t top;
    uint16_t bottom;
} MtClayPadding;

/* Border widths in pixels.  `between_children` draws dividers between the
 * element's children along its layout direction. */
typedef struct MtClayBorder {
    uint16_t left;
    uint16_t right;
    uint16_t top;
    uint16_t bottom;
    uint16_t between_children;
} MtClayBorder;

/* Context limits.  Zero in `max_elements`, `max_words`, `frame_bytes` or
 * `arena_bytes` selects the default (8192 elements, 16384 measured words,
 * 1 MiB frame store, exactly Clay's minimum arena).  A nonzero `arena_bytes`
 * below Clay's minimum is rejected with MT_CLAY_ERROR_ARENA_TOO_SMALL. */
typedef struct MtClayConfig {
    float width;
    float height;
    int32_t max_elements;
    int32_t max_words;
    uint32_t frame_bytes;
    uint32_t arena_bytes;
} MtClayConfig;

/* One frame's input.  `viewport` is the layout's size in the same logical
 * pixels as `pointer`; both must be finite and positive.  `dt` is the seconds
 * since the previous frame: finite and nonnegative. */
typedef struct MtClayInput {
    MtClaySize viewport;
    MtClayVec2 pointer;
    MtClayVec2 wheel;
    float dt;
    uint8_t pointer_down;
    uint8_t drag_scrolling;
} MtClayInput;

/* Names an element for this call only.  `name` is borrowed for the duration
 * of the call and is never retained.  `indexed` selects the repeated-row hash
 * (Clay's CLAY_IDI) instead of the plain hash (Clay's CLAY_ID); the two never
 * produce the same id, so the same descriptor must be used to open and to
 * query an element. */
typedef struct MtClayId {
    const uint8_t *name;
    int32_t name_length;
    uint32_t index;
    uint8_t indexed;
} MtClayId;

/* An element declaration.  Start from mt_clay_element_init.  `image_key` and
 * `user_data` are opaque numbers chosen by the caller; they never hold
 * addresses.  `background` fills the element when its alpha is above 0.
 *
 * `attach_to` other than MT_CLAY_ATTACH_TO_NONE takes the element out of the
 * normal flow: it is layered over the layout, anchored by `attach_element`
 * (a point on this element) to `attach_parent` (a point on the anchor) plus
 * `attach_offset`, and does not affect its siblings' position or size.
 * MT_CLAY_ATTACH_TO_ELEMENT names the anchor in `parent`, which is copied for
 * the frame exactly like an id.  `z_index` (-32768..32767) orders floating
 * elements and is reported on every command they produce; `aspect_ratio` 0
 * keeps Clay's sizing, otherwise width / height, above 0. */
typedef struct MtClayElement {
    MtClayColor background;
    MtClayColor border_color;
    MtClayBorder border;
    MtClaySizing width;
    MtClaySizing height;
    MtClayPadding padding;
    uint32_t image_key;
    uint32_t user_data;
    float corner_radius;
    uint16_t child_gap;
    uint8_t direction;
    uint8_t align_x;
    uint8_t align_y;
    uint8_t clip_horizontal;
    uint8_t clip_vertical;
    uint8_t attach_to;
    uint8_t attach_element;
    uint8_t attach_parent;
    uint8_t pointer_passthrough;
    uint8_t clip_to_parent;
    int16_t z_index;
    MtClayVec2 attach_offset;
    MtClayId parent;
    float aspect_ratio;
} MtClayElement;

/* Text style.  Start from mt_clay_text_style_init.  `font_size` must be above
 * 0; `line_height` 0 uses the measured height. */
typedef struct MtClayTextStyle {
    MtClayColor color;
    uint32_t user_data;
    uint16_t font_id;
    uint16_t font_size;
    uint16_t letter_spacing;
    uint16_t line_height;
    uint8_t wrap;
    uint8_t align;
} MtClayTextStyle;

/* Scroll state of a clipping element, from the last completed layout. */
typedef struct MtClayScroll {
    MtClayVec2 position;
    MtClaySize container;
    MtClaySize content;
    uint8_t horizontal;
    uint8_t vertical;
} MtClayScroll;

/* A view of one render command, filled by mt_clay_command_at.  Only the
 * fields named for the kind are meaningful; the rest are zero.
 *
 *   RECTANGLE        bounds, color, corner_radius
 *   BORDER           bounds, color, corner_radius, border
 *   TEXT             bounds, color, text_length (+ mt_clay_command_text),
 *                    font_id, font_size, letter_spacing, line_height
 *   IMAGE            bounds, color (tint; all zero means untinted), corner_radius,
 *                    image_key
 *   SCISSOR_START    bounds, clip_horizontal, clip_vertical
 *   SCISSOR_END      clip_horizontal, clip_vertical
 *   CUSTOM           bounds, color, corner_radius, image_key (the custom key)
 *
 * `generation` is the frame the view was read in; compare it with
 * mt_clay_generation to detect a view taken in an earlier frame. */
typedef struct MtClayCommand {
    MtClayRect bounds;
    MtClayColor color;
    MtClayBorder border;
    uint32_t id;
    uint32_t user_data;
    uint32_t image_key;
    float corner_radius;
    uint32_t generation;
    int32_t kind;
    int32_t raw_kind;
    int32_t z_index;
    int32_t text_length;
    uint16_t font_id;
    uint16_t font_size;
    uint16_t letter_spacing;
    uint16_t line_height;
    uint8_t clip_horizontal;
    uint8_t clip_vertical;
} MtClayCommand;

/* C's view of one record, for callers that mirror the layout: size,
 * alignment, and per field (in declaration order) its byte offset and type
 * code.  32 exceeds the field count of every record above. */
typedef struct MtClayAbiLayout {
    uint32_t size;
    uint32_t align;
    uint32_t field_count;
    uint32_t offsets[32];
    uint32_t types[32];
} MtClayAbiLayout;

/* Text measurement callback.  `bytes` is not NUL-terminated; read exactly
 * `length` bytes.  Write the size of the slice to `out_size`.  Clay measures
 * words and spaces separately and subtracts one trailing `letter_spacing`
 * from each line, so return the pen advance *including* one trailing
 * `letter_spacing` (what a renderer advances per glyph, times the glyph
 * count).  `user` is the pointer given to mt_clay_set_measure.  The callback
 * runs synchronously inside Clay: it must not call back into this adapter. */
typedef void (*MtClayMeasure)(void *user, const uint8_t *bytes, int32_t length,
                              uint16_t font_id, uint16_t font_size, uint16_t letter_spacing,
                              MtClaySize *out_size);

/* ---- initialization ---- */

int32_t mt_clay_abi_version(void);

void mt_clay_config_init(MtClayConfig *config, float width, float height);

void mt_clay_input_init(MtClayInput *input);

void mt_clay_element_init(MtClayElement *element);

void mt_clay_text_style_init(MtClayTextStyle *style);

void mt_clay_command_init(MtClayCommand *command);

/* C's size, alignment, field offsets and field type codes of one record
 * (an MT_CLAY_ABI_* id).  MT_CLAY_ERROR_INVALID_ARGUMENT for any other id. */
int32_t mt_clay_abi_layout(int32_t record, MtClayAbiLayout *out_layout);

/* ---- lifecycle ---- */

/* Bytes Clay needs for the given limits (0 selects each default).  Fails with
 * MT_CLAY_ERROR_ALREADY_OWNED while a context is live, because the minimum is
 * defined per context. */
int32_t mt_clay_min_arena_bytes(int32_t max_elements, int32_t max_words, uint32_t *out_bytes);

/* Creates the process's single Clay context.  Rejects a second live owner
 * (MT_CLAY_ERROR_ALREADY_OWNED) and a Clay context created outside this
 * adapter (MT_CLAY_ERROR_FOREIGN_CONTEXT). */
int32_t mt_clay_create(const MtClayConfig *config, MtClayContext **out_context);

/* Releases the context.  Valid from any state; never frees a handle that is
 * not the live owner. */
int32_t mt_clay_destroy(MtClayContext *ctx);

int32_t mt_clay_state(MtClayContext *ctx, int32_t *out_state);

/* ---- measurement ---- */

int32_t mt_clay_set_measure(MtClayContext *ctx, MtClayMeasure measure, void *user);

/* Drops every cached measurement.  Call after replacing a font or any other
 * input the measure callback depends on. */
int32_t mt_clay_reset_measure_cache(MtClayContext *ctx);

/* ---- frame ---- */

int32_t mt_clay_begin(MtClayContext *ctx, const MtClayInput *input);

/* Finishes the layout.  Every element opened since mt_clay_begin must have
 * been closed. */
int32_t mt_clay_end(MtClayContext *ctx);

/* ---- building (between begin and end) ---- */

/* Opens an anonymous element. */
int32_t mt_clay_open(MtClayContext *ctx, const MtClayElement *element);

/* Opens the element named by `id`. */
int32_t mt_clay_open_id(MtClayContext *ctx, const MtClayElement *element, const MtClayId *id);

int32_t mt_clay_close(MtClayContext *ctx);

/* Declares a text element as a child of the open element.  `bytes` is copied
 * for exactly `length` bytes and need not be NUL-terminated; an embedded NUL
 * is rejected, and zero length declares nothing. */
int32_t mt_clay_text(MtClayContext *ctx, const uint8_t *bytes, int32_t length, const MtClayTextStyle *style);

/* Fails the frame being built on the host's behalf, for a rule this adapter
 * does not know (a renderer's capabilities, for example).  Records
 * MT_CLAY_ERROR_HOST with exactly `length` bytes of `text` (copied, never
 * treated as a C string) and discards the frame exactly as an adapter-detected
 * failure does, so nothing built so far can be read.  MT_CLAY_ERROR_WRONG_STATE
 * when no frame is being built; a frame that already failed keeps its first
 * error and reports MT_CLAY_ERROR_FRAME_FAILED. */
int32_t mt_clay_fail(MtClayContext *ctx, const uint8_t *text, int32_t length);

/* True while the open element contains the pointer, judged against the
 * previous completed layout. */
int32_t mt_clay_hovered(MtClayContext *ctx, int32_t *out_hovered);

int32_t mt_clay_depth(MtClayContext *ctx, int32_t *out_depth);

/* ---- queries ---- */

/* True when the pointer is over the named element, judged against the
 * previous completed layout. */
int32_t mt_clay_pointer_over(MtClayContext *ctx, const MtClayId *id, int32_t *out_over);

/* Bounds of the named element from the last completed layout. */
int32_t mt_clay_bounds(MtClayContext *ctx, const MtClayId *id, MtClayRect *out_bounds, int32_t *out_found);

int32_t mt_clay_scroll(MtClayContext *ctx, const MtClayId *id, MtClayScroll *out_scroll, int32_t *out_found);

/* Sets the scroll position of the named container.  Clay clamps it on the
 * next begin; the container reads it when it is opened, so set it before
 * opening the container to move its content in the same frame. */
int32_t mt_clay_set_scroll(MtClayContext *ctx, const MtClayId *id, MtClayVec2 position, int32_t *out_found);

int32_t mt_clay_pointer_state(MtClayContext *ctx, int32_t *out_state);

int32_t mt_clay_layout_size(MtClayContext *ctx, MtClaySize *out_size);

/* ---- commands (valid after end, until the next begin) ---- */

int32_t mt_clay_command_count(MtClayContext *ctx, int32_t *out_count);

int32_t mt_clay_command_at(MtClayContext *ctx, int32_t index, MtClayCommand *out);

/* Copies at most `capacity` bytes of the TEXT command at `index` into
 * `out_bytes` and writes its full length to `out_length`.  `out_bytes` may be
 * null to query the length. */
int32_t mt_clay_command_text(MtClayContext *ctx, int32_t index, uint8_t *out_bytes, int32_t capacity, int32_t *out_length);

int32_t mt_clay_generation(MtClayContext *ctx, uint32_t *out_generation);

/* ---- errors ---- */

/* The first error of the failed frame: an MT_CLAY_ERROR_* code and, when it
 * is MT_CLAY_ERROR_CLAY, the MT_CLAY_CLAY_ERROR_* kind.  Both are 0 when no
 * frame has failed. */
int32_t mt_clay_error(MtClayContext *ctx, int32_t *out_code, int32_t *out_clay_kind);

/* Copies at most `capacity` bytes of the diagnostic and writes its full
 * length to `out_length`.  `out_bytes` may be null to query the length. */
int32_t mt_clay_error_text(MtClayContext *ctx, uint8_t *out_bytes, int32_t capacity, int32_t *out_length);

#ifdef __cplusplus
}
#endif

#endif /* MT_CLAY_H */
