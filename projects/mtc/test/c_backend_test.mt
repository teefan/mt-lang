## In-language C-backend tests for the self-hosted mtc compiler.
## Run with: mtc test projects/mtc
##
## The C backend (src/mtc/c_backend/c_backend.mt, ~6k LOC) was previously only
## validated end-to-end by the bootstrap fixed point.  These tests assert on the
## generated C for representative constructs: structs, enums, tagged-union
## variants, function signatures, the real `main` entrypoint, match->switch
## lowering, generic monomorphization, and aggregate initializers.
##
## Each test writes a temp `main.mt`, checks it through the module loader, lowers
## to IR, generates C, and asserts on the C text.  The module name inferred for
## `main.mt` is `main`, so user symbols carry the `main_` C prefix and the C
## entrypoint is the bare `int32_t main(void)`.

import std.fs as fs
import std.path as path_ops
import std.str
import std.string as string

import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.lowering.lowering as lowering
import mtc.c_backend.c_backend as c_backend


## Remove a temp directory tree and release its owned path string.
function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.success:
            pass
        Result.failure as f:
            var e = f.error
            e.release()
    dir.release()


## Write `content` to `dir/main.mt`, creating parent directories as needed.
function write_main_file(dir: str, content: str) -> bool:
    var main_path = path_ops.join(dir, "main.mt")
    defer: main_path.release()

    match fs.create_directories(path_ops.dirname(main_path.as_str())):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            pass

    match fs.write_text(main_path.as_str(), content):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            return true


## Create a temp directory, write `source` as `main.mt`, check + lower it, and
## return the generated C.  The temp tree is removed before returning.
function compile_to_c(source: str) -> string.String:
    return compile_to_c_with_guards(source, false)


## Like `compile_to_c`, with the debug-guard flag selectable for guard tests.
function compile_to_c_with_guards(source: str, guards: bool) -> string.String:
    return compile_to_c_full(source, guards, false)


## Compile a fixture to C with debug-guard and freestanding generation modes.
function compile_to_c_full(source: str, guards: bool, freestanding: bool) -> string.String:
    var root = fs.create_temporary_directory_in_system_temp("mtc_cb_") else:
        return string.String.from_str("FAIL: temp dir")
    defer: cleanup_dir(ref_of(root))

    if not write_main_file(root.as_str(), source):
        return string.String.from_str("FAIL: write main")

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()

    # The temp root holds the fixture; "." makes the repo's std package
    # importable for tests that exercise std wrappers.
    let roots = array[str, 2](root.as_str(), ".")
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()

    let ir_program = lowering.lower(program)
    return c_backend.generate_c_with_options(ir_program, false, guards, false, freestanding)


## Write `content` to `dir/file_name`, creating parent directories as needed.
function write_source_file(dir: str, file_name: str, content: str) -> bool:
    var path = path_ops.join(dir, file_name)
    defer: path.release()

    match fs.create_directories(path_ops.dirname(path.as_str())):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            pass

    match fs.write_text(path.as_str(), content):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            return true


## Like `compile_to_c`, but also writes a sibling module `import_name.mt` that
## `main.mt` can import.  Used for user raw (`external`) modules, which cannot
## be a single-file program.
function compile_imports_to_c(main_source: str, import_name: str, import_source: str) -> string.String:
    var root = fs.create_temporary_directory_in_system_temp("mtc_cb_") else:
        return string.String.from_str("FAIL: temp dir")
    defer: cleanup_dir(ref_of(root))

    if not write_main_file(root.as_str(), main_source):
        return string.String.from_str("FAIL: write main")
    var import_file = string.String.from_str(import_name)
    defer: import_file.release()
    import_file.append(".mt")
    if not write_source_file(root.as_str(), import_file.as_str(), import_source):
        return string.String.from_str("FAIL: write import")

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()

    # The temp root holds the fixture; "." makes the repo's std package
    # importable for tests that exercise std wrappers.
    let roots = array[str, 2](root.as_str(), ".")
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()

    let ir_program = lowering.lower(program)
    return c_backend.generate_c(ir_program, false, false, false)


## Assert `text` contains `needle`; the failure message names the missing text.
function expect_contains(text: str, needle: str) -> void:
    expect(text.contains_substring(needle), needle)


## Assert `text` does not contain `needle`; the failure message names the
## unexpected text.
function expect_not_contains(text: str, needle: str) -> void:
    expect(not text.contains_substring(needle), needle)


## Compile a main/import pair to a multi-unit render and return the owned
## SplitOutput (release with `c_backend.release_split_output`).
function compile_imports_to_units(
    main_source: str,
    import_name: str,
    import_source: str,
    export_public: bool,
) -> c_backend.SplitOutput:
    var root = fs.create_temporary_directory_in_system_temp("mtc_cb_") else:
        fatal(c"split unit test: temp dir")
    defer: cleanup_dir(ref_of(root))
    if not write_main_file(root.as_str(), main_source):
        fatal(c"split unit test: write main")
    var import_file = string.String.from_str(import_name)
    defer: import_file.release()
    import_file.append(".mt")
    if not write_source_file(root.as_str(), import_file.as_str(), import_source):
        fatal(c"split unit test: write import")
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 2](root.as_str(), ".")
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    let ir_program = lowering.lower(program)
    var output = c_backend.create_split_output()
    c_backend.generate_c_split_with_options(
        ir_program, false, false, export_public, false, ref_of(output)
    )
    return output


## Compile one source file to a multi-unit render.
function compile_to_units(source: str, export_public: bool) -> c_backend.SplitOutput:
    var root = fs.create_temporary_directory_in_system_temp("mtc_cb_") else:
        fatal(c"split unit test: temp dir")
    defer: cleanup_dir(ref_of(root))
    if not write_main_file(root.as_str(), source):
        fatal(c"split unit test: write main")
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 2](root.as_str(), ".")
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    let ir_program = lowering.lower(program)
    var output = c_backend.create_split_output()
    c_backend.generate_c_split_with_options(
        ir_program, false, false, export_public, false, ref_of(output)
    )
    return output


## Source of the unit owned by `module_name`, or "" when no unit matches.
function unit_source(output: ref[c_backend.SplitOutput], module_name: str) -> str:
    var i: ptr_uint = 0
    while i < output.units.len():
        let unit_ptr = output.units.get(i) else:
            break
        if unsafe: read(unit_ptr).module_name.as_str() == module_name:
            return unsafe: read(unit_ptr).source.as_str()
        i += 1
    return ""

# =============================================================================
#  Preamble
# =============================================================================


@[test]
function test_emits_c_stdint_header() -> void:
    let source = <<-SRC
        function main() -> int:
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "#include <stdint.h>")
    expect_contains(text, "#include <stdbool.h>")


@[test]
function test_function_returning_function_pointer_uses_declarator() -> void:
    let source = <<-SRC
        function target(value: int) -> int:
            return value + 1

        function pick() -> fn(value: int) -> int:
            return target

        function main() -> int:
            let chosen = pick()
            return chosen(41)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "int32_t (*main_pick(void))(int32_t value);")
    expect_contains(text, "int32_t (*main_pick(void))(int32_t value) {")
    expect_not_contains(text, "(*)(int32_t value) main_pick")


@[test]
function test_imported_result_error_resolves_to_declaring_module() -> void:
    let main_source = <<-SRC
        import sqlite
        import std.json as json

        function main() -> int:
            match sqlite.Db.open(":memory:"):
                Result.success as payload:
                    let _ = payload.value
                    return 0
                Result.failure as failure:
                    let _ = failure.error.message
                    return 1
    SRC
    let sqlite_source = <<-SRC
        public struct Error:
            message: str

        public struct Db:
            handle: int

        extending Db:
            public static function open(path: str) -> Result[Db, Error]:
                return Result[Db, Error].failure(error = Error(message = "no"))
    SRC
    var c = compile_imports_to_c(main_source, "sqlite", sqlite_source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "std_result_Result_sqlite_Db_sqlite_Error")
    expect_not_contains(text, "std_result_Result_sqlite_Db_std_json_Error")

# =============================================================================
#  Structs
# =============================================================================


@[test]
function test_struct_typedef_and_definition() -> void:
    let source = <<-SRC
        struct Point:
            x: int
            y: int

        function main() -> int:
            let p = Point(x = 1, y = 2)
            return p.x + p.y
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "typedef struct main_Point main_Point;")
    expect_contains(text, "struct main_Point {")
    expect_contains(text, "int32_t x;")
    expect_contains(text, "int32_t y;")


@[test]
function test_struct_aggregate_initializer() -> void:
    let source = <<-SRC
        struct Point:
            x: int
            y: int

        function main() -> int:
            let p = Point(x = 1, y = 2)
            return p.x + p.y
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## Designated-initializer form for the struct literal.
    expect_contains(text, ".x = 1")
    expect_contains(text, ".y = 2")


@[test]
function test_struct_array_field_copies_use_memcpy() -> void:
    ## C cannot initialize or assign an array member from another array.  A
    ## struct literal with an array-valued field must build the struct first
    ## and then memcpy the field; an array-returning call uses its out-param.
    ## Regression case for `View(anim_from_x = m.anim_from_x)` in Silent Contact.
    let source = <<-SRC
        struct A:
            xs: array[ubyte, 4]

        struct B:
            ys: array[ubyte, 4]

        function make() -> array[ubyte, 4]:
            return array[ubyte, 4](1, 2, 3, 4)

        function copy(a: A) -> B:
            return B(ys = a.xs)

        function call_fill() -> B:
            return B(ys = make())

        function main() -> int:
            var a = A(xs = zero[array[ubyte, 4]])
            let local = B(ys = a.xs)
            let called = B(ys = make())
            let returned = copy(a)
            let from_call = call_fill()
            return int<-local.ys[0] + int<-called.ys[0] + int<-returned.ys[0] + int<-from_call.ys[0]
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    # Local statement: fill after the declaration.
    expect_contains(text, "memcpy(local.ys, a.xs, sizeof(local.ys));")
    expect_contains(text, "memcpy(called.ys, ")
    # Expression position (return): a statement expression owns the temp.
    expect_contains(text, "memcpy(__mt_agg.ys, a.xs, sizeof(__mt_agg.ys));")
    expect_contains(text, "memcpy(__mt_agg.ys, ")
    expect(not text.contains_substring(".ys = a.xs"))
    expect(not text.contains_substring(".ys = main_make"))

# =============================================================================
#  Enums
# =============================================================================


@[test]
function test_enum_typedef_and_constants() -> void:
    let source = <<-SRC
        enum Color: ubyte
            red = 0
            green = 1

        function main() -> int:
            let c = Color.green
            return int<-c
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "typedef uint8_t main_Color;")
    expect_contains(text, "main_Color_red = 0")
    expect_contains(text, "main_Color_green = 1")

# =============================================================================
#  Functions and the real main entrypoint
# =============================================================================


@[test]
function test_function_signature_and_body() -> void:
    let source = <<-SRC
        function add(a: int, b: int) -> int:
            return a + b

        function main() -> int:
            return add(2, 3)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## User functions are `static` and carry the module prefix.
    expect_contains(text, "static int32_t main_add(int32_t a, int32_t b)")
    expect_contains(text, "return a + b;")


@[test]
function test_real_main_entrypoint_wraps_user_main() -> void:
    let source = <<-SRC
        function main() -> int:
            return 7
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## A bare C `int32_t main(void)` calls the prefixed user main.
    expect_contains(text, "int32_t main(void)")
    expect_contains(text, "main_main()")


@[test]
function test_dead_function_is_not_emitted() -> void:
    let source = <<-SRC
        function unused_helper() -> int:
            return 99

        function main() -> int:
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## Reachability-based emission drops functions not reached from main.
    expect(not text.contains_substring("main_unused_helper"))

# =============================================================================
#  Match -> switch
# =============================================================================


@[test]
function test_enum_match_lowers_to_switch() -> void:
    let source = <<-SRC
        enum Color: ubyte
            red = 0
            green = 1

        function classify(c: Color) -> int:
            match c:
                Color.red:
                    return 1
                Color.green:
                    return 2

        function main() -> int:
            return classify(Color.red)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "switch (c)")
    expect_contains(text, "case main_Color_red:")
    expect_contains(text, "case main_Color_green:")


@[test]
function test_named_integer_constant_match_emits_case_literals() -> void:
    ## Module constants emit as `static const` C variables, which are not C
    ## integer constant expressions; integer match patterns must fold to
    ## literals in `case` labels.
    let source = <<-SRC
        const KIND_A: ubyte = 1
        const KIND_B: ubyte = 2

        function classify(kind: ubyte) -> int:
            match kind:
                KIND_A:
                    return 10
                KIND_B:
                    return 20
                _:
                    return 0

        function main() -> int:
            return classify(KIND_A)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "switch (kind)")
    expect_contains(text, "case 1:")
    expect_contains(text, "case 2:")
    expect(
        not text.contains_substring("case main_KIND_A:"),
        "constant pattern emitted as a C variable case label",
    )
    expect(
        not text.contains_substring("case main_KIND_B:"),
        "constant pattern emitted as a C variable case label",
    )


@[test]
function test_const_array_literal_emits_plain_initializer() -> void:
    let source = <<-SRC
        struct Cell:
            x: int
            y: int

        const CELLS: array[Cell, 2] = array[Cell, 2](Cell(x = 1, y = 2), Cell(x = 3, y = 4))

        function main() -> int:
            return CELLS[0].x
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "static const main_Cell main_CELLS[2] = {")
    expect(
        not text.contains_substring("(main_Cell[2])"),
        "const array literal emitted a compound-literal cast; Clang rejects it in a static const initializer",
    )

# =============================================================================
#  Variants -> tagged unions
# =============================================================================


@[test]
function test_variant_lowers_to_tagged_union() -> void:
    let source = <<-SRC
        variant Shape:
            circle(radius: int)
            empty

        function main() -> int:
            let s = Shape.circle(radius = 5)
            match s:
                Shape.circle as payload:
                    return payload.radius
                Shape.empty:
                    return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## A tag enum, a payload union, and a struct carrying both.
    expect_contains(text, "main_Shape_kind")
    expect_contains(text, "union main_Shape__data")
    expect_contains(text, "struct main_Shape {")

# =============================================================================
#  Generic monomorphization
# =============================================================================


@[test]
function test_generic_function_is_monomorphized() -> void:
    let source = <<-SRC
        function identity[T](x: T) -> T:
            return x

        function main() -> int:
            return identity[int](7)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    ## The `int` specialization is emitted with a type-suffixed C name
    ## (host scheme: a double underscore before the arguments).
    expect_contains(text, "main_identity__int(int32_t x)")

# =============================================================================
#  Single-line while remains a runtime loop
# =============================================================================


@[test]
function test_single_line_while_emits_runtime_loop() -> void:
    let source = <<-SRC
        function main() -> int:
            var n: int = 3
            while n > 0: n -= 1
            return n
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    if not text.contains_substring("while"):
        expect(false, "single-line while should emit a runtime loop")

# =============================================================================
#  Stateful event emit — state pointer must be passed to listener
# =============================================================================


@[test]
function test_stateful_event_listener_receives_state_pointer() -> void:
    let source = <<-SRC
        event stateful_probe[4]

        struct Counter:
            count: int

        function on_tick(state: ptr[Counter]) -> void:
            unsafe:
                state.count += 1

        function main() -> int:
            var c = Counter(count = 0)
            match stateful_probe.subscribe(ptr_of(c), on_tick):
                Result.success:
                    stateful_probe.emit()
                    return c.count
                Result.failure:
                    return -1
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    # The emit dispatch for stateful slots must include the state argument
    # (the host's snapshot-based deferred dispatch).
    expect_contains(text, "__mt_snapshots[__mt_dispatch_index].listener)(__mt_snapshots[__mt_dispatch_index].state)")

# =============================================================================
#  Opaque values are pointers; recursive arm payloads dereference
# =============================================================================


@[test]
function test_opaque_value_renders_as_pointer() -> void:
    # A re-exported opaque's C type is its backing name, forward-declared as a
    # struct, and a value of the type is a pointer to it (archived host behavior) that
    # zeroes to NULL.
    let source = <<-SRC
        opaque Handle = c"HANDLE"

        function main() -> int:
            var h: Handle = zero[Handle]
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "typedef struct HANDLE HANDLE;")
    expect_contains(text, "HANDLE* h = NULL;")


@[test]
function test_ptr_of_raw_pointer_takes_address() -> void:
    # `ptr_of(p)` on a raw-pointer variable is the address of the slot (`&p`),
    # not the pointer value itself, matching the host's lower_addr_expression.
    let source = <<-SRC
        function main() -> int:
            var p: ptr[int] = null
            let pp = ptr_of(p)
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "*pp = &p;")


@[test]
function test_recursive_variant_field_dereferences_on_read() -> void:
    # An arm payload that embeds the enclosing variant (`Expr.bin(left: Expr)`)
    # is stored as a pointer; reading the field dereferences it.
    let source = <<-SRC
        variant Expr:
            num(value: int)
            bin(left: Expr, right: Expr)

        function eval_expr(expr: Expr) -> int:
            match expr:
                Expr.num as n:
                    return n.value
                Expr.bin as b:
                    return eval_expr(b.left) + eval_expr(b.right)

        function main() -> int:
            let a = Expr.num(value = 1)
            let tree = Expr.bin(left = a, right = a)
            return eval_expr(tree)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, ".left = &a")
    expect_contains(text, "eval_expr(*b.left)")
    expect_contains(text, "eval_expr(*b.right)")

# =============================================================================
#  Generic extending blocks keep the block's type parameters
# =============================================================================


struct Box[T]:
    value: T


function peek[T](slot: ref[Box[T]]) -> T:
    return slot.value


extending Box[T]:
    public function round_trip() -> T:
        # An inferred generic call (`peek`) whose argument is a `ref_of(this)`
        # builtin: the specialization must be created from the substituted
        # receiver type.  (The equivalent regression for an extending block on
        # an *imported* generic type is `std/fsm` in `test/mt`.)
        return peek(ref_of(this))


@[test]
function test_generic_extending_block_type_parameters() -> void:
    let boxed = Box[int](value = 7)
    expect_eq(boxed.round_trip(), 7)
    let text = Box[str](value = "milk")
    expect_eq(text.round_trip(), "milk")

# =============================================================================
#  External-struct equality helpers
# =============================================================================


@[test]
function test_external_struct_equality_helper_is_synthesized() -> void:
    # A raw-module struct comparison reaches the backend as an `IR::Binary`; the
    # `mt_struct_eq_<T>` helper is synthesized from the layout the lowering
    # registered in `Program.external_structs` — the forward declaration, the
    # field guards and the (negated) call site (session 43, item 3r).
    var root = fs.create_temporary_directory_in_system_temp("mtc_cbeq_") else:
        return
    defer: cleanup_dir(ref_of(root))

    var raw_dir = path_ops.join(root.as_str(), "std/c/raw")
    defer: raw_dir.release()
    match fs.create_directories(raw_dir.as_str()):
        Result.failure as f:
            var e = f.error
            e.release()
            return
        Result.success:
            pass

    var raw_path = path_ops.join(raw_dir.as_str(), "lib.mt")
    defer: raw_path.release()
    let raw_source = <<-SRC
        external

        struct Part:
            index: int
            generation: uint

        struct Slot:
            id: int
            tag: uint
    SRC
    match fs.write_text(raw_path.as_str(), raw_source):
        Result.failure as f:
            var e = f.error
            e.release()
            return
        Result.success:
            pass

    let source = <<-SRC
        import std.c.raw.lib as raw

        struct KeywordFields:
            auto: bool
            count: int

        function keyword_field(k: KeywordFields) -> bool:
            return k.auto

        function make_keyword_fields() -> KeywordFields:
            return KeywordFields(auto = true, count = 1)

        function differs(a: raw.Part, b: raw.Part) -> bool:
            return a != b

        function same_slot(slots: array[raw.Slot, 2], index: int, value: raw.Slot) -> bool:
            var i = 0
            while i < 2:
                if slots[i] == value:
                    return true
                i += 1
            return false
    SRC
    if not write_main_file(root.as_str(), source):
        return

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 1](root.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()

    let ir_program = lowering.lower(program)
    var c = c_backend.generate_c(ir_program, false, false, false)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "static bool mt_struct_eq_Part(struct Part left, struct Part right);")
    expect_contains(text, "static bool mt_struct_eq_Part(struct Part left, struct Part right) {")
    expect_contains(text, "if (left.index != right.index) return false;")
    expect_contains(text, "if (left.generation != right.generation) return false;")
    expect_contains(text, "!mt_struct_eq_Part(a, b)")
    # A C keyword used as a struct field is escaped in the declaration, the
    # aggregate designator and the member access.
    expect_contains(text, "bool auto_;")
    expect_contains(text, ".auto_ =")
    expect_contains(text, "k.auto_")
    # A raw-module struct compared through a bounds-checked index inside a
    # nested block still synthesizes the equality helper (the statement scan
    # must descend into blocks).
    expect_contains(text, "static bool mt_struct_eq_Slot(struct Slot left, struct Slot right);")
    expect_contains(text, "mt_struct_eq_Slot((*mt_checked_index")


@[test]
function test_emits_the_str_buffer_struct_from_the_backend() -> void:
    ## The backend emits the `mt_str_buffer_<N>` typedef and struct definition
    ## from `Program.str_buffer_structs` (the merging pass), even though the IR's
    ## `:structs` section has none (session 44, item 8b).
    let source = <<-SRC
        function main() -> int:
            var buffer: str_buffer[256] = zero[str_buffer[256]]
            let text = buffer.as_str()
            return int<-text.len
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect(text.contains_substring("typedef struct mt_str_buffer_256 mt_str_buffer_256;"))
    expect(text.contains_substring("struct mt_str_buffer_256 {"))


@[test]
function test_str_buffer_field_through_ref_foreign_argument_writes_in_place() -> void:
    ## A mutable `str_buffer[N] as ptr[char]` boundary must receive the address
    ## of the original field storage, not a discarded temporary copy.
    let source = <<-SRC
        import std.c.string as cstring
        import std.libc as libc

        public foreign function fill_a[N](buffer: str_buffer[N] as ptr[char]) -> ptr[void] = cstring.mt_string_memset(buffer, 65, buffer_public.capacity() - 1)

        public foreign function fill_simple[N](buffer: str_buffer[N] as ptr[char], value: int, size: ptr_uint) -> ptr[void] = cstring.mt_string_memset

        struct State:
            buf: str_buffer[16]
            other: str_buffer[64]
            flag: bool

        function fill_inline(state: ref[State]) -> void:
            let _ = fill_a(state.buf)

        function fill_direct(state: ref[State]) -> void:
            let _ = fill_simple(state.buf, 66, 15)

        function resolve(state: ref[State]) -> void:
            let _ = libc.resolve_path("/tmp", state.other)

        function main() -> int:
            var state = zero[State]
            fill_inline(ref_of(state))
            fill_direct(ref_of(state))
            resolve(ref_of(state))
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "mt_str_buffer_prepare_write(&state->buf.data[0], 16, &state->buf.dirty)")
    expect_contains(text, "mt_str_buffer_prepare_write(&state->other.data[0], 64, &state->other.dirty)")
    expect(
        not text.contains_substring("__mt_foreign_arg_public"),
        "str_buffer field argument was copied into a temporary",
    )


@[test]
function test_str_buffer_sink_emits_the_four_argument_clear_and_format_helpers() -> void:
    ## The explicit format sink emits `mt_str_buffer_clear` with the host's four
    ## arguments and a `memset`, and a sink that only calls the format helpers
    ## directly (no `mt_format_str_make`) still pulls the helper block in
    ## (session 45 batch 10, item 3z).
    let source = <<-SRC
        function main(value: int) -> int:
            var buffer: str_buffer[32]
            buffer.assign_format(f"n=#{value}")
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect(text.contains_substring("static void mt_str_buffer_clear(char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {"))
    expect(text.contains_substring("memset(data, 0, cap + 1);"))
    expect(text.contains_substring("static uintptr_t mt_format_append_int("))
    expect(text.contains_substring("mt_str_buffer_len("))


@[test]
function test_nested_struct_types_link_through_their_parents() -> void:
    ## A nested struct's type keeps its short name but links through its
    ## parents: a field, parameter, local or `extending` target of
    ## `Rectangle.Edge` emits the declared `main_Rectangle_Edge` C name, and the
    ## aggregate ordering puts the nested struct before its parent.
    let source = <<-SRC
        struct Rectangle:
            x: float

            struct Edge:
                start: float
                end: float

            top_edge: Edge

        extending Rectangle.Edge:
            function length() -> float:
                return this.end - this.start

        function take(e: ref[Rectangle.Edge]) -> float:
            return e.start

        function main() -> int:
            var r: Rectangle
            r.top_edge.start = 1.0
            var e: Rectangle.Edge
            e.end = 2.0
            return int<-take(ref_of(e)) + int<-e.length()
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "struct main_Rectangle_Edge {")
    expect_contains(text, "main_Rectangle_Edge top_edge;")
    expect_contains(text, "main_Rectangle_Edge *e")
    expect_contains(text, "main_Rectangle_Edge_length")
    let nested_at = text.find_substring("struct main_Rectangle_Edge {").unwrap_or(text.len)
    let parent_at = text.find_substring("struct main_Rectangle {").unwrap_or(text.len)
    expect(nested_at < parent_at)


@[test]
function test_proc_array_element_uses_the_proc_struct_helper() -> void:
    ## A proc-typed array element is the synthesized closure struct, so the
    ## checked-index helper takes and returns `mt_proc_proc_int*` (not a raw
    ## function-pointer declarator) and is named after the element's C
    ## declaration, as the host names it.
    let source = <<-SRC
        type IntGenerator = proc() -> int

        function main() -> int:
            var ops: array[IntGenerator, 2]
            ops[0] = proc() -> int: 3
            let a = ops[0]
            return a()
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(
        text,
        "static inline mt_proc_proc_int *mt_checked_index_array_mt_proc_proc_int_value_2(mt_proc_proc_int *array, uintptr_t index)",
    )
    expect_contains(text, "mt_proc_proc_int a = (*mt_checked_index_array_mt_proc_proc_int_value_2(ops, 0));")


@[test]
function test_async_editable_receiver_is_a_single_pointer() -> void:
    ## An editable async method's constructor takes `T *this` — the pointer
    ## lives in the frame field and the C declarator, never doubled into
    ## `T* *this` — and `ref_of(this)` casts the pointer value.
    let source = <<-SRC
        struct Counter:
            value: int

        extending Counter:
            public async editable function bump() -> int:
                let p = ref_of(this)
                unsafe: read(p).value += 1
                return this.value

        function main() -> int:
            var c: Counter
            let task = c.bump()
            return task.take_result(task.frame)
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "main_Counter_bump(main_Counter *this)")
    expect_contains(text, "(main_Counter*) __mt_frame->param_this")
    expect(not text.contains_substring("main_Counter* *this"))


@[test]
function test_struct_event_methods_use_the_event_runtime() -> void:
    ## A struct event field's `subscribe`/`emit` lower through the per-event
    ## runtime (the hidden `__event_<name>` field and the event's own C
    ## functions), never through the generic method fallback.
    let source = <<-SRC
        struct Window:
            name: str
            public event closed[4]

        function on_close() -> void:
            pass

        function main() -> int:
            var w: Window
            let _ = w.closed.subscribe(on_close) else:
                return 1
            w.closed.emit()
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "__event_closed")
    expect_contains(text, "__subscribe(")
    expect_contains(text, "__emit(")
    expect(not text.contains_substring("main_mt_subscribe"))


@[test]
function test_array_calls_materialize_in_value_positions_only() -> void:
    ## The host's `prepare_call_expression_for_inline_lowering` hoists an
    ## array-returning *call* into a `__mt_array_call_<N>` local in a value
    ## position; a return/assignment/local whose own type is that array keeps
    ## the inline call, and an intrinsic or constructor that merely lowers to a
    ## node with an array type (`read(x)`, `array[T, N](…)`, `zero[…]`) is never
    ## hoisted.
    let source = <<-SRC
        function make() -> array[ubyte, 4]:
            return array[ubyte, 4](1, 2, 3, 4)

        struct Box:
            data: array[ubyte, 4]

        extending Box:
            function put(a: array[ubyte, 4]) -> void:
                pass

        function main() -> int:
            var b: Box
            b.put(make())
            let local: array[ubyte, 4] = make()
            var assigned: array[ubyte, 4] = zero[array[ubyte, 4]]
            assigned = make()
            return int<-local[0] + int<-assigned[0]
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    # The argument position materializes once ...
    expect_contains(text, "uint8_t __mt_array_call_1[4];")
    expect_contains(text, "main_make(&__mt_array_call_1);")
    expect_contains(text, "main_Box_put(&b, __mt_array_call_1);")
    expect(not text.contains_substring("__mt_array_call_2"))
    # ... while the array-typed local and assignment keep the direct call.
    expect_contains(text, "uint8_t local[4];")
    expect_contains(text, "main_make(&local);")
    expect_contains(text, "main_make(&(assigned));")


@[test]
function test_repeated_generation_is_identical() -> void:
    # `generate_c` releases its per-generation tables and collected sets before
    # returning, so a second call must rebuild them from scratch.  This pins
    # that rebuilding is complete: nothing the first pass populated may be
    # assumed to survive into the second (an emitted name, a collected type, a
    # backing-name map).  Memory reclamation itself is measured, not asserted —
    # see the `--keep-c` row in the self-host plan.
    let source = <<-SRC
        struct Point:
            x: int
            y: int

        function main() -> int:
            let p = Point(x = 1, y = 2)
            return p.x + p.y
    SRC
    var first = compile_to_c(source)
    defer: first.release()
    var second = compile_to_c(source)
    defer: second.release()
    expect(first.as_str().equal(second.as_str()))


@[test]
function test_format_string_size_guard_is_emitted() -> void:
    ## The dynamic format-string allocator must not let `len + 1` wrap before
    ## malloc; the guard is emitted with the helper.
    let source = <<-SRC
        function main() -> int:
            let value = 7
            let text = f"v=#{value}"
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    expect_contains(
        c.as_str(),
        "if (len > UINTPTR_MAX - 1) mt_fatal(\"format string size overflow\");",
    )

# =============================================================================
#  User raw (external) modules
# =============================================================================


@[test]
function test_user_raw_module_uses_declared_c_names() -> void:
    ## A raw module outside `std.c.*` renders its types bare and honors
    ## `= c"..."`; the historical `std.c.` name guard must not prefix them.
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            var ts: c.timespec
            let rc = c.clock_gettime(0, ptr_of(ts))
            return rc
    SRC
    let lib_source = <<-SRC
        external

        include "time.h"

        struct timespec = c"struct timespec":
            tv_sec: ptr_int
            tv_nsec: ptr_int

        opaque FILE = c"FILE"

        external function clock_gettime(clock_id: int, value: ptr[timespec]) -> int
    SRC
    var c = compile_imports_to_c(main_source, "lib", lib_source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "struct timespec ts")
    expect_contains(text, "clock_gettime(0, &ts)")
    expect(not text.contains_substring("lib_timespec"), "raw struct must not be module-qualified")
    expect(not text.contains_substring("lib_clock_gettime"), "raw function must keep its C linkage")


@[test]
function test_user_raw_module_without_c_name_keeps_bare_type() -> void:
    ## An opaque with no `= c"..."` keeps its bare name, exactly like a
    ## `std.c.*` opaque; only the module qualification is dropped.
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            var handle: c.Handle
            let value = c.handle_value(handle)
            return value
    SRC
    let lib_source = <<-SRC
        external

        opaque Handle

        external function handle_value(handle: Handle) -> int
    SRC
    var c = compile_imports_to_c(main_source, "lib", lib_source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "Handle handle")
    expect_contains(text, "handle_value(handle)")
    expect(not text.contains_substring("lib_Handle"), "raw opaque must not be module-qualified")


@[test]
function test_external_function_in_ordinary_module_resolves_return_type() -> void:
    ## `external function` is legal in an ordinary module too.  The return type
    ## is registered under the module-qualified key, so a cross-module call does
    ## not lower to `void`.
    let main_source = <<-SRC
        import lib as l

        function main() -> int:
            let n = l.strlen(c"hey")
            return int<-n
    SRC
    let lib_source = <<-SRC
        external function strlen(s: cstr) -> ptr_uint
    SRC
    var c = compile_imports_to_c(main_source, "lib", lib_source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "extern uintptr_t strlen(const char* s);")
    expect_contains(text, "uintptr_t n = strlen(\"hey\")")


@[test]
function test_let_else_pointer_method_call_resolves() -> void:
    # A guard (`let x = nullable else:`) binds the *unwrapped* pointer type.
    # Before the projection was retyped, method resolution saw the nullable
    # storage type and fell back to a module-local `main_mt_get` call.
    let source = <<-SRC
        struct Box:
            value: int

        extending Box:
            function get() -> int:
                return this.value

        function maybe(flag: bool) -> ptr[Box]?:
            var box = Box(value = 7)
            if flag:
                return ptr_of(box)
            return null

        function main() -> int:
            let box = maybe(true) else:
                return 1
            return box.get()
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    expect_contains(c.as_str(), "main_Box_get")
    expect(
        not c.as_str().contains_substring("main_mt_get"),
        "guard method call fell back to main_mt_get",
    )


@[test]
function test_raygui_list_view_ex_uses_cstr_span() -> void:
    # raygui's C signature is `char **`; a `span[str]` used to pass `mt_str*`.
    # The wrapper now takes `span[cstr]` and casts the data to `char**`.
    let source = <<-SRC
        import std.raygui as gui
        import std.raylib as rl

        function main() -> int:
            let names = array[cstr, 2](c"one", c"two")
            var scroll = 0
            var active = 0
            var focus = 0
            gui.list_view_ex(
                rl.Rectangle(x = 0.0, y = 0.0, width = 100.0, height = 100.0),
                names.as_span(),
                scroll,
                active,
                focus,
            )
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    expect_contains(c.as_str(), "GuiListViewEx")
    expect_contains(c.as_str(), "(char**)")
    expect(
        not c.as_str().contains_substring("mt_str *"),
        "list_view_ex still passes mt_str pointers",
    )


@[test]
function test_ptr_and_own_of_proc_keep_the_pointer_star() -> void:
    let source = <<-SRC
        struct Holder:
            cb: ptr[proc(x: int) -> int]
            owned: own[proc(x: int) -> int]
            maybe: own[proc(x: int) -> int]?

        function make() -> Holder:
            return zero[Holder]

        function main() -> int:
            let h = make()
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "mt_proc_proc_int_int *cb;")
    expect_contains(text, "mt_proc_proc_int_int *owned;")
    expect_contains(text, "mt_proc_proc_int_int* maybe;")
    expect(
        not text.contains_substring("mt_proc_proc_int_int cb;"),
        "ptr[proc] lost its pointer star",
    )

# =============================================================================
#  Volatile builtins and freestanding include discipline
# =============================================================================


@[test]
function test_volatile_builtins_emit_volatile_accesses() -> void:
    let source = <<-SRC
        function main() -> int:
            var x: uint = 0
            let p = ptr_of(x)
            unsafe: volatile_write(p, 7)
            let v = unsafe: volatile_read(p)
            return int<-v
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "(*(volatile uint32_t *)(p) = 7)")
    expect_contains(text, "(*(volatile uint32_t *)(p))")


@[test]
function test_release_simple_program_omits_hosted_headers() -> void:
    let source = <<-SRC
        function main() -> int:
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "#include <stdbool.h>")
    expect_contains(text, "#include <stdint.h>")
    expect(not text.contains_substring("#include <stdio.h>"), "simple program must not include stdio.h")
    expect(not text.contains_substring("#include <stdlib.h>"), "simple program must not include stdlib.h")
    expect(not text.contains_substring("#include <string.h>"), "simple program must not include string.h")


@[test]
function test_array_copy_keeps_string_header() -> void:
    let source = <<-SRC
        function main() -> int:
            var a: array[int, 2] = (1, 2)
            var b: array[int, 2] = a
            return b[0]
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "#include <string.h>")
    expect_contains(text, "memcpy(")

# =============================================================================
#  Debug null-pointer traps
# =============================================================================


@[test]
function test_debug_guards_emit_null_trap_before_pointer_member_deref() -> void:
    let source = <<-SRC
        struct Item:
            value: int

        function read_value(p: ptr[Item]) -> int:
            unsafe:
                return p.value
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    expect(debug_c.as_str().contains_substring("if (p == NULL) mt_fatal(\"null pointer dereferenced in "))
    var release_c = compile_to_c_with_guards(source, false)
    defer: release_c.release()
    expect(not release_c.as_str().contains_substring("null pointer dereferenced"))


@[test]
function test_debug_guards_emit_null_trap_before_pointer_index_deref() -> void:
    let source = <<-SRC
        function read_at(p: ptr[int], i: int) -> int:
            unsafe:
                return p[i]
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    expect(debug_c.as_str().contains_substring("if (p == NULL) mt_fatal(\"null pointer dereferenced in "))


@[test]
function test_debug_guards_emit_null_trap_before_read_deref() -> void:
    let source = <<-SRC
        function load(p: ptr[int]) -> int:
            unsafe:
                return read(p)
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    expect(debug_c.as_str().contains_substring("if (p == NULL) mt_fatal(\"null pointer dereferenced in "))


@[test]
function test_debug_guards_skip_ref_receivers() -> void:
    let source = <<-SRC
        struct Item:
            value: int

        function bump(target: ref[Item]) -> void:
            target.value = 1
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    expect(not debug_c.as_str().contains_substring("null pointer dereferenced"))


@[test]
function test_debug_guards_skip_conditional_deref_branches() -> void:
    let source = <<-SRC
        function pick(ready: bool, p: ptr[int]) -> int:
            unsafe:
                if ready and read(p) > 0:
                    return 1
            return 0
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    expect(not debug_c.as_str().contains_substring("null pointer dereferenced"))


@[test]
function test_debug_guards_guard_chained_pointer_derefs_once_per_receiver() -> void:
    let source = <<-SRC
        struct Node:
            next: ptr[Node]
            value: int

        function total(head: ptr[Node]) -> int:
            unsafe:
                return head.next.value
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    let text = debug_c.as_str()
    expect(text.contains_substring("if (head == NULL) mt_fatal("))
    expect(text.contains_substring("if (head->next == NULL) mt_fatal("))


@[test]
function test_debug_guards_skip_side_effecting_call_receivers() -> void:
    let source = <<-SRC
        struct Item:
            value: int

        var calls: int = 0
        var global_item: Item

        function get_item() -> ptr[Item]:
            calls += 1
            return ptr_of(global_item)

        function read_value() -> int:
            unsafe:
                return read(get_item()).value
    SRC
    var debug_c = compile_to_c_with_guards(source, true)
    defer: debug_c.release()
    let text = debug_c.as_str()
    expect(not text.contains_substring("if (get_item() == NULL)"))

# =============================================================================
#  Inline asm, low-level function attributes, and panic handler
# =============================================================================


@[test]
function test_inline_asm_emits_volatile_asm() -> void:
    let source = <<-SRC
        function main() -> int:
            unsafe: asm("nop")
            unsafe: asm(<<-ASM
                mov %edi, %eax
            ASM
            )
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "__asm__ volatile (\"nop\" ::: \"memory\");")
    expect_contains(text, "__asm__ volatile (\"mov %%edi, %%eax\\n\" ::: \"memory\");")


@[test]
function test_low_level_function_attributes_emit_c_prefixes() -> void:
    let source = <<-SRC
        @[naked]
        @[section(".text.stub")]
        @[align(16)]
        function stub() -> void:
            unsafe: asm("ret")

        @[section(".text.boot")]
        function boot_entry() -> void:
            unsafe: asm("nop")

        @[interrupt]
        function isr(frame: ptr[void]) -> void:
            unsafe: asm("nop")

        function main() -> int:
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(
        text,
        "__attribute__((naked, aligned(16), section(\".text.stub\"), noinline, used)) static void main_stub(void)",
    )
    expect_contains(
        text,
        "__attribute__((section(\".text.boot\"), noinline, used)) static void main_boot_entry(void)",
    )
    expect_contains(text, "__attribute__((interrupt, used)) static void main_isr(void *frame)")


@[test]
function test_panic_handler_replaces_libc_fatal_helpers() -> void:
    let source = <<-SRC
        @[panic_handler]
        function kernel_panic(message: str) -> void:
            let _ = message.len

        function main() -> int:
            var idx: ptr_uint = 3
            let arr: array[int, 2] = (1, 2)
            return arr[idx]
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "main_kernel_panic(__mt_panic);")
    expect_contains(text, "main_kernel_panic(message);")
    expect_contains(text, "__builtin_trap();")
    expect_contains(text, "#include <stddef.h>")
    expect(not text.contains_substring("#include <stdio.h>"), "panic handler must avoid stdio.h")
    expect(not text.contains_substring("#include <stdlib.h>"), "panic handler must avoid stdlib.h")
    expect(not text.contains_substring("fputs("), "panic handler must avoid libc fatal path")
    expect(not text.contains_substring("fwrite("), "panic handler must avoid libc fatal path")
    expect(not text.contains_substring("abort();"), "panic handler must avoid abort()")

# =============================================================================
#  Export/link_name attributes and freestanding C generation
# =============================================================================


@[test]
function test_export_and_link_name_attributes_emit_c_symbols() -> void:
    let source = <<-SRC
        @[export]
        function exported_helper() -> void:
            return

        @[link_name("my_entry")]
        function entry(x: int) -> int:
            return x + 1

        function main() -> int:
            exported_helper()
            return entry(0) - 1
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "__attribute__((used)) void main_exported_helper(void) {")
    expect_contains(text, "__attribute__((used)) int32_t main_entry(int32_t x) {")
    expect_contains(text, "__attribute__((used)) int32_t my_entry(int32_t x) {")
    expect_contains(text, "return main_entry(x);")


@[test]
function test_data_attributes_and_external_globals_emit_c() -> void:
    let source = <<-SRC
        @[section(".bss.stack")]
        @[align(4096)]
        @[link_name("kernel_stack")]
        var kernel_stack: array[ubyte, 16]

        @[used]
        @[section(".rodata.keep")]
        @[align(32)]
        const kept_marker: uint = 7

        @[export]
        var exported_global: ulong = 9

        @[link_name("kernel_const")]
        const exported_const: ulong = 11

        external var boot_magic: ulong
        external var mapped_symbol: uint = c"__linker_symbol"

        function main() -> int:
            boot_magic = 1
            mapped_symbol = 2
            return int<-kept_marker
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "extern uint64_t boot_magic;")
    expect_contains(text, "extern uint32_t __linker_symbol;")
    expect_contains(
        text,
        "__attribute__((section(\".rodata.keep\"), aligned(32), used)) static const uint32_t main_kept_marker = 7;",
    )
    expect_contains(
        text,
        "__attribute__((section(\".bss.stack\"), aligned(4096), used)) uint8_t main_kernel_stack[16] = { 0 };",
    )
    expect_contains(
        text,
        "extern __typeof__(main_kernel_stack) kernel_stack __attribute__((alias(\"main_kernel_stack\")));",
    )
    expect_contains(text, "__attribute__((used)) uint64_t main_exported_global = 9;")
    expect_contains(text, "__attribute__((used)) const uint64_t main_exported_const = 11;")
    expect_contains(
        text,
        "extern __typeof__(main_exported_const) kernel_const __attribute__((alias(\"main_exported_const\")));",
    )
    expect_contains(text, "boot_magic = 1;")
    expect_contains(text, "__linker_symbol = 2;")


@[test]
function test_imported_used_const_survives_constant_pruning() -> void:
    let main_source = <<-SRC
        import lib as l

        function main() -> int:
            return 0
    SRC
    let lib_source = <<-SRC
        @[used]
        const kept: uint = 7
    SRC
    var c = compile_imports_to_c(main_source, "lib", lib_source)
    defer: c.release()
    expect_contains(c.as_str(), "__attribute__((used)) static const uint32_t lib_kept = 7;")


@[test]
function test_cross_module_external_var_resolves_mapped_symbol() -> void:
    let main_source = <<-SRC
        import lib as l

        function main() -> int:
            l.boot_magic = 5
            return 0
    SRC
    let lib_source = <<-SRC
        external var boot_magic: ulong = c"real_boot_magic"
    SRC
    var c = compile_imports_to_c(main_source, "lib", lib_source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "extern uint64_t real_boot_magic;")
    expect_contains(text, "real_boot_magic = 5;")


@[test]
function test_used_function_attribute_retains_definition() -> void:
    let source = <<-SRC
        @[used]
        function helper() -> void:
            return

        function main() -> int:
            return 0
    SRC
    var c = compile_to_c(source)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "__attribute__((used)) static void main_helper(void) {")


@[test]
function test_freestanding_default_panic_traps_without_libc() -> void:
    let source = <<-SRC
        function main() -> int:
            var idx: ptr_uint = 3
            let arr: array[int, 2] = (1, 2)
            return arr[idx]
    SRC
    var c = compile_to_c_full(source, false, true)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "static _Noreturn void mt_fatal(const char* message) {")
    expect_contains(text, "__builtin_trap();")
    expect(not text.contains_substring("#include <stdio.h>"), "freestanding fatal must avoid stdio.h")
    expect(not text.contains_substring("#include <stdlib.h>"), "freestanding fatal must avoid stdlib.h")
    expect(not text.contains_substring("fputs("), "freestanding fatal must avoid libc path")
    expect(not text.contains_substring("abort();"), "freestanding fatal must avoid abort()")


@[test]
function test_freestanding_array_copy_uses_runtime_prototypes() -> void:
    let source = <<-SRC
        function main() -> int:
            var a: array[int, 2] = (1, 2)
            var b: array[int, 2] = a
            return b[0]
    SRC
    var c = compile_to_c_full(source, false, true)
    defer: c.release()
    let text = c.as_str()
    expect_contains(text, "void *memcpy(void *, const void *, size_t);")
    expect_contains(text, "memcpy(")
    expect(not text.contains_substring("#include <string.h>"), "freestanding runtime uses std.rt prototypes")


@[test]
function test_split_units_are_self_contained_module_closures() -> void:
    let main_source = <<-SRC
        import lib

        function main() -> int:
            let p = lib.Point(x = 1, y = 2)
            return lib.point_sum(p)
    SRC
    let lib_source = <<-SRC
        public struct Point:
            x: int
            y: int

        struct Secret:
            a: int
            b: int

        function hidden_value(s: Secret) -> int:
            return s.a + s.b

        public function point_sum(p: Point) -> int:
            return p.x + p.y + hidden_value(Secret(a = 0, b = 0))
    SRC
    var output = compile_imports_to_units(main_source, "lib", lib_source, false)
    defer: c_backend.release_split_output(ref_of(output))
    expect(output.units.len() == 2, "expected root + lib units")
    let root_unit = output.units.get(0) else:
        expect(false, "missing root unit")
        return
    expect(unsafe: read(root_unit).is_root, "root unit must come first")
    expect(unsafe: read(root_unit).module_name.as_str() == "main", "unit 0 must be the root module")
    let main_c = unit_source(ref_of(output), "main")
    let lib_c = unit_source(ref_of(output), "lib")
    expect(main_c.len > 0 and lib_c.len > 0, "missing module unit source")
    # Each unit is complete on its own and never includes the old shared header.
    expect_contains(main_c, "int32_t lib_point_sum(lib_Point p);")
    expect_contains(lib_c, "int32_t lib_point_sum(lib_Point p) {")
    expect_contains(main_c, "return lib_point_sum(p);")
    expect_not_contains(main_c, "return p.x + p.y")
    expect_not_contains(lib_c, "main_main")
    expect_not_contains(main_c, "#include \"mtc.h\"")
    # A private helper/type used only by lib's body does not leak into main's
    # unit, so private changes there cannot force dependent units to recompile.
    expect_not_contains(main_c, "lib_Secret")
    expect_not_contains(main_c, "lib_hidden_value")
    expect_contains(lib_c, "struct lib_Secret")
    expect_contains(lib_c, "lib_hidden_value")


@[test]
function test_split_units_assign_data_to_one_owner() -> void:
    let main_source = <<-SRC
        import lib

        function main() -> int:
            return int<-lib.answer + int<-lib.counter
    SRC
    let lib_source = <<-SRC
        @[link_name("lib_answer_symbol")]
        public const answer: uint = 42

        public var counter: uint = 1
    SRC
    var output = compile_imports_to_units(main_source, "lib", lib_source, false)
    defer: c_backend.release_split_output(ref_of(output))
    let main_c = unit_source(ref_of(output), "main")
    let lib_c = unit_source(ref_of(output), "lib")
    expect(main_c.len > 0 and lib_c.len > 0, "missing module unit source")
    expect_contains(lib_c, "const uint32_t lib_answer = 42;")
    expect_contains(lib_c, "lib_answer_symbol")
    expect_contains(lib_c, "uint32_t lib_counter = 1;")
    expect_contains(main_c, "extern const uint32_t lib_answer;")
    expect_contains(main_c, "extern uint32_t lib_counter;")
    expect_not_contains(main_c, "uint32_t lib_counter = 1;")
    expect_not_contains(main_c, "lib_answer_symbol")


@[test]
function test_split_units_retain_public_library_functions() -> void:
    let source = <<-SRC
        public function keep_api() -> int:
            return 7

        function main() -> int:
            return 0
    SRC
    var executable_output = compile_to_units(source, false)
    defer: c_backend.release_split_output(ref_of(executable_output))
    let exe_c = unit_source(ref_of(executable_output), "main")
    expect_not_contains(exe_c, "main_keep_api")
    var library_output = compile_to_units(source, true)
    defer: c_backend.release_split_output(ref_of(library_output))
    let lib_c = unit_source(ref_of(library_output), "main")
    expect_contains(lib_c, "int32_t main_keep_api(void) {")
    expect_contains(lib_c, "return 7;")


@[test]
function test_split_library_exports_public_constants_and_hides_private_symbols() -> void:
    let main_source = <<-SRC
        import lib

        function main() -> int:
            return int<-lib.api() + int<-lib.ANSWER + int<-lib.counter
    SRC
    let lib_source = <<-SRC
        public const ANSWER: uint = 42

        const SECRET: uint = 7

        public var counter: uint = 1

        var secret_counter: uint = 2

        function helper() -> uint:
            return SECRET

        public function api() -> uint:
            return helper() + ANSWER + secret_counter
    SRC
    var output = compile_imports_to_units(main_source, "lib", lib_source, true)
    defer: c_backend.release_split_output(ref_of(output))
    let main_c = unit_source(ref_of(output), "main")
    let lib_c = unit_source(ref_of(output), "lib")
    expect(main_c.len > 0 and lib_c.len > 0, "missing module unit source")
    # Public library constants get one external definition in their owner unit
    # and extern declarations in consumers; private constants stay TU-local.
    expect_contains(lib_c, "const uint32_t lib_ANSWER = 42;")
    expect_contains(lib_c, "static const uint32_t lib_SECRET = 7;")
    expect_contains(main_c, "extern const uint32_t lib_ANSWER;")
    expect_not_contains(main_c, "const uint32_t lib_ANSWER = 42;")
    # Private functions/globals are hidden in shared builds; public API and
    # explicit @[export] symbols remain visible.
    expect_contains(lib_c, "__attribute__((visibility(\"hidden\"))) uint32_t lib_helper(void) {")
    expect_contains(lib_c, "__attribute__((visibility(\"hidden\"))) uint32_t lib_helper(void);")
    expect_contains(lib_c, "int32_t lib_api(void) {")
    expect_contains(lib_c, "uint32_t lib_counter = 1;")
    expect_contains(lib_c, "__attribute__((visibility(\"hidden\"))) uint32_t lib_secret_counter = 2;")
    expect_not_contains(main_c, "lib_helper")
    expect_not_contains(main_c, "lib_secret_counter")
    expect_not_contains(main_c, "lib_SECRET")
    expect_not_contains(lib_c, "visibility(\"hidden\")) int32_t lib_api")


@[test]
function test_split_executable_does_not_mark_internal_symbols_hidden() -> void:
    let source = <<-SRC
        function helper() -> int:
            return 3

        function main() -> int:
            return helper()
    SRC
    var output = compile_to_units(source, false)
    defer: c_backend.release_split_output(ref_of(output))
    let text = unit_source(ref_of(output), "main")
    expect_contains(text, "int32_t main_helper(void) {")
    expect_not_contains(text, "visibility(\"hidden\")")


## A bare `null` initializing an `opaque?` field is the null pointer, like the
## field's own declaration.  The struct literal used to take the analyzer's
## form of the field type (`Nullable(Imported)`), which the backend cannot
## recognize as pointer-like, and emitted `(mt_opt_std_c_stdio_FILE){0}` — a
## type declared nowhere, so the generated C did not compile.
@[test]
function test_null_in_opaque_nullable_field_is_the_null_pointer() -> void:
    let source = <<-SRC
        import std.c.stdio as c
        import std.stdio as stdio

        struct Sink:
            stream: c.FILE?
            failed: bool

        struct Wrapper:
            inner: Sink

        function main() -> int:
            var sink = Sink(stream = null, failed = false)
            var wrapped = Wrapper(inner = Sink(stream = null, failed = true))
            stdio.print("ok\n")
            return 0
    SRC
    var c_text = compile_to_c(source)
    defer: c_text.release()
    let text = c_text.as_str()
    expect_contains(text, "FILE* stream;")
    expect_contains(text, ".stream = NULL")
    expect_not_contains(text, "mt_opt_std_c_stdio_FILE")
    # The nested literal is initialized the same way.
    expect_contains(text, ".inner = { .stream = NULL, .failed = true }")
