# Milk Tea

Milk Tea is a statically typed, indentation-based systems language for games and tools.
It compiles to readable C and gives you direct control over data layout, allocation and C interop.

**[Language reference](https://teefan.github.io/mt-lang/)** · [Manual](docs/language-manual.md) · [Design](docs/language-design.md) · [Build guide](docs/build-guide.md) · [Migration guide](docs/migration-guide.md)

### Run your first package on Linux x86-64

Download the 0.46.0 archive from [GitHub Releases](https://github.com/teefan/mt-lang/releases).
In the download directory, choose an unused package name such as `hello`.

```sh
tar xzf mtc-0.46.0-linux-x86_64.tar.gz
./mtc-0.46.0-linux-x86_64/install.sh
export PATH="$HOME/.local/bin:$PATH"
mtc --version
mtc new hello
cd hello
mtc run
```

The default app prints `Hello, Milk Tea!`. Try `mtc check` and `mtc inspect --format json`
inside the package. Run `mtc docs --open` for the local reference.

| To start with | Run in the parent directory |
| --- | --- |
| A minimal entry point | `mtc new demo --template empty` |
| A library and a test | `mtc new geometry --template lib` |
| A command-line app | `mtc new converter --template cli` |
| A Raylib game with testable logic | `mtc new lantern --template game2d` |

Use `mtc init` inside an existing directory. Scaffolding runs offline. Building a template can require native libraries.

The release archive ships the compiler, the standard library, and the docs site.
A C compiler (`cc`) with libc headers is required to compile programs; the
compiler itself needs glibc 2.38+, `libssl.so.3`/`libcrypto.so.3` (OpenSSL 3),
and `libz.so.1` (the archive links libuv statically). Hosts that default to
OpenSSL 4 (Arch/Manjaro) need the `openssl-3` package for those sonames.
Building the toolchain from source needs the same libraries — see
[docs/build-guide.md](docs/build-guide.md#10-toolchain-installation-and-bootstrapping).
The compiler can also build Android APKs and App Bundles (`--platform android`,
arm64-v8a/x86_64) when the Android SDK and NDK are installed; see the
[Android section](docs/build-guide.md#android-builds-console--raylib-nativeactivity-apk) of the build guide.
It can cross-build static Windows x86-64 executables (`--platform windows`)
with MinGW-w64, including raylib, libuv, mbedTLS/TLS/HTTPS, and the ported
bindings; see the [Windows target section](docs/build-guide.md#8a-platform-support-status)
of the build guide.

`install.sh` installs the complete archive under `~/.local/opt/mtc/<version>`,
points `~/.local/opt/mtc/current` at it, and links `~/.local/bin/mtc`. Use
`--prefix`/`--bin-dir` to change the locations and `--uninstall` to remove the
version; it prints a PATH line when needed and never edits shell startup files.
From a source checkout use `bash tools/install.sh latest`. In an extracted
archive, `./install.sh latest` resolves the
newest published release and installs it, and `./install.sh X.Y.Z` installs that
release; downloads are checksum-verified. The `mt-lang` gem is retired; the
native archives are the only distribution.

[VS Code extension](https://marketplace.visualstudio.com/items?itemName=teefan.milk-tea-lang) &mdash; syntax highlighting, IntelliSense, debugging

[Agent skill](skills/milk-tea/SKILL.md) &mdash; retrieval workflow, syntax orientation, and common mistakes for coding agents

---

The [manual](docs/language-manual.md) defines current behavior if references disagree.
See [testing](docs/testing.md) for `@[test]` and [performance](docs/performance.md) for build profiling.

## 1. File Kinds And Layout

- Source files use the `.mt` extension.
- Ordinary files are the normal source form. They have no module header; module identity is inferred from the file path.
- Raw ABI binding files use a leading `external` header.
- External files are the dedicated raw ABI surface, usually for generated or low-level `std.c.*` bindings.
- Module lookup resolves `a.b.c` to `a/b/c.mt`.
- Inside a package, the file path relative to `package.source_root` defines the module name; platform-specific files such as `name.linux.mt` still map to module `name`.
- Circular module imports are supported via forward-declaration bindings and two-pass checking. Cycle members see each other's type declarations in the first pass and full type information in the second pass.
- In ordinary files, `import` statements appear only at the top.
- In external files, leading `import` statements are allowed after `external`.
- Only external files accept `include`, `link`, and `compiler_flag` directives.
- After those imports and directives, external files stay narrow: they contain raw ABI declarations, not ordinary module logic.

Blocks are indentation-based:

- `:` starts a block.
- Indentation must be spaces only.
- Tabs are rejected.
- Indentation must be a multiple of 4 spaces.
- Indentation can increase by only one level at a time.
- Newlines end statements except inside `()` and `[]`, or when the previous physical line ends with a binary operator such as `+`, `and`, `==`, or `is`.
- Comma-separated lists inside `()` and `[]` accept trailing commas. Prefer them for multiline parameters, arguments, and type lists.

Long expressions should usually be wrapped with delimiters, following the same broad shape as Python's implicit line joining:

```mt
let total = (
    subtotal
    + tax
    - discount
)
```

Milk Tea also accepts continuation when the previous line ends with a binary operator:

```mt
let total = subtotal +
    tax -
    discount
```

This also applies to range expressions in `for` headers:

```mt
for i in 0 ..
    4:
    pass
```

Starting a physical line with an operator is a hard parse error (`operator '<op>' cannot start a statement`). Continue by ending the previous line with the operator, or wrap the expression in `()` if that layout reads better. The one exception is a match-arm or-pattern, which may continue with `|` at the arm's indentation. The continuation operator set is closed: `+` `-` `*` `/` `%`, `|` `&` `^`, `<<` `>>`, `==` `!=` `<` `<=` `>` `>=`, `and` `or` `is`, and `..`. Member-access chains that exceed one line wrap in `()` with leading dots:

```mt
let total = (
    values.iter()
        .filter(pred)
        .fold(0, add)
)
```

Comments:

- `#` starts a line comment.
- `##` starts documentation comments attached to the next declaration if no blank line intervenes.

## 2. Literals And Tokens

Supported literals:

- integers: `42`, `0xff`, `0b1010`, `_` separators allowed. Integer type suffixes: `42u` (`uint`), `0xFFub` (`ubyte`), `100z` (`ptr_uint`), `7i` (`int`), `-1l` (`long`), etc.
- floats: `3.14`, `1.2e-3`, `1.0f` (float suffix), `1.0d` (double suffix)
- character: `'a'`, `'\n'`, `'\t'`, `'\\'`, `'\''`, `'\0'`, `'\x41'`. Type is `ubyte`. Escape sequences: `\n`, `\r`, `\t`, `\\`, `\'`, `\"`, `\0` (null byte), `\xNN` (hex byte).
- booleans: `true`, `false`
- string: `"hello"` -> `str`. The `+` operator concatenates `str` values (see §12).
- cstring: `c"hello"` -> `cstr`
- heredoc string: `<<-TAG ... TAG`
- heredoc cstring: `c<<-TAG ... TAG`
- format string: `f"count=#{count}"`
- `null`, including typed forms like `null[ptr[char]]` when context does not determine the target type

Common punctuation and operators:

- delimiters: `(` `)` `[` `]`
- access and separators: `:` `,` `.`
- type markers: `->` `?`
- arithmetic: `+ - * / %`
- bitwise: `~ & | ^ << >>`
- comparison: `== != < <= > >=`
- assignment: `= += -= *= /= %= &= |= ^= <<= >>=`
- variadic marker: `...`
- word operators: `and`, `or`, `not`
- pattern test: `is` — desugars to `match` expression for variant arm membership test

## 3. Top-Level Declarations

Supported top-level declarations:

- `const` (expression form and block-bodied form with `->`)
- `const function` — compile-time-evaluable function, callable from compile-time and runtime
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
- `external var` (ordinary-module C globals / linker symbols)
- `foreign function`
- `event`
- `static_assert(...)`
- `when` (compile-time conditional; may appear at module level or inside function bodies)

File-kind note:

- Ordinary files may use the full declaration surface above.
- External files are intentionally narrower: after optional imports and directives, they allow only `const`, `type`, `struct`, `union`, `enum`, `flags`, `opaque`, and `external function`. External files cannot declare new attributes, but supported attribute applications such as `@[packed]` and `@[align(...)]` may still appear on declarations that accept them.
- `event` declarations are not allowed in external files.

Visibility:

- `public` is allowed on exportable ordinary declarations.
- `public` is rejected on `extending` blocks.
- `public` is rejected on ordinary `external` declarations and `static_assert`.
- In external files, declarations are implicitly exported and `public` is rejected.

## 4. Variables And Guards

- `const` requires an explicit type and initializer. A block-bodied form `const NAME -> TYPE:` followed by an indented block is also supported; the block is evaluated at compile time and must end with a `return`.
- Top-level `var` requires an explicit type. Its initializer is optional but must be static-storage-safe when present.
- Local `let` is immutable.
- Local `var` is mutable.
- A local declaration without an initializer requires an explicit type and must be zero-initializable.

Guard form:

```mt
let value = maybe_value else:
    return 1

var runtime = maybe_runtime else:
    return 1

let parsed = parse(input) else as error:
    return Result[Output, Error].failure(error = error)

let _ = initialize() else:
    return 1
```

Tuple destructuring:

```mt
let (a, b) = pair()
let (x, y) = (1, 2)
let (_, _, title) = triple  # _ may appear more than once
```

Struct destructuring:

```mt
struct Vec2:
    x: float
    y: float
let p = Vec2(x = 1.0, y = 2.0)
let Vec2(x, y) = p
```

Rules for `let ... else:` and `var ... else:`:

- Both `let` and `var` support an `else` block.
- The initializer must have type `T?`, `Option[T]`, or `Result[T, E]`.
- For `T?`, the bound name has type `T`.
- For `Option[T]`, the bound name is `some.value`.
- For `Result[T, E]`, the bound name is `success.value`.
- `else as error:` optionally binds the `failure.error` value.
- `let _ = expr else:` checks success without binding a name.
- The `else` block must terminate control flow.

`try` Result/Option propagation:

```mt
let parsed = try parse(input)
let lowered = try lower(parsed)
return Result[Output, Error].success(value= lowered)
```

- `try expr` requires `Option[T]` or `Result[T, E]` with a non-`void` success type. Custom variants with matching arm names are not accepted in v1.
- On success, `try expr` evaluates to the unwrapped `T`.
- On failure, `try expr` returns `Option[_].none` or `Result[_, E].failure(error= ...)` from the enclosing function or proc.
- As an expression statement, `try expr` also accepts `Option[void]` or `Result[void, E]`; success continues and failure returns early.
- `try expr` is only allowed inside function and proc bodies.
- Inside `async` functions, failure completes the task early.
- `try expr` is not allowed inside `defer` blocks.
- The enclosing function or proc must return a compatible type — `Option[_]` or `Result[_, E]` with the same error type `E`.
- `let _ = expr else:` is still useful when you need an explicit `else` block or `else as error:` binding.

Callable and `ref[...]` rules:

- Plain stored `ref[T]` values are rejected in constants, module variables, and nested local storage such as arrays or other generic containers.
- In struct or union fields, bare `ref[T]` auto-generates an implicit lifetime parameter. The struct becomes non-owning, inheriting ref-like restrictions: allowed as function params and local `let` variables, rejected as returns and module storage. Explicit lifetime parameters (`struct Cursor[@a]: data: ref[@a, span[ubyte]]`) are still supported when the lifetime needs to be shared across multiple fields.
- Ordinary local bindings may still hold a direct `ref[T]` value, for example `let handle = ref_of(counter)`.
- `fn(...)` and `proc(...)` parameter types may use `ref[...]` directly in parameter position.
- Stored callable values may use `ref[...]` only in direct callable parameter positions. This includes `fn(...)` values and `proc(...)` closure values stored in locals, struct fields, and generic containers such as `array[...]`.
- Stored callable values may not use `ref[...]` in return types.
- Stored callable values may not nest `ref[...]` anywhere except direct callable parameter positions.
- External functions still cannot take `ref[...]` parameters, and ordinary functions still cannot return `ref[...]`.
- `proc` captures are value captures. A captured local is not a mutable alias back to the outer binding. Any storable type may be captured, including scalars, arrays, structs, and other `proc` values. Captured `proc` values participate in the ref-counted lifecycle: the capturing proc retains the captured proc on creation and releases it when the env is freed.
- `ref[T]` values are not capturable by design since they are non-owning.
- Shared mutable proc state should use explicit storage such as `std.box.alloc[T](...)` or other explicit pointer-backed state, not implicit mutable capture.

## 5. Data Declarations

Examples:

```mt
type Seconds = float

struct Vec2:
    x: float
    y: float

extending Vec2:
    function length_sq() -> float:
        return this.x * this.x + this.y * this.y

@[packed]
struct Header:
    tag: ubyte

@[align(16)]
struct Mat4:
    data: array[float, 16]
```

Nested structs declare scoped types inside an enclosing struct body:

```mt
struct Rectangle:
    x: float
    y: float

    struct Edge:
        start: float
        end: float

    top_edge: Edge
    left_edge: Edge
```

- Nested structs are full independent types scoped inside their parent. Their qualified name is `Parent.Nested` (e.g., `Rectangle.Edge`).
- Inside the parent struct, bare names resolve to nested types (e.g., `Edge` means `Rectangle.Edge`).
- Outside, use the qualified name: `var e: Rectangle.Edge`.
- Nested structs may themselves contain nested structs to arbitrary depth.
- The generated C name uses underscore-separated path components (e.g., `module_Rectangle_Edge`).

```mt
union Number:
    i: int
    f: float

enum State: ubyte
    idle = 0
    running = 1
```

Backing type defaults to int; values auto-increment from 0:
```mt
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

Rules:

- `struct` and `opaque` may declare nominal interface conformance with `implements`.
- Struct fields are public by default; `private` makes a field module-local. Private fields are excluded from imported construction and member access. Methods without `public` are module-local; `public` exports them.
- Methods are declared in `extending` blocks; inline method declarations inside struct bodies are rejected.
- Attribute literals must fit their declared parameter types. For example, `256` is outside the range of `ubyte`.
- `attribute[target, ...]` declares reusable declaration attributes for `struct`, `field`, `callable`, `const`, `event`, `enum`, `flags`, `union`, and `variant` targets.
- Attributes are applied with one or more leading `@[name(...)]` blocks. Built-in `packed`, `align(bytes)`, and `deprecated(message)` are predefined attributes, plus the low-level top-level function/storage attributes `@[panic_handler]`, `@[naked]`, `@[interrupt]`, `@[section("name")]`, `@[align(N)]`, `@[used]`, `@[export]`, and `@[link_name("name")]`; storage `var`/`const` declarations accept `@[section]`, `@[align]`, `@[used]`, `@[export]`, and `@[link_name]` (see the language manual's attributes section).
- `variant` arms may carry named payload fields.
- Payload arm construction uses named fields: `Token.ident(text = "hello")`.
- No-payload arms are bare member expressions: `Token.eof`.
- `enum` and `flags` backing types must be integer primitives.
- `enum` and `flags` members must be compile-time integer constants.
- `enum` backing types default to `int` when omitted; member values auto-increment from 0 or the previous explicit value.
- `flags` members may reference earlier members to spell composite aliases such as `read_write = Permission.read | Permission.write`.
- `align(...)` must be a positive power of two.
- Compile-time reflection over validated attributes uses `has_attribute`, `attribute_of`, `attribute_arg[T]`, `field_of`, and `callable_of`.
- `field_of(...)`, `callable_of(...)`, and `attribute_of(...)` produce compile-time handle values with source-visible handle types `field_handle`, `callable_handle`, and `attribute_handle`.
- The current C backend lowers `packed` / `align(...)` attributes with GNU-style `__attribute__((...))`, so these layout controls currently require a Clang/GCC-family compiler. On Windows that means Clang or GCC-family toolchains such as MinGW; `cl.exe` is not a supported backend for these attributes today. On wasm/browser targets the same feature works through Emscripten `emcc`, which is Clang-based.
- Keywords and reserved words are accepted as variant arm names, struct/union field names, enum/flags member names, lifetime parameters (`@return`), type parameters (`Box[return]`), named constructor arguments (`Meta(return = 1)`), and named tuple fields (`(return = 1, let = 2)`). Primitive type names (`int`, `str`, `ref`, etc.) remain reserved and cannot be used in these positions.

Enum and flags values support the full set of comparison operators (`==`, `!=`, `<`, `<=`, `>`, `>=`) against values of the same enum type and against their backing integer type. Comparisons use the underlying integer backing values. Flags also support bitwise operators (`|`, `&`, `^`, `~`).

Struct and variant values support `==` and `!=`: structs compare field by field when all fields are comparable, variants compare the active arm and its payload. Recursive variants compare cyclic fields by pointer identity. Untagged `union` fields and non-comparable types (`proc`, `span`, `simd`, `SoA`, `Task`, `dyn`) are rejected — use `equal[T]` there.

Generic variants and structs are supported, for example `Option[int]`.

## 6. Interfaces And Methods

Interface example:

```mt
public interface Damageable:
    editable function take_damage(amount: int) -> void
    function is_alive() -> bool
```

Interface rules:

- Interface bodies contain `function`, `editable function`, or `static function` signatures.
- Generic interfaces are supported: `interface Mapper[T]: function map(x: T) -> T`.
- Interface methods may not have their own type params — `T` comes from the interface.
- Interface methods may not be `async`.
- Interface methods do not have bodies.
- Bare interface names are not runtime storage types.
- Interfaces are used by `implements` and constrained generics, not as runtime value types.
- Runtime interface values use `dyn[InterfaceName]` — a fat pointer carrying a data pointer and a vtable pointer. Construct with `adapt[Interface](value: ref[T])`, which verifies `T implements Interface` at compile time.
- Generic interfaces instantiated through `dyn` must be fully specified: `dyn[Mapper[int]]` is valid; `dyn[Mapper]` is rejected.
- Conformance with generic interfaces uses type substitution: `struct Foo implements Mapper[int]` checks that `Foo`'s methods match `Mapper`'s methods with `T` replaced by `int`.

Method kinds:

- `function` -> value receiver
- `editable function` -> editable receiver
- `static function` -> no receiver
- `const function` -> value receiver, compile-time-evaluable
- `static const function` -> no receiver, compile-time-evaluable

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

## 7. Functions, Externals, And Foreign Functions

Ordinary functions:

- Parameters must be typed.
- Parameters are non-rebindable.
- Parameters may include default values using `name: type = default_expr`. All required parameters must appear before defaulted parameters. Default calls are resolved at compile time by inlining the expression at each call site that omits the argument. Defaults are not supported on `external function` or `foreign function`.
- Return type defaults to `void` if omitted.
- Generic functions are supported.
- Generic function and method type parameters may use `implements` constraints.

```mt
function configure(host: str, port: int = 8080, debug: bool = false) -> void:
    pass

configure("localhost")                     # port=8080, debug=false
configure("localhost", port = 3000)        # debug=false
configure(host = "remote", debug = true)   # port=8080
```

`const function`:

A `const function` is evaluable at compile time. Its body follows the same restrictions as a block-bodied `const`. When called from a compile-time context (`const`, `when`, `inline for`), the call is constant-folded:

```mt
const function square(x: int) -> int:
    return x * x

const RESULT: int = square(5)   # folded to 25 at compile time
```

`const function` also generates a normal runtime function, callable from ordinary runtime code.

`const` applies to methods as well: `const function` (value receiver) and `static const function` (no receiver) methods fold when called from a compile-time context and also generate normal runtime functions. `editable const function`, `async const function`, and `const` on interface methods are rejected.

External functions:

```mt
external function printf(format: cstr, ...) -> int
```

Raw `std.c.*` modules usually group many `external function` declarations inside an external file, but `external function` is also allowed in ordinary files for small manual ABI bridges.

Ordinary modules may similarly declare external globals or linker symbols without defining storage:

```mt
external var boot_magic: ulong
external var ro_keep_start: uint = c"__rodata_keep_start"
```

An optional `= c"symbol"` (or identifier/member) mapping selects the exact C or linker symbol; `ptr_of`/`const_ptr_of` take the address of linker symbols.  Freestanding executable builds do not require a hosted `main` when boot assembly enters through `@[link_name("...")]`/`@[export]` symbols.

Rules:

- No body.
- Variadic `...` is supported.
- Cannot be generic.
- Cannot be async.
- Cannot take arrays.
- Cannot take `ref` parameters.
- Cannot take `proc` parameters.
- Cannot return arrays.
- Calls may pass enum or flags values to same-width fixed-width integer parameters without an explicit cast for C ABI interop.

Foreign functions:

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

Boundary projection syntax:

- `name: PublicType as BoundaryType`

Foreign-function rules:

- `as` is only allowed on plain and `in` parameters.
- `in`, `out`, and `inout` are declared on the parameter, not at the call site.
- Legacy call syntax like `load_file_data(path, out size)` or `inspect(in value)` is rejected.
- `consuming` foreign functions must return `void`.
- Consuming foreign calls must appear as top-level expression statements.
- A consuming argument must be a bare nullable local or parameter binding.

## 8. Statements And Control Flow

Supported statements:

- local declaration (`let`, `var`)
- assignment
- `if` / `else if` / `else`
- `match`
- `unsafe`
- `static_assert`
- `for`
- `parallel for` — data-parallel loop dispatched across CPU cores
- `while`
- `when` — compile-time conditional; only the chosen branch is type-checked and emitted
- `inline for` — loop over a compile-time-known array, unrolled at compile time
- `pass`
- `break`
- `continue`
- `return`
- `defer`
- `emit` — only inside `const function` or `inline for` bodies
- expression statement

Rules:

- Conditions must be `bool`.
- Strict assignability warnings are on by default; `--permissive-types` disables them for check/build/run. Builds fail on strict warnings; `check` reports them as warnings.
- `--strict-inference` (off by default) rejects unannotated if/match branch types that unify only through the permissive assignability fallback; exact, numeric, nullable, and numeric-literal adaptation still unify.
- There is no truthy or falsy coercion from integers or pointers.
- `pass` is an explicit no-op statement for intentionally empty block bodies.
- Every block-taking statement accepts a `:`-newline-indented block, or a single statement on the same line after `:`. This applies to `if`/`else` (e.g. `if cond: stmt else: stmt`), `while`, `for`, `defer` (e.g. `defer: cleanup()`), and `unsafe`. `match` arms are the exception: their inline form is a single value expression.

`match` supports the following scrutinee types:

- enum scrutinees
- variant scrutinees
- integer scrutinees
- `str` scrutinees
- tuple scrutinees

`match` may also be used as an expression, producing a value from the matched arm:

```mt
let label = match code:
    1: "one"
    2: "two"
    _: "other"
```

Integer match arms also support range patterns via `start..end`:

```mt
let tier = match score:
    0..10: "low"
    11..50: "mid"
    _: "high"
```

Range arms are refutable — they do not count toward exhaustiveness — and require `_`.

`match` rules:

- Enum and variant matches must be exhaustive unless `_` is present.
- Integer, `str`, and tuple matches require `_`. Integer match arms accept integer literals and char literals; `str` match arms accept string literals; tuple match arms accept tuple literal patterns whose elements may be literals, char literals, string literals, or `_` discard.
- Multiple pattern values may share the same arm body using `|`: `EventKind.quit | EventKind.cancel`.
- Variant payload arms may bind with `as name`.
- Variant payload arms may destructure fields inline with struct patterns: `Variant.arm(field > 0, other)` — comparisons are guards (arm skipped if false), identifiers are bindings (field becomes a local), and `field = value` is an equality guard.

```mt
match token:
    Token.ident(text):
        use_name(text)
    Token.number as n:
        use_value(n.value)
    Token.eof:
        return

# Discard unneeded fields with _
match multi_field:
    Entity.tag(_, _, _, label):
        use_label(label)
```

Tuple match example:

```mt
# Expression form
let label = match rgb:
    (255, 0, 0): "red"
    (0, 255, 0): "green"
    _: "other"

# Statement form with a literal arm and a wildcard
match point:
    (0, 0):
        handle_origin()
    _:
        handle_other()
```

Struct pattern rules:

- Guards (`hp > 0`, `level >= 3`) skip the arm if the condition is false; the match tries the next arm. Supported guard operators: `==`, `!=`, `<`, `<=`, `>`, `>=`.
- Equality patterns (`kind = Kind.boss`) skip the arm if the field does not equal the value.
- Bindings (`position`) create immutable local variables bound to the field value.
- Discard (`_`) skips a field position without binding it; useful when you only need a subset of a multi-field payload arm. `_` may appear more than once.
- Guards and equality patterns are refutable: they do not count toward exhaustiveness. Exception: when equality patterns for an enum-typed field gatherively cover every member of the enum, the arm is considered exhaustive.
- For variant payload arms, struct patterns compose with `as name` bindings.
- When a variant arm has exactly one payload field of struct type, and no pattern argument references that field name, the struct's own fields are transparently destructured. For example, `Entity.positioned(x, y)` where `positioned(loc: Pos)` destructures through `Pos` to bind `x` and `y`.

Loop forms:

- `for i in 0..count:` for exclusive integer ranges
- `for item in items:` for arrays, spans, and custom iterables
- `for index, value in values:` for enumerate access over arrays, spans, and `const_span` (the index is `ptr_uint`)
- Custom iterable protocol: `items.iter()` must take no arguments, be a non-editable method, and return the iterator value.
- Iterator forms: either `next() ->` nullable pointer-like item, or `next() -> bool` together with `current() -> T`.
- `for left, right in xs, ys:` for lockstep array/span iteration (arrays and spans only)
- The lockstep form does not accept ranges; `parallel for` is the separate data-parallel form described below.

`parallel for` dispatches loop iterations across multiple CPU cores using real OS threads:

```mt
parallel for i in 0..entity_count:
    positions[i] += velocities[i] * dt
```

Rules:

- Only range iteration is supported (`0..N`).
- The loop body must not contain `break`, `continue`, `return`, `defer`, or nested `parallel for`.
- Captured `ref[T]` values are rejected at compile time.
- Array captures are passed by pointer; span and scalar captures are passed by value.
- The compiler automatically links libuv for thread dispatch when `parallel for` is used.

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
- Larger fan-out belongs in `std.jobs`; the 64-statement limit matches the fixed worker-handle array.

`detach` spawns work on a separate thread and returns a `Handle`. `gather` blocks until all handles complete:

```mt
let a = detach load_textures(path)
let b = detach load_sounds(path)
process_other_stuff()
gather a, b
```

Rules:

- `detach` is an expression returning a `Handle` — must be bound with `let` or `var`.
- Currently only supports global function calls with no captured local variables.
- `gather` takes one or more `Handle` values, joined in order.
- Captured `ref[T]` values are rejected at compile time.
- The compiler automatically links libuv for thread dispatch.

`defer`:

- `defer: expr` — single-statement inline form
- `defer:` block form
- `return` is not allowed inside defer blocks.

`unsafe` is required for:

- pointer indexing
- raw pointer dereference
- pointer arithmetic
- pointer casts
- `reinterpret[...]`

Range index assignment is supported:

```mt
buf[0..3] = (1.0, 2.0, 3.0)
```

Rules:

- The bounds must be integer literals.
- The range is start-inclusive and end-exclusive.
- The right-hand side must be an expression list with exactly matching width.

Compile-time control flow:

`when` evaluates its discriminant at compile time and emits only the chosen branch:

```mt
when TARGET_OS:
    TargetOs.linux:
        return open_linux(path)
    TargetOs.windows:
        return open_windows(path)
```

- The discriminant must be a compile-time constant.
- Only the chosen branch is type-checked and lowered.
- An `else` branch is required unless the discriminant is an enum and every member is covered.
- `when` may appear at module level to conditionally include declarations.

`inline for` unrolls a loop over a compile-time-known array:

```mt
inline for field in fields_of(Particle):
    static_assert(field.type == float, "Particle fields must be float")
```

- The iterable must be a compile-time-known array (from reflection builtins or a literal array).

A `when` statement can branch on a compile-time boolean or type comparison. Type identity includes the defining module and generic arguments, so `T == vec.Vec[int]` distinguishes specializations.

```mt
const DEBUG_RENDER: bool = false

function draw() -> void:
    when DEBUG_RENDER:
        true:
            debug_overlay()
        else:
            pass
```

- `when` type-checks and emits only the chosen branch; the dead branch may reference types and symbols that do not exist.

## 9. Expressions And Operators

Primary expressions:

- identifiers
- literals
- parenthesized expressions
- tuple literal: `(a, b)` — positional; `(x = 1, y = 2)` — named
- `size_of(T)`
- `align_of(T)`
- `offset_of(T, field)`

`size_of` and `offset_of` accept compile-time expressions for the type and field arguments respectively, enabling generic per-field introspection through `inline for`:

```mt
inline for field in fields_of(Point):
    let s = size_of(field.type)
    let o = offset_of(Point, field)
```
- `proc(...) -> T: ...`
- `proc(...) -> T: expr` for a single expression body, implicitly returned
- `if cond: a else: b`
- `match scrutinee: arm: value ...` — produces a value from the matched arm

Postfix forms:

- member access: `a.b`
- indexing: `a[i]`
- range index: `a[start..stop]` — `str` yields a borrowed `str` view; mutable `array[T, N]` and `span[T]` yield a borrowed `span[T]`; `const` arrays and `const_span[T]` yield a `const_span[T]`; half-open `[start, stop)`, no copy, no allocation
- call: `f(x)`
- partial field update: `v.with(x = 10.0)` — returns a copy with specified fields replaced
- specialization: `name[T]`, `name[32]`, `mod.name[T]`
- explicit specialization is only accepted on bare or module-qualified names; `value.member[32](...)` remains indexed-call syntax, so value-member calls rely on inference instead of explicit literal specialization

Operator precedence, low to high:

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

Native type operators:

- Vectors (`vecN`/`ivecN`): `+`, `-`, `*` (component-wise) with same-type vectors; `*`, `/` with scalar; unary `-`
- Matrices (`matN`): `+`, `-` with same-type matrices; `*`, `/` with scalar; unary `-`
- Quaternions (`quat`): `+`, `-`, `*` (component-wise) with same-type quaternions; unary `-`
- SIMD vectors (`simd[T, N]`): `+`, `-`, `*`, `/` (component-wise same-type or scalar), `%`, `&`, `|`, `^`, `~` (integer lanes), `<<`, `>>` (integer lanes, scalar shift), unary `-`/`~` (integer lanes for `~`)

## 10. Type System

Primitive types:

- `bool`
- `byte`, `short`, `int`, `long`
- `ubyte`, `ushort`, `uint`, `ulong`
- `char`
- `ptr_int`, `ptr_uint`
- `float`, `double`
- `void`
- `str`
- `cstr`
- `vec2`, `vec3`, `vec4` — float vectors with `.x` `.y` `.z` `.w` fields
- `ivec2`, `ivec3`, `ivec4` — integer vectors with `.x` `.y` `.z` `.w` fields
- `mat3`, `mat4` — column-major matrices; `mat3` has `vec3` columns `.col0`–`.col2`, `mat4` has `vec4` columns `.col0`–`.col3`
- `quat` — quaternion with `.x` `.y` `.z` `.w` fields (layout-compatible with `vec4`)

Native vector, matrix, and quaternion types support aggregate construction with named fields, same as struct literals. Omitted fields default to zero.

```mt
let direction = vec3(x = 1.0, y = 0.0, z = 0.0)
let identity = mat4(
    col0 = vec4(x = 1.0, y = 0.0, z = 0.0, w = 0.0),
    col1 = vec4(x = 0.0, y = 1.0, z = 0.0, w = 0.0),
    col2 = vec4(x = 0.0, y = 0.0, z = 1.0, w = 0.0),
    col3 = vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
)
let q = quat(x = 0.0, y = 0.0, z = 0.0, w = 1.0)
```

Primitive type names are reserved. They cannot be reused for value bindings, parameters, locals, import aliases, or type parameters.

Type constructors:

- `ptr[T]`
- `const_ptr[T]`
- `own[T]` — owning heap pointer with auto-deref; storable, returnable, nullable, and move-only (compiles to `T*`). Allocation and release are explicit: use `heap.release(owner)`. For an `own[T]?`, release under a null guard and then assign `null`; `release_and_null` is for `ptr[T]?` bindings. Use `heap.own_to_ptr(owner)` for an explicit raw transfer. Own fields, match bindings, and container elements are manual; `Vec`, `Deque`, `RingBuffer`, and `Box` release backing storage but not their `own` elements.
- `ref[T]`
- `span[T]` — writable pointer-plus-length view
- `const_span[T]` — read-only pointer-plus-length view
- `array[T, N]`
- `str_buffer[N]`
- `Task[T]`
- `Option[T]`
- `Result[T, E]`
- `fn(params...) -> R`
- `proc(params...) -> R`
- `SoA[T, N]` — Structure-of-Arrays: each struct field becomes a separate array of length `N`; access `soa[i].field` reads from column `field` at row `i`
- `simd[T, N]` — SIMD vector of `N` numeric lanes (128 or 256 bits); component-wise `+` `-` `*` `/` `%` `&` `|` `^` `~` `<<` `>>`; lane access via `[i]`. Lowers to GCC/Clang vector extensions.
- `dyn[InterfaceName]` — runtime interface value (fat pointer: `{ void* data, void* vtable }`). Constructed via `adapt[Interface](value: ref[T])`. @see §6.
- `atomic[T]` — lock-free atomic value (`T` = primitive integer or `bool`) with `load`/`store`/`add`/`sub`/`exchange`/`compare_exchange`; sequential consistency. `compare_exchange(expected: ref[T], desired: T) -> bool` writes the observed value back through `expected` on failure. Lowers to a plain C `T` accessed through GCC/Clang `__atomic_*` builtins.
- `(T, U)` — tuple type. Positional fields auto-named `_0`, `_1`. Named fields use `(x = T, y = U)`. Copy by value, returns supported.

When a `span[T]` or `const_span[T]` is expected, an addressable `array[T, N]` value may be passed directly via implicit boundary coercion. For explicit conversion, `array.as_span()` returns `span[T]` for mutable storage and `const_span[T]` for `const` storage without requiring a boundary context. A writable `span[T]` widens to `const_span[T]`; the reverse conversion is rejected. An `array[T, N]` has no members of its own — its length is the compile-time `N` — so `a.len` is rejected; use `N` directly, or `a.as_span().len`.

Nullability:

- Nullable form is `T?` and is valid for any type.
- For pointer-like bases (`ptr[T]`, `const_ptr[T]`, `own[T]`, `cstr`, `fn(...)`, `proc(...)`, opaque), `T?` is a nullable pointer and `null` is the absent value. `own[T]` values are move-only: initialization, assignment, return, and passing to another `own` parameter transfer the value; borrowing through `ptr[T]`/`const_ptr[T]` does not move it.
- For non-pointer value bases (`int`, `bool`, `float`, structs, ...), `T?` is stored inline by value as a tagged optional (a presence flag plus the value). It copies by value with no hidden heap allocation or pointer aliasing.
- Use `null` for absence in any nullable context.
- In nullable pointer-like contexts, prefer `null` over `zero[ptr[T]]`.
- `null` is only a value of nullable types. Comparing a non-nullable pointer against `null` is a type error: either declare the value `T?` when null is possible, or compare against `zero[ptr[T]]` (also `zero[cstr]`, `zero[own[T]]`) when testing the raw C zero pointer at the raw ABI level. Nullable types must use `null`, not `zero[...]`.
- Null checks narrow flow: inside the `!= null` branch (and after an `== null` branch exits), the binding is treated as non-null. A further null check on a narrowed binding is still legal; the linter reports it as `redundant-null-check`.
- `ref[T]` is non-null and cannot be nullable.
- At an FFI boundary (`external` / `foreign function` parameters and returns), only pointer-like `T?` is allowed. A non-pointer value nullable such as `int?` is rejected — use `ptr[T]?` or pass an explicit struct.

Generics:

- Generic structs, variants, functions, methods, and foreign functions are supported.
- Generic interfaces are supported: `interface Mapper[T]: function map(x: T) -> T`.
- Generic type parameter constraints use `implements` on structs, variants, interfaces, functions, and methods.
- `implements` is the interface constraint kind.
- Multiple interface constraints are joined with `and`.
- There are no separate `hashes` or `equates` constraints. Generic bodies that call `hash[T](...)`, `equal[T](...)`, or `order[T](...)` rely on specialization-time checking of the canonical associated functions.
- Current type parameters can be used as type expressions for associated function calls in generic bodies, for example `T.default()` or `T.tag()`.
- Generic value parameters use the form `[N: int]` to declare a compile-time integer usable in expressions. The call site specializes with a literal: `int_with_bits[64]`.
- `type` is a built-in type name representing the type of types. A function may return `type` to pick a type at compile time from its value parameters.

## 11. Built-In Callable Surface

Special recognized callables:

- `fatal(message)`
- `assert(condition, message?)` — runtime check; aborts when the `bool` condition is false
- `expect(condition, message?)` — same as `assert`, always-on test assertion
- `expect_eq(actual, expected, message?)` — compares with the language `==` operator (primitives, `str`, structs, variants, arrays) and aborts when the values differ
- `expect_ne(actual, expected, message?)` — compares with `!=` and aborts when the values are equal
- `ref_of(x)`
- `const_ptr_of(x)`
- `read(r)`
- `read(p)`
- `volatile_read(p)` — volatile read of `T` through a non-null `ptr[T]`/`const_ptr[T]` (requires `unsafe`)
- `volatile_write(p, value)` — volatile write of `value` through a non-null `ptr[T]` (requires `unsafe`)
- `asm(code)` — emit a GCC/Clang `__asm__ volatile ("..." ::: "memory")` statement (requires `unsafe`; `code` must be a string literal or `<<-ASM ... ASM` heredoc)
- `ptr_of(x)`
- `move_value(value)` — container-author intrinsic: transfer a value into storage without retaining the source cleanup
- `T<-value` — explicit, target-first conversion; `as` is reserved for match bindings and foreign boundaries
- `reinterpret[T](value)`
- `zero[T]`
- `default[T]`
- `hash[T](value)`
- `equal[T](left, right)`
- `order[T](left, right)`
- `array[T, N](...)`
- `span[T](data = ..., len = ...)`
- `const_span[T](data = ..., len = ...)`
- `get(coll, index)` — recoverable array/span indexing returning `ptr[T]?`; null on out‑of‑bounds instead of aborting
- `adapt[I](value)` — constructs a `dyn[I]` runtime interface value; verifies `value`'s type implements interface `I` at compile time

`assert`, `expect`, `expect_eq`, and `expect_ne` are recognized in bare call position (not reserved words) and take an optional `str`/`cstr` message. When omitted, the compiler synthesizes a message carrying the source location; the message is only evaluated on the failing path. A literal-false `assert(false, ...)` / `expect(false, ...)` is treated as terminating control flow, so it satisfies the `else:` block of a `let ... else:` guard.

Reference and pointer notes:

- `read(ref_value)` explicitly projects the referent value. Use `read(handle) = value` to write through a bare `ref[T]` value.
- `volatile_read(p)`/`volatile_write(p, value)` emit `*(volatile T *)p` accesses for MMIO and device registers so the C compiler cannot cache, hoist, or delete them. They require `unsafe` and a non-null raw pointer (`ptr[T]` for writes); they are not a substitute for atomics across threads.
- `asm("...")` emits a GCC/Clang volatile inline-assembly statement with a memory clobber. It requires `unsafe` and a string literal; `<<-ASM ... ASM` heredocs give multiline assembly with editor highlighting, and `%` is a literal register prefix (`%eax`, `%cr3`, ...) that the backend escapes for C inline asm. Put verbatim entry/exit sequences in a `@[naked]` function.
- Member access and method calls auto-dereference `ref[T]` receivers. For mutable field access through `ref[Struct]`, use `handle.field += x` directly — no `read()` needed.
- Passing a mutable addressable `T` to a parameter of type `ref[T]` implicitly borrows it.
- `hash[T](value)`, `equal[T](left, right)`, and `order[T](left, right)` lower to `T.hash(...)`, `T.equal(...)`, and `T.order(...)` associated functions. Each argument must be a safe stored `T` lvalue that can be borrowed, or an existing `ref[T]`, `ptr[T]`, or `const_ptr[T]`.
- `T.order(left: const_ptr[T], right: const_ptr[T]) -> int` returns a negative value when `left < right`, `0` when equal, and a positive value when `left > right`.
- There are no separate `hashes` or `equates` constraints; the builtins themselves force those hook requirements at specialization time.
- There is no separate `defaults` constraint. A generic body that uses `default[T]` relies on specialization-time checking that `T.default()` exists.

Compile-time reflection builtins:

- `field_of(T, name)` — returns a `field_handle` for the named field of `T`.
- `callable_of(T, name)` — returns a `callable_handle` for the named callable of `T`.
- `attribute_of(T, name)` — returns an `attribute_handle` for the named attribute on `T`.
- `has_attribute(T, name)` — returns `bool`; true if `T` has the named attribute applied.
- `attribute_arg[T]` — returns the `T`-typed argument of a resolved attribute handle.
- `fields_of(T)` — returns `array[field_handle, N]` of all fields of struct `T`, in declaration order.
- `members_of(E)` — returns `array[member_handle, N]` of all members of enum or variant `E`.
- `attributes_of(T)` — returns `array[attribute_handle, N]` of all attributes on `T`.
- `attributes_of(T, name)` — returns `array[attribute_handle, N]` of attributes whose kind matches `name`.

Handle types expose: `field_handle` has `.name` and `.type`; `member_handle` has `.name` and optionally `.value`; `attribute_handle` provides access to attribute arguments.

A `field_handle`'s `.type` is usable directly **in type position** within a compile-time context (e.g. inside `inline for field in fields_of(T)`): `const_ptr[field.type]`, `equal[field.type](...)`, `Vec[field.type]`, etc. resolve to the field's concrete type. This powers reflective generics such as `std.hash`'s `equal_struct`/`hash_struct`/`order_struct` (per-field canonical-hook dispatch) and `std.fmt.format_value[T]`, which renders any struct as `{ field = value, ... }`.

### Standard library

The authoritative module catalog is `mtc std list [--json]`; it discovers the standard library modules shipped in `std/` (including the imported-binding wrapper modules such as `raylib` or `zstd`) with their category, description, and path. Raw `std/c/*` binding files are excluded from `list` but stay viewable with `mtc std show`.

Core modules in `std/`:

- `std.linear_algebra` — extends native vector/matrix/quaternion types with `dot`, `cross`, `length`, `normalized`, `lerp`, `identity`, `transpose`, `conjugate` (pure Mt, no C dependency beyond `std.math` for `sqrt`)
- `std.graph.Graph[T]` — adjacency-list graph with `add_node`, `add_edge`, `has_edge`, `remove_edge`, `neighbors`, `bfs`, `dfs`, `toposort`; directed or undirected; `compile()` converts to CSR-based `DenseGraph[T]` for O(degree) neighbor iteration
- `std.str` — extends `str` with `byte_at`, `equal`, `starts_with`, `ends_with`, `find_substring`, `is_valid_utf8`, `slice`, `to_cstr`, `hash`, `order`; also provides C-string conversion helpers (`cstr_len`, `cstr_as_str`, `chars_as_str`, `nullable_cstr_as_str`)
- `std.hash` — extends the primitive integer types (`byte`/`ubyte`/`short`/`ushort`/`int`/`uint`/`long`/`ulong`/`ptr_int`/`ptr_uint`), `bool`, `float`, `double`, and `char` with canonical `hash`/`equal`/`order` hooks; import once to use primitives as Map/Set/BinaryHeap/OrderedMap keys (`str` keys come from `std.str`). Also provides generic `hash_struct[T]`, `equal_struct[T]`, `order_struct[T]` that dispatch each field through its own canonical hook via `field.type` (content-correct, including `str` and nested-struct fields).
- `std.cstring` — low-level byte and C-string helpers (`copy_bytes`, `move_bytes`, `set_bytes`, `compare_bytes`, `find_byte`, `length`, `compare`, `compare_prefix`, `find_char`, `find_last_char`, `find_substring`)
- `std.math` — `sqrt`, `sin`, `cos`, `abs`, `pow`, etc. via C math
- `std.encoding` — UTF-8 validation (`is_valid_utf8`, `utf8_codepoint_count`, `decode_utf8_codepoint`, `utf8_overlong_check`)
- `std.string.String` — growable owned UTF-8 text
- `std.mem.heap`, `std.mem.arena`, `std.mem.scratch`, `std.mem.pool`, `std.mem.stack`, `std.mem.tracking`, `std.mem.endian` — allocators and memory utilities
- `std.async` — task runtime (`sleep`, `work`, `completed`, `result`, `wait`, `run`, plus explicit-runtime variants `wait_on`, `work_on`, `sleep_on`, `run_on`, `pump`, `with_runtime`)
- `std.option.Option[T]` — optional value with `is_some`, `is_none`, `unwrap`, `expect`, `unwrap_or`, `unwrap_or_else` (auto-imported via prelude)
- `std.result.Result[T, E]` — fallible computation with `is_success`, `is_failure`, `unwrap`, `unwrap_error`, `unwrap_or`, `unwrap_or_else`, `ok`, `error`, `map_error` (auto-imported via prelude)

**Collections**: `std.vec.Vec[T]`, `std.deque.Deque[T]`, `std.map.Map[K,V]`, `std.set.Set[T]`, `std.ordered_map.OrderedMap[K,V]`, `std.ordered_set.OrderedSet[T]`, `std.binary_heap.BinaryHeap[T]`, `std.priority_queue.PriorityQueue[T]`, `std.linked_map.LinkedMap[K,V]`, `std.linked_set.LinkedSet[T]`, `std.counter.Counter[T]`, `std.multiset.MultiSet[T]`, `std.queue.Queue[T]`, `std.stack.Stack[T]`, `std.bitset.Bitset`, `std.spatial.SpatialGrid[T]`, `std.ring_buffer.RingBuffer[T]`, `std.sparse_set.SparseSet[T]`, `std.lru_cache.LruCache[K,V]`

**Serialization**: `std.json` (existing cJSON-backed facade), `std.json.strict` (native strict parser/deterministic renderer: exact int64, decoded duplicate-key rejection, limits, UTF-8/surrogate validation, locale-independent numbers; see [strict JSON](docs/strict-json.md)), `std.json.codec` (typed encode/decode over explicit codecs with compile-time struct/enum reflection, field policies, error paths and owned cleanup; see [typed JSON](docs/typed-json.md)), `std.toml`, `std.uri`, `std.serialize` (raw POD structs opt in with `@[ser.serializable]` after `import std.serialize as ser`)

Typed JSON codecs apply the same default limits to `encode_text` and `decode_text` (32 MiB, 64 levels, 65,536 items per container). Pass the same `strict.Limits` to `encode_text_with_limits` and `decode_text_with_limits` for larger saves. Check the encode result before replacing the previous save.

**System**: `std.time`, `std.fs`, `std.fs.durable` (atomic durable replacement, directory sync/creation and advisory locks; explicit unsupported fallback on non-Linux; see `docs/durable-fs.md`), `std.path`, `std.process`, `std.cli`, `std.stdio`, `std.terminal`

**Concurrency**: `std.sync`, `std.thread`, `std.jobs`

**AI/State**: `std.fsm` (finite state machine), `std.goap` (goal-oriented action planning), `std.behavior_tree`

**Networking**: `std.http`, `std.tls`, `std.net` (see also `std.net.manager`, `std.net.discovery`)

**Compression**: `std.gzip`, `std.tar`

**Other**: `std.bytes`, `std.ctype`, `std.asset_pack`, `std.box`

See module source for full method surface. Iterator forms:
- Pointer-returning (`next() -> nullable ptr[T]`): `Vec`, `Deque`, `BinaryHeap`/`PriorityQueue`/`OrderedSet` (read-only), `OrderedMap.keys`/`Map.keys`/`Set`/`LinkedMap.keys`/`LinkedSet`/`Counter.keys`/`MultiSet.values`, `Queue`/`Stack` (mutable), `RingBuffer`, `SparseSet`
- `next() -> bool` + `current()`: `OrderedMap.entries`/`iter`, `Map.entries`/`iter`, `LinkedMap.entries`/`iter`, `Counter.counts`/`entries`/`iter`, `MultiSet.entries`/`iter`, `SnapshotValues`/`SnapshotEntries`

## 12. Strings, Text, And Builders

Text categories:

- `str` -> string view. `s[i]` reads the byte at `i` as `ubyte` (bounds-checked). `s[start..stop]` returns a borrowed `str` view using byte offsets; bounds must be UTF-8 code-unit boundaries or the slice traps. The `+` operator concatenates two `str` values through the per-thread growable scratch allocator shared with `std.mem.scratch`, returning a borrowed `str` valid until the matching `reset`. `scratch.Mark` carries a thread/lifetime token, so stale, cross-thread, or forward resets trap before touching the arena. Mark and reset per frame when using public scratch. For persistent or amortized text, prefer `string.String` or `str_buffer[N]`.
- `cstr` -> C ABI string
- `str_buffer[N]` -> fixed-capacity mutable UTF-8 text buffer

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

Format strings:

- `f"count=#{count}"` has type `str`.
- Allowed interpolations: `str`, `cstr`, `bool`, numeric primitives, integer-backed enums and flags, plus types implementing `format_len() -> ptr_uint` and `append_format(output: ref[std.string.String]) -> void`.
- A direct formatted argument to a proven non-retaining synchronous call can use compiler-managed storage reclaimed after the statement. Other direct arguments can use public scratch. See [text lifetimes](docs/language-manual.md#8-strings-c-strings-and-format-strings).
- A dynamic formatted local has a borrowed `str` view. Letting it escape can trigger `error[temp-string-escape]`. To return persistent text, return the owner and release it after the last read.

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
- Float and double interpolations support `:.N` precision.
- Integer primitive and integer-backed enum/flags interpolations support `:x` (lowercase hex) and `:X` (uppercase hex).
- Integer primitive and integer-backed enum/flags interpolations support `:o` / `:O` (octal) and `:b` / `:B` (binary).
- `std.fmt.format(...)` receives special lowering and returns `string.String`.
- `std.fmt.append_format(...)` / `std.fmt.assign_format(...)` receive special lowering when passed a format string and write directly into an existing `string.String` sink.
- `string.String.append_format(...)` / `string.String.assign_format(...)` receive the same direct-sink lowering when passed a format string.
- `str_buffer[N].append_format(...)` / `str_buffer[N].assign_format(...)` receive the same direct-sink lowering for fixed-capacity buffers.
- Custom interpolation hooks use the direct sink when formatting into `string.String`; plain `f"..."` expressions and `str_buffer` sinks pass a borrowed `string.String` view onto the destination slice, so those paths stay allocation-free as long as the hook writes exactly `format_len()` bytes.

Heredoc notes:

- `<<-TAG ... TAG` -> `str`
- `c<<-TAG ... TAG` -> `cstr`
- `f<<-TAG ... TAG` -> `str`
- Content is dedented by shared leading spaces of nonblank lines.
- The trailing newline before the terminator is preserved.

## 13. Safety And Conversion Rules

- Conditions must be `bool`.
- No truthy or falsy coercion.
- Outside external-call boundaries, enum and flags values do not implicitly coerce to their backing integer types.
- Mixed signed and unsigned integer arithmetic promotes to the narrowest signed type that holds both ranges (e.g. `ubyte + int` is `int`, `int + uint` is `long`); mixing with a 64-bit unsigned type such as `ulong` or `ptr_uint` requires an explicit cast.
- Non-widening integer conversions (narrowing, signed → unsigned) require an explicit cast. Lossless widening conversions (same signedness to wider or equal width, unsigned → wider signed) are implicit. Exact compile-time numeric constants (literals and `const` values) may initialize a different numeric type without a cast when the value fits the target.
- `%` requires integer-compatible operands.
- Bitwise operators require matching integer or flags types.
- Shift operators require integer operands.
- Safe array indexing requires an addressable array value.
- Safe indexing (`arr[i]`) is bounds-checked and calls `fatal` on out-of-bounds access.
- Range indexing (`arr[start..stop]`, `span[start..stop]`, `const_span[start..stop]`, `str[start..stop]`) returns a borrowed view: `span[T]` for mutable arrays and spans, `const_span[T]` for `const` arrays and `const_span` views, and `str` for strings. Bounds may be any integer types (converted to `ptr_uint`); `start > stop` or `stop > len` traps at runtime. Array range slices require an addressable array value; str slices must land on UTF-8 code-unit boundaries. Bounds-checked with no copy or allocation.
- Use `get(arr, i)` for recoverable indexing that returns `ptr[T]?` (null on out-of-bounds) instead of aborting.
- Pointer indexing requires `unsafe`.
- `read(ptr)` requires `unsafe`.
- `volatile_read(ptr)` and `volatile_write(ptr, value)` require `unsafe`.
- `asm("...")` requires `unsafe` and a string literal.
- Pointer casts require `unsafe`.
- `reinterpret[...]` requires `unsafe`, non-array concrete sized types, and equal-size source and target types.

## 14. Async

Example:

```mt
async function child() -> int:
    return 41

async function parent() -> int:
    let v = await child()
    return v + 1
```

Rules:

- `async function` lifts its declared return type to `Task[T]`.
- `await` is only allowed inside async functions.
- `async main` is compiler-bootstrapped.
- `async main` pre-lift return type must be `int` or `void`.
- `aio.wait(...)` and `aio.run(...)` accept either zero-arg task roots or direct task expressions.

Supported `await` contexts include:

- plain expression positions
- call arguments (normalization hoists to `let` bindings)
- binary operations (`and`, `or`, arithmetic, comparison)
- `if` expressions
- `if` / `else if` / `else` bodies and conditions
- `while` bodies and conditions
- single-form and parallel `for` bodies and iterables
- `match` discriminants and arms
- member access (`a.b`) and indexing (`a[i]`)
- `let ... else:` initializers and else bodies
- `unsafe` blocks
- short-circuit `and` / `or`
- assignment targets
- `defer` cleanup bodies inside async functions
- format strings (`f"#{await expr}"`)

## 15. Events

Event declarations provide a built-in typed publisher/subscriber surface with fixed-capacity listener storage.

Declaration forms:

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

Built-in event operations:

- `event.subscribe(listener) -> Result[Subscription, EventError]`
- `event.subscribe_once(listener) -> Result[Subscription, EventError]`
- `event.subscribe(state: ptr[State], listener: fn(ptr[State], ...)) -> Result[Subscription, EventError]` — stateful overload (detected by passing 2 positional arguments)
- `event.subscribe_once(state: ptr[State], listener: fn(ptr[State], ...)) -> Result[Subscription, EventError]` — stateful one-shot (detected by passing 2 positional arguments)
- `event.unsubscribe(subscription) -> bool` — returns `true` if the listener was active and removed
- `event.emit()` or `event.emit(payload)` — only callable from the declaring module
- `event.wait() -> Task[Result[T, EventError]]` — async wait for the next emission; for no-payload events the result type is `Result[void, EventError]`

`EventError` is a built-in enum with a single member `full` (value `0`), returned when listener capacity is exhausted.

`Subscription` is a built-in opaque handle type returned by `subscribe` and `subscribe_once`, used to identify a listener for `unsubscribe`.

## 16. Language Limitations

Current compiler rejects:

### Function and external restrictions

- `external function` cannot be generic, async, or array-taking / array-returning
- `external function` cannot take `ref[...]` or `proc(...)` parameters
- `external function` parameters cannot use `as`, `in`, `out`, or `inout`
- `foreign function` cannot be async and cannot take `proc(...)` parameters
- a `foreign function` with `consuming` parameter(s) must return `void`
- `consuming` foreign calls must appear as top-level expression statements
- `external function` and `foreign function` cannot use a non-pointer value nullable (such as `int?`) as a parameter or return type; only pointer-like `T?` may cross an FFI boundary
- `main` cannot be generic
- `async main` pre-lift return type must be `int` or `void`
- a function's return type cannot be `ref[T]` or a non-owning struct (contains `ref` via auto-generated lifetime)
- `const function` bodies follow the same restrictions as block-bodied `const`

### Parameters and variables

- module variables must have an explicit type; initializer must be static-storage-safe
- `ref[T]` values are rejected in constants, module variables, and nested local storage such as arrays
- `proc(...)` values that capture local state are rejected in constants and module variables; capture-free procs (body only references module-level functions, constants, and types) are allowed in module variables
- `ref[T]` values are not capturable by `proc`
- stored callable values (`fn(...)`, `proc(...)`) may use `ref[...]` only in direct callable parameter positions, not in return types
- bare interface names are not runtime storage types; use `dyn[Interface]`

### Event restrictions

- `event` declarations are not allowed in external files
- event payload cannot be `ref[T]` in v1; the payload type must be storable
- event payload cannot use event storage types or unsupported proc nesting
- event storage types cannot be returned from functions or passed through non-pointer/non-ref parameters; locals cannot copy event storage
- `emit` is only callable from within the declaring module
- event methods (`subscribe`, `subscribe_once`, `unsubscribe`, `emit`, `wait`) do not support named arguments

### Pointer and unsafe requirements

- pointer indexing, raw pointer dereference, pointer arithmetic, and pointer casts require `unsafe`
- `reinterpret[T]` requires `unsafe` and non-array concrete sized types
- `ptr_of`, `const_ptr_of`, and `ref_of` require an addressable source expression
- safe array indexing requires an addressable array value; `get(arr, i)` provides recoverable bounds-checked access
- legacy call-site markers `in`, `out`, and `inout` are rejected; parameter modes are declared on `foreign function`
- `ref_of` cannot target a `ref` value directly; `ptr_of` accepts one
- pointer comparison is not treated as boolean truthiness

### Type system restrictions

- conditions must be `bool`; integers and pointers have no implicit truthy or falsy coercion
- mixed signed and unsigned integer arithmetic promotes to the narrowest signed type that holds both ranges (e.g. `ubyte + int` is `int`, `int + uint` is `long`); mixing with a 64-bit unsigned type (`ulong`, `ptr_uint`) requires an explicit cast
- integer `+`, `-`, and `*` wrap two's-complement. Unsigned arithmetic wraps modulo `2^N`; signed wrap is guaranteed by `mtc build`, `mtc run`, and `mtc test`, which compile with `-fwrapv`. Raw `mtc emit-c` output needs `-fwrapv` for the same signed guarantee.
- integer division or modulo by zero is a runtime fault; guard divisors explicitly. Floating-point division follows IEEE behavior.
- non-widening integer conversions (narrowing, signed → unsigned) require an explicit `T<-value` cast (except exact compile-time constants that fit the target); lossless widening is implicit
- enum and flags values do not implicitly coerce to their backing integer types outside external-call boundaries
- `enum` backing types must be integer primitives; `flags` members must be compile-time integer constants
- `variant` arm payloads cannot use `ref[T]` in v1
- struct field `ref[T]` auto-generates an implicit lifetime parameter; the struct becomes non-owning
- `null` must be used instead of `zero[ptr[T]]` in typed nullable pointer-like contexts
- bare interface names (`Damageable`) are not a valid field, local, parameter, or return type; use `dyn[Interface]`
- `dyn[Interface]` for a generic interface must be fully specified: `dyn[Mapper[int]]`, not `dyn[Mapper]`

### Interface restrictions

- interface method signatures cannot be `async` or generic
- interface conformance must be declared on the nominal type, not on an `extending` block
- a type implementing an interface must match method kinds, receiver editability, parameter types, return type, and asyncness exactly

### Operator and expression restrictions

- `+` concatenates `str`; `cstr` and mixed `str`/`cstr` concatenation are not supported
- `str` concatenation uses the per-thread growable scratch allocator (`std.mem.scratch`): no fixed byte cap, and results stay valid until `reset`. Mark/reset per frame in loops; use `std.string.String` for persistent or repeated building.
- `==`/`!=` on structs and variants requires all fields equality-comparable; use `equal[T]` otherwise
- range expressions are restricted to `for`-loop iterables, range index reads (`a[start..stop]`), and range-index assignment targets
- `str` is an immutable borrowed view: index and range-index results cannot be assigned through
- a free function name is only usable as a callable value where an expected `fn(...)` or `proc(...)` type supplies the coercion (annotated local, argument, return, or field initializer); an unannotated `let f = some_function` is rejected. Method names and unspecialized generic functions must be called. No-payload variant arms are values; payload arms are constructors and must be called.
- `read(...)` of a raw pointer requires `unsafe`
- `volatile_read(...)` of a raw pointer and `volatile_write(...)` require `unsafe`
- `asm(...)` requires `unsafe` and a string literal argument
- a statement cannot begin with a binary operator (including `+`, `-`, `and`, `or`, `is`, `..`); continuation requires ending the previous line with the operator or wrapping in `()` (the exception is a match-arm or-pattern continuing with `|` at the arm's indentation)

### Control flow restrictions

- `break` and `continue` must be inside loops
- `return` is not allowed inside `defer` blocks
- `match` on `enum`/`variant` must be exhaustive unless `_` is present; `match` on integer or `str` requires `_`
- `let ... else:` and `var ... else:` require `T?`, `Option[T]`, or `Result[T, E]`; the `else` block must terminate control flow
- `try` propagation is only allowed inside function and proc bodies, not in `defer` blocks
- `await` is only allowed inside async functions

### Format string restrictions

- `:.N` precision is only valid on `float` and `double` interpolations
- `:x`/`:X`, `:o`/`:O`, and `:b`/`:B` are only valid on integer primitives and integer-backed enums/flags

### External file restrictions

- external files cannot contain `attribute`, `event`, `var`, `variant`, `interface`, `extending`, `foreign function`, ordinary `function`, `async function`, or `static_assert` declarations
- `public` is rejected in external files (declarations are implicitly exported)
- `import` statements must appear before directives and declarations

### Attribute restrictions

- user-defined `attribute` declarations target `struct`, `field`, `callable`, `const`, `event`, `enum`, `flags`, `union`, or `variant`
- `@[...]` attribute applications are only accepted on the above declaration kinds
- `attribute` declarations are not allowed in external files
- only built-in `packed`, `align(...)`, and `deprecated(...)` attributes are allowed in external files, subject to each attribute's target kinds

### Concurrency restrictions

- `parallel for` only supports range iteration (`0..N`); collection iteration is not supported
- `parallel for` and bodies reject `break`, `continue`, `return`, `defer`, and nested `parallel for`
- `ref[T]` captures are rejected at thread boundaries in both `parallel for` and `parallel:` blocks
- `parallel:` blocks enforce single-writer-or-multiple-readers: a variable written in one statement cannot be accessed by another
- `parallel:` blocks accept at most 64 statements; use `std.jobs` for larger fan-out
- `atomic[T]` requires `T` to be a primitive integer type or `bool`
- `atomic[T]` methods (`store`, `add`, `sub`, `exchange`, `compare_exchange`) require an editable (mutable) receiver
- `atomic[T].compare_exchange(expected: ref[T], desired: T) -> bool` performs a sequential-consistency compare-exchange; on failure the observed value is written back through `expected`

## 17. CLI Commands

The `mtc` CLI is the primary tool for checking, building, and running Milk Tea programs.

Essential commands:

```
mtc check  [path]             # Type-check + lint; --format json for machine-readable output
mtc build  [path]             # Build only (emit C, compile, link, --no-cache to build without cache)
mtc run    [path]             # Build and execute (--no-cache to build and run without cache)
mtc watch  [path]             # Poll source/asset files and rebuild (--run, --restart, --interval MS; package root defaults to .)
mtc debug  <file.mt>          # Print debug info (tokens, AST, facts, bindings, diagnostics)
mtc inspect [path|package]    # Check and print mtc.inspect.v1 JSON declarations/attributes/docs/ranges
mtc query symbol|references NAME [path] [--format json] [--select N]  # Resolve symbols and typed references (mtc.query.v1)
mtc context NAME [path] [--depth N] [--max-bytes N] [--format json|markdown|human]  # Bounded source-linked context (mtc.context.v1)
mtc impact SYMBOL [path] | --since REV [path] [--format json]  # Predict/compare changes and affected tests (mtc.impact.v1)
mtc verify [--quick|--changed [--since REV]|--full] [path] [--format json]  # Quick checks, selective changed verification or full verification (mtc.verify.v1)
mtc repair [path] [--format json] [--select N] [--apply PLAN_ID]  # Preview/apply one compiler-verified prefer-let repair (mtc.repair.v1)
mtc emit-c <path>             # Emit generated C to stdout
mtc format <path>             # Format source to stdout (--write rewrites in place, --check verifies; --tidy is the default)
mtc lint   [path]             # Run linter (--fix to apply fixes, --select/--ignore to filter)
mtc test   <path>             # Discover and run @[test] functions (--timeout, --mem, --jobs)
mtc new    <name>             # Scaffold a package (--template app|empty|lib|cli|game2d, --list [--json])
mtc init [--template NAME]    # Initialize the current directory
mtc cache status              # Show build cache stats
mtc cache purge               # Remove the entire build cache
mtc lex    <file.mt>          # Print lexer token stream
mtc parse  <path>             # Print parsed AST
mtc lower  <path>             # Print lowered IR
```

Package management:

```
mtc deps tree [path]          # Print the dependency graph
mtc deps lock [path]          # Write/refresh package.lock
mtc deps add [path] <name>    # Add a dependency
mtc deps remove [path] <name> # Remove a dependency
mtc deps update [path]        # Update dependencies
mtc deps publish [path]       # Publish a package to the local registry
mtc deps fetch [path]         # Materialize cache-backed sources
```

Resolve a module by name, build it, and run it:

```
mtc run-module <module>       # Resolve, build, and run a module by name (e.g. std.http.server)
```

Standard library inspection:

```
mtc std list [--json]         # List hand-written std modules grouped by category
mtc std show MODULE           # Print a module's source (dotted or slashed names)
mtc std doc MODULE [SYMBOL] [--json] # Signatures + doc comments only, no bodies
mtc std search QUERY [--json] # Search names, signatures, and doc comments
```

Documentation and examples in the terminal (the retrieval surface for agents):

```
mtc docs --list [--json]      # Manual topics with stable slugs and byte sizes
mtc docs --print TOPIC        # One manual section as Markdown (slug or section number)
mtc docs --search QUERY [--json] # Topics containing a case-insensitive match
mtc docs --all                # The whole language manual as Markdown
mtc examples list [--json]    # Sections of the compilable language tour
mtc examples show SECTION     # One section by numeric id or title slug
mtc docs [--open] [--port P]  # Serve the local HTML documentation site
```

Toolchain maintenance:

```
mtc toolchain bootstrap       # Bootstrap the native toolchain
mtc toolchain doctor          # Diagnose toolchain setup
mtc toolchain tools           # List available native tools
```

Tooling and editors:

```
mtc assets [path]             # Cook a package's build.assets into an MTAP pack
mtc pack <path>               # Pack a project tree into one file for an AI review (--style xml|markdown, --ignore, --include)
mtc imported-bindings --all --check # Verify imported bindings against their headers
mtc bindgen <module> <header.h> # Generate an external binding module from a C header
mtc snapshot <path>           # Render a highlighted HTML snapshot of a source file
mtc lsp                       # Start the Language Server Protocol server
mtc dap                       # Start the Debug Adapter Protocol server
```

`mtc pack` writes a whole project tree into one document for an AI assistant or a reviewer: a file summary, the directory tree, and every text file's content verbatim, in XML (the default) or Markdown (`--style markdown`). Selection follows gitignore semantics over the built-in defaults (`.git`, `node_modules`, `build/`, `dist/`, `tmp/`, `*.log`, ...), then `.git/info/exclude`, the `.gitignore` files, `--ignore`, and `--include`; symlinks are never followed. A secret guard keeps credential files (`.env`, `*.pem`, `*.key`, `id_rsa`, ...) and private-key or token-shaped content out of the pack and names each on stderr; `--include` forces one back in.

`mtc bindgen` nullable policy:

C headers usually do not state which functions can return NULL. A nullable policy file lists those symbols so generated raw bindings expose them as `T?` and null checks work downstream. The policy feeds the same override machinery as the checked-in `std.c.*` registries and shows up in `--nullable-report`.

```sh
mtc bindgen mylib.mt mylib.h --nullable-policy nullable_policy.json --nullable-report report.json
```

```json
{
    "return_types": {
        "mylib_load": "ptr[ubyte]?",
        "mylib_get_error": "cstr?"
    },
    "parameters": {
        "mylib_read": { "out_size": "ptr[uint]?" }
    }
}
```

Types must match what bindgen would otherwise emit for the symbol (minus the `?`). Bindgen rejects policy entries for unknown symbols, so a stale policy fails loudly instead of silently drifting.

Build and run commands support `-o`/`--output`, `--profile`, `--platform`, `--cc`, `--keep-c PATH`, `--bundle`, `--archive`, `--split`, `--single-file`, `--shared-runtime`, `--jobs N`, `--verify-ir`, `--no-cache`, `--clean`, `--debug-guards`/`--no-debug-guards`, `--locked`, `--frozen`, and `-I` include paths. Native builds default to cc-style module compilation (`--split`): each owning module becomes one self-contained C translation unit containing only its closed set of referenced declarations/types, compiled to a per-TU object and linked (or archived for `--kind static`) with no shared generated header or data unit. Data attributes, globals, and library `public` constants/vars are defined once in the owning unit and declared `extern` in consumers; shared builds hide private symbols; cache keys are per-unit source so unrelated edits do not recompile dependents. Per-module `.mti` interfaces (ABI signatures, computed layouts/field offsets, constants, imports, and generic/comptime bodies) are serialized under the cache root's `interfaces/` directory as `<module>-<module-path-hash>.mti`, with compiler identity, target platform, path, source hash, and dependency digests/source hashes validated before reuse; they drive independent per-module lowering, while ordinary implementation bodies are stubbed so body-only edits keep the interface digest stable and can reuse dependent frontend analyses. A caller with direct dynamic format arguments also tracks dependency source hashes because retention can change without a signature change. On cache-enabled builds a fresh process loads unchanged dependency modules from their `.mti` interface declarations instead of parsing/checking their full source bodies, and generated module-unit C is persisted under `<cache root>/unit-sources/` so unchanged units are reused after body edits while changed modules (and their direct dependents when an interface-visible fact changes) are regenerated and validated against cached symbol sets. Object and binary cache keys include platform, sanitizer mode, and a content fingerprint of included local C headers; cached objects record a (size, mtime) stamp and fall back to their content hash when it changes. WASM builds also use module-object compilation by default (Emscripten compiles each unit to an object and links them together). `--shared-runtime` emits runtime helpers (core fatal/index/concat, string slicing, format-string, async memory, builtin, foreign-cstr, entry-argv, string equality, and parallel/task helpers) once in a shared runtime object instead of duplicating them in every unit; type-specialized helpers such as span-slice and struct/variant equality remain unit-local inline functions. `--jobs N` bounds how many objects compile at once (default: CPU count, up to 8) and `--no-cache` disables object reuse and interface-cache reads. The cache stores one compact key per unit plus one shared base blob, so a full build fits well inside the 512 MB cap and unchanged units are hard-linked into place. `--single-file` selects the monolithic translation-unit path used for the fixed-point proof and single-C debugging. Dependency-locked flows support `--locked` (use package.lock) and `--frozen` (require current package.lock).

`mtc build`, `mtc run`, `mtc lower`, and `mtc emit-c` accept `--verify-ir`, which checks the lowered IR for structural invariants before code generation. `mtc build --verify-ir` is the dev path; the `dev_build` gate also verifies the compiler IR after a rebuild.

`mtc build --explain` (and `mtc watch --explain`) prints a line-oriented per-unit build plan to stdout without changing the build: a `plan: mode=split kind=... runtime=... unit-cache=... object-cache=...` header, one `plan: unit <module> frontend=mti|source lowering=interface|full unit-c=hit|miss object=hit|miss` line per emitted module unit, an optional `plan: runtime object=hit|miss` line with `--shared-runtime`, and a `plan: totals objects=... reused=... compiled=...` line. Single-file builds print `plan: mode=single-file kind=... binary-cache=hit|miss|off` instead. Plan lines describe the final successful attempt (discarded incremental retries are not reported) and print even under `--quiet`.

### Edit, run and inspect

- From a package root, `build`, `run`, `check`, `lint`, `format --check`, `inspect`, `watch` and `assets` can omit the path. Use `mtc check .` to include compatible files beyond the entry point.
- `check`, `build` and `inspect` resolve the same package graph and platform. Override it with `--platform linux|windows|wasm|android`.
- `mtc run` sends build messages to stderr so a pipe receives application stdout. Pass program arguments after `--`.
- `mtc watch --run --restart` installs a successful rebuild atomically and restarts the child. A failed build leaves it running. Without `--restart`, the replacement waits for the running child to exit. Polling defaults to 500 ms. Raw files build to `<source-dir>/build/<stem>` and packages to `build/bin/<platform>/<profile>/<name>` unless overridden with `-o`.
- Discover templates with `mtc new --list --json`. Both `new` and `init` normalize the directory name, reject collisions and roll back files created by a failed invocation. Use nested help such as `mtc deps add --help`.
- Schema 3 of `package.lock` keeps relative local dependencies portable. Explicit absolute paths stay absolute. For schema 1 or 2, run `mtc deps lock .` and review re-resolved Git and registry pins. Neither `--locked` nor `--frozen` rewrites the lock.

`mtc query`, `mtc context`, `mtc impact`, `mtc verify` and `mtc repair` expose
reusable compiler facts without an editor or daemon: symbol resolution and
typed references, bounded source-linked context with hard `--max-bytes`
budgets, symbol/revision impact with ordered test plans and conservative full
fallback, staged quick/changed/full verification (format, check, lint, build
and file-level TAP tests), and a read-only preview plus explicit-plan safe
apply for one compiler-validated local `prefer-let` repair.  See
`docs/compiler-services.md` for all five versioned contracts, failure reason
codes, offline/read-only resolution rules, units, validation coverage and
examples.  Normal help (`mtc help verify`, `mtc help repair`), `mtc help --json`
and bash/zsh/fish completions include the new commands.

`mtc inspect [PATH|PACKAGE] --format json` prints the checked declaration surface
as a deterministic `mtc.inspect.v1` document (modules, imports, declarations,
structured types, validated typed attribute arguments, doc comments, and source
ranges) without lowering, linking, executing code, or reading `mtc parse`
output.  See `docs/compiler-inspect.md` for the versioned contract and checked
example.

Global options work with any command (before or after the subcommand, up to a `--` separator): `-h`/`--help` (also `mtc help <command>` for command-specific help), `-V`/`--version`, `-q`/`--quiet` (suppress informational output), `-v`/`--verbose` (per-file progress), and `--color auto|always|never`. `mtc help --json` (or `mtc help <command> --json`) emits the command index with summaries and usage lines; the text help stays the detailed option reference. Generate shell completions with `mtc completions bash|zsh|fish`. Timing breakdowns use `--timings` (on `format` and `lint`); `lint` reports warnings with per-file progress.

Diagnostic output uses standard compiler format (file:line:column with source context, error codes, and caret highlighting):

```
error[sema/error]: unknown type floa -- /tmp/diag_probe.mt:2:12
   |
    2 |     let x: floa = 1
      |            ^~~~
  = help: did you mean 'float'?

1 error found
```

Machine-readable diagnostics use `--format json`; the command emits one
document on stdout and keeps the same exit-code contract:

```sh
mtc check --format json src/main.mt
```

```json
{"schema":"mtc.check.v1","version":"0.46.0","ok":false,"files":1,
 "summary":{"errors":1,"warnings":0,"notes":0},
 "diagnostics":[{"path":"src/main.mt","line":2,"column":12,"length":0,
   "severity":"error","code":"sema/error","message":"unknown type floa"}]}
```

`ok` is false on errors and, with `-Werror`, on warnings. Semantic, lint, and
`--lower` diagnostics share the same fields; flag and usage errors stay on
stderr.

`mtc check` surfaces both errors and linter warnings:

| Severity | Label | Meaning |
|---|---|---|
| `error:` | red | semantic errors, linter errors |
| `warning:` | yellow | linter warnings (dead-assignment, etc.) |
| `hint:` | cyan | style suggestions (prefer-let, etc.) |

Exit code is 0 on success, 1 when errors are present (warnings/hints alone do not fail).

## 18. Minimal Example

```mt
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
