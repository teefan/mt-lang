# Typed JSON serialization (`std.json.codec`)

`std.json.codec` is a small typed serialization layer on top of
`std.json.strict` (`docs/strict-json.md`).  It provides explicit, composable
`Codec[T]` values for primitives, owned `string.String` text, `Option[T]`,
`vec.Vec[T]`, structs, enums, tagged variants and custom codecs.

The module is deliberately explicit rather than a runtime-reflection or
implicit-derive system: codecs are values built once and reused, and struct
layout is read with existing compile-time reflection (`fields_of` and
`offset_of`).  Enums use `members_of`.  The layer is independent of the
legacy `std.json` cJSON facade and does not change `std.json` or `std.fmt`.

## Quick use

```mt
import std.json.codec as codec
import std.json.strict as strict
import std.string as string
import std.vec as vec

struct Address:
    city: string.String
    zip: int

var str_c = codec.string_codec()
defer: str_c.release()
var int_c = codec.int_codec()
defer: int_c.release()

var fields = vec.Vec[codec.FieldSpec].create()
defer: codec.release_fields(ref_of(fields))
var city_field = codec.field[string.String]("city", str_c)
fields.push(move_value(city_field))
fields.push(codec.field[int]("zip", int_c))

var address_c = codec.struct_codec[Address](
    fields.as_span(),
    codec.default_struct_options(),
) else as failure:
    return failure
defer: address_c.release()

var address = address_c.decode_text("{\"city\":\"Cần Thơ\",\"zip\":900000}") else as failure:
    return failure
defer: address_c.release_value(ref_of(address))

var rendered = address_c.encode_text(const_ptr_of(address)) else as failure:
    return failure
defer: rendered.release()
# rendered.as_str() == "{\"city\":\"Cần Thơ\",\"zip\":900000}"
```

`decode_text` / `encode_text` call `std.json.strict` and therefore inherit its
exact int64/float rules, duplicate-key rejection, UTF-8/surrogate checks,
byte/depth/item limits and deterministic compact output (object keys sorted by
UTF-8 bytes, array order preserved).  The same codec also has `encode` /
`encode_at`, `decode` / `decode_at` for direct `strict.Value` conversion, and
`release_value(ref_of(value))` for recursive cleanup.

## Codec API

| API | Behavior |
|---|---|
| `bool_codec()` | JSON boolean only. |
| `int_codec()` | JSON integer in signed 32-bit range; encode/decode range checked. |
| `uint_codec()` | JSON integer in unsigned 32-bit range. |
| `long_codec()` | JSON integer in the exact signed 64-bit range parsed by `std.json.strict`. |
| `bounded_long_codec(min, max)` | Result; rejects `min > max` with `invalid_config`; range checked on encode and decode. |
| `double_codec()` | Finite JSON float; also accepts exact-safe JSON integers (`|n| <= 2^53`). Integral floats retain float kind and `-0.0` is preserved by `std.json.strict`. |
| `string_codec()` | Owned `string.String`; decoding copies text out of the JSON value; invalid UTF-8 rejected on both encode and decode. |
| `option_codec[T](inner)` | JSON `null` maps to `Option.none`; any other value decodes through `inner`. |
| `vec_codec[T](inner)` | JSON array; decodes elements in order, cleans up earlier elements on failure. |
| `struct_codec[T](fields, options)` | Result; builds field layout from `fields_of(T)`/`offset_of(T, field)` and validates field specs. |
| `enum_codec[E]()` | Result; reflects `members_of(E)`, encodes member names as JSON strings, rejects unknown names. |
| `tagged_variant_codec[V](arms)` | Result; adjacent tagged shape and arm callbacks described below. |
| `make_codec[T](...)` / `stateless_codec[T](...)` | Custom callback codec; see callback contract below. |
| `codec.retain()` / `codec.release()` | Reference-counted codec context management. Builders retain inner codecs; releasing a caller's reference never invalidates a codec that retained it. Stateless codecs have a null context and release is a no-op. |

`Codec[T]` methods: `encode`, `encode_at`, `encode_text`, `decode`, `decode_at`,
`decode_text`, `retain`, `release`, `release_value`.

For structs, `field[T](name, codec)` creates a `FieldSpec` bound to a struct
field name and retains `codec`.  Field specs own their spec text/default/codec
reference and are moved into a `Vec[FieldSpec]`; release the vector with
`codec.release_fields(ref_of(fields))`.  `struct_codec` does not take ownership
of that vector, it clones/retains what it needs into its own context.

### Policies

```mt
public enum UnknownFieldsPolicy: int
    reject = 0
    ignore = 1

public enum MissingFieldsPolicy: int
    error = 0
    zero = 1

public struct StructOptions:
    unknown_fields: UnknownFieldsPolicy
    missing_fields: MissingFieldsPolicy
```

`default_struct_options()` selects `reject` and `error`.  Field methods
(`FieldSpec`):

- `renamed(json_name)` — JSON key different from the struct field name.
- `skip_encoding()` — omit the field from encoded objects; decoding still reads
  it normally.
- `skip_decoding()` — never read the incoming key; if `with_default` is set the
  default is decoded for that field, otherwise it remains byte-zero.  A skipped
  key is still recognized as known, so the unknown-field policy does not reject
  it.
- `skipped()` — shorthand for both skip flags.
- `with_default(const_ptr[strict.Value])` — stores a cloned strict JSON default;
  when the field is absent (or `skip_decoding` forces initialization), the
  field codec decodes that default value at the field path.  Defaults are
  explicit and reusable; an invalid default surfaces as a normal decode error
  at that field path.

Unknown-field rejection reports the first unknown entry in source order.
Decoding iterates fields in struct declaration order, so the first bad field
deterministically wins.  Struct specs missing a field, naming a field not in
`T`, duplicating a field or JSON name, or binding a codec whose generic type
does not match the reflected field type are rejected at build time with
`ErrorKind.invalid_config` (each codec carries a per-specialization type tag
checked against `field.type`).

### Enums

Enums serialize as member-name JSON strings.  Duplicate member names/values
and backing storage wider than 64 bits are rejected at build time.  The
implementation copies the backing integer bytes directly into `E` instead of
using a generic enum cast, avoiding a current compiler cross-module cast
limitation; all supported targets (`linux-x86_64`, `windows-x86_64`, `wasm32`,
`android-arm64-v8a`/`android-x86_64`) are little-endian.  Enum values outside the reflected member table fail
encoding with `invalid_value` at the current path.

### Tagged variants

`tagged_variant_codec[V](arms)` uses the fixed adjacent-tagged JSON shape:

```json
{"payload": <arm payload JSON>, "tag": "<arm tag>"}
```

Each `variant_arm[V](tag, matches, encode_payload, decode_payload, release_value)`
supplies non-capturing function callbacks:

- `matches(const_ptr[V]) -> bool` — true for exactly one arm of a value.
- `encode_payload(const_ptr[V], path) -> Result[strict.Value, Error]` — returns
  the payload JSON for the matching arm; may return error with path.
- `decode_payload(const_ptr[strict.Value], path, ptr[V]) -> Option[Error]` —
  parses the payload and writes a complete `V`; on failure it must release any
  partial payload allocations and leave destination storage safe to zero.
- `release_value(ptr[V])` — releases owned payload resources for a decoded
  value of that arm.

The dispatcher rejects unknown top-level keys, missing/non-string `tag`,
unknown tags, missing `payload` and multiple matching arms.  It zeroes the
destination on decode failure and after `release_value`.  Duplicate or empty
arm tags are rejected with `invalid_config`.

### Custom codecs and callback contract

`make_codec[T]` accepts callbacks and a reference-counted context; use
`stateless_codec[T]` when no context is needed:

```mt
public type EncodeFn = fn(
    value: const_ptr[void], path: str, context: ptr[void]?,
) -> Result[strict.Value, Error]

public type DecodeFn = fn(
    value: const_ptr[strict.Value], path: str, dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]

public type ReleaseValueFn = fn(value: ptr[void], context: ptr[void]?) -> void
public type RetainContextFn = fn(context: ptr[void]) -> void
public type ReleaseContextFn = fn(context: ptr[void]) -> void
```

Callbacks are `fn` function pointers (not capturing `proc` closures), so
storing them allocates no closure environment.  A decode callback receives
zero-initialized destination storage, must write a complete `T` on success,
and on failure must release anything it allocated and leave `dest`
zero-safe; the composite decoders in this module also clean up previously
decoded fields/elements and zero the outer destination.  `EncodeFn` releases
any partial value it created before returning failure.  `ReleaseValueFn` must
accept a zero-initialized value (all built-in codecs do; for example zero
`Option` storage is byte-zero, and releasing zero `String`/`Vec` storage is
safe).  When composing a codec with `make_codec` into another codec, retain
on `retain_fn` and decrement/free on `release_context_fn` (the context is
reference counted exactly like the built-in contexts).

`error_at(kind, path, message)` and `field_path` / `index_path` are public for
custom codec implementations.

## Error paths, ranges and cleanup

Errors carry `ErrorKind`, an owned JSON path, an owned message and (for
strict-parser/renderer failures) non-zero `line`, `column`, `offset` fields:

- `$` is the root; identifier keys use `.name`; array elements use `[i]`;
  other keys use bracket-quoted JSON strings such as `$["extra.key"]` or
  `$["$asset"]`.
- Strict JSON parse errors map to `json_syntax`, `json_invalid_utf8`,
  `json_duplicate_key`, `json_number_out_of_range`, `json_limit` and
  `json_quota`; strict render failures map to the corresponding kinds.
- Typed decode failures use `type_mismatch`, `missing_field`, `unknown_field`,
  `unknown_enum_member`, `unknown_variant_tag`, `out_of_range`, `invalid_value`,
  `invalid_config` and `non_finite`.
- Ranges: 32-bit signed `int`, 32-bit unsigned `uint`, full signed int64
  `long`, configurable `bounded_long_codec` bounds, finite doubles and the
  exact-safe double integer limit `2^53`, and 64-bit enum backing storage.
- **Limits are symmetric and explicit.** `encode_text` and `decode_text`
  apply the shared `strict.default_limits()` policy (default 65,536 items per
  container, 64 nesting levels, 32 MiB serialized bytes); a value over the
  default limit fails encoding with `json_limit`/`json_quota` before any write.
  `encode_text_with_limits` and `decode_text_with_limits` accept explicit
  `strict.Limits` for both directions.  Callers encode with the save policy
  before publishing an atomic replacement so a rejected encode leaves the
  previous save untouched.
- On any partial decode failure, every already-decoded owned field/element is
  released and destination storage is zeroed.  Partial encode failure releases
  the partial `strict.Value` tree.

## Ownership

- `decode*` returns values that own fresh copies of all decoded text and
  containers.  The source `strict.Value` or input `str` can be released
  immediately; the decoded value remains valid until
  `codec.release_value(ref_of(value))`.
- The caller owns returned `strict.Value`/`string.String` results from
  `encode*` and must release them.
- Codec contexts and field specs are explicit manual resources; builders retain
  inner codec contexts so callers may release their intermediate codecs in any
  order after composition.

## Reflection scope and compile-time type comparisons

Struct field layout, field names, offsets and enum member names/values come
from `fields_of(T)`, `offset_of(T, field)` and `members_of(E)`.

Compile-time `when` type comparisons resolve local, imported, and constructed
type identities consistently in semantic checking and lowering, including
module qualification and generic type arguments:

```mt
struct Box:
    value: int

function is_box[T]() -> bool:
    when T == Box:
        true:
            return true
    return false
```

`is_box[Box]()` is true, comparisons against `string.String`, `Option[int]`
and `vec.Vec[int]` resolve to their concrete identities, and same-short-name
types from different modules or different type arguments compare distinct.
The semantic specialization pass checks only the selected branch for concrete
type arguments.  Generic associated method dispatch still cannot substitute
arbitrary type parameters in expression position; explicit `Codec[T]`
composition plus reflection-based field layout/enum members and build-time
type-tag checks remain the codec design.

## Verification

```sh
cd /path/to/MTLang
build/stage2/mtc test test/mt/json_codec_test.mt -I . --timeout 120
build/stage2/mtc test test/mt/json_codec_test.mt -I . --timeout 120 --sanitize
```

`test/mt/json_codec_test.mt` covers primitive/range/double/UTF-8 behavior,
nested structs with owned strings/options/vectors, policies (unknown, missing,
rename, defaults, skips), enum backing widths and negatives, tagged variants
with payload cleanup, custom codecs, precise error paths, input release
ownership and partial-failure cleanup under ASan/LSan.  Boba's staged
`ResolvedResource` transfer proof is documented in `BobaEngine/docs/typed-json.md`.
