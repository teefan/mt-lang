# Milk Tea Language Manual

This manual documents the Milk Tea language as implemented today (0.50.0) in the lexer, parser, semantic checker, and compiler tests.

See the [build guide](build-guide.md) for package resolution and the [migration guide](migration-guide.md) for upgrade instructions. The `@[test]` attribute, assertion intrinsics, and `mtc test` runner are documented in `docs/testing.md`.

## 1. Source Files And Modules

For package inputs, `mtc check`, `mtc build` and `mtc inspect` share dependency and platform resolution. Use `--platform linux|windows|wasm|android` to select a different platform. From the package root, `mtc inspect --format json` reports checked declarations, types, attributes and source ranges in [mtc.inspect.v1](compiler-inspect.md) without running the program.


Milk Tea source files use the `.mt` extension.

A file can be either:

- an ordinary source file (the normal source form; no header; module name comes from the path)
- an external file (`external`) for raw ABI bindings

### 1.1 Ordinary file

```mt
function main() -> int:
    return 0
```

### 1.2 External file

```mt
external

include "raylib.h"
link "raylib"

struct Color:
    r: ubyte
    g: ubyte
    b: ubyte
    a: ubyte

external function InitWindow(width: int, height: int, title: cstr) -> void
```

Rules:

- In ordinary files, `import` statements are parsed only at the top.
- In external files, leading `import` statements are allowed after `external`.
- Only external files accept `include`, `link`, and `compiler_flag` directives.
- External files are the dedicated raw ABI surface, usually for `std.c.*` bindings and bindgen output.
- After leading imports and directives, external files are intentionally narrow: they contain raw ABI declarations, not ordinary module logic.
- Module lookup resolves `a.b.c` to `a/b/c.mt`.
- Module identity is inferred from the resolved source path.
- Platform-specific file variants are a compiler resolution rule, not a source-language import feature.
- For an active target platform `P`, the compiler resolves `a.b.c` by preferring `a/b/c.P.mt` and falling back to `a/b/c.mt`.
- Valid platform filename suffixes are `linux`, `windows`, `wasm`, and `android`.
- The platform suffix is not part of the module name. `import a.b.c` stays the same on every target.
- Milk Tea does not have a source-level conditional compilation syntax such as `#if`, `#ifdef`, or per-declaration platform attributes.
- Circular module imports are supported. When two modules import each other, the compiler uses forward-declaration bindings for the first pass and full type-checked bindings for the second pass, enabling cross-module type references and constructors in cycle groups.

## 2. Lexical Rules

### 2.1 Indentation and newlines

- Blocks are indentation-based.
- `:` starts a block.
- Indentation must be spaces only.
- Tabs are rejected.
- Indentation must be a multiple of 4 spaces.
- Indentation can increase by only one level (4 spaces) at a time.
- Newlines end statements, except while inside `()` or `[]`, or when the previous physical line ends with a binary operator.

For long expressions, prefer delimiter-based wrapping:

```mt
let total = (
    subtotal
    + tax
    - discount
)
```

Milk Tea also accepts continuation after a line-ending binary operator:

```mt
let total = subtotal +
    tax -
    discount
```

The continuation operator set is closed: `+` `-` `*` `/` `%`, `|` `&` `^`, `<<` `>>`, `==` `!=` `<` `<=` `>` `>=`, `and` `or` `is`, and `..`. Assignment operators and unary `not` are excluded — wrap in `()` when a break is needed there.

Starting a new physical line with an operator is a hard error (`operator '<op>' cannot start a statement`); end the previous line with the operator, or wrap the expression in `()` if that layout is clearer. The one exception is a match-arm or-pattern, which may continue with `|` at the arm's indentation (§4.2). Member-access chains that exceed one line wrap in `()` with leading dots:

```mt
let total = (
    values.iter()
        .filter(pred)
        .fold(0, add)
)
```

### 2.2 Comments

- `#` starts a line comment.

Documentation comments use `##` and attach to the nearest next declaration
without a blank line in between.

```mt
## Draws a colorful triangle strip.
## Values are normalized to screen center.
function draw_strip() -> void:
    return
```

Rules for documentation comments:

- Only lines that start with `##` are documentation.
- Contiguous `##` lines form one markdown block.
- A blank line breaks attachment.
- Plain `#` comments are ignored by hover documentation.
- Documentation attaches only to declarations (`function`, `struct`, `union`, `enum`, `flags`, `variant`, `type`, `const`, `var`, `let`, `extending`, `opaque`, `interface`).

### 2.3 Literals

Supported literals:

- integer: `42`, `0xff`, `0b1010`, with `_` separators. Integer type suffixes: `42u` (`uint`), `0xFFub` (`ubyte`), `100z` (`ptr_uint`), `7i` (`int`), `-1l` (`long`), etc.
- float: `3.14`, `1.2e-3`, `1.1920929E-7`, `1.0f` (float suffix), `1.0d` (double suffix)
- character: `'a'`, `'\n'`, `'\t'`, `'\\'`, `'\''`, `'\0'`, `'\x41'`. Type is `ubyte`. Escape sequences: `\n`, `\r`, `\t`, `\\`, `\'`, `\"`, `\0` (null), `\xNN` (hex byte).
- string: `"hello"` (`str`). String escapes: `\n`, `\r`, `\t`, `\0`, `\"`, `\'`, `\\`; any other escaped character is taken literally (the backslash is dropped), and hex byte escapes (`\xNN`) are character-literal only. `str + str` concatenates (§5.3); see §8 for text-building details.
- cstring: `c"hello"` (`cstr`)
- heredoc string: `<<-TAG ... TAG` (`str`)
- heredoc cstring: `c<<-TAG ... TAG` (`cstr`)
- format string: `f"count=#{count}"`
- booleans: `true`, `false`
- null: `null`, typed null `null[ptr[char]]`

### 2.4 Operators and punctuation

Symbols:

- delimiters: `(` `)` `[` `]`
- separators/access: `:` `,` `.`
- type markers: `->` `?`
- arithmetic: `+ - * / %`
- bitwise: `~ & | ^ << >>`
- comparison: `== != < <= > >=`
- assignment: `= += -= *= /= %= &= |= ^= <<= >>=`
- variadic marker: `...`

Word operators:

- `and`, `or`, `not`
- `is` — variant arm membership test (`expr is Variant.Arm` returns `bool`; desugars to a `match` expression)
- `in`, `out`, `inout`, `consuming` (reserved for `foreign function` parameter modes; legacy call-site forms are rejected semantically)

## 3. Declarations

Top-level declarations:

- `const`
- `const function` — compile-time-evaluable function
- `var`
- `type`
- `attribute`
- `interface`
- `struct`
- `union`
- `variant`
- `enum`
- `flags`
- `opaque`
- `extending`
- `function`
- `async function`
- `external function`
- `foreign function`
- `event`
- `static_assert(...)`
- `when` — compile-time conditional; may appear at module level or inside function bodies

File-kind note:

- Ordinary files may use the full declaration surface above.
- External files use a restricted declaration surface: `const`, `type`, `struct`, `union`, `enum`, `flags`, `opaque`, and `external function`. External files cannot declare new attributes, but supported attribute applications such as `@[packed]` and `@[align(...)]` may still appear on declarations that accept them.
- `event` declarations are not allowed in external files.

### 3.1 Visibility

- `public` is supported for exportable ordinary declarations.
- `public` is rejected on `extending` blocks.
- `public` is rejected on ordinary `external` declarations and `static_assert`.
- In external files, declarations are implicitly exported and `public` is rejected.

### 3.2 Constants and variables

```mt
const WIDTH: int = 1280
var counter: int = 0
var scratch: array[ubyte, 256]
```

Block-bodied `const` uses `->` instead of `:`:

```mt
const NEXT_POW2 -> int:
    var n: int = 1
    while n < 1024:
        n = n * 2
    return n
```

The block body is evaluated at compile time. Allowed inside the block: literals (character literals fold to their byte value), names of other `const` values, arithmetic, `str` concatenation (`+`), control flow (`if`/`else if`/`else`, `while`, `for`, with `break` and `continue`), `match` expressions, index and range access (`arr[i]`, `s[i]`, `arr[start..stop]`, `s[start..stop]`), struct member access, `let` and `var` declarations (including tuple/struct destructuring and `else:` / `else as error:` guard forms), assignment (including compound assignment to block-local struct fields and array elements), numeric prefix casts (`T<-value`), calls to other compile-time functions and const methods, and calls to whitelisted builtins (`size_of`, `align_of`, `offset_of`, `field_of`, `callable_of`, `attribute_of`, `has_attribute`, `attribute_arg`, `fields_of`, `members_of`, `attributes_of`).

Rules:

- `const` requires explicit type and initializer.
- A block-bodied form `const NAME -> TYPE:` followed by an indented block is also supported. The block is evaluated at compile time and must end with a `return` on every code path.
- Top-level `var` requires explicit type; initializer is optional.
- Top-level `var` initializer must be static-storage-safe.
- Local declarations:
  - `let` is immutable
  - `var` is mutable
- A local declaration without initializer requires explicit type and must be zero-initializable.
- `const` storage is read-only. Safe code cannot assign to it or form a mutable pointer, reference, or writable span over it: a range slice yields `const_span[T]`, and passing it to a `ref`/`span` parameter, `get` as a `ptr`, `ptr_of`, or `ref_of` is rejected. `const_ptr_of` produces the read-only pointer; `const_span[T]` is the read-only many-element view. A `const` array's `as_span()` and range slices produce `const_span[T]`, and a writable `span[T]` widens to `const_span[T]`. Raw-pointer and `unsafe` code can still subvert the rule, as in C.
- `let` and `var` declarations may use a guard form over nullable values, `Option[T]`, and `Result[T, E]`:

```mt
let window = maybe_window else:
    return 1

let image = load_image(path) else:
    return 1

var runtime = maybe_runtime else:
    return 1
```

Rules for `let ... else:` and `var ... else:`:

- both `let` and `var` support an `else` block
- the initializer must have type `T?`, `Option[T]`, or `Result[T, E]`
- an explicit type annotation, if present, must name the success type `T`
- for `Option[T]`, the bound name is the `some.value`
- for `Result[T, E]`, the bound name is the `success.value`
- `let _ = expr else:` discards the success value and does not introduce a local binding
- for `Result[T, E]`, `else as error:` optionally binds the `failure.error` value inside the `else` block
- `Result[void, E]` uses the same surface via `let _ = expr else:`
- the `else` block must exit control flow (`return`, `break`, `continue`, or another terminating path)

Tuple and struct destructuring:

```mt
let (a, b) = pair()
let Vec2(x, y) = get_position()
let (_, _, title) = triple   # _ discard may repeat
```

Tuple destructuring binds each element by position. Struct destructuring binds each field by name against the source struct's declared field order. Destructured `let` bindings are immutable like plain `let` bindings; use `var (a, b) = ...` when the bound elements must be reassigned or passed to editable methods. Calling an editable method requires a mutable (`var`) receiver.

`try` Result/Option propagation:

```mt
let parsed = try parse(input)
let lowered = try lower(parsed)
return Result[Output, Error].success(value= lowered)
```

- `try expr` requires `Option[T]` or `Result[T, E]` with a non-`void` success type. Custom variants with matching arm names are not accepted in v1.
- on success, `try expr` evaluates to the unwrapped `T`
- on failure, `try expr` returns `Option[_].none` or `Result[_, E].failure(error= ...)` from the enclosing function or proc
- as an expression statement, `try expr` also accepts `Option[void]` or `Result[void, E]`; success continues and failure returns early
- `try expr` is only allowed inside function and proc bodies
- inside `async` functions, failure completes the task early
- `try expr` is not allowed inside `defer` blocks
- the enclosing function or proc must return a compatible type — `Option[_]` or `Result[_, E]` with the same error type `E`
- `let _ = expr else:` is still useful when you need an explicit `else` block or `else as error:` binding

### 3.3 Type aliases

```mt
type Seconds = float
type Callback = fn(level: int, message: cstr) -> void
```

Callable and `ref[...]` rules:

- Plain stored `ref[T]` values are rejected in constants, module variables, and nested local storage such as arrays or other generic containers.
- Struct and union fields are public by default. `private` before a field makes it accessible only inside its declaring module; private fields do not appear in imported construction or member access. Methods are module-local by default; `public` exports them. Top-level declarations (functions, structs, variants, enums, constants, types) are module-private unless marked `public`; importing modules cannot name, construct, or call non-public declarations. `private` is also accepted as an explicit spelling for non-exported methods and top-level declarations.
- In struct or union fields, bare `ref[T]` auto-generates an implicit lifetime parameter. The struct becomes non-owning and inherits ref-like restrictions: allowed as function params and local `let` variables, rejected as returns and module storage. Explicit lifetimes (`ref[@a, T]`) are still supported when the lifetime needs to be shared across fields.
- Ordinary local bindings may still hold a direct `ref[T]` value, for example `let handle = ref_of(counter)`.
- `fn(...)` and `proc(...)` parameter types may use `ref[...]` directly in parameter position.
- Stored callable values may use `ref[...]` only in direct callable parameter positions. This includes `fn(...)` values and `proc(...)` closure values stored in locals, struct fields, and generic containers such as `array[...]`.
- Stored callable values may not use `ref[...]` in return types.
- Stored callable values may not nest `ref[...]` anywhere except direct callable parameter positions.
- External functions still cannot take `ref[...]` parameters, and ordinary functions still cannot return `ref[...]`.
- `proc` captures are value captures. A captured local is not a mutable alias back to the outer binding. Any storable type may be captured, including scalars, arrays, structs, and other `proc` values. Captured `proc` values participate in the ref-counted lifecycle: the capturing proc retains the captured proc on creation and releases it when the env is freed.
- `ref[T]` values are not capturable by design since they are non-owning.
- Shared mutable proc state should use explicit storage such as `std.box.alloc[T](...)` or other explicit pointer-backed state, not implicit mutable capture.

### 3.4 Struct, union, enum, flags, opaque

```mt
struct Vec2:
    x: float
    y: float
```

Structs are value types. Assignment, argument passing, and aggregate literals
copy the value; an array member is copied element by element, not aliased.

```mt
struct Counter:
    value: int

extending Counter:
    function read() -> int:
        return this.value

    editable function bump() -> void:
        this.value += 1

    static function zero() -> Counter:
        return Counter(value = 0)
```

```mt
union Number:
    i: int
    f: float

enum State: ubyte
    idle = 0
    running = 1

# Backing type defaults to int; values auto-increment from 0:
enum Color:
    red
    green
    blue

flags Mask: uint
    a = 1 << 0
    b = 1 << 1

opaque SDL_Window

variant Token:
    ident(text: str)
    number(value: int)
    eof
```

`struct` and `opaque` declarations may add nominal interface conformance with `implements`:

```mt
struct NPC implements Damageable, Named:
    hp: int

opaque SDL_Window implements Closable
```

`variant` is a tagged union. Each arm may optionally carry named payload fields. Generic variants are supported via type arguments, for example `Option[int]`:

```mt
variant Option[T]:
    some(value: T)
    none

variant Result[T, E]:
    success(value: T)
    failure(error: E)
```

Arm constructors:

- Payload arm: `Token.ident(text = "hello")` — field names with `=`.
- No-payload arm: `Token.eof` — accessed as a bare member expression.

Declaration attributes use a leading `@[name(...)]` surface. User-defined attributes are declared with explicit targets such as `attribute[field] rename(name: str)` or `attribute[const, event] trace(name: str)`. Literal arguments are validated against the declared parameter types, including fixed-width integer ranges; an out-of-range argument reports a compile error naming the attribute and parameter (`spawn`, `count`, `ubyte`). Attribute names and applications are validated during semantic checking as well as inspection: unknown attributes, wrong target kinds, malformed argument names or counts, and duplicate contract applications are compile errors. User attribute declarations cannot claim the compiler-reserved contract names `no_heap`, `pure`, or `no_escape`. Built-in `packed` and `align(bytes)` are predefined struct attributes; `deprecated(message: str)` is predefined and targets callables (functions and methods), struct, const, enum, flags, union, variant, and event:

```mt
@[packed]
struct Header:
    tag: ubyte

@[align(16)]
struct Mat4:
    data: array[float, 16]
```

`align(...)` must be a positive power of two.

Low-level function attributes target non-generic, non-async top-level
functions and lower to GCC/Clang function attributes:

- `@[panic_handler]` — marks the program's single panic handler, a
  `function name(message: str) -> void`.  Generated `mt_fatal`/`mt_fatal_str`
  helpers call this function and then trap instead of using libc `stderr`/
  `abort`; this is what lets a freestanding build panic without a C runtime.
- `@[naked]` — emits `__attribute__((naked))`; the body should contain only
  `asm(...)` statements.
- `@[interrupt]` — emits `__attribute__((interrupt))`.  On x86_64 the compiler
  requires a handler signature such as `(frame: ptr[void]) -> void`; build
  interrupt handlers with `-mgeneral-regs-only` (required by GCC and also
  silences Clang's `-Wexcessive-regsave` when the handler makes calls).
- `@[section("name")]` — emits `__attribute__((section("name")))` and keeps the
  function out-of-line (`noinline`) and present (`used`).
- `@[align(N)]` on a function — emits `__attribute__((aligned(N)))` with the
  same `noinline`/`used` guarantees.
- `@[used]` — emits `__attribute__((used))` and seeds reachability so an
  unreferenced top-level function (for example an assembly callback) survives
  optimization and remains in the object.
- `@[export]` — keeps the function definition externally visible with its
  normal module-prefixed C linkage name and seeds reachability so linker code,
  boot assembly, or other translation units can call it.  Works with
  `@[naked]` and `@[interrupt]` when the symbol itself must carry the
  attribute.
- `@[link_name("name")]` — exports a C-ABI forwarding wrapper named `name`
  that calls the normal module-local Milk Tea function.  Useful for defining
  standard runtime ABI symbols or a kernel entrypoint.  It cannot be combined
  with `@[naked]` or `@[interrupt]` (use `@[export]` for those).

Module-level `var` and storage `const` declarations accept the same low-level C
data attributes:

- `@[section("name")]` — emits `__attribute__((section("name")))` on the data
  definition (page tables, stacks, boot data).
- `@[align(N)]` — emits `__attribute__((aligned(N)))`.
- `@[used]` — emits `__attribute__((used))` and keeps the definition (and any
  `@[link_name]` alias) in the generated C even when unreferenced; attributed
  imported constants also survive constant pruning.
- `@[export]` — gives the definition external C linkage under its normal
  module-prefixed symbol name.
- `@[link_name("name")]` — gives the definition external linkage and emits a
  C alias (`__attribute__((alias(...)))`) with the exact requested symbol name.
  Boot assembly and linker scripts reference the alias; Milk Tea code keeps
  using the module-qualified internal name.  In object-mode builds, consumer
  module units declare attributed constants `extern` while the owning module
  unit defines them once, so there is a single copy in `.rodata`/custom
  sections.  In `--kind static|shared` library builds, `public` constants and
  `var` declarations keep external storage in their owning unit; shared builds
  hide private module helpers/symbols from the dynamic symbol table.

Data attributes are not valid on `external var` declarations (which only
declare a symbol owned elsewhere), and function-only attributes (`@[naked]`,
`@[interrupt]`, `@[panic_handler]`) are rejected on data declarations.

```mt
@[naked]
@[section(".text.stub")]
@[align(16)]
function isr_stub() -> void:
    unsafe: asm("iretq")

@[panic_handler]
function kernel_panic(message: str) -> void:
    while true:
        pass
```

Compile-time reflection over validated attributes uses `has_attribute`, `attribute_of`, `attribute_arg[T]`, `field_of`, and `callable_of`.

The current C backend lowers `packed` / `align(...)` attributes with GNU-style `__attribute__((...))`, so these layout controls currently require a Clang/GCC-family compiler. On Windows that means Clang or GCC-family toolchains such as MinGW; `cl.exe` is not a supported backend for these attributes today. On wasm/browser targets the same feature works through Emscripten `emcc`, which is Clang-based.

Language-level keywords and reserved words are accepted as:
- variant arm names (`return(val: int)`, `if(arg: bool)`)
- struct and union field names (`return: int`, `let: str`)
- enum and flags member names (`return = 1`, `if = 6`)
- variant arm payload field names (`execute(return: int)`)
- lifetime parameter names (`struct Buf[@return]`)
- type parameter names (`struct Box[return]`, `identity[type]`)
- named arguments in struct/variant literals (`Meta(return = 1)`)
- named tuple fields (`(return = 1, let = 2)`)

Primitive type names (`int`, `str`, `bool`, `ref`, `ptr`, `span`, `type`, etc.) remain reserved and cannot be used as names.

### 3.4a Enum and flags operators

Enum and flags values support the full set of comparison operators (`==`, `!=`, `<`, `<=`, `>`, `>=`) against values of the same enum type and against their backing integer type. Comparisons use the underlying integer backing values.

```mt
const IS_RUNNING: bool = State.running == State.running
const IS_AFTER:   bool = State.running > State.idle
```

Flags values also support bitwise operators (`|`, `&`, `^`, `~`) where both operands share the same flags type.

### 3.4b Struct and variant equality

Struct and variant values support `==` and `!=`. The compiler generates a
field-wise comparison helper per compared aggregate type.

Rules for structs:

- Two struct values compare equal when every field compares equal, in field
  order. Comparison is field-by-field, never a raw byte compare.
- A struct is equality-comparable when every field is itself
  equality-comparable: primitives, enums, flags, `str`, pointers, `ref[T]`,
  `fn(...)`, opaque, other comparable structs, comparable variants, arrays of
  comparable elements, and value nullables of comparable bases.
- Untagged `union` fields and non-comparable field types (`proc`, `span`,
  `simd`, `SoA`, `Task`, `dyn`) are rejected with a field-level error. Use
  `equal[T](...)` for those.

Rules for variants:

- Two variant values compare equal when the same arm is active and every
  payload field of that arm compares equal. No-payload arms compare by
  discriminant only.
- Recursive (cyclic) variants are supported: the C backend embeds cyclic
  fields as pointers, and those fields compare by pointer identity. A
  separately-constructed recursive value therefore compares unequal to
  another value of identical shape.
- Variant arm payload bindings (`match v: Token.ident as p:`) compare as
  payload structs.

General rules:

- `==`/`!=` on struct and variant constants folds at compile time.
- Comparison operands must have the same aggregate type.
- The canonical `equal[T](...)` hook remains available for types without
  `==` support and for custom equality semantics.

Example:

```mt
struct Vec2:
    x: float
    y: float

variant Shape:
    circle(radius: float)
    square(side: float)

function same_point(a: Vec2, b: Vec2) -> bool:
    return a == b

function same_shape(a: Shape, b: Shape) -> bool:
    return a == b
```

### 3.4c Behavioral contracts

`@[no_heap]` is a built-in, argument-free declaration attribute on body-bearing,
non-generic top-level functions and extension methods (including `editable`,
`static`, and primitive/`str` extension methods). It is a proof annotation, not
a runtime mechanism: it does not change C ABI, layout, linkage, dispatch,
inlining, cleanup or generated code.

```mt
@[no_heap]
public function update_game(dt: float) -> void:
    update_physics(dt)
    update_entities(dt)

extending World:
    @[no_heap]
    public editable function update(dt: float) -> void:
        ...
```

Rules:

- `@[no_heap]` takes no arguments and must be unique on a declaration.
- Interface methods, external/foreign declarations, structs, fields, constants,
  variables and other declarations are invalid targets. `@[pure]` and
  `@[no_escape]` are reserved names for future approvals and are rejected with
  an explicit "not implemented or approved" diagnostic. User attribute
  declarations cannot shadow any of the three reserved names.
- A generic function or a method whose receiver is generic is rejected with
  `contract/unsupported-generic`. A non-generic contracted callable may call a
  generic helper: every concrete specialization reached by the lowered call
  graph is checked as an instance; a specialization that is missing or cannot
  be closed fails closed.
- `async` declarations are syntactically valid targets but fail proof because
  their lowered task frame allocates with `mt_async_alloc`; creating or awaiting
  such a task from a contracted call path also fails.

**Semantics.** `@[no_heap]` promises that execution of the annotated callable
and all callables transitively reached through its lowered body performs no
allocation request in any of the three engine allocation classes:

- `heap` — owned/general heap allocation, heap-backed format-only locals, async
  frames, proc capture environments, detach handles, foreign `str as cstr`
  temporary copies, `mt_heap_*`, libc allocator calls, and recognized runtime
  allocator requests;
- `scratch` — public scratch arena allocation (`mt_scratch_alloc`), `str`
  concatenation (`mt_str_concat`), and scratch-backed format temporaries;
- `compiler-temp` — statement compiler-temporary arena allocation
  (`mt_compiler_temp_alloc`) and statement-scoped formatted temporaries.

Scratch and compiler-temporary blocks are backed by `malloc`/`realloc`, so they
count as violations too. Consequently `let s = f"..."` is a heap violation,
direct inline formatting still violates via `compiler-temp`, `left + right` is
a scratch violation, and literal concatenation folded at compile time has no
runtime allocation. `heap.release` and manual frees are not allocations by
themselves, but `no_heap` is not "pure": it says nothing about mutation, I/O,
locking, or termination, and an unknown effect elsewhere still fails closed.

**Fail-closed proof.** The proof runs over the real lowered IR for the selected
platform and compiler version. Branches surviving lowering are conservatively
treated as possible execution paths. The following are refusals, never implicit
passes: unresolved or indirect calls, proc/fn values, callable fields, `dyn`
interface dispatch, callbacks, external/foreign/raw calls (unless the compiler's
audited runtime effect table explicitly classifies the C helper), unclassified
`mt_*` runtime helpers, externally allocating concurrency/startup helpers,
unrecognized IR nodes, missing lowered instances, and interface-only (`mti`)
stub bodies without verified defining-module provenance. Recursion is handled
as a finite fixed point; a reachable allocation propagates through recursive
cycles and clean cycles terminate clean. The proof traversal itself has no
report truncation; rendered explanation evidence is bounded separately.

**Diagnostics and enforcement.** Contract failures are compile errors with
stable codes: `contract/target`, `contract/arguments`, `contract/duplicate`,
`contract/reserved-name`, `contract/unsupported-generic`, `contract/no-heap`,
`contract/unknown-effect`, `contract/coverage`, and `contract/proof-limit`.
Each failing contract declaration reports one deterministic primary error
(shortest/source-ordered definite allocation witness, otherwise coverage or
unknown effect) with the allocation kind and call path chain; synthesized
runtime sites map to the nearest source call or contract declaration span and
never point at line 0.

`mtc check` runs the proof automatically only when the checked program contains
contract declarations (contract-free checks do not lower). `mtc build`,
`mtc run`, `mtc test`, `mtc lower` and `mtc emit-c` refuse on proof errors before
C emission or execution. `mtc explain contracts` renders the read-only proof
result (`proven`, `violated`, or `unknown`) with bounded witnesses and coverage
gaps. `mtc inspect` validates and serializes `no_heap` as built-in attribute
metadata but does not lower or certify the proof. Contract attributes are
visible to compile-time reflection (`has_attribute`, `attributes_of`).

### 3.5 Interfaces

```mt
public interface Damageable:
    editable function take_damage(amount: int) -> void
    function is_alive() -> bool
```

Rules:

- Interface bodies contain `function`, `editable function`, or `static function` signatures.
- Generic interfaces are supported: `interface Mapper[T]: function map(x: T) -> T`.
- Interface methods may not declare their own type params — the type params come from the interface.
- Interface methods may not be `async`.
- Interface methods do not have bodies.
- `public` is allowed on the interface declaration, not on individual interface methods.
- Bare interface names are not runtime storage types; they are contracts used by `implements` and constrained generics.
- Runtime interface values use the `dyn[InterfaceName]` type constructor. A `dyn[I]` value is a fat pointer carrying a data pointer and a vtable pointer. Construct with `adapt[I](value: ref[T])` which verifies `T implements I` at compile time.
- Conformance uses type substitution: `struct Foo implements Mapper[int]` checks methods against `Mapper` with `T = int`.
- Generic interfaces instantiated through `dyn` must be fully specified: `dyn[Mapper[int]]` is valid; `dyn[Mapper]` is rejected.

### 3.6 Methods

Methods are declared in an `extending` block:

```mt
struct Counter:
    value: int

extending Counter:
    function read() -> int:
        return this.value

    editable function bump() -> void:
        this.value += 1

    static function zero() -> Counter:
        return Counter(value = 0)
```

Method notes:

- Async methods are supported.
- Generic methods are supported.
- There is no constructor keyword. Names like `init` and `default` are ordinary static methods.
- Inline method declarations inside struct bodies are rejected; use `extending`.

### 3.7 Functions

```mt
function add(a: int, b: int) -> int:
    return a + b
```

Parameters may include default values using `= expr` after the type annotation. All required parameters must appear before any defaulted parameter. The default expression is inlined at each call site that omits the argument — there is zero runtime overhead and no function signature change.

```mt
function configure(host: str, port: int = 8080, debug: bool = false) -> void:
    pass

configure("localhost")                     # port=8080, debug=false
configure("localhost", port = 3000)        # debug=false
configure(host = "remote", debug = true)   # port=8080
```

Defaults are not supported on `external function` or `foreign function` declarations.

Rules:

- Parameters must be typed.
- Parameters are non-rebindable; copy into a local `var` to mutate by-value data.
- Mutation through referent surfaces (for example span element writes, `read(ref_value) = ...`, and pointer writes in `unsafe`) is allowed.
- Return type defaults to `void` if omitted.
- Generic functions are supported.
- Generic function and method type parameters may declare constraints with `implements`.

Examples:

```mt
function damage_one[T implements Damageable](target: ref[T], amount: int) -> void:
    if target.is_alive():
        target.take_damage(amount)

function tag[T implements Damageable and Named](target: ref[T]) -> str:
    return target.name()

function make_default[T]() -> T:
    return default[T]

function boot_screen[T implements ScreenState]() -> T:
    return default[T]
```

### 3.7a `const function`

A `const function` is evaluable at compile time and follows the same body restrictions as a block-bodied `const`. When called from a compile-time context, the call is constant-folded to its computed value:

```mt
const function square(x: int) -> int:
    return x * x

const SQUARE_5: int = square(5)  # folded to 25 at compile time
```

Rules:

- The body follows the same compile-time rules as a block-bodied `const` (§3.2).
- Generates a normal runtime function as well — callable from ordinary runtime code.
- Called from `const` initializers, `when` discriminants, `inline for` bodies, and other compile-time contexts.
- Recursive calls between `const` functions are supported.
- `const` applies to methods as well: `const function` (value receiver) and `static const function` (no receiver) methods fold when called from compile-time contexts (§3.6).

### 3.8 External functions

```mt
external function printf(format: cstr, ...) -> int
```

Raw `std.c.*` modules usually group many `external function` declarations inside an external file, but `external function` is also allowed in ordinary files for small manual ABI bridges.

Rules:

- no body
- variadic `...` supported
- cannot be generic
- cannot be async
- cannot take `ref` parameters
- cannot take `proc` parameters
- cannot take or return arrays
- cannot use a non-pointer value nullable (such as `int?`) as a parameter or return type; only pointer-like `T?` may cross the boundary

### 3.8a External variables and linker symbols

Ordinary modules can declare a C global or linker symbol without defining
storage:

```mt
external var boot_magic: ulong
external var ro_keep_start: uint = c"__rodata_keep_start"
```

Rules:

- `external var name: T` requires an explicit type and has no initializer.
- An optional trailing mapping (`= c"symbol"`, identifier, or member) selects
  the exact C/linker symbol name; without it the bare `name` is used.
- Generated C emits `extern <T> <symbol>;` for each distinct symbol.  Same-module
  and `alias.name` cross-module reads, writes, `ptr_of`, and `const_ptr_of`
  resolve directly to that symbol.
- Linker-script symbols are addresses rather than storage; take their address
  with `ptr_of`/`const_ptr_of` (and cast via `reinterpret[ptr_uint]` when an
  integer address is needed).  External globals from `.S`/`.c` sources can be
  read and written normally.
- Low-level data attributes (`@[section]`, `@[align]`, `@[used]`, `@[export]`,
  `@[link_name]`) are rejected on `external var` declarations.

### 3.9 Foreign functions

```mt
foreign function init_window(width: int, height: int, title: str as cstr) -> void = c.InitWindow
foreign function load_file_data(file_name: str as cstr, out data_size: int) -> ptr[ubyte]? = c.LoadFileData
foreign function close_window(consuming window: Window) -> void = c.CloseWindow
```

Parameter modes:

- plain
- `in`
- `out`
- `inout`
- `consuming`

Boundary projections:

- `name: PublicType as BoundaryType`

Rules:

- `as` is only allowed on plain and `in` params.
- `in`, `out`, and `inout` are declared on the `foreign function` parameter; callers pass ordinary expressions or lvalues at those argument positions.
- Legacy imported-call syntax such as `load_file_data(path, out size)` or `set_shader_value(shader, loc, in value, kind)` is rejected semantically.
- consuming foreign calls must appear as top-level expression statements.
- foreign functions with consuming params must return `void`.
- a non-pointer value nullable (such as `int?`) cannot be a parameter or return type; only pointer-like `T?` may cross the boundary.

## 4. Statements

Supported statements:

- local declaration (`let`, `var`)
- assignment
- `if` / `else if` / `else`
- `match`
- `when` — compile-time conditional; only the chosen branch is type-checked and emitted
- `inline for` — loop over a compile-time-known array, unrolled at compile time
- `unsafe`
- `static_assert`
- `for`
- `while`
- `parallel for` — data-parallel loop dispatched across CPU cores
- `parallel:` — structured fork-join block with statements
- `pass`
- `break`
- `continue`
- `return`
- `defer`
- `emit` — compile-time code generation; only valid inside `const function` or `inline for` bodies
- expression statement

### 4.1 If

Condition must be `bool`.

`pass` is an explicit no-op statement for intentionally empty block bodies.

`if` supports an inline single-statement form where the body and `else` branch appear on the same line:

```mt
if ready: return 1 else: return 0
if x > 10: return "big" else if x > 5: return "med" else: return "small"
```

The inline form supports all statement kinds in the body (`return`, `let`, `var`, `defer`, assignment, expression statement, etc.). Blocks and inline form may be mixed: any branch may use either form independently.

Every block-taking statement follows the same rule: a `:` followed by a newline starts an indented block, while a `:` followed by anything else on the same line introduces exactly one inline statement. This applies uniformly to `if`/`else`, `while`, `for`, `defer`, and `unsafe` (§4.3, §4.4, §4.5). `match` arms are the exception: their inline form is a single value expression (§4.2).

### 4.2 Match

Scrutinee types supported:

- Enum: arm patterns must be members of that enum.
- Variant: arm patterns must be arms of that variant; a payload arm may bind its fields with `as name` or destructure them inline with struct patterns.
- Integer (`byte`, `short`, `int`, `long`, `ubyte`, `ushort`, `uint`, `ulong`, `ptr_int`, `ptr_uint`): arm patterns must be integer literals, char literals, or range patterns (`a..b`).
- `str`: arm patterns must be string literals (e.g., `"lex": ...`). Matches via full content comparison using the `equal` builtin.
- Tuple: arm patterns must be tuple literal patterns whose elements may be integer literals, char literals, string literals, booleans, or `_` discard.

`_` is a wildcard arm that matches any value not covered by preceding arms. It maps to a C `default:` case.

Multiple pattern values may share a single arm body using `|`:

```mt
match kind:
    EventKind.quit | EventKind.cancel:
        return 0
    _:
        return 1
```

A multi-line pattern may continue with `|` at the start of the next line, at
the arm's indentation:

```mt
match kind:
    EventKind.quit | EventKind.cancel
    | EventKind.interrupt:
        return 0
    _:
        return 1
```

A deeper-indented `|` is not a continuation. The same rule covers match
expressions.

Rules:

- For enum scrutinee: all members must be covered unless a `_` arm is present.
- For variant scrutinee: all arms must be covered unless a `_` arm is present; `as name` binds the payload struct for arms that have fields.
- For integer scrutinee: a `_` arm is required (integers are unbounded).
- For `str` scrutinee: a `_` arm is required (strings are unbounded). Arm patterns must be string literals. Matches via full content comparison.
- For tuple scrutinee: a `_` arm is required. Arm patterns must be tuple literal patterns. Each element may be an integer literal, char literal, string literal, boolean literal, or `_` discard. Arm arity must match the scrutinee tuple. A fully literal arm is checked for duplicates; arms containing `_` wildcard elements are not.
- Duplicate arm values (or duplicate `_`) are rejected.
- Match must be exhaustive (enum/variant without `_`) or include `_` (integer, str, or partial enum/variant).

`match` may also be used as an expression. Each arm provides a `:` value instead of an indented body, and all arm values must have compatible types:

```mt
let label = match code:
    1: "one"
    2: "two"
    _: "other"
```

Statement form examples:

```mt
match kind:
    EventKind.quit:
        return 0
    _:
        return 1

match key_code:
    65:
        fire()
    27:
        quit()
    _:
        return

match ch:
    '(':
        open_paren()
    ')':
        close_paren()
    '+':
        handle_plus()
    _:
        return

match token:
    Token.ident as t:
        use_name(t.text)
    Token.number as n:
        use_value(n.value)
    Token.eof:
        return

match color:
    (255, 0, 0):
        set_red()
    (0, 255, 0):
        set_green()
    _:
        return
```

#### Struct patterns in variant match arms

When a variant arm carries payload fields, those fields may be destructured inline. Inside `VariantName.arm_name(...)`, each argument is one of:

- **Binding:** a bare field name creates an immutable local bound to that field.
- **Discard:** `_` discards a field value without binding it. Use it to skip unneeded fields in multi-field payload arms.
- **Guard:** `field comparison_op expr` extracts the field and skips the arm if the condition is false. Supported operators: `==`, `!=`, `<`, `<=`, `>`, `>=`.
- **Equality pattern:** `field = expr` is a shorthand guard — the arm matches only when the field equals the expression value.

```mt
match entity:
    Entity.player(hp > 0, position):
        render(position)
    Entity.player:
        remove()
    Entity.enemy:
        return
```

Rules for struct patterns:

- Each field name must appear at most once per arm. `_` may appear any number of times as a positional discard.
- Guards and equality patterns are refutable: they do not count toward exhaustiveness. Exception: when equality patterns for an enum-typed field collectively cover every member of the enum, the arm is considered exhaustive. An arm with only bindings and no guards counts as exhaustive.
- Struct patterns compose with `as name` bindings: `Entity.player(hp > 0) as p` guard-checks `hp` and binds `p` to the full payload struct; `hp` itself is not bound in the arm body (read it as `p.hp`).
- Struct patterns do not apply to enum or integer match scrutinees.
- When a variant arm has exactly one payload field of struct type, and no pattern argument references that field name, the struct's own fields are transparently destructured. For example, `Entity.positioned(x, y)` where `positioned(loc: Pos)` destructures through `Pos` to bind `x` and `y`.

### 4.3 Loops

Single-form `for` supports:

- `start..stop` — exclusive integer range via range expression
- `array[T, N]`
- `span[T]`
- `const_span[T]`
- custom structural iterables with a non-editable zero-argument `iter()` method

Every loop body accepts either a `:`-newline-indented block or a single statement on the same line as the header:

```mt
while ready: poll()
for value in values: accumulate(value)
```

Iterator protocol for custom structural iterables:

- the iterable value must expose `iter()` with no parameters
- the returned iterator must expose either `next() ->` nullable pointer-like item or `next() -> bool` together with `current()`

An enumerate form over an array or span binds the index first:

```mt
for index, value in values:
    total += int<-index * value
```

Rules for the enumerate form:

- exactly one iterable and two bindings; the iterable must be an `array[T, N]`, `span[T]`, or `const_span[T]`
- the index binding has type `ptr_uint`
- the value binding has the same type and copy/borrow behavior as the single-form loop

A lockstep multi-iterable `for` is also supported:

```mt
for entity, position, velocity in entities, positions, velocities:
    update(entity, position, velocity)
```

Rules for the lockstep form:

- each iterable must be an `array[T, N]` or `span[T]` (parallel loops are writable)
- ranges are not supported in the lockstep form
- iterable counts must match the binding count
- static array lengths must match; span lengths are checked at runtime

`break` and `continue` must be inside loops.

### 4.3a Parallel For (data-parallel)

`parallel for` dispatches loop iterations across multiple CPU cores using real OS threads (libuv):

```mt
parallel for i in 0..entity_count:
    positions[i] += velocities[i] * dt
```

Rules:

- Only range iteration is supported (`0..N`).
- The loop body must not contain `break`, `continue`, `return`, `defer`, or nested `parallel for`.
- Captured `ref[T]` values are rejected at compile time.
- Array captures are passed by pointer (writes affect the original); span and scalar captures are passed by value.
- The compiler automatically detects `parallel for` usage and links libuv for thread dispatch.
- Thread count is determined at runtime via CPU core detection; one chunk runs on the calling thread.

### 4.3b Parallel Blocks (structured fork-join)

`parallel:` blocks run each statement concurrently, blocking the caller until all complete:

```mt
parallel:
    textures = load_textures(path)
    sounds = load_sounds(path)
```

Rules:

- A `parallel:` block must contain at least two statements and at most 64.
- Each statement must not contain `break`, `continue`, `return`, or `defer`.
- The compiler enforces single-writer-or-multiple-readers: if a variable is written in one statement, no other block may access it.
- Captured `ref[T]` values are rejected at compile time.
- Each statement runs on its own OS thread (one on the calling thread, the rest on worker threads).
- The 64-statement limit matches the fixed worker-handle array; use `std.jobs` for larger fan-out.

### 4.3c Detach and Collect (detached concurrency)

`detach` spawns work on a separate OS thread and returns a `Handle`. `gather` blocks until all handles complete:

```mt
let a = detach load_textures(path)
let b = detach load_sounds(path)
process_other_stuff()
gather a, b
```

Rules:

- `detach` is an expression returning a `Handle` — must be bound with `let` or `var`.
- By design, `detach` accepts only global function calls with no captured local variables. This is a deliberate boundary — it avoids lifetime concerns on detached work without ownership annotations. For passing data to a detached call, use explicit heap-allocated storage or shared-state primitives such as `std.sync`.
- `gather` takes one or more `Handle` values, joined in order.
- Captured `ref[T]` values are rejected at compile time.
- `detach` and `gather` are keywords. The compiler automatically links libuv for thread dispatch.

### 4.4 Defer

Both forms use the block-header `:` introduced in §4:

```mt
defer: cleanup()

# or

defer:
    release_a()
    release_b()
```

Rules:

- `defer` always requires `:`. A single statement may follow on the same line (`defer: release_a()`), or a `:`-newline-indented block may hold several statements.
- `return` is not allowed inside defer blocks.

### 4.5 Unsafe

Forms:

```mt
unsafe: pointer[0] = 1
let raw = unsafe: read(ptr)

# or

unsafe:
    pointer[0] = 1
    pointer[1] = 2
```

Unsafe context is required for raw-pointer-level operations such as:

- pointer indexing
- raw dereference
- pointer arithmetic
- pointer casts
- `reinterpret[...]`

### 4.6 Range indexing

Range index reads borrow a sub-view with no copy and no allocation:

```mt
let text: str = "hello world"
let head = text[0..5]              # str view: "hello"
var values: array[int, 4] = (10, 20, 30, 40)
let middle = values[1..3]          # span[int] view over 20, 30
```

Rules for range index reads:

- the receiver must be `str`, `array[T, N]`, `span[T]`, or `const_span[T]`
- the result is a borrowed view: `str` for string receivers, `span[T]` for mutable arrays and spans, and `const_span[T]` for `const` arrays and `const_span` receivers
- the range is start-inclusive and end-exclusive; bounds may be any integer types
- `start > stop` or `stop > len` traps at runtime
- array receivers require an addressable array value; literal bounds are checked at compile time
- `str` slices use byte offsets and both bounds must be UTF-8 code-unit boundaries or the slice traps

Range index assignment writes elements in place:

```mt
var buf: array[float, 4]
buf[0..3] = (1.0, 2.0, 3.0)
```

Rules for range index assignment:

- the target must be an addressable array-, span-, or pointer-indexable lvalue
- the index must be a range expression with integer literal bounds
- the range is start-inclusive and end-exclusive
- the right-hand side must be an expression list whose length exactly matches the range width
- each element must be assignable to the indexed element type
- `str` receivers cannot be assigned through; str views are immutable

### 4.6a Parenthesized array/span literals

A parenthesized value list materializes as an array or span when its expected
type is one:

```mt
let values: array[int, 3] = (1, 2, 3)
values = (4, 5, 6)
let middle: span[int] = (10, 20, 30)

function sum(items: array[int, 3]) -> int:
    return items[0] + items[1] + items[2]

let total = sum((7, 8, 9))
```

Rules:

- an `array[T, N]` target requires exactly `N` elements
- a `span[T]` target accepts any element count; the literal creates a backing
  array in the enclosing block and a view over it, so the view follows the same
  borrowed-storage lifetime rule as `array.as_span()`
- the literal is accepted in declared locals, assignments, returns, call
  arguments, and aggregate/variant field initializers
- nested array/span element literals are not supported (C cannot initialize one
  array value from another in an initializer)
- range assignment `values[a..b] = (...)` is element-wise, not a span/array
  literal (see above)

### 4.7 When (compile-time conditional)

```mt
when TARGET_OS:
    TargetOs.linux:
        return open_linux(path)
    TargetOs.windows:
        return open_windows(path)
```

Rules:

- The discriminant must be a compile-time constant.
- Only the chosen branch is type-checked and emitted. The other branches are not checked.
- `else` is required when the discriminant is not a finite type. `else` is optional only when the discriminant is an enum and every member is covered.
- A `bool` condition is a valid discriminant; use `true:` and `false:` arms. Compile-time type comparisons (`T == int`, `field.type == float`, `T == Box`, `T == string.String`, `T == vec.Vec[int]`) are also valid discriminants; named, imported, and constructed type identities include their module qualification and generic arguments.
- `when` may appear at module level to conditionally include declarations, imports, or type definitions.
- There is no `when` expression form.

### 4.8 Inline for

```mt
inline for field in fields_of(Particle):
    static_assert(field.type == float, "Particle fields must be float")
```

Rules:

- The iterable must be a compile-time-known array. The most common source is a reflection builtin (`fields_of`, `members_of`, `attributes_of`). A literal array is also accepted.
- The loop is unrolled once per element at compile time.

## 5. Expressions

### 5.1 Primary

- identifier
- literals
- parenthesized expression
- tuple literal: `(a, b)` — positional; `(x = 1, y = 2)` — named
- `size_of(T)` — accepts a type name or a compile-time type expression
- `align_of(T)` — accepts a type name or a compile-time type expression
- `offset_of(T, field)` — the field argument may be a literal field name or a compile-time `field_handle` expression
- `proc(...) -> T: ...` — anonymous function expression, e.g. `let fn_ptr = proc(x: int) -> int: return x + 1`
- `proc(...) -> T: expr` — expression-bodied anonymous function, implicitly returning `expr`
- `if cond: a else: b`
- `match scrutinee: arm: value ...` — expression form of match; every arm provides a `:` value and all arm values must have compatible types

Parentheses group a multi-line expression, including tuple-valued `if`/`match`
forms:

```mt
let (a, b) = (
    if ready: (1, 2) else: (3, 4)
)
```

### 5.2 Postfix

- member access: `a.b`
- indexing: `a[i]`
- range index: `a[start..stop]` — `str` yields a borrowed `str` view; `array[T, N]` and `span[T]` yield a borrowed `span[T]` view; half-open `[start, stop)` with no copy (§4.6)
- call: `f(x)`; named arguments and defaulted parameters follow §3.7
- partial field update: `v.with(x = 10.0)` — returns a copy with specified fields replaced; supported on structs and native types (vector, matrix, quaternion)
- specialization: `name[T]`, `name[32]`, `mod.name[T]`
- explicit specialization is only accepted on bare or module-qualified names; `value.member[32](...)` remains indexed-call syntax, so value-member calls rely on inference instead of explicit literal specialization
- variant membership test: `expr is Variant.Arm` — returns `true` if the variant value matches the arm, `false` otherwise. Desugars to `match expr: Variant.Arm: true; _: false` during parsing. Works for both no-payload arms (discriminant equality) and payload arms (any payload matches). Use `match` with `as name` for payload destructuring.

### 5.3 Operator precedence (low to high)

1. `or`
2. `and`
3. `not` (unary prefix)
4. `is`
5. `|`
6. `^`
7. `&`
8. `==`, `!=`
9. `<`, `<=`, `>`, `>=`
10. `<<`, `>>`
11. `+`, `-`
12. `*`, `/`, `%`

The `+` operator also concatenates two `str` operands through a per-thread growable scratch allocator, producing a borrowed `str` whose validity ends at the matching `std.mem.scratch.reset(mark)` (§8). Scratch storage grows in blocks with no fixed byte cap and is shared across modules; it does not concatenate `cstr` or mixed `str`/`cstr` operands.

### 5.4 Assignment operators

- `=`
- `+=` `-=` `*=` `/=`
- `%=`
- `&=` `|=` `^=`
- `<<=` `>>=`

## 6. Type System

### 6.1 Primitive types

- `bool`
- `byte` `short` `int` `long`
- `ubyte` `ushort` `uint` `ulong`
- `char`
- `ptr_int` `ptr_uint`
- `float` `double`
- `void`
- `str`
- `cstr`
- `vec2` `vec3` `vec4` — float vectors with `.x` `.y` `.z` `.w` fields; support component-wise `+` `-` `*` `/` and unary `-`
- `ivec2` `ivec3` `ivec4` — integer vectors with `.x` `.y` `.z` `.w` fields
- `mat3` `mat4` — column-major matrices; `mat3` has columns `.col0`–`.col2` (each `vec3`), `mat4` has `.col0`–`.col3` (each `vec4`)
- `quat` — quaternion with `.x` `.y` `.z` `.w` fields; memory-layout compatible with `vec4`
- `simd[T, N]` — SIMD vector with `N` lanes of numeric primitive type `T`; total width must be 128 or 256 bits. Supports component-wise arithmetic (`+` `-` `*` `/`, and `%` for integer lanes), bitwise (`&` `|` `^` `~`), shift (`<<` `>>`), and compound assignment. Lane access via compile-time constant index `[i]`. Lowers to GCC/Clang `__attribute__((__vector_size__))`.

Primitive type names are reserved. They cannot be reused for value bindings, parameters, locals, import aliases, or type parameters.

Native vector, matrix, and quaternion types support aggregate construction with named fields. Omitted fields default to zero:

```mt
let v = vec3(x = 1.0, y = 2.0, z = 3.0)
let m = mat4(col0 = vec4(x = 1.0, ...), ...)
let q = quat(x = 0.0, y = 0.0, z = 0.0, w = 1.0)
```

### 6.2 Type constructors

- `ptr[T]`
- `const_ptr[T]`
- `own[T]`
  - owning heap pointer: like `ptr[T]` but auto-dereferences (no `unsafe: read()` needed for field/method access)
  - nullable: `own[T]?` lowers to a nullable `T*`; `null` is the absent value
  - storable in struct/variant fields and returnable from functions — unlike `ref[T]`, `own[T]` has no non-owning restriction
  - move-only: initialization, assignment, return, and passing to another `own` parameter transfer the value; using a moved binding is an error. Borrowing through `ptr[T]`/`const_ptr[T]` does not move it.
  - created via `heap.must_alloc[T](count)` (returns `own[T]`) or `heap.alloc[T](count)` (returns `own[T]?`).
  - match-arm own fields transfer out of the variant for synchronous struct patterns. The source field and a bound whole-payload alias field are nulled at transfer. The arm binding owns the value and must be released explicitly; there is no hidden arm-exit cleanup.
  - owned locals, parameters, match bindings, destructured elements, fields, and container elements are all manual. The owner calls `heap.release(owner)` when its lifetime ends. For an `own[T]?`, release it under a null guard and then assign `null`; `release_and_null` is for `ptr[T]?` bindings, not `own` bindings.
  - a direct `heap.release(own_binding)` is legal. The source is nulled on a move; releasing a moved binding is invalid. Use `heap.own_to_ptr(owner)` when transferring ownership to a raw pointer; release that pointer explicitly. `own[T]` fields and elements require the containing type to release them explicitly.
  - `Vec`, `Deque`, `RingBuffer`, and `Box` release their backing storage but do not release `own` elements; release elements before releasing the container.
  - importing `std.mem.heap` is required for `heap.release`/`heap.alloc`.
  - compiles to plain `T*` in C, with auto-deref handled at the language level
- `ref[T]`
  - receiver-modifier type: passes a stored value by reference, allowing methods to mutate the underlying storage
  - functions like `append(output: ref[string.String], text: str)` receive a safe pointer to stored data
    - passing an addressable `T` whose storage is not `const` and does not pass through a `const_span` view to a `ref[T]` parameter borrows it implicitly, as if the call had written `ref_of(value)` at the call site
    - `let` blocks reassignment of the binding but does not make its stack storage read-only; use `const` for read-only storage
  - `ref` types are non-null and cannot be nullable
- `span[T]` — writable pointer-plus-length view
- `const_span[T]` — read-only pointer-plus-length view; `const` arrays and `span` values widen to it, and the reverse conversion is rejected
- `array[T, N]`
- `str_buffer[N]`
- `Task[T]`
- `fn(params...) -> R`
- `proc(params...) -> R`
- `Option[T]`
- `Result[T, E]`
- `SoA[T, N]` — Structure-of-Arrays: transforms `T`'s fields into separate arrays of length `N`; access as `soa[i].field`
- `simd[T, N]` — SIMD vector: fixed-width vector of `N` numeric lanes. Constructed with `simd[T, N](lane0, lane1, ...)`. Supports component-wise `+` `-` `*` `/` (and `%` for integer lanes), bitwise `&` `|` `^` `~`, shift `<<` `>>`, unary `-` `~`, and compound assignment. Lane access via compile-time constant `[i]`. Total width must be 128 or 256 bits. Lowers to GCC/Clang vector extensions.
- `dyn[InterfaceName]` — runtime interface value (fat pointer: data + vtable). Constructed via `adapt[Interface](value: ref[T])`. @see §3.5.
- `atomic[T]` — atomic value for lock-free concurrent access. `T` must be a primitive integer or `bool`. Methods: `load() -> T`, `store(value: T)`, `add(value: T) -> T`, `sub(value: T) -> T`, `exchange(value: T) -> T`, and `compare_exchange(expected: ref[T], desired: T) -> bool`. All operations use sequential consistency. `compare_exchange` writes the observed value back through `expected` when it fails. Lowers to a plain C `T` accessed through GCC/Clang `__atomic_*` builtins. `atomic[T]` is zero-initializable and sendable.
- `(T, U)` — tuple type. Positional fields auto-named `_0`, `_1`. Named fields use `(x = T, y = U)`; a tuple type names every field or none. Field labels are part of the type: a named tuple and a positional tuple (or two named tuples with different labels) are different types and are not assignable to each other.
- Tuple member access is strict: `.x` reads a named field, `._0` reads a positional field. A positional tuple has no `.x`, and a named tuple has no `._0`.
- Copy by value, returns supported. Tuples have no `==`/`!=` (or ordering) operator; compare fields individually.

### 6.3 Nullability

- nullable form: `T?`, valid for any type
- for pointer-like bases (`ptr[T]`, `const_ptr[T]`, `own[T]`, `cstr`, `fn(...)`, `proc(...)`, opaque), `T?` is a nullable pointer with `null` as the absent value
- for non-pointer value bases (`int`, `bool`, `float`, structs, ...), `T?` is stored inline by value as a tagged optional (a presence flag plus the value); it copies by value with no hidden heap allocation or pointer aliasing
- `null` expresses absence in any nullable context; the explicit typed `null[...]` form's target must be pointer-like
- `null` is only a value of nullable types. Comparing a non-nullable pointer, `cstr`, or opaque handle against `null` is a type error: declare the value `T?` when null is possible, or compare against `zero[ptr[T]]` (also `zero[cstr]`, `zero[own[T]]`) to test the raw C zero pointer at the raw ABI level. Nullable types must use `null`, not `zero[...]`
- in nullable pointer-like contexts, `zero[ptr[T]]` is rejected; use `null` instead
- null checks narrow flow: inside the `!= null` branch (and after an `== null` branch exits), the binding is treated as non-null. A further null check on a narrowed binding is still legal; the linter reports it as `redundant-null-check`
- at an FFI boundary (`external` / `foreign function` parameters and returns), only pointer-like `T?` is allowed; a non-pointer value nullable such as `int?` is rejected — use `ptr[T]?` or pass an explicit struct

### 6.4 Generics

Supported:

- generic structs
- generic variants
- generic interfaces
- generic functions
- generic methods
- generic foreign functions

Rules:

- Constraints are supported on generic structs, variants, interfaces, functions, and methods.
- Interface constraints use `implements`, and multiple interfaces on the same type parameter use `and`: `T implements A and B`.
- There are no separate `hashes` or `equates` constraints. Generic bodies that call `hash[T](...)`, `equal[T](...)`, or `order[T](...)` rely on specialization-time checking of the canonical associated functions.
- Current type parameters may be used as type expressions for associated function calls in generic bodies, such as `T.default()` or `T.tag()`.
- Constraint kinds compose with `and`: `T implements ScreenState and Named` remains valid.
- A generic body is checked in two phases. The declaration is checked with its type parameters abstract; each concrete instantiation is then re-checked with the arguments substituted. The instantiation check covers what the abstract pass must leave permissive — integer-only operators, member access, assignability and return types — and it includes instantiations the compiler synthesizes: the `for` iterator protocol's `iter`/`next`/`current` and `std.async.wait` for `await`. A generic body that is never instantiated is only checked at declaration. A mismatch found at an instantiation is reported at the body with the concrete arguments named.
- `void` is a return type, not a value type: it cannot be a parameter type or a local's type. A `void`-typed expression may be returned from a `void` function. `void` remains valid as a generic argument (`Task[void]`, `Result[void, E]`).

Type arguments can be:

- types
- integer literals
- named integer constants

Generic value parameters use the form `[N: int]` to declare a compile-time integer usable in expressions within the generic body:

```mt
function int_with_bits[N: int]() -> type:
    if N == 8:
        return byte
    else if N == 16:
        return short
    else if N == 32:
        return int
    else if N == 64:
        return long
    else:
        static_assert(false, "unsupported bit width")
```

The call site specializes with a literal: `int_with_bits[64]`.

`type` is a built-in type name representing the type of types. A function may declare `-> type` as its return type to select and return a type expression at compile time. Such functions may only be called from compile-time contexts (block-bodied `const`, `when` discriminants, `inline for` bodies, generic bodies, or other `type`-returning functions). The body follows the same restrictions as a block-bodied `const`.

## 7. Built-In Callable Surface

Special recognized callables:

- `fatal(message)`
- `assert(condition, message?)` — runtime check; aborts with `message` when the `bool` condition is false
- `expect(condition, message?)` — same as `assert`, always-on test assertion
- `expect_eq(actual, expected, message?)` — compares with the language `==` operator (works for primitives, `str`, structs, variants, arrays) and aborts when the values differ
- `expect_ne(actual, expected, message?)` — compares with `!=` and aborts when the values are equal
- `ref_of(x)`
- `const_ptr_of(x)`
- `read(r)`
- `read(p)`
- `volatile_read(p)` — volatile read of `T` through a non-null `ptr[T]`/`const_ptr[T]` (requires `unsafe`)
- `volatile_write(p, value)` — volatile write of `value` through a non-null `ptr[T]` (requires `unsafe`)
- `asm(code)` — emit a GCC/Clang `__asm__ volatile` statement with a compiler memory barrier (requires `unsafe`; `code` must be a string literal or `<<-ASM ... ASM` heredoc)

`asm("...")` lowers to `__asm__ volatile ("..." ::: "memory")`, for privileged
instructions and inline assembly too small for a separate `.S` file.  `%` in the
template is a literal assembly register prefix (`%eax`, `%cr3`, ...); the C
backend escapes it for extended inline asm, so `asm("mov %edi, %eax")` works as
written.  Multiline assembly can use an `ASM` heredoc:

```mt
unsafe: asm(<<-ASM
    mov %edi, %eax
    add %esi, %eax
    ret
ASM
)
```

For a sequence that must be emitted verbatim without a C prologue/epilogue, put
it in a `@[naked]` function whose body is only `unsafe: asm(...)` statements.
Do not put `ret`/`iretq` inside a non-naked function; let the compiler emit the
normal epilogue there.

`volatile_read(p)` and `volatile_write(p, value)` emit volatile-qualified C
accesses (`*(volatile T *)p`), so the backend compiler cannot cache, hoist, or
delete device/MMIO register accesses. Both require `unsafe`; use them instead
of `read(p)`/writes for memory-mapped hardware. They are not atomic: use
`atomic[T]` for concurrent memory shared between threads.

`read(p)` and `read(r)` copy the referent value.  When that value is an
aggregate with owned fields (`own[T]`, `Vec[T]`, `String`, …), the copy aliases
the owned storage; it is a borrow-like read, not a deep clone.  Do not release
owned fields through the copy, and do not use the copy after the original owner
is released or its storage is reallocated.  Mutate through the pointer/field
path (`unsafe: read(p).field.method(...)`) instead of copying the aggregate.
- `ptr_of(x)`
- `move_value(value)` — container-author intrinsic: transfer a value into storage without retaining the source cleanup
- `T<-value` — explicit conversion. It is target-first by design (the type appears where the result's type would be written); `as` is reserved for match bindings and foreign boundaries.
- `reinterpret[T](value)`
- `zero[T]`
- `default[T]`
- `hash[T](value)`
- `equal[T](left, right)`
- `order[T](left, right)`
- `array[T, N](...)`
- `span[T](data = ..., len = ...)`
- `const_span[T](data = ..., len = ...)`
- `get(coll, index)` — recoverable array/span indexing returning `ptr[T]?` (`const_ptr[T]?` for a `const_span`); null on out‑of‑bounds instead of aborting
- `adapt[I](value)` — constructs a `dyn[I]` runtime interface value; verifies `value`'s type implements `I` at compile time

`assert`, `expect`, `expect_eq`, and `expect_ne` are special recognized callables, not reserved words: they are recognized in bare call position and may be shadowed by user declarations like any ordinary name. Their message argument (when given) must be `str` or `cstr`; when omitted, the compiler synthesizes a message carrying the source location. The message is only evaluated on the failing path. A literal-false `assert(false, ...)` or `expect(false, ...)` is treated as terminating control flow (like `static_assert(false, ...)`), so it may be used where the checker requires guaranteed exit, such as the `else:` block of a `let ... else:` guard.

`default[T]` requires an accessible zero-argument associated function `T.default()` that returns `T`.

For console output, `std.stdio.print(text)`, `print_err(text)`, and `print_err_line(text)` write arbitrary text without printf format parsing. Prefer them (or a fixed string literal format with `print_format`) for dynamic or untrusted text; the `dynamic-format-string` lint rule warns when a printf-family call through a `std.stdio` or `std.c.stdio` import alias receives an interpolated or non-literal format string.

`hash[T](value)` lowers to `T.hash(value: const_ptr[T]) -> uint`, `equal[T](left, right)` lowers to `T.equal(left: const_ptr[T], right: const_ptr[T]) -> bool`, and `order[T](left, right)` lowers to `T.order(left: const_ptr[T], right: const_ptr[T]) -> int`. Each argument must already be a `ref[T]`, `ptr[T]`, or `const_ptr[T]`, or be a safe stored `T` lvalue that can be borrowed implicitly.

`T.order(...) -> int` returns a negative value when `left < right`, `0` when the values compare equal, and a positive value when `left > right`.

There are no separate `hashes` or `equates` constraints; the builtins themselves force those hook requirements at specialization time.

There is no separate `defaults` constraint. A generic body that uses `default[T]` relies on specialization-time checking that `T.default()` exists.

For recoverable failures, use `Result[T, E]`. Its `.success(...)` and `.failure(...)` constructors are variant arms, not built-in callables.

For repeated pointer-plus-length span construction, use the built-in `span[T](data = ..., len = ...)` or `const_span[T](data = ..., len = ...)` form directly. If the pattern repeats often in one codebase, define a small local helper in your own module instead of depending on a standard helper module.

When a `span[T]` or `const_span[T]` is expected, an addressable `array[T, N]` value may be passed directly through the existing boundary coercion rules. A writable `span[T]` also widens to `const_span[T]`; the reverse conversion is rejected. Arrays expose `.as_span()` for explicit conversion when the target type is not a call boundary; it yields `span[T]` for mutable storage and `const_span[T]` for `const` storage. An `array[T, N]` has no members of its own — its length is the compile-time `N` — so `a.len` is rejected; use `N` directly, or `a.as_span().len`.

### 7.0 Compile-time reflection builtins

Compile-time reflection builtins return handle values that represent type structure:

- `field_of(T, name)` — returns a `field_handle` for the named field of `T`.
- `callable_of(T, name)` — returns a `callable_handle` for the named callable of `T`.
- `attribute_of(T, name)` — returns an `attribute_handle` for the named attribute on `T`.
- `has_attribute(T, name)` — returns `bool`; true if `T` has the named attribute applied. A top-level declaration can be named directly, e.g. `has_attribute(identity, traced)`; `field_of(...)` and `callable_of(T, name)` targets are also accepted.
- `attribute_arg[T]` — returns the `T`-typed argument of a resolved attribute handle.
- `fields_of(T)` — returns `array[field_handle, N]` of all fields of struct `T`, in declaration order.
- `members_of(E)` — returns `array[member_handle, N]` of all members of enum or variant `E`.
- `attributes_of(T)` — returns `array[attribute_handle, N]` of all attributes on `T`.
- `attributes_of(T, name)` — returns `array[attribute_handle, N]` of attributes whose kind matches `name`.

Handle field access: `field_handle` exposes `.name` (`str`) and `.type` (the field's type). `member_handle` exposes `.name` (`str`) and, for enum members with explicit values, `.value` (an integer). `attribute_handle` provides access to attribute arguments via `attribute_arg[T]`.

An attribute selector is resolved against its defining declaration identity. A bare selector such as `tool` is accepted only when the target has a unique matching declaration. If applications from two distinct imported declarations match, singular lookup is rejected as ambiguous and the diagnostic names both qualified alternatives. Qualify the selector (`blue.tool`) or iterate the filtered handle set (`attributes_of(T, blue.tool)`) to choose one. Repeatable applications of the same declaration identity remain governed by the existing repeatable-attribute rules.

```mt
import std.stdio as io
import red as red
import blue as blue

@[red.tool("red")]
@[blue.tool("blue")]
struct Draw:
    w: int

function main() -> void:
    # Prints "blue".  attribute_of(Draw, tool) alone is ambiguous because both
    # red.tool and blue.tool are applied to Draw.
    io.print_line(attribute_arg[str](attribute_of(Draw, blue.tool), name))
```

A field handle's `.type` is also usable directly **in type position** inside a compile-time context (e.g. within `inline for field in fields_of(T)`): it resolves to the field's concrete type in type-argument and type-constructor positions such as `const_ptr[field.type]`, `equal[field.type](...)`, and `Vec[field.type]`. This powers reflective generics like `std.hash`'s `equal_struct`/`hash_struct`/`order_struct`, which dispatch each field through its canonical hook, and `std.fmt.format_value[T]`, which recursively renders a struct's fields. The `inline for` body is type-checked once **per element**, so dispatch on each field — including recursion into a nested-struct field's type — is validated at check time.

`read(r)` still explicitly projects a `ref[T]` to its referent value, but ordinary member access and method calls auto-dereference `ref[T]` receivers. That means `handle.field`, `handle.edit_method()`, and `handle.read()` are accepted without writing `read(handle)` first. Calls in the other direction are also lighter now: if a function expects `ref[T]`, passing an addressable `T` whose storage is not `const` and does not pass through a `const_span` view borrows it implicitly.

Builtin methods follow the same rule: `str_buffer` methods, `atomic` methods,
`array.as_span()`, `simd.with()`, and struct `.with()` all work through a
`ref[T]` receiver. Direct indexing of a `ref[array[T, N]]` is not a projection:
`values[i]` is rejected; write `read(values)[i]`.

### 7.1 Current standard collection modules

The current shipped collection modules in `std` are:

- `std.vec.Vec[T]`: contiguous growable storage with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `as_span`, `get`, `at`, `first`, `last`, `find`, `find_index`, `reserve`, `clear`, `release`, `append_span`, `append_array`, `insert`, `push`, `pop`, `remove`, and `swap_remove`.
- `std.deque.Deque[T]`: growable ring buffer with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `get`, `at`, `first`, `last`, `reserve`, `clear`, `release`, `push_front`, `push_back`, `insert`, `pop_front`, `pop_back`, `remove`, `rotate_left`, and `rotate_right`.
- `std.binary_heap.BinaryHeap[T]`: max-heap keyed by the canonical `order[T](...)` hook, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `peek`, `reserve`, `clear`, `release`, `push`, and `pop`.
- `std.priority_queue.PriorityQueue[T]`: task-oriented facade over `BinaryHeap[T]`, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `peek`, `reserve`, `clear`, `release`, `enqueue`, and `dequeue`.
- `std.ordered_set.OrderedSet[T]`: AVL-backed unique sorted set keyed by the canonical `order[T](...)` hook, with `create`, `len`, `is_empty`, `get`, `at`, `contains`, `iter`, `clear`, `release`, `insert`, and `remove`.
- `std.ordered_map.OrderedMap[K, V]`: AVL-backed ordered map keyed by the canonical `order[K](...)` hook, with `create`, `len`, `is_empty`, `get`, `at`, `get_key`, `contains`, `keys`, `values`, `entries`, `iter`, `clear`, `release`, `set`, `get_or_insert`, `remove_entry`, and `remove`.
- `std.map.Map[K, V]`: hash table keyed by the canonical `hash[K](...)` and `equal[K](...)` hooks, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `get`, `at`, `get_key`, `contains`, `keys`, `values`, `entries`, `iter`, `clear`, `release`, `reserve`, `set`, `get_or_insert`, `remove_entry`, and `remove` (`iter()` is the same traversal as `entries()`).
- `std.set.Set[T]`: hash set built on `Map[T, bool]`, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `get`, `at`, `contains`, `iter`, `is_subset`, `union_with`, `intersection`, `difference`, `clear`, `release`, `reserve`, `insert`, and `remove`. Set union is spelled `union_with` because `union` is a reserved keyword.
- `std.linked_map.LinkedMap[K, V]`: insertion-ordered hash map keyed by the canonical `hash[K](...)` and `equal[K](...)` hooks, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `get`, `at`, `get_key`, `contains`, `keys`, `values`, `entries`, `iter`, `clear`, `release`, `reserve`, `set`, `get_or_insert`, `remove_entry`, and `remove`.
- `std.linked_set.LinkedSet[T]`: insertion-ordered hash set built on `LinkedMap[T, bool]`, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `get`, `at`, `contains`, `iter`, `is_subset`, `union_with`, `intersection`, `difference`, `clear`, `release`, `reserve`, `insert`, and `remove`.
- `std.counter.Counter[T]`: insertion-ordered frequency table built on `LinkedMap[T, ptr_uint]`, with `create`, `with_capacity`, `len`, `total_count`, `capacity`, `is_empty`, `count`, `contains`, `keys`, `counts`, `entries`, `iter`, `clear`, `release`, `reserve`, `add`, `increment`, `remove_one`, and `remove`.
- `std.multiset.MultiSet[T]`: insertion-ordered bag built on `Counter[T]`, with `create`, `with_capacity`, `len`, `total_count`, `distinct_len`, `capacity`, `is_empty`, `count`, `contains`, `values`, `entries`, `iter`, `is_subset`, `union_with`, `intersection`, `difference`, `symmetric_difference`, `clear`, `release`, `reserve`, `insert`, `add`, `remove_one`, and `remove_all`.
- `std.queue.Queue[T]`: FIFO facade over `Deque[T]`, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `peek`, `clear`, `release`, `reserve`, `enqueue`, and `dequeue`.
- `std.stack.Stack[T]`: LIFO facade over `Deque[T]`, with `create`, `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `peek`, `clear`, `release`, `reserve`, `push`, and `pop`.
- `std.bitset.Bitset`: bit-level set backed by a heap-allocated word array, with `create`, `with_capacity`, `len`, `is_empty`, `set`, `clear`, `test`, `toggle`, `count`, `any`, `all`, `none`, `find_first_set`, `find_first_clear`, `clear_all`, `reserve`, and `release`.
- `std.spatial.SpatialGrid[T]`: uniform spatial hash grid with `create`, `with_origin`, `insert`, `insert_many`, `query_radius`, `clear`, `release`, `cell_count`, `occupied_cells`, and `entity_count`.
- `std.ring_buffer.RingBuffer[T]`: fixed-capacity circular buffer that overwrites oldest entries when full, with `with_capacity`, `len`, `capacity`, `is_empty`, `is_full`, `iter`, `get`, `at`, `peek`, `push`, `pop`, `clear`, and `release`.
- `std.sparse_set.SparseSet[T]`: O(1) insert/remove/contains with cache-friendly dense iteration, keyed by `ptr_uint` handle, with `create`, `with_capacity`, `len`, `is_empty`, `iter`, `get`, `at`, `contains`, `key_at`, `insert`, `remove`, `clear`, `reserve`, and `release`.
- `std.lru_cache.LruCache[K, V]`: capacity-bounded linked hash map with LRU eviction, keyed by the canonical `hash[K](...)` and `equal[K](...)` hooks, with `with_capacity`, `len`, `capacity`, `is_empty`, `iter`, `get`, `at`, `contains`, `set`, `remove`, `clear`, and `release`.
- `std.linked_map_view.SnapshotValues[K, V]`: read-only snapshot view over `LinkedMap` values in insertion order, with `create(values: linked_map.Entries[K, V])` and `iter`.
- `std.linked_map_view.SnapshotEntries[K, V]`: read-only snapshot view over `LinkedMap` entries in insertion order, with `create(values: linked_map.Entries[K, V])` and `iter`.

Iterator notes for those collection modules:

- `Vec.iter()` and `Deque.iter()` use the pointer-returning iterator form.
- `BinaryHeap.iter()` uses the pointer-returning iterator form with read-only element pointers, and `peek()` is also read-only because arbitrary element mutation would violate the heap invariant.
- `PriorityQueue.iter()` uses the same read-only pointer-returning iterator form as `BinaryHeap.iter()`.
- `OrderedSet.iter()` uses the pointer-returning iterator form with read-only element pointers so in-place mutation cannot violate the sorted uniqueness invariant.
- `OrderedMap.keys()` uses the pointer-returning iterator form with read-only key pointers, `OrderedMap.values()` returns mutable value pointers in key order, and `OrderedMap.entries()` / `OrderedMap.iter()` use the `next() -> bool` plus `current()` iterator form in key order.
- `Map.keys()` and `Set.iter()` use the pointer-returning iterator form.
- `Map.values()` returns mutable value pointers during iteration.
- `Map.entries()` and `Map.iter()` use the `next() -> bool` plus `current()` iterator form.
- `LinkedMap.keys()` and `LinkedSet.iter()` use the pointer-returning iterator form with read-only key pointers in insertion order.
- `LinkedMap.values()` returns mutable value pointers in insertion order.
- `LinkedMap.entries()` and `LinkedMap.iter()` use the `next() -> bool` plus `current()` iterator form in insertion order.
- `Counter.keys()` uses the pointer-returning iterator form with read-only key pointers in first-seen order.
- `Counter.counts()` uses the `next() -> bool` plus `current()` iterator form and yields copied `ptr_uint` counts so totals cannot be mutated out of sync.
- `Counter.entries()` and `Counter.iter()` use the `next() -> bool` plus `current()` iterator form and yield immutable `{ key, count }` snapshots.
- `MultiSet.values()` uses the pointer-returning iterator form with read-only value pointers in first-seen order.
- `MultiSet.entries()` and `MultiSet.iter()` use the `next() -> bool` plus `current()` iterator form and yield immutable `{ value, count }` snapshots.
- `Queue.iter()` and `Stack.iter()` use the same mutable pointer-returning iterator form as `Deque.iter()`, and `peek()` returns a mutable element pointer because changing an element value does not violate FIFO/LIFO ordering invariants.
- `RingBuffer.iter()` uses the pointer-returning iterator form with mutable element pointers.
- `SparseSet.iter()` uses the pointer-returning iterator form with mutable element pointers in dense order.
- `SnapshotValues.iter()` and `SnapshotEntries.iter()` use the `next() -> bool` plus `current()` iterator form in insertion order.
- `SpatialGrid` does not expose a direct iterator; query results are returned as a `Vec[T]`.

## 8. Strings, C Strings, And Format Strings

String categories:

- `str` -> string view. `s[i]` reads the byte at `i` as `ubyte` (bounds-checked); `s[start..stop]` returns a borrowed `str` view using byte offsets (UTF-8 boundary-checked)
- `cstr` -> C ABI string
- `str_buffer[N]` -> fixed-capacity mutable UTF-8 text buffer

`str` members are exactly its two view fields, `data` (`ptr[char]`) and `len`
(`ptr_uint`), plus the methods declared in an `extending str:` block. Any other
name is rejected with `unknown method str.<name>`, the same rule a struct gets.
Those methods live in `std.str`, so a module that calls one must
`import std.str` — the import is what makes them visible, exactly as for any
other module's methods.

`str_buffer[N]` methods:

- `clear()`
- `assign(str)`
- `append(str)`
- `assign_format(str)`
- `append_format(str)`
- `len()`
- `capacity()`
- `as_str()`
- `as_cstr()`

`str_buffer` is a builtin type, not a callable: declare `var buffer: str_buffer[64]`.
`str_buffer[64]()` is rejected with `builtin type str_buffer cannot be called`.

Format string syntax:

```mt
f"count=#{count} ok=#{ready}"
```

Heredoc syntax:

```mt
const shader: cstr = c<<-GLSL
    #version 330
    void main()
    {
    }
GLSL
```

`<<-TAG`, `c<<-TAG`, and `f<<-TAG` read all following lines until a line containing only the terminator tag, optionally surrounded by spaces. Nonblank content lines are dedented by their shared leading spaces. The trailing newline before the terminator is preserved.

Ordinary `"..."` and `c"..."` literals may continue across following indented lines when each continued line starts with the same literal kind and contains nothing else. The segments concatenate exactly with no inserted separator, so any spaces or punctuation between pieces must be written explicitly.

In the VS Code extension, specific heredoc tags opt into embedded highlighting without changing the Milk Tea type: `GLSL`, `VERT`, `FRAG`, `COMP`, `JSON`, `JSONC`, `SQL`, `HTML`, `ASM`, and `MT`. `ASM` gives x86 assembly (including registers, mnemonics, directives, and comments) syntax highlighting for `asm(<<-ASM ... ASM)`; `MT` recursively applies Milk Tea syntax highlighting to the heredoc content.

Format strings have type `str` and are valid anywhere a `str` value is accepted. Interpolated expressions must be one of: `str`, `cstr`, `bool`, a numeric primitive, an integer-backed enum or flags type, or a type implementing both `format_len() -> ptr_uint` and `append_format(output: ref[std.string.String]) -> void`. A precision specifier `:.N` is allowed on `float` and `double` interpolations. Integer-base specifiers `:x` / `:X` (hex), `:o` / `:O` (octal), and `:b` / `:B` (binary) are allowed on integer primitives and integer-backed enum/flags interpolations.

| Form | Storage | Owner | Lifetime / Invalidation | Copy / Transfer | Cleanup |
|---|---|---|---|---|---|
| `"..."`, `<<-TAG` | Static `.rodata` (NUL-terminated) | Program | Process lifetime | Copy view (`{ data, len }`) | None |
| `str` | Borrowed `{ data, len }` view | Referent owner | Valid until referent is released/reset/mutated | Copy view only | None |
| `cstr` (`c"..."`, `c<<-TAG`) | Static `.rodata` or borrowed `const char*` | Referent owner | Valid until referent is released/reset | Copy pointer | None |
| `str_buffer[N]` | Inline value `char[N + 1]` + `len` + `dirty` | Enclosing scope/struct | Scope/struct lifetime; `.as_str()`/`.as_cstr()` invalidated by mutation | Value copy | None |
| `std.string.String` | Heap buffer (`owns_storage`) | Owner binding/struct | Until `.release()`; views invalidated by mutation/release | Explicit move or clone | `defer: s.release()` |
| `f"..."` direct argument to a proven non-retaining sync call or borrowed `str as cstr` foreign call | Compiler-temporary arena (`mt_compiler_temp_*`) | Current thread statement mark | Until the enclosing statement completes; reset automatically after it | Borrowed `str` view (NUL-terminated) | Automatic statement reset |
| `f"..."` direct argument otherwise / `hm_off` (`if`/tuple/`and`/`or`) | Thread-local scratch (`std.mem.scratch`) | Thread scratch arena | Until matching `scratch.reset(mark)` or `scratch.release()` | Borrowed `str` view (NUL-terminated) | `scratch.reset(mark)` |
| `let s = f"..."` (non-escaping sync, no-await async block, or proven non-escaping async local) | Heap (`mt_format_str_make`) | Compiler scope defer or async frame/plain owner slot | Block exit, task completion/cancel, or proven-safe overwrite of the binding | Borrowed `str` view (NUL-terminated) | Automatic `mt_format_str_release` |
| `let s = f"..."` whose view escapes (return/store/capture/field/global) | Heap (`mt_format_str_make`) | Rejected by compiler | Compile error `temp-string-escape` | — | Use `std.fmt.format`, `String`, or caller storage for persistent text |
| `str + str` | Thread-local scratch (`mt_str_concat`) | Thread scratch arena | Until matching `scratch.reset(mark)` or `scratch.release()` | Borrowed `str` view (NUL-terminated) | `scratch.reset(mark)` |
| `std.fmt.format(f"...")` | Heap (`std.string.String`, direct sink) | Caller | Until `.release()` | Owning value (0 scratch allocs) | `defer: s.release()` |
| `str as cstr` foreign call | Zero-copy if `cstr_backed` (literals, `f"..."`, `str + str`); else temp `malloc` | Compiler call boundary | Duration of foreign call | Temporary copy if non-NUL-terminated | Automatic `mt_free_foreign_cstr_temp` |

Introducing a `let` local changes cost and validity for dynamic `f"..."`: a direct argument `sink(f"#{x}")` to a call proven not to retain the view uses the compiler-temporary arena and is reclaimed at the end of the statement, whereas `let t = f"#{x}"; sink(t)` uses a heap `mt_format_str_make` buffer (automatically freed at scope/frame exit when non-escaping). Passing that local to an unknown/retaining call, returning it, storing it, or capturing it is rejected with `temp-string-escape`.

In async functions a formatted local keeps its allocation identity separate from the current `str` view. When the binding is overwritten with a literal, another formatted value, or a borrowed input, the previous owned allocation is released exactly once if no earlier alias, slice, return, global/field store, call argument, proc/parallel capture, or deferred escape exposed that view; an exposing use detaches the owner without freeing, so the borrowed bytes remain valid. Proven non-escaping async locals are released at task completion/cancel (CPS frame locals) or block exit (no-await plain locals). Escaping compiler-owned formatted locals are rejected at compile time with `error[temp-string-escape]` in both sync and async code; there is no implicit process-lifetime retention. Use an explicit `string.String` owner or caller-owned storage for persistent text (`docs/text-ownership-design.md`). Returning a static literal or a borrowed input whose owner outlives the result remains valid. A slice of a formatted local still depends on that local.

The compiler decides separately for each argument. The compiler-temporary optimization is deliberately narrow: it applies only to a direct dynamic `f"..."` argument in a simple synchronous statement, when the callee is an ordinary non-async non-generic function whose body is proven not to retain the corresponding `str` parameter, or a declared foreign function with a plain/`in` `str as cstr` parameter and scalar/void return.

The retention proof tracks resolved analyzer bindings (so a same-named local in a sibling block never disguises a global store), treats stores through `ref`/pointer/span/collection/nested member or index targets as escaping because they can reach caller-owned or aliased storage, and uses the same verified `str as cstr` boundary contract for direct foreign calls and Milk Tea wrappers. Unsupported expression/statement forms disable the summary conservatively.

Ordinary methods, generic specializations, async functions, callbacks, `proc` captures, interface-loaded bodies, unknown/indirect calls, lazy `if`/tuple/`and`/`or` positions, and any argument whose view may be saved or returned stay on the public thread-local scratch arena. Foreign named arguments are reordered to declaration parameter order before lowering and mask checks so argument positions match resolved parameters. `str + str`, lazy `hm_off` dynamic f-strings, and these conservative temporary f-strings share the block-growing thread-local allocator exposed by `std.mem.scratch`:

```mt
import std.mem.scratch as scratch

let frame = scratch.mark()
defer: scratch.reset(frame)
```

Use a frame mark when the frame allocates from public scratch, including via `str + str` or fallback format temporaries. Rewind only after the last use of those views. A reset cannot make an escaping view valid. Proven statement temporaries and explicitly owned formatting alone require no public scratch mark.

**Returning formatted text.** Return the owner when the caller needs the bytes after the function returns. The view passed to `print_line` stays valid until the owner is released.

```mt
import std.fmt as fmt
import std.stdio as io
import std.string as string

function score_label(score: int) -> string.String:
    return fmt.format(f"Score #{score}")

function main() -> int:
    var label = score_label(42)
    defer: label.release()
    io.print_line(label.as_str())
    return 0
```

`scratch.used_bytes()` reports live bytes allocated in the current thread's arena and `scratch.reserved_bytes()` reports total retained backing capacity (blocks are reused across `reset` calls until `scratch.release()`). Scratch views in any module on the same thread remain valid until the matching `reset`. For persistent or bounded-copy text use `str_buffer[N]`, `string.String`, or `std.fmt.format(f"...")`. The `temp-string-escape` diagnostic covers escaping temporary views, including derived slices. A loop without a reset can also produce an advisory hint. Escaping-local diagnostics point at the escaping use's line/column/length. The compiler loader treats the warning-severity diagnostics as mandatory `error[temp-string-escape]` compile errors; loop hints remain advisory in `mtc lint --select temp-string-escape`, which also safely folds pure string-literal concatenations with `--fix` (for example `"a" + "b"` to `"ab"`). Dynamic escaping f-strings are diagnosed, not auto-rewritten, because a correct rewrite requires an explicit owner type change.

A `scratch.Mark` includes a lifetime token for the current thread arena. `scratch.release()` starts a new allocator lifetime, so marks from before the release are stale; resetting a stale mark (including a previously saved empty mark), a mark from another thread, or a forward mark that would advance the cursor traps before mutating the arena. Resetting a fresh empty mark within its own lifetime, repeated `release()` calls, nested valid scopes, and later blocks remain valid. The emitted C helpers carry the token too under versioned names: `mt_scratch_mark_state_v2(block_index, offset, token)` and `mt_scratch_reset_v2(block_index, offset, token)`, so precompiled old-signature shims fail to link instead of calling the new ABI.

On normal return from generated native `main`, after user `defer`s and runtime work finish, the wrapper releases the current thread's scratch and compiler-temporary arenas. Runtime-owned worker threads release their own arenas when the worker terminates; completion of an async task is not a thread exit. Emscripten/wasm builds skip `main`-return cleanup because browser callbacks may still be pending. Abnormal termination (`abort`, signals, `_exit`) and other unsupported entry points do not run cleanup. Programs that never use scratch or formatting do not emit scratch runtime support.

The following standard library functions receive special lowering for format strings — they build the formatted output directly without a scratch intermediate buffer:

- `std.fmt.format` — returns an owned `string.String` directly (0 scratch bytes)
- `std.fmt.append_format` / `std.fmt.assign_format` — write directly into an existing `string.String` sink
- `std.string.String.append_format` / `std.string.String.assign_format` — same direct-sink lowering on the builder methods
- `str_buffer[N].append_format` / `str_buffer[N].assign_format` — same direct-sink lowering on fixed-capacity string buffers

Note: direct sinks copy interpolated `str` parts temporarily for self-alias safety and are currently disabled inside CPS `async` bodies.

`String.append_format` and `String.assign_format` seed `std.fmt` automatically;
an explicit `import std.fmt` is only needed for direct `fmt.*` calls.

Custom formatting hook notes:

- The hook pair is compiler-known; it is not declared through a separate interface.
- `format_len()` and `append_format(...)` must both be present, non-editable, and use the exact signatures above.
- Direct `string.String` sinks call the custom `append_format(...)` hook directly.
- Plain `f"..."` expressions and `str_buffer` sinks still need a raw `str` result, so the compiler passes each custom part a borrowed `string.String` view onto the destination slice.
- For those borrowed-slice paths, `append_format(...)` must write exactly `format_len()` bytes; writing fewer or more bytes raises a runtime error.

## 9. Safety And Conversion Rules

- conditions must be `bool`
- strict assignability warnings are on by default; `--permissive-types` disables them for check/build/run. `mtc build`/`run` treat a strict warning as a build failure; `check` reports it as a warning.
- `--strict-inference` (off by default) rejects unannotated if/match branch types that unify only through the permissive assignability fallback; exact, numeric, nullable, and numeric-literal adaptation still unify.
- no truthy/falsy integer or pointer coercion
- mixed signed and unsigned integer arithmetic promotes to the narrowest signed type that holds both ranges (`ubyte + int` is `int`, `int + uint` is `long`, `byte + ubyte` is `short`); mixing with a 64-bit unsigned type (`ulong`, `ptr_uint`) requires an explicit `T<-value` cast
- integer `+`, `-`, and `*` use two's-complement wrapping. Unsigned arithmetic wraps modulo `2^N`; signed wrap is guaranteed for programs built by `mtc build`, `mtc run`, and `mtc test`, which compile generated C with `-fwrapv`. Raw `mtc emit-c` output must be compiled with `-fwrapv` if the caller needs the same signed-wrap guarantee.
- integer division or modulo by zero is a runtime fault; guard divisors explicitly. Floating-point division follows the target's IEEE behavior.
- non-widening integer conversions (narrowing, signed → unsigned) require an explicit `T<-value` cast (except exact compile-time constants that fit the target); lossless widening is implicit
- exact compile-time numeric constants (literals and `const` values) may initialize a different numeric type without a cast when the value fits the target
- `%` requires integer-compatible operands
- bitwise operators require matching integer/flags types
- shift operators require integer operands
- safe array indexing requires an addressable array value
- safe indexing (`arr[i]`) is bounds-checked and calls `fatal` on out-of-bounds access
- safe range indexing (`a[start..stop]`) is bounds-checked and calls `fatal` on out-of-bounds or out-of-order bounds
- `str` range slices require UTF-8 code-unit boundaries at both bounds
- use `get(arr, i)` for recoverable indexing that returns `ptr[T]?` (null on out-of-bounds) instead of aborting
- pointer indexing requires `unsafe`
- `read(...)` of raw pointer requires `unsafe`
- `volatile_read(...)` and `volatile_write(...)` require `unsafe`
- `asm(...)` requires `unsafe` and a string literal argument
- pointer casts require `unsafe`
- `reinterpret[...]` requires `unsafe`, non-array concrete sized types, and equal-size source and target types.
- struct and variant types support `==` and `!=` (generates a per-type comparison helper; see §3.4b)

## 10. Async Semantics

```mt
async function child() -> int:
    return 41

async function parent() -> int:
    let v = await child()
    return v + 1
```

Rules:

- async function return type is lifted to `Task[T]`
- `await` is only allowed inside async functions
- `async main` is compiler-bootstrapped, but async helpers remain library surface; import `std.async as aio` when you want helpers such as `sleep`, `completed`, `result`, `wait`, `run`, or runtime control
- `aio.wait(...)` and `aio.run(...)` accept either a zero-arg task root or a direct task expression; the compiler defers direct task expressions automatically
- `async main` pre-lift return type must be `int` or `void`

Current async limitations:

- `await` is supported inside `if` expressions, `if`/`else if`/`else` bodies and conditions, `while` bodies and conditions, single-form and parallel `for` bodies and iterables, `match` discriminants and arms, `let ... else:` initializers and else bodies, `unsafe` blocks, short-circuit `and`/`or` expressions, and assignment targets
- `defer` is supported in async functions, including cleanup bodies that `await`

## 11. Events

Event declarations provide a built-in typed publisher/subscriber surface with fixed-capacity listener storage.

### 11.1 Declaration

```mt
event name[capacity]
event name[capacity](PayloadType)
public event name[capacity]
public event name[capacity](PayloadType)
```

Examples:

```mt
public event closed[4]
public event resized[8](ResizeEvent)
```

Rules:

- The capacity expression must be a compile-time positive integer literal.
- An event carries either no payload or exactly one payload value.
- The payload type must be a storable type; `ref[T]` payloads are rejected.
- Event declarations are valid at top level and as struct members.
- `emit` is only callable from within the declaring module.

### 11.2 Built-in operations

- `event.subscribe(listener) -> Result[Subscription, EventError]` — register a stateless listener
- `event.subscribe_once(listener) -> Result[Subscription, EventError]` — register a one-shot listener
- `event.subscribe(state: ptr[State], listener: fn(ptr[State], ...)) -> Result[Subscription, EventError]` — register a stateful listener by passing 2 positional arguments; the state pointer is stored verbatim and passed to the listener on each dispatch
- `event.subscribe_once(state: ptr[State], listener: fn(ptr[State], ...)) -> Result[Subscription, EventError]` — register a stateful one-shot listener by passing 2 positional arguments
- `event.unsubscribe(subscription) -> bool` — remove a listener by subscription handle; returns `true` if the listener was active and removed, `false` if the handle was stale or invalid
- `event.emit()` or `event.emit(payload)` — synchronously dispatch to all listeners; only callable from the declaring module
- `event.wait() -> Task[Result[T, EventError]]` — async wait for the next emission; returns the payload for payload events, or `Result[void, EventError]` for no-payload events

`EventError` is a built-in enum with a single member `full` (value `0`), returned when listener capacity is exhausted.

`Subscription` is a built-in opaque handle type returned by `subscribe` and `subscribe_once`.

### 11.3 Example

```mt
struct ResizeEvent:
    width: int
    height: int

struct Window:
    public event closed[4]
    public event resized[8](ResizeEvent)

function on_close() -> void:
    stdio.print_line("closed")

function on_resize(evt: ResizeEvent) -> void:
    stdio.print_line(f"resize -> #{evt.width}x#{evt.height}")

function attach(window: ref[Window]) -> Result[void, EventError]:
    let closed_sub = try window.closed.subscribe(on_close)
    let resized_sub = try window.resized.subscribe(on_resize)

    defer: window.closed.unsubscribe(closed_sub)
    defer: window.resized.unsubscribe(resized_sub)

    return Result[void, EventError].success()
```

## 12. Linting

The linter checks for common issues and style problems without changing program behavior.

### 12.1 Running the linter

```sh
mtc lint path/to/file.mt
mtc lint src/                              # lint all .mt files in a directory
mtc lint --fix path/to/file.mt             # apply auto-fixes in place
mtc lint --select prefer-let,dead-assignment file.mt
mtc lint --ignore shadow file.mt
mtc repair src/score.mt --format json      # read-only compiler-verified prefer-let preview
mtc repair src/score.mt --format json --apply PLAN_ID  # apply one exact plan
```

`mtc repair` is the compiler-verified single-edit repair workflow for a local
`prefer-let` binding.  Its default preview is read-only, returns deterministic
`mtc.repair.v1` JSON (or human output) with the exact original UTF-8 byte
range, original file SHA-256, expected/replacement token, bounded unified diff
and plan identifier, and requires `--select N` when multiple eligible
bindings exist.  Repair explicitly requests `prefer-let` (a config `select`
list does not narrow it away) and respects configured `ignore` lists; selecting
an index when there are no eligible candidates is `repair/invalid-selection`
rather than a no-op.  `--apply PLAN_ID` rediscovers and revalidates the exact
edit and safe-writes only that `var` token, preserving unrelated bytes,
comments, permissions and newline convention; stale, ambiguous, tampered or
unsupported plans are refused without modifying files.  Duplicate `--select`
or `--apply` options are rejected before touching files.  The existing
`mtc lint --fix` command keeps its multi-rule in-place behavior; repair applies
only one compiler-validated edit.  Both writers use the safe sibling-temp
write primitive and decline read-only, multiply linked and symbolic-link
targets.  See `docs/compiler-services.md` §6 for the schema, units, validation
coverage, refusal codes and eligibility limits.

`mtc lint` is a warning/style/reporting command; semantic type checking and
build/test verification belong to `mtc check` and `mtc verify`.  Without
`--fix`, lint exits 1 when warnings are reported and 0 when clean.  With
`--fix`, clean/no-edit runs exit 0, a refused unsafe fix candidate or an actual
write failure is reported on stderr/stdout and exits nonzero (a failed write
names the path, leaves the original bytes untouched and does not silently
succeed); a batch reports exactly which files changed, were refused or failed.
Explicit `--select`/`--ignore` values are validated before any file is opened
for writing: empty, whitespace-only, comma-only, unknown/misspelled and mixed
valid/unknown lists fail with a diagnostic and nonzero status without widening
the write set.  Valid empty config lists remain valid; documented rule codes
are unchanged.

### 12.2 Rules

The auto-fix column corresponds to `mtc lint --fix`. `unused-import` is intentionally not auto-fixable: removing an import has non-local effects (extension methods and canonical hooks) the per-file linter cannot see.

| Code | Severity | Auto-fix | Description |
|---|---|---|---|
| `borrow-and-mutate` | warning | — | Local is borrowed with `ref_of` or `ptr_of` and also mutated in the same scope |
| `constant-condition` | warning | — | Branch or loop condition is provably always `true` or always `false` |
| `dead-assignment` | warning | — | Assigned value is overwritten before any read |
| `duplicate-if-condition` | warning | — | `if`/`else if` branch repeats a previous condition and is unreachable |
| `dynamic-format-string` | warning | — | A printf-family call through a `std.stdio`/`std.c.stdio` import alias receives an interpolated or non-literal format string that may contain directives |
| `directional-ffi-arg` | hint | — | Legacy `ptr_of` / `ref_of` / `out` call-site wrapper is redundant for directional FFI parameters |
| `doc-tag` | hint | — | `##` documentation comment tag (`@param`, `@return`, `@throws`, `@see`) is invalid or inconsistent with the declaration |
| `event-capacity` | warning | — | Event capacity may copy too many listeners to stack on emit |
| `line-too-long` | warning | — | Source line exceeds configured maximum length |
| `loop-single-iteration` | warning | — | Loop body always exits on the first iteration |
| `missing-return` | error | — | Function with a non-void return type lacks a guaranteed return on all paths |
| `noop-compound-assignment` | hint | — | Compound assignment uses an identity value and has no effect |
| `owning-release-double` | warning | — | Owning binding may be released more than once |
| `owning-release-leak` | warning | — | Owning binding is never released |
| `platform-api-drift` | warning | — | Public API differs across sibling platform-specific variants of the same module |
| `prefer-let` | hint | yes | `var` binding is never mutated; use `let` instead |
| `prefer-let-else` | hint | yes | Nullable guard can be rewritten as `let ... else:` |
| `prefer-conditional-expression` | hint | — | Every `if`/`match` branch returns a value or assigns the same variable; rewrite as an expression |
| `prefer-inline-if` | hint | — | Block-form `if`/`else` with single-statement branches can be written inline |
| `prefer-is-variant` | hint | — | A match that maps one variant arm to a boolean can be `expr is Arm` |
| `prefer-own-ptr` | hint | — | Pointer binding used only inside `unsafe` could be `own[T]` for auto-deref |
| `prefer-or-pattern` | hint | — | Adjacent match arms with identical bodies can merge with `\|` |
| `prefer-struct-with` | hint | — | Field copies from another value can use `.with(...)` |
| `prefer-try` | hint | — | A match that only propagates the failure branch can use `try expr` |
| `prefer-var-else` | hint | yes | Nullable guard can be rewritten as `var ... else:` |
| `redundant-bool-compare` | hint | yes | Comparing a boolean expression to `true`/`false` is redundant |
| `redundant-cast` | hint | yes | Explicit cast where implicit widening already works |
| `redundant-else` | warning | yes | `else` block is unnecessary because all prior branches return |
| `redundant-ignored-match-binding` | hint | yes | Ignored `as _` match binding is redundant |
| `redundant-null-check` | hint | — | Null check on a value already known to be non-null by flow analysis |
| `redundant-return` | hint | yes | Final bare `return` in a `void` function is unnecessary |
| `redundant-type-annotation` | hint | yes | Type annotation is redundant; the type is inferred from the initializer |
| `redundant-unsafe` | hint | yes | `unsafe` block contains no unsafe operations and can be removed |
| `reserved-primitive-name` | warning | yes | Binding uses a reserved built-in type name in its active namespace |
| `self-assignment` | warning | — | Variable is assigned to itself |
| `self-comparison` | warning | — | Value is compared to itself, making the condition constant |
| `shadow` | warning | — | Local binding shadows an outer binding with the same name |
| `temp-string-escape` | error (compiler); warning/hint (lint) | yes (literal concatenations) | A dynamic `f"..."` or `str + str` temporary view escapes through storage/a return/a proc capture (worded as a warning and rejected by the compiler as `error[temp-string-escape]`), or is allocated inside a loop (advisory hint); diagnostics locate the escaping use; `--fix` folds pure string-literal concatenations |
| `trailing-list-comma` | hint | yes | Trailing comma in call argument list is redundant |
| `unreachable-code` | warning | — | Code after a guaranteed terminator cannot execute |
| `unused-import` | warning | — | Import alias is never referenced |
| `unused-local` | warning | — | Local binding is never referenced |
| `unused-param` | warning | — | Parameter is never referenced |
| `useless-expression` | warning | — | Expression statement has no side effects and its result is unused |

### 12.3 Config file

Create a default config with:

```sh
mtc lint --init
```

Or place `.mt-lint.yml` in the project root (or any ancestor directory).
Configuration lookup normalizes relative and absolute target paths from the
target directory (including `sample.mt`, `./sample.mt`, `../nested/sample.mt`
and directory batches), selects the nearest nested config, and is shared by
`lint`, `lint --fix`, `repair`, `format`, `verify` and editor diagnostics:

```yaml
max_line_length: 120
select:
    - line-too-long
    - prefer-let
    - missing-return
ignore:
  - shadow
  - useless-expression
```

When both `select` and `ignore` are present, `select` takes precedence and `ignore` is unused.

`max_line_length` defaults to `120` when omitted.

The compiler repository ships a repo-level `.mt-lint.yml` with a high-signal
default: correctness rules are selected, while style and preference rules
(`prefer-let`, `prefer-try`, `line-too-long`, ownership-flow warnings) are
opt-in with `--select`.  Every tracked source is format/lint checked by
`tools/format_lint.sh`; the position-sensitive diagnostics and conformance
fixtures are excluded because their expected line/column data is recorded next
to the source.

`line-too-long` code actions currently rewrite only parser-valid same-line comma-delimited `()` groups and type-position `[]` groups. Tuple literals may be rewritten without a trailing comma when the parser requires it.

### 12.4 Per-line suppressions

```mt
var count = 0  # lint: ignore
var total = 0  # lint: ignore(prefer-let, dead-assignment)
```

`# lint: ignore` silences all rules on that line. `# lint: ignore(rule1, rule2)` silences only the listed rules.

### 12.5 Formatter modes and compatibility

`mtc format` supports `--tidy`/`--safe` (the default source-preserving CST
normalize/wrap/blank-line formatter), `--canonical` (AST pretty printer) and
`--preserve` (CST reconstruct).  Canonical formatting keeps the required comma
of singleton expression lists (`(7,)`), preserves heredoc literal contents and
standalone terminators, emits closing punctuation on a legal following line,
and validates its regenerated bytes with the lexer/parser before returning
output; invalid regenerated syntax is refused and `--write` leaves the original
bytes intact.  Tidy and safe remain stable on protected strings and long calls.
The wrap pass counts trailing commas it inserts on a line when deciding whether
that line still exceeds the configured width, so repeated tidy/safe formatting
is a fixed point at neighboring widths including 72 (for example
`examples/box3d/capsule_stack.mt`) as well as the default width, while
preserving comments.  `--preserve` retains the documented continuation-newline
exception: a line-continuation newline swallowed by the lexer (for example
`1 +\n        2`) is reconstructed on the same line with the continuation
indentation collapsed, as pinned by `test_preserve_drops_continuation_newlines`;
all other LF fixtures are byte-identical.  This exception is an intentional
compatibility contract, not a general byte-parity guarantee for
continuation-joined lines.  CRLF input normalizes to LF as in the archived host
formatter.

`format --write` uses the shared safe replacement writer also used by
`lint --fix` and `repair --apply`: it stages bytes in a sibling temporary file
with the original permissions, refuses symbolic links/special files, multiply
linked files and targets with no write-permission bits before changing them,
revalidates metadata and bytes before the atomic rename, and reports
`error: cannot write PATH: REASON` with a nonzero exit status.  In a batch,
refusals are reported per file while remaining paths continue; the summary
`formatted N of M file(s)` counts changed files and the command exits 1 if any
path failed.  This is a deliberate compatibility trade-off: older formatter
writes followed symbolic/hard links and attempted read-only targets directly;
formatting through a link now requires naming the regular target explicitly.
`--check` remains read-only and succeeds/reports normally on read-only files;
regular files preserve bytes, permission mode, `formatted PATH` output and the
`already formatted PATH` no-op contract.

## 13. Language Limitations

The compiler intentionally rejects the following patterns. These are design constraints, not missing features.

### 13.1 Interface restrictions

- interface method signatures cannot be `async` or generic
- interface conformance must be declared on the nominal type, not on an `extending` block
- bare interface names are not runtime storage types — `Damageable` as a field, local, parameter, or return type — use `dyn[Interface]`
- `dyn[Interface]` for a generic interface must be fully specified: `dyn[Mapper[int]]`, not `dyn[Mapper]`
- a type implementing an interface must match method kinds, receiver editability, parameter types, return type, and asyncness exactly

### 13.2 External and FFI restrictions

- `external function` cannot be generic, async, or array-taking / array-returning
- `external function` cannot take `ref[...]` or `proc(...)` parameters
- `external function` parameters cannot use `as`, `in`, `out`, or `inout`
- `foreign function` cannot be async and cannot take `proc(...)` parameters
- a `foreign function` with `consuming` parameter(s) must return `void`
- consuming foreign calls must appear as top-level expression statements
- external files have a restricted declaration surface: `const`, `type`, `struct`, `union`, `enum`, `flags`, `opaque`, and `external function` only
- `public` is rejected in external files — declarations are implicitly exported
- `import` statements in external files must appear before directives and declarations

### 13.3 Event restrictions

- event payload cannot be `ref[T]` in v1; the payload type must be storable
- event storage types cannot be returned from functions, passed through non-pointer/non-ref parameters, or copied into locals
- `emit` is only callable from within the declaring module
- event methods (`subscribe`, `subscribe_once`, `unsubscribe`, `emit`, `wait`) do not support named arguments

### 13.4 ref[T] restrictions

- `ref[T]` values are rejected in constants, module variables, and nested local storage such as arrays or generic containers
- functions cannot return `ref[T]` or a non-owning struct (one containing `ref` via auto-generated lifetime)
- `ref[T]` values are not capturable by `proc`
- `external function` cannot take `ref[...]` parameters
- `ref[T]` is non-null and cannot be nullable
- stored callable values (`fn(...)`, `proc(...)`) may use `ref[...]` only in direct callable parameter positions, not in return types

### 13.5 Pointer and safety restrictions

- pointer indexing, raw pointer dereference, pointer arithmetic, and pointer casts require `unsafe`
- `volatile_read` and `volatile_write` require `unsafe` and a non-null raw pointer (`ptr[T]` for writes)
- `asm` requires `unsafe` and a string literal argument
- `reinterpret[T]` requires `unsafe` and non-array concrete sized types
- `ptr_of`, `const_ptr_of`, and `ref_of` require an addressable source expression
- safe array indexing requires an addressable array value; `get(arr, i)` provides recoverable bounds-checked access
- legacy call-site markers `in`, `out`, and `inout` are rejected; parameter modes are declared on `foreign function`
- pointer comparison is not treated as boolean truthiness

### 13.6 Type system restrictions

- conditions must be `bool`; integers and pointers have no implicit truthy or falsy coercion
- mixed signed and unsigned integer arithmetic promotes to the narrowest signed type that holds both ranges (`ubyte + int` is `int`, `int + uint` is `long`, `byte + ubyte` is `short`); mixing with a 64-bit unsigned type (`ulong`, `ptr_uint`) still requires an explicit cast
- enum and flags values do not implicitly coerce to their backing integer types outside external-call boundaries
- `enum` backing types must be integer primitives; flags members must be compile-time integer constants
- variant arm payloads cannot use `ref[T]` in v1
- `null` must be used instead of `zero[ptr[T]]` in typed nullable pointer-like contexts

### 13.7 Operator and expression restrictions

- `+` concatenates `str`; `cstr` and mixed `str`/`cstr` are not concatenable
- `==`/`!=` on structs and variants requires all fields equality-comparable; use `equal[T]` otherwise (§3.4b)
- range expressions are restricted to `for`-loop iterables, range-index reads (`a[start..stop]`), and range-index assignment targets
- `str` views are immutable borrowed text; index and range-index results cannot be assigned through
- a free function name is only usable as a callable value where an expected `fn(...)` or `proc(...)` type supplies the coercion (annotated local, argument, return, or field initializer); an unannotated `let f = some_function` is rejected. Method names and unspecialized generic functions must be called. No-payload variant arms are values; payload arms are constructors and must be called.
- `read(...)` of a raw pointer requires `unsafe`
- `volatile_read(...)` and `volatile_write(...)` require `unsafe`
- `asm(...)` requires `unsafe` and a string literal argument

### 13.8 Control flow restrictions

- `break` and `continue` must be inside loops
- `return` is not allowed inside `defer` blocks
- `match` on enum/variant must be exhaustive unless `_` is present; `match` on integer or `str` requires `_`
- `let ... else:` and `var ... else:` require `T?`, `Option[T]`, or `Result[T, E]`; the `else` block must terminate control flow
- `try` propagation is only allowed inside function and proc bodies, not in `defer` blocks
- `await` is only allowed inside async functions

### 13.9 Declaration restrictions

- `main` cannot be generic
- `async main` pre-lift return type must be `int` or `void`
- `public` is rejected on `extending` blocks, ordinary `external` declarations, `static_assert`, and in external files
- `public` on struct members is only allowed on event declarations, not on fields
- explicit C names are only allowed on external structs and unions
- `proc(...)` values that capture local state are rejected in constants and module variables; capture-free procs (body only references module-level functions, constants, and types) are allowed in module variables
- generic interfaces require type arguments when used with `dyn[Interface]`

### 13.10 Format string restrictions

- `:.N` precision is only valid on `float` and `double` interpolations
- `:x`/`:X`, `:o`/`:O`, and `:b`/`:B` are only valid on integer primitives and integer-backed enums/flags

### 13.11 Attribute restrictions

- user-defined `attribute` declarations target `struct`, `field`, `callable`, `const`, `event`, `enum`, `flags`, `union`, or `variant`
- `@[...]` attribute applications are only accepted on the above declaration kinds; the built-in contract attributes target body-bearing, non-generic functions and extension methods as described in §3.4c
- unknown attribute names, invalid user-attribute targets/arguments, duplicate contract applications and wrong built-in targets are compile errors in semantic checking as well as `mtc inspect`
- user attribute declarations cannot use the reserved contract names `no_heap`, `pure`, or `no_escape`
- attribute declarations are not allowed in external files
- only built-in `packed`, `align(...)`, and `deprecated(...)` attributes are allowed in external files, subject to each attribute's target kinds
- `@[no_heap]` cannot be applied to interface methods, external/foreign declarations, generic declarations, or non-callable declarations; `@[pure]` and `@[no_escape]` are reserved and not implemented

## 14. Example

```mt
import std.fmt as fmt

struct Counter:
    value: int

extending Counter:
    editable function bump() -> void:
        this.value += 1

    function read() -> int:
        return this.value

function main() -> int:
    var c = Counter(value = 0)

    for i in 0..3:
        c.bump()

    let text = f"count=#{c.read()}"
    return 0
```
