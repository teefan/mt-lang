# `std.json.strict` — native strict JSON

`std.json.strict` is the native strict JSON path for Milk Tea.  It is a
separate module from the cJSON-backed `std.json` facade so existing `std.json`
consumers keep their API and ownership contracts unchanged; new code and the
Boba candidate backend use `std.json.strict` directly.

## Contract

- **Syntax.** UTF-8 text following JSON value/whitespace/string/array/object
  grammar; only space, tab, LF and CR are whitespace; strings reject raw bytes
  below `0x20`; escapes are `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`,
  and `\uXXXX`; surrogate pairs decode; lone high/low surrogates, invalid hex
  and unknown escapes fail.  Invalid UTF-8 anywhere in the document fails
  before parsing with the line/column of the first invalid sequence.
- **Numbers.** Integer tokens (`-?(0|[1-9][0-9]*)`) are exact signed 64-bit
  integers; values outside `[-9223372036854775808, 9223372036854775807]`, and
  integer tokens with leading zeroes, fail.  Tokens with a fraction and/or
  exponent become IEEE-754 binary64 (`float`) values; non-finite overflow
  (`1e999`) fails rather than producing infinity.  `9007199254740993` is
  preserved exactly as an integer.  `-0` is integer zero; `-0.0` preserves its
  sign bit as a float.
- **Objects.** Duplicate keys are rejected after full escape decoding, at the
  second key's opening quote (`{"a":1,"\u0061":2}` is a duplicate).  Object
  member insertion/source order is retained in `Value.object_entries`, and an
  internal hash index makes `get`/`set` and duplicate detection average O(1).
- **Arrays.** Element order is preserved.  Arrays and objects each allow at
  most `Limits.max_items` members (default 65,536).
- **Budgets.** `Limits` carries maximum input bytes (default 32 MiB), maximum
  container nesting depth (default 64 containers; top-level scalar is depth 0,
  so `[[[...]]]` requires one container level per bracket pair), and per-array
  or per-object item count.  Exceeding a budget returns an explicit error.
  The same `Limits` policy applies to rendering: `render_with_limits` /
  `render_pretty_with_limits` validate depth, item count, and rendered byte
  size before returning text (`limit` for depth/items, `quota` for bytes).
- **Errors.** `Error { kind, message, line, column, offset }` uses 1-based
  line and byte column and 0-based byte offset.  `ErrorKind` is one of
  `syntax`, `invalid_utf8`, `duplicate_key`, `number_out_of_range`, `limit`,
  `quota`, or `non_finite` (rendering).  Error locations point at the offending
  byte/token: unexpected or missing bytes at the current/EOF position, invalid
  escape at the escaped character, invalid unicode digit at the digit,
  duplicate at the key quote, out-of-range number at token start, invalid
  UTF-8 at the first invalid sequence, and quota at 1:1/offset 0.  Error
  messages are owned `string.String`s and released with `Error.release()`.
- **Ownership.** `parse`/`parse_with_limits` return an owned tree; call
  `Value.release()` exactly once.  Arrays/objects own their children.  `set`
  takes ownership of its argument (releasing it when the target is not an
  object and replacing/releasing any old value); `push` likewise takes
  ownership and releases when the target is not an array.  `make_string` takes
  ownership of a `string.String`; `make_string_copy` copies bytes.  `get` and
  the `array_get`/`get_*` helpers return borrowed views/pointers valid until
  the owning container is mutated or released.  `clone()` deep-copies strings
  and containers, including the object index.  Internal partial trees are
  released on every failure path.

## Deterministic output

`render(value)` (compact) and `render_pretty(value)` return
`Result[string.String, Error]`.  The rules are fixed:

- Compact output has no insignificant whitespace; pretty output uses 2 spaces
  per nesting level, `": "` after object keys, `,\n` between members, and
  newlines after `{`/`[` and before `}`/`]`; empty containers render `{}`/`[]`
  in both modes.
- Object members are ordered by ascending UTF-8 byte order (`str.compare`),
  with a stable merge sort (O(n log n)); arrays preserve their element order.
- Strings emit valid UTF-8 bytes unchanged except `"` → `\"`, `\` → `\\`,
  `0x08` → `\b`, `0x0C` → `\f`, `0x0A` → `\n`, `0x0D` → `\r`, `0x09` → `\t`,
  and other bytes below `0x20` → lowercase `\u00xx`.  `/` and non-ASCII UTF-8
  are not escaped.  Invalid UTF-8 strings or keys in a programmatically built
  value are rejected with `invalid_utf8` instead of producing invalid JSON.
- Integers render in exact base-10 digits.  Finite floats render as the
  shortest `%g` decimal (precision searched 1..17, libc decimal separator
  normalized to `.`) that parses back bit-identically with `strtod`; if that
  representation has no `.`, `e`, or `E`, `.0` is appended so re-parsing keeps
  `float` kind (for example `1.0`, `1000.0`).  Signed zero is always `-0.0`;
  positive zero is `0.0`; non-finite floats are rejected with `non_finite`.
  The exponent spelling follows the target libc `%g` (currently glibc
  `e+03`-style two-digit exponents).  There is a defensive `%.17g` fallback.
- Numeric parsing/formatting translates between JSON's mandatory `.` and the
  process locale's decimal separator (discovered via `localeconv`) so output
  and accepted input stay JSON-valid even when `LC_NUMERIC` uses a comma;
  `tools/json_strict_locale_smoke.sh` exercises decimal-comma locales.

These rules are a deterministic serialization contract for this module, not a
claim of RFC 8785/JCS canonical-JSON conformance or of matching every JSON
implementation's number spelling; conformance tests pin the behavior above.

## API summary

```mt
import std.json.strict as json_strict

json_strict.parse(text)                     # -> Result[Value, Error]
json_strict.parse_with_limits(text, limits)
json_strict.render(value)                   # -> Result[string.String, Error]
json_strict.render_pretty(value)
json_strict.render_with_limits(value, limits)
json_strict.render_pretty_with_limits(value, limits)
json_strict.default_limits()
json_strict.make_null/make_bool/make_int/make_float/make_string/make_string_copy/make_array/make_object
value.is_null/is_bool/is_int/is_float/is_number/is_string/is_array/is_object
value.as_bool/as_int/as_float/as_string
value.array_len/array_get/object_len/get/get_* /set/push/set_*/push_*/clone/release
```

## Tests

`test/mt/json_strict_test.mt` covers exact integer limits/overflow and
`9007199254740993`, duplicate decoded keys and locations, invalid UTF-8 and
surrogates, embedded NUL and escapes, trailing input, depth/item/quota limits,
deterministic key sort/array order/pretty output, float round-trip kind/signed
zero, non-finite/invalid-UTF-8 render rejection, partial-tree cleanup loops and
a 4,096-key out-of-order object parse/render/lookup.  Commands:

```sh
build/stage2/mtc test test/mt/json_strict_test.mt -I . --timeout 120
build/stage2/mtc test test/mt/json_strict_test.mt -I . --timeout 120 --sanitize
tools/json_strict_locale_smoke.sh build/stage2/mtc
```
