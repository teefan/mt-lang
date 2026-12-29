## C backend — transforms an `ir.Program` into C source text.  This is the
## decoupled back-end: it reads only `ir`, never the analyzer or lowering
## internals.
##
## Mirrors the Ruby CBackend (lib/milk_tea/core/c_backend.rb `generate_c` and the
## type_system / type_declaration / statements / expressions / feature_detection
## modules).
##
## Full scope: type declarations (enum, flags, struct, union, variant, opaque,
## type alias), constant and global emission, function bodies (scalars, arrays,
## spans, str/cstr, proc/fn, dyn dispatch, CPS async frames, events, atomic
## intrinsics, foreign/external calls, format strings, inline/meta constructs),
## and all control-flow forms (if/while/for/switch/match/parallel).

import std.string as string
import std.str
import std.fmt as fmt
import std.map as map_mod
import std.vec as vec
import std.mem.heap as heap

import mtc.float_text as float_text
import mtc.ir as ir
import mtc.semantic.types as types
import mtc.c_naming as naming
import mtc.c_backend.reachability as reachability
import mtc.c_backend.equality as equality
import mtc.c_backend.index_helpers as index_helpers
import mtc.c_backend.format_string as format_string
import mtc.c_backend.slice as slice_emitter
import mtc.c_backend.program as program_emitter
import mtc.c_backend.task as task_emitter
import mtc.c_backend.statement as statement
import mtc.c_backend.driver as driver
import mtc.c_backend.expression as expression
import mtc.strings

## The C emitter: an output buffer plus the program-global string-literal map
## (`str` content -> `mt_str_lit_N`) threaded through expression emission.
public struct Emitter:
    buffer: string.String
    str_lit_map: map_mod.Map[str, str]
    # Labels targeted by a `goto` in the current function; a `stmt_label` whose
    # name is absent is unused and skipped (mirrors Ruby's used_labels set).
    used_labels: map_mod.Map[str, bool]
    # Variant C struct names whose equality helpers must be emitted.
    variant_eq_set: map_mod.Map[str, bool]
    # Variant declarations keyed by C linkage name: `program.variants` plus the
    # concretely-instantiated `Option`/`Result` instances that lowering keeps
    # outside the IR's `:variants` section.  Built once per generation so a
    # lookup does not rescan the whole program (that scan is a recursive walk of
    # every expression, and it used to run on *every* `find_variant_decl_by_c_name`
    # call — the dominant cost of `emit-c` on a large program).
    variant_decl_by_name: map_mod.Map[str, ir.VariantDecl]
    # Struct C struct names whose equality helpers must be emitted.
    struct_eq_set: map_mod.Map[str, bool]
    # Field layouts of external (raw-module ABI) structs registered for equality
    # helpers, keyed by the C name `c_type` gives the type.  Filled from
    # `Program.external_structs` at registration (the host reads the fields from
    # the type object).
    external_eq_fields: map_mod.Map[str, span[ir.Field]]
    # Nullable value type C trivially emitted as mt_opt_* typedefs.
    opt_type_set: map_mod.Map[str, types.Type]
    # std.c.* backing C names for type aliases, keyed by the internal name
    # (e.g. "sockaddr_storage" → "struct sockaddr_storage").
    std_c_backing: map_mod.Map[str, str]
    # The return type of the function currently being emitted, so `return <arr>`
    # in an array-returning function can be lowered to the `__mt_out` out-param
    # convention.  `void` outside a function body.
    current_fn_return_type: types.Type
    # Array-returning calls that appear nested in argument position are hoisted
    # into temp array locals before the enclosing statement; this maps each such
    # call expression (by pointer identity) to its temp C name so
    # `render_expr` substitutes the temp instead of re-emitting the call.
    array_call_temps: map_mod.Map[ptr_uint, str]
    array_call_temp_counter: ptr_uint
    # Debug profile: emit `#line <n> "<path>"` before line-carrying statements
    # (mirrors Ruby's `emit_line_directives`).
    emit_line_directives: bool
    # Debug profile: inject a per-loop iteration counter that aborts after
    # `LOOP_GUARD_MAX_ITERATIONS` iterations (mirrors Ruby's `debug_guards`).
    debug_guards: bool
    ## True for bare-metal/freestanding builds: panic helpers never reference
    ## hosted stdio/stdlib, and `<string.h>` is replaced by explicit prototypes
    ## for the runtime symbols provided by `std.rt`.
    freestanding: bool
    loop_guard_id: ptr_uint
    # Loop statement (by pointer identity) -> its guard counter's C name.  The
    # counters are declared at *function* scope, not around the loop, because a
    # CPS-async resume jumps into the loop body with a label: a declaration
    # inside that block is skipped, leaving the counter uninitialized and the
    # guard aborting on stack garbage (see `emit_function`).
    loop_guards: map_mod.Map[ptr_uint, str]
    # The linkage name of the function currently being emitted, used in the
    # loop-guard abort message.
    current_fn_linkage: str
    # True while emitting the generated `main` entry wrapper; normal native
    # return from it releases the thread-owned scratch arenas after user
    # defers and runtime work have finished.
    current_fn_is_entry: bool
    # cc-style multi-unit emission: each render is a self-contained C
    # translation unit for one owning module.  Functions from other modules are
    # present only as external prototypes; constants/globals from other modules
    # are emitted as extern declarations (or local static constant copies).
    unit_mode: bool
    unit_owner: str
    # Library/static/shared builds retain and export `public` declarations.
    export_public: bool
    # Optional runtime-helper deduplication: module units reference the core
    # helpers (`mt_fatal`, `mt_fatal_str`, `mt_str_index`, `mt_str_concat`) as
    # external functions emitted once by a shared runtime translation unit.
    shared_runtime_helpers: bool
    # When emitting that shared runtime unit, definitions carry external
    # linkage instead of `static`.
    extern_helpers: bool
    # Emit the thread-local scratch allocator definitions in this translation
    # unit (single-file builds, split root unit, or the shared runtime).
    scratch_runtime: bool
    # Emit scratch allocator prototypes for helpers defined in another unit.
    scratch_prototypes: bool

## One module-owned translation unit in a multi-unit render.  `source` is a
## complete C translation unit; `is_root` marks the package's root module (the
## unit that receives raw-binding implementation defines during compilation).
public struct SplitUnit:
    module_name: string.String
    source: string.String
    is_root: bool
    ## Newline-delimited `sym:<linkage>` names defined by this unit (functions,
    ## globals, constants), used to validate persistent unit-source reuse.
    symbols: string.String
    ## True when this unit's function bodies reference parallel/task helpers.
    needs_parallel: bool
    ## True when this unit's function bodies reference scratch/concat/format helpers.
    needs_scratch: bool

## The multi-unit render product: one self-contained C translation unit per
## owning module, with the root module first.
public struct SplitOutput:
    units: vec.Vec[SplitUnit]
    ## Optional shared runtime source (`--shared-runtime`) compiled and linked
    ## once alongside the module units.
    runtime_source: string.String
    has_runtime: bool


public function create_split_output() -> SplitOutput:
    return SplitOutput(
        units = vec.Vec[SplitUnit].create(),
        runtime_source = string.String.create(),
        has_runtime = false,
    )


public function release_split_output(output: ref[SplitOutput]) -> void:
    var i: ptr_uint = 0
    while i < output.units.len():
        let unit_ptr = output.units.get(i) else:
            break
        unsafe:
            read(unit_ptr).module_name.release()
            read(unit_ptr).source.release()
            read(unit_ptr).symbols.release()
        i += 1
    output.units.release()
    output.runtime_source.release()


## Local variant-arm metadata for prelude type collection (mirrors lowering's
## VariantArmInfo / VariantInfo, scoped small for the backend).
struct GenericVariantArmInfo:
    name: str
    fields: span[ir.Field]


struct GenericVariantInfo:
    arms: span[GenericVariantArmInfo]

## std.c.* struct backing C names (`timespec` -> `struct timespec`), populated by
## `generate_c` from the program's type aliases so function signatures and field
## declarations use the declared C spelling (mirrors Ruby's std_c_backing).
var std_c_backing_names: ptr[map_mod.Map[str, str]]?= null


public function set_std_c_backing_names(value: ptr[map_mod.Map[str, str]]?) -> void:
    std_c_backing_names = value

## Declared opaques' C backing names (`std_sdl3_Window` -> `SDL_Window`),
## populated by `generate_c` from the program's opaque decls so `c_type` renders
## opaque values as their backing type (mirrors Ruby's `opaque_c_type_name`).
var opaque_backing_names: ptr[map_mod.Map[str, str]]?= null


public function set_opaque_backing_names(value: ptr[map_mod.Map[str, str]]?) -> void:
    opaque_backing_names = value

## Raw (`external`) modules in the program, populated by `generate_c` from
## `Program.raw_modules`.  A raw module's types are the C types named in its
## header, so they are never module-qualified.
var raw_module_names: ptr[map_mod.Map[str, bool]]?= null


public function set_raw_module_names(value: ptr[map_mod.Map[str, bool]]?) -> void:
    raw_module_names = value

## Raw modules' explicit `= c"..."` backing names, keyed by
## `naming.qualified_c_name(module, name)` (`std_c_time_timespec` ->
## `struct timespec`).  Populated by `generate_c` from
## `Program.external_type_backings`.
var external_type_backings: ptr[map_mod.Map[str, str]]?= null


public function set_external_type_backings(value: ptr[map_mod.Map[str, str]]?) -> void:
    external_type_backings = value


## The owning module for an IR declaration: its recorded source module, or the
## program root for synthetic declarations (entry wrappers, lowering-builtins).
public function ir_owner(source_module: Option[str], root: str) -> str:
    match source_module:
        Option.some as owner:
            return owner.value
        Option.none:
            return root


## historical `std.c.` prefix only when the program set is not installed, so
## direct helper use keeps its old behavior.
public function module_is_raw(module_name: str) -> bool:
    if raw_module_names != null:
        let names = unsafe: read(raw_module_names)
        let value = names.get(module_name)
        if value != null:
            return unsafe: read(value)
        return false
    return module_name.starts_with("std.c.")


## The C base name for a type declared by `module_name`.  A raw module's type
## uses its explicit `= c"..."` backing when declared, else its bare name; any
## other module keeps the module-qualified name.  `c_type` and the dependency/
## field-ordering helpers must agree on this spelling.
function base_type_c_name(module_name: str, name: str) -> str:
    if module_is_raw(module_name):
        if external_type_backings != null:
            let key = naming.qualified_c_name(module_name, name)
            let backing = unsafe: read(external_type_backings).get(key)
            if backing != null:
                return unsafe: read(backing)
        if std_c_backing_names != null:
            let backing = unsafe: read(std_c_backing_names).get(name)
            if backing != null:
                return unsafe: read(backing)
        return name
    return naming.qualified_c_name(module_name, name)

## Opt types that need synthetic StructDecl entries for topological ordering.
## `decl` is the StructDecl; `field_store` keeps the field spans alive.
public struct OptionStructEntry:
    decl: ir.StructDecl
    field_store: vec.Vec[ir.Field]


public function generate_c(
    input_program: ir.Program,
    emit_line_directives: bool,
    debug_guards: bool,
    export_public: bool,
) -> string.String:
    return generate_c_with_options(input_program, emit_line_directives, debug_guards, export_public, false)


public function generate_c_with_options(
    input_program: ir.Program,
    emit_line_directives: bool,
    debug_guards: bool,
    export_public: bool,
    freestanding: bool,
) -> string.String:
    return driver.generate_c_impl(input_program, emit_line_directives, debug_guards, export_public, freestanding)


public function generate_c_split(
    input_program: ir.Program,
    emit_line_directives: bool,
    debug_guards: bool,
    export_public: bool,
    output: ref[SplitOutput],
) -> void:
    generate_c_split_with_options(input_program, emit_line_directives, debug_guards, export_public, false, output)


public function generate_c_split_with_options(
    input_program: ir.Program,
    emit_line_directives: bool,
    debug_guards: bool,
    export_public: bool,
    freestanding: bool,
    output: ref[SplitOutput],
) -> void:
    driver.generate_c_units_impl(
        input_program,
        emit_line_directives,
        debug_guards,
        export_public,
        freestanding,
        false,
        false,
        false,
        false,
        span[string.String](),
        span[string.String](),
        output,
    )


## Multi-unit generation with optional persistent per-module unit-source reuse.
## `retain_all_functions` keeps every lowered function declaration/body in its
## owning unit (so module unit symbol sets stay stable across body edits);
## `override_modules`/`override_sources` substitute cached module C for
## unchanged modules; `force_parallel_runtime` keeps the shared runtime's
## task/parallel helper definitions when a cached unit needs them.
public function generate_c_split_cached(
    input_program: ir.Program,
    emit_line_directives: bool,
    debug_guards: bool,
    export_public: bool,
    freestanding: bool,
    shared_runtime: bool,
    retain_all_functions: bool,
    force_parallel_runtime: bool,
    force_scratch_runtime: bool,
    override_modules: span[string.String],
    override_sources: span[string.String],
    output: ref[SplitOutput],
) -> void:
    driver.generate_c_units_impl(
        input_program,
        emit_line_directives,
        debug_guards,
        export_public,
        freestanding,
        shared_runtime,
        retain_all_functions,
        force_parallel_runtime,
        force_scratch_runtime,
        override_modules,
        override_sources,
        output,
    )


## Rstrip trailing whitespace and append one newline, matching the single-file
## output shape.
public function trim_string(input: string.String) -> string.String:
    let text = input.as_str()
    var end = text.len
    while end > 0:
        let b = text.byte_at(end - 1)
        if b == 10 or b == 32 or b == 9 or b == 13:
            end -= 1
        else:
            break
    var trimmed = string.String.with_capacity(end + 1)
    trimmed.append(text.slice(0, end))
    trimmed.push_byte('\n')
    return trimmed


## Emit the feature-test macros, deduplicated include set, forward
## declarations, and fixed helper types that precede the program declarations.
public function emit_preamble(
    e: ref[Emitter],
    program: ir.Program,
    funcs: span[ir.Function],
    export_public: bool,
    use_fatal: bool,
    use_fatal_str: bool,
    use_entry_argv: bool,
    use_string_view: bool,
    use_str_equality: bool,
    slice_has_str_concat: bool,
    use_string_h: bool,
    simd_types: vec.Vec[types.Type],
) -> void:
    # Feature-test macros required by the fs/process/tls support headers and
    # the parallel/detach runtime (execvpe, posix_openpt, environ, ...).
    if includes_need_feature_macros(program) or task_emitter.uses_parallel_runtime(program):
        emit_line(e, "#ifndef _GNU_SOURCE")
        emit_line(e, "#define _GNU_SOURCE")
        emit_line(e, "#endif")
        emit_line(e, "#ifndef _POSIX_C_SOURCE")
        emit_line(e, "#define _POSIX_C_SOURCE 200809L")
        emit_line(e, "#endif")
        emit_line(e, "")

    # MinGW's <windows.h> defines GDI/User32 names (Rectangle, CloseWindow,
    # DrawText, PlaySound, ...) that collide with binding headers such as
    # raylib.h.  Support headers only need kernel32/ws2_32, so keep the
    # Windows headers lean and exclude GDI/User32 declarations.
    emit_line(e, "#if defined(_WIN32)")
    emit_line(e, "#ifndef WIN32_LEAN_AND_MEAN")
    emit_line(e, "#define WIN32_LEAN_AND_MEAN")
    emit_line(e, "#endif")
    emit_line(e, "#ifndef NOGDI")
    emit_line(e, "#define NOGDI")
    emit_line(e, "#endif")
    emit_line(e, "#ifndef NOUSER")
    emit_line(e, "#define NOUSER")
    emit_line(e, "#endif")
    emit_line(e, "#endif")
    emit_line(e, "")

    # Emit the include set deduplicated (mirrors Ruby's `headers.uniq`).
    # `<stddef.h>` (offsetof) follows `<string.h>` to match Ruby's ordering.
    if e.scratch_runtime and not e.unit_mode and not e.extern_helpers:
        emit_line(e, "#ifndef MT_SCRATCH_LINKAGE")
        emit_line(e, "#define MT_SCRATCH_LINKAGE static")
        emit_line(e, "#endif")
    let use_offsetof = functions_use_offsetof(funcs) or constants_use_offsetof(program.constants)
    var seen_headers = map_mod.Map[str, bool].create()
    var i: ptr_uint = 0
    while i < program.includes.len:
        unsafe:
            let header = read(program.includes.data + i).header
            if not seen_headers.contains(header):
                seen_headers.set(header, true)
                emit_line(e, strings.join_two("#include ", header))
                if use_offsetof and header == "<string.h>" and not seen_headers.contains("<stddef.h>"):
                    seen_headers.set("<stddef.h>", true)
                    emit_line(e, "#include <stddef.h>")
        i += 1
    if use_offsetof and not seen_headers.contains("<stddef.h>"):
        seen_headers.set("<stddef.h>", true)
        emit_line(e, "#include <stddef.h>")
    let has_panic_handler = program.panic_handler.is_some()
    let fatal_needs_libc = (use_fatal or use_fatal_str) and not has_panic_handler and not e.freestanding
    if (
        fatal_needs_libc or use_entry_argv or uses_format_helpers(program)
        or uses_foreign_cstr_helper(funcs) or uses_async_memory_helpers(program)
        or e.scratch_runtime
    ) and not seen_headers.contains("<stdlib.h>"):
        seen_headers.set("<stdlib.h>", true)
        emit_line(e, "#include <stdlib.h>")
    if (fatal_needs_libc or uses_format_helpers(program)) and not seen_headers.contains("<stdio.h>"):
        seen_headers.set("<stdio.h>", true)
        emit_line(e, "#include <stdio.h>")
    if use_string_h and e.freestanding:
        # Freestanding programs provide these C ABI symbols from `std.rt`
        # instead of including the hosted `<string.h>` header.
        emit_line(e, "void *memcpy(void *, const void *, size_t);")
        emit_line(e, "void *memmove(void *, const void *, size_t);")
        emit_line(e, "void *memset(void *, int, size_t);")
        emit_line(e, "int memcmp(const void *, const void *, size_t);")
        emit_line(e, "size_t strlen(const char *);")
    else if use_string_h and not seen_headers.contains("<string.h>"):
        seen_headers.set("<string.h>", true)
        emit_line(e, "#include <string.h>")
    if task_emitter.uses_parallel_runtime(program) and not seen_headers.contains("\"uv.h\""):
        seen_headers.set("\"uv.h\"", true)
        emit_line(e, "#include \"uv.h\"")
    emit_line(e, "")

    # Forward declarations for the program's opaques (`typedef struct SDL_Window
    # SDL_Window;`) — the host's `emit_forward_declarations` opaque half.  An
    # opaque's C type is its backing name, so a value renders `SDL_Window*`.
    emit_opaque_forward_decls(e, program)
    if use_string_view:
        emit_string_type(e)
        emit_line(e, "")

    # Native vector/matrix/quaternion typedefs are needed whenever those types
    # are used, independently of the string view — emit only what the program
    # references (the function is a no-op when none are used).
    emit_builtin_type_defs(e, program)
    if simd_types.len() > 0:
        emit_simd_typedefs(e, simd_types)
        emit_line(e, "")
    if use_fatal or use_fatal_str:
        match program.panic_handler:
            Option.some as handler:
                var hi: ptr_uint = 0
                while hi < funcs.len:
                    let hf = unsafe: read(funcs.data + hi)
                    if hf.linkage_name == handler.value:
                        let hf_attrs = find_function_attributes(program, hf.linkage_name)
                        let hf_hidden = function_visibility_hidden(
                            e.unit_mode, export_public, hf.public_export, hf_attrs
                        )
                        emit_line(
                            e,
                            strings.join_two(
                                function_signature_with_visibility(
                                    hf, export_public, e.unit_mode, hf_hidden
                                ),
                                ";",
                            ),
                        )
                        break
                    hi += 1
                emit_line(e, "")
            Option.none:
                pass
    if e.shared_runtime_helpers:
        if use_fatal:
            emit_line(e, "_Noreturn void mt_fatal(const char* message);")
        if use_fatal or use_fatal_str:
            emit_line(e, "_Noreturn void mt_fatal_str(mt_str message);")
            emit_line(e, "")
    else:
        if use_fatal:
            emit_fatal_helper(e, program.panic_handler)
            emit_line(e, "")
        if use_fatal:
            emit_fatal_str_helper(e, program.panic_handler)
            emit_line(e, "")
        else if use_fatal_str:
            emit_fatal_str_helper(e, program.panic_handler)
            emit_line(e, "")
    if use_str_equality:
        if e.shared_runtime_helpers:
            emit_line(e, "bool mt_str_equal(mt_str left, mt_str right);")
        else:
            equality.emit_str_equality_helper(e)
        emit_line(e, "")
    # Windows libc headers define stdin/stdout/stderr as macros; generated
    # struct fields (for example std.process.CaptureResult.stdout) must keep
    # those identifiers.  Runtime helpers that use the streams are emitted
    # above, before these undefs.
    emit_line(e, "#ifdef stdin")
    emit_line(e, "#undef stdin")
    emit_line(e, "#endif")
    emit_line(e, "#ifdef stdout")
    emit_line(e, "#undef stdout")
    emit_line(e, "#endif")
    emit_line(e, "#ifdef stderr")
    emit_line(e, "#undef stderr")
    emit_line(e, "#endif")
    emit_line(e, "")


public function uses_scratch_runtime(program: ir.Program) -> bool:
    var names = vec.Vec[str].create()
    defer: names.release()
    names.push("mt_str_concat")
    names.push("mt_format_str_make_scratch")
    names.push("mt_format_str_make_compiler_temp")
    names.push("mt_scratch_alloc")
    names.push("mt_scratch_mark_state_v2")
    names.push("mt_scratch_reset_v2")
    names.push("mt_scratch_release_all")
    names.push("mt_scratch_used_bytes")
    names.push("mt_scratch_reserved_bytes")
    names.push("mt_compiler_temp_alloc")
    names.push("mt_compiler_temp_mark_state")
    names.push("mt_compiler_temp_reset")
    names.push("mt_compiler_temp_release_all")
    names.push("mt_compiler_temp_used_bytes")
    names.push("mt_compiler_temp_reserved_bytes")
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            var ni: ptr_uint = 0
            while ni < names.len:
                let name_ptr = names.get(ni) else:
                    break
                if body_calls(f.body, read(name_ptr)):
                    return true
                ni += 1
        i += 1
    return uses_format_helpers(program)


public function emit_scratch_runtime_prototypes(e: ref[Emitter]) -> void:
    emit_line(e, "void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment);")
    emit_line(e, "void mt_scratch_mark_state_v2(uintptr_t* block_index, uintptr_t* offset, uintptr_t* token);")
    emit_line(e, "void mt_scratch_reset_v2(uintptr_t block_index, uintptr_t offset, uintptr_t token);")
    emit_line(e, "void mt_scratch_release_all(void);")
    emit_line(e, "uintptr_t mt_scratch_used_bytes(void);")
    emit_line(e, "uintptr_t mt_scratch_reserved_bytes(void);")
    emit_line(e, "void* mt_compiler_temp_alloc(uintptr_t size, uintptr_t alignment);")
    emit_line(e, "void mt_compiler_temp_mark_state(uintptr_t* block_index, uintptr_t* offset, uintptr_t* token);")
    emit_line(e, "void mt_compiler_temp_reset(uintptr_t block_index, uintptr_t offset, uintptr_t token);")
    emit_line(e, "void mt_compiler_temp_release_all(void);")
    emit_line(e, "uintptr_t mt_compiler_temp_used_bytes(void);")
    emit_line(e, "uintptr_t mt_compiler_temp_reserved_bytes(void);")
    emit_line(e, "")


public function emit_scratch_runtime_definitions(e: ref[Emitter]) -> void:
    let storage = if e.unit_mode or e.extern_helpers: "" else: "static "
    emit_line(e, "#if defined(_MSC_VER)")
    emit_line(e, "#define MT_SCRATCH_THREAD_LOCAL __declspec(thread)")
    emit_line(e, "#else")
    emit_line(e, "#define MT_SCRATCH_THREAD_LOCAL _Thread_local")
    emit_line(e, "#endif")
    emit_line(e, "#define MT_SCRATCH_DEFAULT_BLOCK_SIZE ((uintptr_t)64 * 1024)")
    emit_line(e, "typedef struct mt_scratch_block {")
    emit_line(e, "  void* raw;")
    emit_line(e, "  uint8_t* data;")
    emit_line(e, "  uintptr_t capacity;")
    emit_line(e, "  uintptr_t used;")
    emit_line(e, "} mt_scratch_block;")
    emit_line(e, "typedef struct mt_scratch_state {")
    emit_line(e, "  mt_scratch_block* blocks;")
    emit_line(e, "  uintptr_t block_count;")
    emit_line(e, "  uintptr_t block_capacity;")
    emit_line(e, "  uintptr_t active_block;")
    emit_line(e, "  uintptr_t active_used;")
    emit_line(e, "  uintptr_t token;")
    emit_line(e, "} mt_scratch_state;")
    emit_line(e, "static MT_SCRATCH_THREAD_LOCAL mt_scratch_state mt_scratch_tls = { NULL, 0, 0, 0, 0, 0 };")
    emit_line(
        e,
        "static MT_SCRATCH_THREAD_LOCAL mt_scratch_state mt_compiler_temp_tls = { NULL, 0, 0, 0, 0, 0 };",
    )
    emit_line(e, "static uintptr_t mt_scratch_token_counter = 0;")
    emit_line(e, "#ifdef MT_SCRATCH_TEST_TELEMETRY")
    emit_line(e, "static uintptr_t mt_scratch_test_block_allocs_count = 0;")
    emit_line(e, "#endif")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_scratch_next_token(void) {")
    emit_line(e, "  for (;;) {")
    emit_line(e, "    uintptr_t token = __atomic_fetch_add(&mt_scratch_token_counter, 1, __ATOMIC_RELAXED) + 1;")
    emit_line(e, "    if (token != 0) return token;")
    emit_line(e, "  }")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_scratch_ensure_token(mt_scratch_state* state) {")
    emit_line(e, "  if (state->token == 0) state->token = mt_scratch_next_token();")
    emit_line(e, "  return state->token;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_scratch_align_up(uintptr_t value, uintptr_t alignment) {")
    emit_line(e, "  return (value + alignment - 1) & ~(alignment - 1);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        "static mt_scratch_block* mt_scratch_new_block_for(mt_scratch_state* state, uintptr_t min_capacity, uintptr_t alignment) {",
    )
    emit_line(
        e,
        "  uintptr_t capacity = min_capacity > MT_SCRATCH_DEFAULT_BLOCK_SIZE ? min_capacity : MT_SCRATCH_DEFAULT_BLOCK_SIZE;",
    )
    emit_line(e, "  if (capacity > UINTPTR_MAX - alignment) return NULL;")
    emit_line(e, "  void* raw = malloc((size_t)(capacity + alignment));")
    emit_line(e, "  if (raw == NULL) return NULL;")
    emit_line(e, "  uintptr_t raw_addr = (uintptr_t)raw;")
    emit_line(e, "  if (raw_addr > UINTPTR_MAX - (alignment - 1)) { free(raw); return NULL; }")
    emit_line(e, "  uintptr_t base_addr = mt_scratch_align_up(raw_addr, alignment);")
    emit_line(e, "  if (state->block_count == state->block_capacity) {")
    emit_line(e, "    uintptr_t new_capacity = state->block_capacity == 0 ? 8 : state->block_capacity * 2;")
    emit_line(e, "    if (new_capacity > UINTPTR_MAX / sizeof(mt_scratch_block)) { free(raw); return NULL; }")
    emit_line(
        e,
        "    mt_scratch_block* grown = (mt_scratch_block*)realloc(state->blocks, (size_t)(new_capacity * sizeof(mt_scratch_block)));",
    )
    emit_line(e, "    if (grown == NULL) { free(raw); return NULL; }")
    emit_line(e, "    state->blocks = grown;")
    emit_line(e, "    state->block_capacity = new_capacity;")
    emit_line(e, "  }")
    emit_line(e, "  mt_scratch_block* block = &state->blocks[state->block_count];")
    emit_line(e, "  block->raw = raw;")
    emit_line(e, "  block->data = (uint8_t*)base_addr;")
    emit_line(e, "  block->capacity = capacity;")
    emit_line(e, "  block->used = 0;")
    emit_line(e, "  state->block_count += 1;")
    emit_line(e, "#ifdef MT_SCRATCH_TEST_TELEMETRY")
    emit_line(e, "  mt_scratch_test_block_allocs_count += 1;")
    emit_line(e, "#endif")
    emit_line(e, "  return block;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static void* mt_scratch_alloc_for(mt_scratch_state* state, uintptr_t size, uintptr_t alignment) {")
    emit_line(e, "  if (alignment == 0 || (alignment & (alignment - 1)) != 0) return NULL;")
    emit_line(e, "  if (alignment < sizeof(void*)) alignment = sizeof(void*);")
    emit_line(e, "  if (size == 0) size = 1;")
    emit_line(e, "  if (size > UINTPTR_MAX - alignment) return NULL;")
    emit_line(e, "  (void)mt_scratch_ensure_token(state);")
    emit_line(e, "  if (state->block_count == 0) {")
    emit_line(e, "    mt_scratch_block* block = mt_scratch_new_block_for(state, size, alignment);")
    emit_line(e, "    if (block == NULL) return NULL;")
    emit_line(e, "    state->active_block = 0;")
    emit_line(e, "    state->active_used = size;")
    emit_line(e, "    block->used = size;")
    emit_line(e, "    return (void*)block->data;")
    emit_line(e, "  }")
    emit_line(e, "  mt_scratch_block* active = &state->blocks[state->active_block];")
    emit_line(e, "  uintptr_t base = (uintptr_t)active->data;")
    emit_line(e, "  uintptr_t raw = base + state->active_used;")
    emit_line(e, "  if (raw >= base && raw <= UINTPTR_MAX - (alignment - 1)) {")
    emit_line(e, "    uintptr_t aligned = (raw + alignment - 1) & ~(alignment - 1);")
    emit_line(e, "    uintptr_t offset = aligned - base;")
    emit_line(e, "    if (offset <= active->capacity && size <= active->capacity - offset) {")
    emit_line(e, "      state->active_used = offset + size;")
    emit_line(e, "      active->used = state->active_used;")
    emit_line(e, "      return (void*)aligned;")
    emit_line(e, "    }")
    emit_line(e, "  }")
    emit_line(e, "  active->used = state->active_used;")
    emit_line(e, "  uintptr_t next = state->active_block + 1;")
    emit_line(e, "  while (next < state->block_count) {")
    emit_line(e, "    mt_scratch_block* candidate = &state->blocks[next];")
    emit_line(e, "    uintptr_t candidate_base = (uintptr_t)candidate->data;")
    emit_line(e, "    if (candidate_base <= UINTPTR_MAX - (alignment - 1)) {")
    emit_line(e, "      uintptr_t aligned = (candidate_base + alignment - 1) & ~(alignment - 1);")
    emit_line(e, "      uintptr_t offset = aligned - candidate_base;")
    emit_line(e, "      if (offset <= candidate->capacity && size <= candidate->capacity - offset) {")
    emit_line(e, "        state->active_block = next;")
    emit_line(e, "        state->active_used = offset + size;")
    emit_line(e, "        candidate->used = state->active_used;")
    emit_line(e, "        return (void*)aligned;")
    emit_line(e, "      }")
    emit_line(e, "    }")
    emit_line(e, "    candidate->used = 0;")
    emit_line(e, "    next++;")
    emit_line(e, "  }")
    emit_line(e, "  mt_scratch_block* block = mt_scratch_new_block_for(state, size, alignment);")
    emit_line(e, "  if (block == NULL) return NULL;")
    emit_line(e, "  state->active_block = state->block_count - 1;")
    emit_line(e, "  state->active_used = size;")
    emit_line(e, "  block->used = size;")
    emit_line(e, "  return (void*)block->data;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {")
    emit_line(e, "  return mt_scratch_alloc_for(&mt_scratch_tls, size, alignment);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        "static void mt_scratch_mark_state_for(mt_scratch_state* state, uintptr_t* block_index, uintptr_t* offset, uintptr_t* token) {",
    )
    emit_line(e, "  uintptr_t current_token = mt_scratch_ensure_token(state);")
    emit_line(e, "  if (state->block_count == 0) {")
    emit_line(e, "    if (block_index != NULL) *block_index = UINTPTR_MAX;")
    emit_line(e, "    if (offset != NULL) *offset = 0;")
    emit_line(e, "    if (token != NULL) *token = current_token;")
    emit_line(e, "    return;")
    emit_line(e, "  }")
    emit_line(e, "  if (block_index != NULL) *block_index = state->active_block;")
    emit_line(e, "  if (offset != NULL) *offset = state->active_used;")
    emit_line(e, "  if (token != NULL) *token = current_token;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        "static void mt_scratch_reset_for(mt_scratch_state* state, uintptr_t block_index, uintptr_t offset, uintptr_t token) {",
    )
    emit_line(e, "  if (token == 0 || state->token == 0 || token != state->token) {")
    emit_line(e, "    mt_fatal(\"scratch reset mark is stale\");")
    emit_line(e, "  }")
    emit_line(e, "  if (block_index == UINTPTR_MAX) {")
    emit_line(e, "    if (offset != 0) mt_fatal(\"scratch reset mark is out of range\");")
    emit_line(e, "    uintptr_t i = 0;")
    emit_line(e, "    while (i < state->block_count) { state->blocks[i].used = 0; i++; }")
    emit_line(e, "    state->active_block = 0;")
    emit_line(e, "    state->active_used = 0;")
    emit_line(e, "    return;")
    emit_line(e, "  }")
    emit_line(e, "  if (block_index >= state->block_count) mt_fatal(\"scratch reset mark is stale\");")
    emit_line(e, "  if (block_index > state->active_block) {")
    emit_line(e, "    mt_fatal(\"scratch reset mark would advance the cursor\");")
    emit_line(e, "  }")
    emit_line(e, "  uintptr_t limit = state->blocks[block_index].used;")
    emit_line(e, "  if (block_index == state->active_block) limit = state->active_used;")
    emit_line(e, "  if (offset > limit) {")
    emit_line(e, "    if (block_index == state->active_block) {")
    emit_line(e, "      mt_fatal(\"scratch reset mark would advance the cursor\");")
    emit_line(e, "    }")
    emit_line(e, "    mt_fatal(\"scratch reset mark is stale\");")
    emit_line(e, "  }")
    emit_line(e, "  uintptr_t i = block_index + 1;")
    emit_line(e, "  while (i < state->block_count) { state->blocks[i].used = 0; i++; }")
    emit_line(e, "  state->blocks[block_index].used = offset;")
    emit_line(e, "  state->active_block = block_index;")
    emit_line(e, "  state->active_used = offset;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        storage + "void mt_scratch_mark_state_v2(uintptr_t* block_index, uintptr_t* offset, uintptr_t* token) {",
    )
    emit_line(e, "  mt_scratch_mark_state_for(&mt_scratch_tls, block_index, offset, token);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "void mt_scratch_reset_v2(uintptr_t block_index, uintptr_t offset, uintptr_t token) {")
    emit_line(e, "  mt_scratch_reset_for(&mt_scratch_tls, block_index, offset, token);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "void* mt_compiler_temp_alloc(uintptr_t size, uintptr_t alignment) {")
    emit_line(e, "  return mt_scratch_alloc_for(&mt_compiler_temp_tls, size, alignment);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        storage + "void mt_compiler_temp_mark_state(uintptr_t* block_index, uintptr_t* offset, uintptr_t* token) {",
    )
    emit_line(e, "  mt_scratch_mark_state_for(&mt_compiler_temp_tls, block_index, offset, token);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        storage + "void mt_compiler_temp_reset(uintptr_t block_index, uintptr_t offset, uintptr_t token) {",
    )
    emit_line(e, "  mt_scratch_reset_for(&mt_compiler_temp_tls, block_index, offset, token);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_scratch_used_for(mt_scratch_state* state) {")
    emit_line(e, "  if (state->block_count == 0) return 0;")
    emit_line(e, "  uintptr_t total = state->active_used;")
    emit_line(e, "  uintptr_t i = 0;")
    emit_line(e, "  while (i < state->active_block) {")
    emit_line(e, "    total += state->blocks[i].used;")
    emit_line(e, "    i++;")
    emit_line(e, "  }")
    emit_line(e, "  return total;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "uintptr_t mt_scratch_used_bytes(void) {")
    emit_line(e, "  return mt_scratch_used_for(&mt_scratch_tls);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_scratch_reserved_for(mt_scratch_state* state) {")
    emit_line(e, "  uintptr_t total = 0;")
    emit_line(e, "  uintptr_t i = 0;")
    emit_line(e, "  while (i < state->block_count) {")
    emit_line(e, "    total += state->blocks[i].capacity;")
    emit_line(e, "    i++;")
    emit_line(e, "  }")
    emit_line(e, "  return total;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "uintptr_t mt_scratch_reserved_bytes(void) {")
    emit_line(e, "  return mt_scratch_reserved_for(&mt_scratch_tls);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "uintptr_t mt_compiler_temp_used_bytes(void) {")
    emit_line(e, "  return mt_scratch_used_for(&mt_compiler_temp_tls);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "uintptr_t mt_compiler_temp_reserved_bytes(void) {")
    emit_line(e, "  return mt_scratch_reserved_for(&mt_compiler_temp_tls);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "#ifdef MT_SCRATCH_TEST_TELEMETRY")
    emit_line(e, storage + "uintptr_t mt_scratch_test_block_allocs(void) {")
    emit_line(e, "  return mt_scratch_test_block_allocs_count;")
    emit_line(e, "}")
    emit_line(e, "#endif")
    emit_line(e, "")
    emit_line(e, "static void mt_scratch_release_for(mt_scratch_state* state) {")
    emit_line(e, "  uintptr_t i = 0;")
    emit_line(e, "  while (i < state->block_count) {")
    emit_line(e, "    free(state->blocks[i].raw);")
    emit_line(e, "    i++;")
    emit_line(e, "  }")
    emit_line(e, "  free(state->blocks);")
    emit_line(e, "  state->blocks = NULL;")
    emit_line(e, "  state->block_count = 0;")
    emit_line(e, "  state->block_capacity = 0;")
    emit_line(e, "  state->active_block = 0;")
    emit_line(e, "  state->active_used = 0;")
    emit_line(e, "  state->token = 0;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "void mt_scratch_release_all(void) {")
    emit_line(e, "  mt_scratch_release_for(&mt_scratch_tls);")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, storage + "void mt_compiler_temp_release_all(void) {")
    emit_line(e, "  mt_scratch_release_for(&mt_compiler_temp_tls);")
    emit_line(e, "}")
    emit_line(e, "")


## Emit the runtime helper set (format, parallel, async memory, builtin, and
## foreign-cstr helpers) required by the program.
public function emit_runtime_helpers(e: ref[Emitter], program: ir.Program, funcs: span[ir.Function]) -> void:
    if e.scratch_runtime:
        emit_scratch_runtime_definitions(e)
    else if e.scratch_prototypes:
        emit_scratch_runtime_prototypes(e)
    if e.shared_runtime_helpers:
        if uses_format_helpers(program):
            format_string.emit_format_string_prototypes(e)
        if uses_async_memory_helpers(program):
            emit_async_memory_prototypes(e)
        if uses_builtin_helpers(program):
            emit_builtin_helper_prototypes(e)
        if uses_foreign_cstr_helper(funcs):
            emit_line(e, "const char* mt_foreign_str_to_cstr_temp(mt_str value);")
        if uses_free_foreign_cstr_helper(funcs):
            emit_line(e, "void mt_free_foreign_cstr_temp(const char* value);")
        if uses_foreign_cstr_helper(funcs) or uses_free_foreign_cstr_helper(funcs):
            emit_line(e, "")
        if task_emitter.uses_parallel_runtime(program):
            task_emitter.emit_parallel_helpers(e)
        return
    if uses_format_helpers(program):
        emit_format_string_helpers(e)
    if task_emitter.uses_parallel_runtime(program):
        task_emitter.emit_parallel_helpers(e)
    if uses_async_memory_helpers(program):
        emit_async_memory_helpers(e)
    if uses_builtin_helpers(program):
        emit_builtin_helpers(e)
    if uses_foreign_cstr_helper(funcs):
        emit_foreign_cstr_helper(e)
        emit_line(e, "")
    if uses_free_foreign_cstr_helper(funcs):
        emit_free_foreign_cstr_helper(e)
        emit_line(e, "")


public function emit_line(e: ref[Emitter], text: str) -> void:
    emit_append(e, text)
    emit_newline(e)


## Emit one helper line.  In shared-runtime definitions (`extern_helpers`),
## helper functions lose their TU-local `static` linkage so module units can
## reference the single external definition.
public function emit_helper_line(e: ref[Emitter], text: str) -> void:
    if e.extern_helpers and text.starts_with("static "):
        emit_append(e, text.slice(7, text.len - 7))
        emit_newline(e)
        return
    emit_line(e, text)


## Append raw text to the emitter's active output buffer.
public function emit_append(e: ref[Emitter], text: str) -> void:
    e.buffer.append(text)


public function emit_newline(e: ref[Emitter]) -> void:
    emit_append(e, "\n")


## Emit `indent + text + newline` without materializing the joined line.  The
## joined form (`emit_line(e, join_two(indent, text))`) allocated one `String`
## per statement; both appends land in the output buffer either way.
public function emit_indented(e: ref[Emitter], indent: str, text: str) -> void:
    emit_append(e, indent)
    emit_append(e, text)
    emit_newline(e)


## Install the program-wide C naming tables once for a generation.  Both the
## single-file emitter and the multi-unit planner consult these maps through
## `c_type`; unsplit and unit generation must agree on every name.
public function install_naming_maps(program: ir.Program) -> void:
    let backing_map = collect_std_c_backing(program)
    let backing_map_ptr = heap.must_alloc[map_mod.Map[str, str]](1)
    read(backing_map_ptr) = backing_map
    set_std_c_backing_names(backing_map_ptr)
    let opaque_backing_map = collect_opaque_backings(program)
    let opaque_backing_map_ptr = heap.must_alloc[map_mod.Map[str, str]](1)
    read(opaque_backing_map_ptr) = opaque_backing_map
    set_opaque_backing_names(opaque_backing_map_ptr)
    let raw_module_map = collect_raw_modules(program)
    let raw_module_map_ptr = heap.must_alloc[map_mod.Map[str, bool]](1)
    read(raw_module_map_ptr) = raw_module_map
    set_raw_module_names(raw_module_map_ptr)
    let external_backing_map = collect_external_type_backings(program)
    let external_backing_map_ptr = heap.must_alloc[map_mod.Map[str, str]](1)
    read(external_backing_map_ptr) = external_backing_map
    set_external_type_backings(external_backing_map_ptr)


## Release the generation-wide naming tables installed by
## `install_naming_maps`.
public function release_naming_maps() -> void:
    let std_c_map = std_c_backing_names
    if std_c_map != null:
        var owned = unsafe: read(std_c_map)
        owned.release()
        heap.release(std_c_map)
        std_c_backing_names = null
    let opaque_map = opaque_backing_names
    if opaque_map != null:
        var owned = unsafe: read(opaque_map)
        owned.release()
        heap.release(opaque_map)
        opaque_backing_names = null
    let raw_map = raw_module_names
    if raw_map != null:
        var owned = unsafe: read(raw_map)
        owned.release()
        heap.release(raw_map)
        raw_module_names = null
    let external_map = external_type_backings
    if external_map != null:
        var owned = unsafe: read(external_map)
        owned.release()
        heap.release(external_map)
        external_type_backings = null


## Free the per-emitter lookup tables.  Program-wide naming maps are owned by
## the generation (`install_naming_maps`/`release_naming_maps`).
## Their keys and values borrow IR and analysis text (the `str` entries are views,
## not owners), so only the table storage itself is freed here.
public function release_emitter_tables(e: ref[Emitter]) -> void:
    e.str_lit_map.release()
    e.used_labels.release()
    e.variant_eq_set.release()
    e.variant_decl_by_name.release()
    e.struct_eq_set.release()
    e.external_eq_fields.release()
    e.opt_type_set.release()
    e.std_c_backing.release()
    e.array_call_temps.release()
    e.loop_guards.release()


## Free an option-struct list: each entry owns the `field_store` vector its
## `StructDecl.field` span points into.
public function release_opt_struct_entries(entries: ref[vec.Vec[OptionStructEntry]]) -> void:
    var i: ptr_uint = 0
    while i < entries.len():
        let entry = entries.get(i) else:
            break
        unsafe:
            read(entry).field_store.release()
        i += 1
    entries.release()

## An indentation view — `level * 2` spaces cut from a static run.  `indent_c`
## used to build a `String` and return `as_str()`, i.e. one heap allocation per
## indented line (~30k on `main.mt`); the emitted text is identical.  A level
## wider than the static run falls back to building the text, so deep nesting
## keeps its exact indentation.
const INDENT_SPACES: str = "                                                                "


public function indent_c(level: ptr_uint) -> str:
    let width = level * 2
    if width <= INDENT_SPACES.len:
        return INDENT_SPACES.slice(0, width)
    var buf = string.String.with_capacity(width)
    var i: ptr_uint = 0
    while i < width:
        buf.push_byte(32)
        i += 1
    return buf.as_str()


public function long_to_str(value: long) -> str:
    var buf = string.String.create()
    fmt.append_long(ref_of(buf), value)
    return buf.as_str()


public function float_literal_needs_decimal(s: str) -> bool:
    var i: ptr_uint = 0
    while i < s.len:
        let c = s.byte_at(i)
        if c == '.' or c == 'e' or c == 'E' or c == 'n' or c == 'N' or c == 'i' or c == 'I':
            return false
        i += 1
    return true


public function ptr_uint_to_str(value: ptr_uint) -> str:
    var buf = string.String.create()
    fmt.append_ptr_uint(ref_of(buf), value)
    return buf.as_str()

# =============================================================================
#  String runtime (mirrors c_backend/type_declaration.rb + runtime_helpers.rb)
# =============================================================================

function emit_string_type(e: ref[Emitter]) -> void:
    emit_line(e, "typedef struct mt_str {")
    emit_line(e, "  char* data;")
    emit_line(e, "  uintptr_t len;")
    emit_line(e, "} mt_str;")


function helper_storage(e: ref[Emitter]) -> str:
    if e.extern_helpers:
        return ""
    return "static "


public function emit_str_concat_helper(e: ref[Emitter]) -> void:
    emit_line(e, strings.join_two(helper_storage(ref_of(e)), "mt_str mt_str_concat(mt_str a, mt_str b) {"))
    emit_line(e, "  if (a.len > UINTPTR_MAX - b.len) mt_fatal(\"str concatenation size overflow\");")
    emit_line(e, "  uintptr_t total = a.len + b.len;")
    emit_line(e, "  if (total == UINTPTR_MAX) mt_fatal(\"str concatenation size overflow\");")
    emit_line(e, "  char* buf = (char*)mt_scratch_alloc(total + 1, 1);")
    emit_line(e, "  if (buf == NULL) mt_fatal(\"str concatenation out of memory\");")
    emit_line(e, "  if (a.len > 0) memcpy(buf, a.data, a.len);")
    emit_line(e, "  if (b.len > 0) memcpy(buf + a.len, b.data, b.len);")
    emit_line(e, "  buf[total] = '\\0';")
    emit_line(e, "  return (mt_str){ .data = buf, .len = total };")
    emit_line(e, "}")
    emit_line(e, "")


public function emit_str_index_helper(e: ref[Emitter]) -> void:
    emit_line(e, strings.join_two(helper_storage(ref_of(e)), "uint8_t mt_str_index(mt_str text, uintptr_t index) {"))
    emit_line(e, "  if (index >= text.len) mt_fatal(\"str index out of bounds\");")
    emit_line(e, "  return (uint8_t)text.data[index];")
    emit_line(e, "}")
    emit_line(e, "")


function emit_fatal_helper(e: ref[Emitter], panic_handler: Option[str]) -> void:
    let storage = helper_storage(ref_of(e))
    match panic_handler:
        Option.some as handler:
            emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal(const char* message) {"))
            emit_line(e, "  mt_str __mt_panic = { .data = (char*)message, .len = 0 };")
            emit_line(e, "  while (message[__mt_panic.len] != 0) __mt_panic.len++;")
            emit_line(e, strings.join_three("  ", handler.value, "(__mt_panic);"))
            emit_line(e, "  __builtin_trap();")
            emit_line(e, "}")
        Option.none:
            if e.freestanding:
                emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal(const char* message) {"))
                emit_line(e, "  (void)message;")
                emit_line(e, "  __builtin_trap();")
                emit_line(e, "}")
            else:
                emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal(const char* message) {"))
                emit_line(e, "  fputs(message, stderr);")
                emit_line(e, "  fputc('\\n', stderr);")
                emit_line(e, "  abort();")
                emit_line(e, "}")


## The `str`-argument fatal helper: writes the byte view then aborts.  Mirrors
## Ruby's `mt_fatal_str` runtime helper; used for `fatal(str)` calls.
function emit_fatal_str_helper(e: ref[Emitter], panic_handler: Option[str]) -> void:
    let storage = helper_storage(ref_of(e))
    match panic_handler:
        Option.some as handler:
            emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal_str(mt_str message) {"))
            emit_line(e, strings.join_three("  ", handler.value, "(message);"))
            emit_line(e, "  __builtin_trap();")
            emit_line(e, "}")
        Option.none:
            if e.freestanding:
                emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal_str(mt_str message) {"))
                emit_line(e, "  (void)message;")
                emit_line(e, "  __builtin_trap();")
                emit_line(e, "}")
            else:
                emit_line(e, strings.join_two(storage, "_Noreturn void mt_fatal_str(mt_str message) {"))
                emit_line(e, "  fwrite(message.data, 1, message.len, stderr);")
                emit_line(e, "  fputc('\\n', stderr);")
                emit_line(e, "  abort();")
                emit_line(e, "}")


## Emit the once-linked core runtime helpers for `--shared-runtime`.
## The caller constructs a standalone emitter (no user declarations); this
## writes the minimal headers, `mt_str`, the optional panic-handler prototype,
## and external definitions for `mt_fatal`, `mt_fatal_str`, `mt_str_index`,
## and `mt_str_concat`.
public function emit_shared_runtime_definitions(
    e: ref[Emitter],
    program: ir.Program,
    force_parallel_runtime: bool,
) -> void:
    emit_line(e, "#include <stdint.h>")
    emit_line(e, "#include <stddef.h>")
    emit_line(e, "#include <stdbool.h>")
    emit_line(e, "#include <string.h>")
    emit_line(e, "#include <stdio.h>")
    emit_line(e, "#include <stdlib.h>")
    let uses_parallel = task_emitter.uses_parallel_runtime(program) or force_parallel_runtime
    if uses_parallel:
        emit_line(e, "#include \"uv.h\"")
    emit_line(e, "")
    emit_line(e, "typedef struct mt_str {")
    emit_line(e, "  char* data;")
    emit_line(e, "  uintptr_t len;")
    emit_line(e, "} mt_str;")
    emit_line(e, "typedef struct mt_span_str {")
    emit_line(e, "  mt_str* data;")
    emit_line(e, "  uintptr_t len;")
    emit_line(e, "} mt_span_str;")
    emit_line(e, "")
    match program.panic_handler:
        Option.some as handler:
            var pi: ptr_uint = 0
            while pi < program.functions.len:
                let hf = unsafe: read(program.functions.data + pi)
                if hf.linkage_name == handler.value:
                    emit_line(
                        e,
                        strings.join_two(
                            function_signature_with_visibility(hf, false, true, false), ";"
                        ),
                    )
                    break
                pi += 1
            emit_line(e, "")
        Option.none:
            pass
    e.extern_helpers = true
    emit_fatal_helper(e, program.panic_handler)
    emit_line(e, "")
    emit_fatal_str_helper(e, program.panic_handler)
    emit_line(e, "")
    emit_scratch_runtime_definitions(e)
    emit_str_index_helper(e)
    emit_line(e, "")
    emit_str_concat_helper(e)
    emit_line(e, "")
    # Shared non-type-specific helper families are emitted once for every
    # module unit.  They only depend on libc, mt_str, and mt_fatal, so a unit
    # that uses them links against this object regardless of its concrete
    # program types.
    slice_emitter.emit_str_slice_helper(e)
    format_string.emit_format_string_core(e)
    format_string.emit_format_string_length_helpers(e)
    format_string.emit_format_string_append_helpers(e)
    emit_line(e, "")
    equality.emit_str_equality_helper(e)
    emit_line(e, "")
    emit_async_memory_helpers(e)
    emit_builtin_helpers(e)
    emit_foreign_cstr_helper(e)
    emit_line(e, "")
    emit_free_foreign_cstr_helper(e)
    emit_line(e, "")
    emit_entry_argv_helpers(e)
    emit_line(e, "")
    if uses_parallel:
        task_emitter.emit_parallel_helpers(e)
    e.extern_helpers = false


public function str_literal_name(index: ptr_uint) -> str:
    return strings.join_two("mt_str_lit_", ptr_uint_to_str(index))


public function render_str_literal_constant(value: str, index: ptr_uint) -> str:
    return strings.join_six(
        "static const mt_str ",
        str_literal_name(index),
        " = { .data = ",
        c_string_literal(value),
        strings.join_three(", .len = ", ptr_uint_to_str(value.len), " };"),
        "",
    )


## A C double-quoted string literal for `value`, escaping the C-significant
## bytes.  UTF-8 text bytes (>= 0x80) pass through unescaped, matching Ruby's
## String#inspect for ordinary text.
public function c_string_literal(value: str) -> str:
    return c_string_literal_impl(value, false)


## C double-quoted string literal for an inline-asm template.  Milk Tea's
## `asm("...")` syntax has no operand constraints, so `%` is always a literal
## register prefix (for example `%eax`); extended C asm requires it to be
## doubled to `%%`.  Backslash/quote/newline escaping matches ordinary C
## strings.
public function c_inline_asm_literal(value: str) -> str:
    return c_string_literal_impl(value, true)


function c_string_literal_impl(value: str, escape_percent: bool) -> str:
    var buf = string.String.create()
    buf.append("\"")
    var i: ptr_uint = 0
    while i < value.len:
        let b = value.byte_at(i)
        if b == 34:
            buf.append("\\\"")
        else if b == 92:
            buf.append("\\\\")
        else if b == 10:
            buf.append("\\n")
        else if b == 13:
            buf.append("\\r")
        else if b == 9:
            buf.append("\\t")
        else if b == 0:
            buf.append("\\0")
        else if escape_percent and b == 37:
            buf.append("%%")
        else:
            buf.push_byte(b)
        i += 1
    buf.append("\"")
    return buf.as_str()

# =============================================================================
#  Feature detection (mirrors c_backend/feature_detection.rb)
# =============================================================================

## True when any struct, union, or variant declaration has a `str`-typed field,
## so the `mt_str` view type must be emitted even if no function signature or
## literal references `str` directly.
public function aggregates_use_str(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.structs.len:
        unsafe:
            if fields_have_str(read(program.structs.data + i).fields):
                return true
        i += 1
    i = 0
    while i < program.unions.len:
        unsafe:
            if fields_have_str(read(program.unions.data + i).fields):
                return true
        i += 1
    i = 0
    while i < program.variants.len:
        unsafe:
            let vd = read(program.variants.data + i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                if fields_have_str(read(vd.arms.data + ai).fields):
                    return true
                ai += 1
        i += 1
    return false


## True when any generated (synthetic) generic variant has a `str`-typed arm
## field.  These variants are emitted by `collect_generic_variants` and are not
## present in the program's static variant declarations.
public function gen_variants_have_str(variants: ref[vec.Vec[ir.VariantDecl]]) -> bool:
    var i: ptr_uint = 0
    while i < variants.len():
        let v_ptr = variants.get(i) else:
            break
        unsafe:
            let vd = read(v_ptr)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                if fields_have_str(read(vd.arms.data + ai).fields):
                    return true
                ai += 1
        i += 1
    return false


function fields_have_str(fields: span[ir.Field]) -> bool:
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            if is_str_type(read(fields.data + i).ty):
                return true
        i += 1
    return false

# =============================================================================
#  Generic variant collection (mirrors c_backend/type_collectors.rb)
# =============================================================================

## Collect every unique concrete generic variant type referenced in the lowered
## program so the backend can emit their payload structs, kind enums, data unions,
## and outer tagged structs.  Prelude types (Option/Result) are synthetic and not
## present as AST decls, so this is the only way they reach the backend.
public function collect_generic_variants(program: ir.Program) -> vec.Vec[ir.VariantDecl]:
    var seen = map_mod.Map[str, bool].create()
    var result = vec.Vec[ir.VariantDecl].create()
    # Seed seen with variants already in program.variants (from lowering).
    var si: ptr_uint = 0
    while si < program.variants.len:
        unsafe:
            seen.set(read(program.variants.data + si).linkage_name, true)
        si += 1
    # Concrete Option/Result instances resolved during lowering (kept outside
    # the IR's `:variants` section).
    si = 0
    while si < program.monomorphized_variants.len:
        unsafe:
            let mv = read(program.monomorphized_variants.data + si)
            if not seen.contains(mv.linkage_name):
                seen.set(mv.linkage_name, true)
                result.push(mv)
        si += 1
    # Concrete instances can be referenced from declarations as well as
    # function bodies (struct fields, globals, constants, unions, variant arms,
    # static assertions), so scan every section (host `collect_generic_variant_types`).
    var di: ptr_uint = 0
    while di < program.structs.len:
        let fields = unsafe: read(program.structs.data + di).fields
        var fi: ptr_uint = 0
        while fi < fields.len:
            collect_gv_from_type(unsafe: read(fields.data + fi).ty, ref_of(seen), ref_of(result))
            fi += 1
        di += 1
    di = 0
    while di < program.unions.len:
        let ufields = unsafe: read(program.unions.data + di).fields
        var ufi: ptr_uint = 0
        while ufi < ufields.len:
            collect_gv_from_type(unsafe: read(ufields.data + ufi).ty, ref_of(seen), ref_of(result))
            ufi += 1
        di += 1
    di = 0
    while di < program.variants.len:
        let arms = unsafe: read(program.variants.data + di).arms
        var ai: ptr_uint = 0
        while ai < arms.len:
            let afields = unsafe: read(arms.data + ai).fields
            var afi: ptr_uint = 0
            while afi < afields.len:
                collect_gv_from_type(unsafe: read(afields.data + afi).ty, ref_of(seen), ref_of(result))
                afi += 1
            ai += 1
        di += 1
    di = 0
    while di < program.globals.len:
        let g = unsafe: read(program.globals.data + di)
        collect_gv_from_type(g.ty, ref_of(seen), ref_of(result))
        collect_gv_from_expr(g.value, ref_of(seen), ref_of(result))
        di += 1
    di = 0
    while di < program.constants.len:
        let c = unsafe: read(program.constants.data + di)
        collect_gv_from_type(c.ty, ref_of(seen), ref_of(result))
        collect_gv_from_expr(c.value, ref_of(seen), ref_of(result))
        di += 1
    di = 0
    while di < program.static_asserts.len:
        let sa = unsafe: read(program.static_asserts.data + di)
        collect_gv_from_expr(sa.condition, ref_of(seen), ref_of(result))
        collect_gv_from_expr(sa.message, ref_of(seen), ref_of(result))
        di += 1
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            collect_gv_from_func(read(program.functions.data + i), ref_of(seen), ref_of(result))
        i += 1
    return result


function collect_gv_from_func(
    func: ir.Function,
    seen: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[ir.VariantDecl]],
) -> void:
    collect_gv_from_type(func.return_type, seen, result)
    var pi: ptr_uint = 0
    while pi < func.params.len:
        unsafe:
            collect_gv_from_type(read(func.params.data + pi).ty, seen, result)
        pi += 1
    collect_gv_from_stmts(func.body, seen, result)


function collect_gv_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[ir.VariantDecl]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            match read(body.data + i):
                ir.Stmt.stmt_local as loc:
                    collect_gv_from_type(loc.ty, seen, result)
                    collect_gv_from_expr(loc.value, seen, result)
                ir.Stmt.stmt_assignment as asg:
                    collect_gv_from_expr(asg.target, seen, result)
                    collect_gv_from_expr(asg.value, seen, result)
                ir.Stmt.stmt_return as ret:
                    let rv = ret.value
                    if rv != null:
                        collect_gv_from_expr(rv, seen, result)
                ir.Stmt.stmt_expression as ex:
                    collect_gv_from_expr(ex.expression, seen, result)
                ir.Stmt.stmt_block as blk:
                    collect_gv_from_stmts(blk.body, seen, result)
                ir.Stmt.stmt_if as iff:
                    collect_gv_from_expr(iff.condition, seen, result)
                    collect_gv_from_stmts(iff.then_body, seen, result)
                    collect_gv_from_stmts(else_stmts_or_empty(iff.else_body), seen, result)
                ir.Stmt.stmt_while as w:
                    collect_gv_from_expr(w.condition, seen, result)
                    collect_gv_from_stmts(w.body, seen, result)
                ir.Stmt.stmt_for as fr:
                    collect_gv_from_expr(fr.condition, seen, result)
                    collect_gv_from_stmts(fr.body, seen, result)
                ir.Stmt.stmt_switch as sw:
                    collect_gv_from_expr(sw.expression, seen, result)
                    var ci: ptr_uint = 0
                    while ci < sw.cases.len:
                        collect_gv_from_stmts(read(sw.cases.data + ci).body, seen, result)
                        ci += 1
                _:
                    pass
        i += 1


## Collect generic-variant instances referenced by an expression: the
## expression's own result type plus every sub-expression.  Without this,
## Option/Result instances that appear only in values (returns, call arguments,
## variant/aggregate literal fields) are never declared.
function collect_gv_from_expr(
    ep: ptr[ir.Expr],
    seen: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[ir.VariantDecl]],
) -> void:
    collect_gv_from_type(expr_result_type(ep), seen, result)
    unsafe:
        match read(ep):
            ir.Expr.expr_call as c:
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    collect_gv_from_expr(c.arguments.data + i, seen, result)
                    i += 1
            ir.Expr.expr_call_indirect as c:
                collect_gv_from_expr(c.callee, seen, result)
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    collect_gv_from_expr(c.arguments.data + i, seen, result)
                    i += 1
            ir.Expr.expr_binary as b:
                collect_gv_from_expr(b.left, seen, result)
                collect_gv_from_expr(b.right, seen, result)
            ir.Expr.expr_unary as u:
                collect_gv_from_expr(u.operand, seen, result)
            ir.Expr.expr_conditional as cd:
                collect_gv_from_expr(cd.condition, seen, result)
                collect_gv_from_expr(cd.then_expression, seen, result)
                collect_gv_from_expr(cd.else_expression, seen, result)
            ir.Expr.expr_member as m:
                collect_gv_from_expr(m.receiver, seen, result)
            ir.Expr.expr_index as ix:
                collect_gv_from_expr(ix.receiver, seen, result)
                collect_gv_from_expr(ix.index, seen, result)
            ir.Expr.expr_cast as cx:
                collect_gv_from_type(cx.target_type, seen, result)
                collect_gv_from_expr(cx.expression, seen, result)
            ir.Expr.expr_address_of as ad:
                collect_gv_from_expr(ad.expression, seen, result)
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    collect_gv_from_expr(read(agg.fields.data + i).value, seen, result)
                    i += 1
            ir.Expr.expr_variant_literal as vl:
                var i: ptr_uint = 0
                while i < vl.fields.len:
                    collect_gv_from_expr(read(vl.fields.data + i).value, seen, result)
                    i += 1
            ir.Expr.expr_array_literal as arr:
                var i: ptr_uint = 0
                while i < arr.elements.len:
                    collect_gv_from_expr(arr.elements.data + i, seen, result)
                    i += 1
            _:
                pass


function collect_gv_from_type(
    ty: types.Type,
    seen: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[ir.VariantDecl]],
) -> void:
    match ty:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            # Recurse into type arguments first so nested generic variants
            # (Option[Result[...]], span[Option[X]], Option[RemovedEntry[K,V]])
            # are collected regardless of the outer constructor.
            var gi: ptr_uint = 0
            while gi < g_bp.args.len:
                unsafe:
                    collect_gv_from_type(read(g_bp.args.data + gi), seen, result)
                gi += 1
            # Only emit variant decls for prelude types; user-generic structs
            # are handled by the lowering's `ensure_generic_struct_decl`.
            if not g_bp.name == "Option" and not g_bp.name == "Result":
                return
            # Skip when type args contain raw type parameters (inside generic bodies).
            if generic_has_type_param(g_bp.args):
                return
            let c_name = generic_c_type(g_bp.name, g_bp.args)
            if seen.contains(c_name):
                return
            seen.set(c_name, true)
            var arms = vec.Vec[ir.VariantArm].create()
            let info = prelude_variant_arm_info(g_bp.name, g_bp.args)
            var ai: ptr_uint = 0
            while ai < info.arms.len:
                let arm = unsafe: read(info.arms.data + ai)
                var fields = vec.Vec[ir.Field].create()
                var fi: ptr_uint = 0
                while fi < arm.fields.len:
                    let f = unsafe: read(arm.fields.data + fi)
                    fields.push(f)
                    fi += 1
                arms.push(ir.VariantArm(
                    name = arm.name,
                    linkage_name = strings.join_three(c_name, "_", arm.name),
                    fields = fields.as_span(),
                ))
                ai += 1
            result.push(ir.VariantDecl(
                name = c_name,
                linkage_name = c_name,
                arms = arms.as_span(),
                source_module = Option[str].none,
            ))
        types.Type.ty_nullable as nl:
            collect_gv_from_type(unsafe: read(nl.base), seen, result)
        _:
            pass


## True when any type arg contains a raw type parameter (T/K/V/E/U).
function generic_has_type_param(args: span[types.Type]) -> bool:
    var i: ptr_uint = 0
    while i < args.len:
        unsafe:
            match read(args.data + i):
                types.Type.ty_var:
                    return true
                types.Type.ty_named as n:
                    let n_np = unsafe: read(n.payload)
                    if is_raw_type_param_name(n_np.name):
                        return true
                types.Type.ty_generic as g:
                    let g_bp = unsafe: read(g.payload)
                    if generic_has_type_param(g_bp.args):
                        return true
                types.Type.ty_nullable as nl:
                    if generic_has_type_param(sp_elem(unsafe: read(nl.base))):
                        return true
                _:
                    pass
        i += 1
    return false


function sp_elem(t: types.Type) -> span[types.Type]:
    var buf = vec.Vec[types.Type].create()
    buf.push(t)
    return buf.as_span()


## Return the arm info for a prelude variant (Option / Result).  Mirrors the
## lowering's `install_prelude_variants`.
function prelude_variant_arm_info(name: str, args: span[types.Type]) -> GenericVariantInfo:
    let default_ty = types.Type.ty_primitive(name = "int")
    let first_arg = if args.len > 0: unsafe: read(args.data + 0) else: default_ty
    let second_arg = if args.len > 1: unsafe: read(args.data + 1) else: default_ty
    var arms = vec.Vec[GenericVariantArmInfo].create()
    if name == "Option":
        var sf = vec.Vec[ir.Field].create()
        sf.push(ir.Field(name = "value", ty = first_arg))
        arms.push(GenericVariantArmInfo(name = "some", fields = sf.as_span()))
        arms.push(GenericVariantArmInfo(name = "none", fields = span[ir.Field]()))
    else if name == "Result":
        var sf = vec.Vec[ir.Field].create()
        sf.push(ir.Field(name = "value", ty = first_arg))
        var ef = vec.Vec[ir.Field].create()
        ef.push(ir.Field(name = "error", ty = second_arg))
        arms.push(GenericVariantArmInfo(name = "success", fields = sf.as_span()))
        arms.push(GenericVariantArmInfo(name = "failure", fields = ef.as_span()))
    return GenericVariantInfo(arms = arms.as_span())


public function uses_string_view(functions: span[ir.Function], has_str_literals: bool) -> bool:
    if has_str_literals:
        return true
    if equality.uses_str_equality(functions):
        return true
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            let f = read(functions.data + i)
            if is_str_type(f.return_type):
                return true
            var j: ptr_uint = 0
            while j < f.params.len:
                if is_str_type(read(f.params.data + j).ty):
                    return true
                j += 1
        i += 1
    return false


## True when any emitted function calls `mt_fatal` (so the helper, `<stdlib.h>`,
## and the string-view type must be emitted).  Also true when str_buffer
## runtime helpers are needed (they reference mt_fatal).
public function uses_fatal_helper(functions: span[ir.Function], program: ir.Program) -> bool:
    if has_str_buffer_structs(program):
        return true
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            if body_calls(read(functions.data + i).body, "mt_fatal"):
                return true
        i += 1
    return false


## True when any emitted function calls `mt_fatal_str` (the `str`-argument fatal
## helper), so the helper, `<stdlib.h>`, and the string-view type are emitted.
public function uses_fatal_str_helper(functions: span[ir.Function]) -> bool:
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            if body_calls(read(functions.data + i).body, "mt_fatal_str"):
                return true
        i += 1
    return false


public function body_calls(body: span[ir.Stmt], name: str) -> bool:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            if stmt_calls(body.data + i, name):
                return true
        i += 1
    return false


function stmt_calls(sp: ptr[ir.Stmt], name: str) -> bool:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return false
                return expr_calls(value, name)
            ir.Stmt.stmt_local as loc:
                return expr_calls(loc.value, name)
            ir.Stmt.stmt_assignment as asg:
                return expr_calls(asg.target, name) or expr_calls(asg.value, name)
            ir.Stmt.stmt_expression as ex:
                return expr_calls(ex.expression, name)
            ir.Stmt.stmt_block as blk:
                return body_calls(blk.body, name)
            ir.Stmt.stmt_if as iff:
                return expr_calls(iff.condition, name) or body_calls(iff.then_body, name) or body_calls(
                    else_stmts_or_empty(iff.else_body),
                    name,
                )
            ir.Stmt.stmt_while as w:
                return expr_calls(w.condition, name) or body_calls(w.body, name)
            ir.Stmt.stmt_for as f:
                return stmt_calls(f.init, name) or expr_calls(
                    f.condition,
                    name,
                ) or stmt_calls(f.post, name) or body_calls(f.body, name)
            ir.Stmt.stmt_switch as sw:
                if expr_calls(sw.expression, name):
                    return true
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    let sc = read(sw.cases.data + ci)
                    if body_calls(sc.body, name):
                        return true
                    ci += 1
                return false
            _:
                return false


function expr_calls(ep: ptr[ir.Expr], name: str) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_call as call:
                if call.callee == name:
                    return true
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    if expr_calls(call.arguments.data + i, name):
                        return true
                    i += 1
                return false
            ir.Expr.expr_call_indirect as call:
                var j: ptr_uint = 0
                while j < call.arguments.len:
                    if expr_calls(call.arguments.data + j, name):
                        return true
                    j += 1
                return false
            ir.Expr.expr_binary as bin:
                return expr_calls(bin.left, name) or expr_calls(bin.right, name)
            ir.Expr.expr_unary as un:
                return expr_calls(un.operand, name)
            ir.Expr.expr_conditional as cond:
                return expr_calls(cond.condition, name) or expr_calls(
                    cond.then_expression,
                    name,
                ) or expr_calls(cond.else_expression, name)
            ir.Expr.expr_member as member:
                return expr_calls(member.receiver, name)
            ir.Expr.expr_index as index:
                return expr_calls(index.receiver, name) or expr_calls(index.index, name)
            ir.Expr.expr_cast as cast:
                return expr_calls(cast.expression, name)
            ir.Expr.expr_address_of as addr:
                return expr_calls(addr.expression, name)
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    if expr_calls(read(agg.fields.data + i).value, name):
                        return true
                    i += 1
                return false
            ir.Expr.expr_stmt_expr as se:
                var i: ptr_uint = 0
                while i < se.setup.len:
                    if stmt_calls(se.setup.data + i, name):
                        return true
                    i += 1
                return expr_calls(se.result, name)
            ir.Expr.expr_assignment as asg:
                return expr_calls(asg.target, name) or expr_calls(asg.value, name)
            _:
                return false

# =============================================================================
#  String-literal collection (mirrors c_backend collect_str_literals)
# =============================================================================

## Every unique non-cstr string-literal value in the program, sorted by byte
## length then byte value (matching Ruby's `sort_by { [bytesize, k] }`), so the
## assigned `mt_str_lit_N` indices are deterministic.
public function collect_str_literals(functions: span[ir.Function]) -> vec.Vec[str]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[str].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            collect_from_stmts(read(functions.data + i).body, ref_of(seen), ref_of(collected))
        i += 1
    collected.sort_by(str_literal_order)
    return collected


function str_literal_order(a: ptr[str], b: ptr[str]) -> int:
    unsafe:
        let la = read(a).len
        let lb = read(b).len
        if la < lb:
            return -1
        if la > lb:
            return 1
        return read(a).compare(read(b))


function collect_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[str]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            collect_from_stmt(body.data + i, seen, collected)
        i += 1


function collect_from_stmt(sp: ptr[ir.Stmt], seen: ref[map_mod.Map[str, bool]], collected: ref[vec.Vec[str]]) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return
                collect_from_expr(value, seen, collected)
            ir.Stmt.stmt_local as loc:
                collect_from_expr(loc.value, seen, collected)
            ir.Stmt.stmt_assignment as asg:
                collect_from_expr(asg.target, seen, collected)
                collect_from_expr(asg.value, seen, collected)
            ir.Stmt.stmt_expression as ex:
                collect_from_expr(ex.expression, seen, collected)
            ir.Stmt.stmt_block as blk:
                collect_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                collect_from_expr(iff.condition, seen, collected)
                collect_from_stmts(iff.then_body, seen, collected)
                collect_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                collect_from_expr(w.condition, seen, collected)
                collect_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                collect_from_stmt(f.init, seen, collected)
                collect_from_expr(f.condition, seen, collected)
                collect_from_stmt(f.post, seen, collected)
                collect_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                collect_from_expr(sw.expression, seen, collected)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    let sc = read(sw.cases.data + ci)
                    collect_from_stmts(sc.body, seen, collected)
                    ci += 1
            _:
                pass


function collect_from_expr(ep: ptr[ir.Expr], seen: ref[map_mod.Map[str, bool]], collected: ref[vec.Vec[str]]) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_string_literal as lit:
                if not lit.cstring:
                    if not seen.contains(lit.value):
                        seen.set(lit.value, true)
                        collected.push(lit.value)
            ir.Expr.expr_binary as bin:
                collect_from_expr(bin.left, seen, collected)
                collect_from_expr(bin.right, seen, collected)
            ir.Expr.expr_unary as un:
                collect_from_expr(un.operand, seen, collected)
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    collect_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_call_indirect as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    collect_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_conditional as cond:
                collect_from_expr(cond.condition, seen, collected)
                collect_from_expr(cond.then_expression, seen, collected)
                collect_from_expr(cond.else_expression, seen, collected)
            ir.Expr.expr_cast as cast:
                collect_from_expr(cast.expression, seen, collected)
            ir.Expr.expr_address_of as addr:
                collect_from_expr(addr.expression, seen, collected)
            ir.Expr.expr_member as member:
                collect_from_expr(member.receiver, seen, collected)
            ir.Expr.expr_index as index:
                collect_from_expr(index.receiver, seen, collected)
                collect_from_expr(index.index, seen, collected)
            ir.Expr.expr_stmt_expr as se:
                var i: ptr_uint = 0
                while i < se.setup.len:
                    collect_from_stmt(se.setup.data + i, seen, collected)
                    i += 1
                collect_from_expr(se.result, seen, collected)
            ir.Expr.expr_assignment as asg:
                collect_from_expr(asg.target, seen, collected)
                collect_from_expr(asg.value, seen, collected)
            _:
                pass


public function c_type(t: types.Type) -> str:
    match t:
        types.Type.ty_primitive as p:
            return primitive_c_type(p.name)
        types.Type.ty_str:
            return "mt_str"
        types.Type.ty_dyn as d:
            let d_bp = unsafe: read(d.payload)
            return strings.join_three("mt_dyn_", d_bp.iface, "")
        types.Type.ty_dyn_vtable as dv:
            let dv_bp = unsafe: read(dv.payload)
            return dv_bp.linkage_name
        types.Type.ty_opaque as op:
            let op_bp = unsafe: read(op.payload)
            if module_is_raw(op_bp.module_name):
                return base_type_c_name(op_bp.module_name, op_bp.name)
            # An opaque value is represented as a pointer to its C backing type
            # (host `Types::Opaque` renders `base*` for values): the resolved
            # backing name when the declaring module has one recorded
            # (`SDL_Window`), else the module-qualified name its forward
            # declaration defines.
            let type_key = naming.qualified_c_name(op_bp.module_name, op_bp.name)
            if opaque_backing_names != null:
                let backing_map = unsafe: read(opaque_backing_names)
                let backing_ptr = backing_map.get(type_key)
                if backing_ptr != null:
                    return strings.join_two(unsafe: read(backing_ptr), "*")
            return strings.join_two(type_key, "*")
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            # A proc value is the synthesized `mt_proc_<sig>` closure struct; a
            # plain function type is a raw function pointer.
            if fnt_ft.is_proc:
                return naming.proc_type_c_name(t)
            return c_fn_ptr_declarator(t, "")
        types.Type.ty_event as ev:
            let ev_bp = unsafe: read(ev.payload)
            return ev_bp.linkage_name
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            let base = base_type_c_name(im_bp.module_name, im_bp.name)
            if im_bp.args.len == 0:
                return base
            var buf = string.String.from_str(base)
            var ai: ptr_uint = 0
            while ai < im_bp.args.len:
                buf.push_byte('_')
                buf.append(naming.type_c_key(unsafe: read(im_bp.args.data + ai)))
                ai += 1
            return buf.as_str()
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            # A nested struct's type links through its parents
            # (`<module>_Rectangle_Edge`), recorded at declaration time.
            match n_np.linkage_name:
                Option.some as linked:
                    return linked.value
                Option.none:
                    pass
            if n_np.module_name.len > 0:
                return base_type_c_name(n_np.module_name, n_np.name)
            return n_np.name
        types.Type.ty_variant_arm_payload as ap:
            return unsafe: read(ap.payload).c_name
        types.Type.ty_var as v:
            # Unresolved type parameter — should have been substituted during
            # monomorphization.  Emit the raw name; if it reaches C it will
            # produce a compiler error rather than a Milk Tea crash.
            return v.name
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return generic_c_type(g_bp.name, g_bp.args)
        types.Type.ty_tuple:
            return naming.tuple_type_c_name(t)
        types.Type.ty_type_meta:
            return "void"
        types.Type.ty_handle:
            return "void*"
        types.Type.ty_error:
            return "void"
        types.Type.ty_nil:
            return "void"
        types.Type.ty_nullable as nl:
            unsafe:
                let base = read(nl.base)
                if is_pointer_like_for_nullable(base):
                    match base:
                        types.Type.ty_opaque as op:
                            let op_bp = unsafe: read(op.payload)
                            # A re-exported opaque already renders as a pointer
                            # for values, so nullability adds nothing; a raw
                            # module's opaque C name is the struct itself.
                            if module_is_raw(op_bp.module_name):
                                return strings.join_two(c_type(base), "*")
                            return c_type(base)
                        _:
                            return c_type(base)
                return strings.join_two("mt_opt_", naming.type_c_key(base))
        _:
            fatal(strings.join_two("c_backend: unsupported C type: ", types.type_to_string(t)))


## C type for a generic instance: span -> mt_span_ELEM, ptr/const_ptr/ref ->
## pointer.  Arrays are declarators (handled by c_decl), not plain types.
public function generic_c_type(name: str, args: span[types.Type]) -> str:
    if name == "span" and args.len == 1:
        return span_type_name(unsafe: read(args.data + 0))
    if name == "const_span" and args.len == 1:
        return const_span_type_name(unsafe: read(args.data + 0))
    if name == "ptr" and args.len == 1:
        let inner = unsafe: read(args.data + 0)
        match inner:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                if not fnt_ft.is_proc:
                    return c_type(inner)
            _:
                pass
        return strings.join_two(c_type(inner), "*")
    if name == "const_ptr" and args.len == 1:
        let inner = unsafe: read(args.data + 0)
        match inner:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                if not fnt_ft.is_proc:
                    return c_type(inner)
            _:
                pass
        return strings.join_three("const ", c_type(inner), "*")
    if name == "own" and args.len == 1:
        let inner = unsafe: read(args.data + 0)
        match inner:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                if not fnt_ft.is_proc:
                    return c_type(inner)
            _:
                pass
        return strings.join_two(c_type(inner), "*")
    if name == "ref" and args.len >= 1:
        let inner = unsafe: read(args.data + (args.len - 1))
        match inner:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                if not fnt_ft.is_proc:
                    return c_type(inner)
            _:
                pass
        return strings.join_two(c_type(inner), "*")
    # str_buffer[N] → mt_str_buffer_N
    if name == "str_buffer" and args.len >= 1:
        return strings.join_three("mt_str_buffer_", naming.type_c_key(unsafe: read(args.data + 0)), "")
    # atomic[T] → <c_type(T)> accessed through the __atomic_* builtins.
    # Keeping the C type plain avoids `_Atomic`-qualified pointers, which Clang
    # rejects as the address argument of `__atomic_*` and as braced initializers.
    if name == "atomic" and args.len == 1:
        return c_type(unsafe: read(args.data + 0))
    # Task[T] → mt_task_<T>
    if name == "Task" and args.len == 1:
        return strings.join_three("mt_task_", naming.type_c_key(unsafe: read(args.data + 0)), "")
    # SoA[T, N] → mt_soa_<T>_N
    if name == "SoA" and args.len >= 2:
        let elem_name = c_type(unsafe: read(args.data + 0))
        let count_str = naming.type_c_key(unsafe: read(args.data + 1))
        return strings.join_four("mt_soa_", elem_name, "_", count_str)
    # simd[T, N] → mt_simd_<T>xN (a GCC vector typedef)
    if name == "simd" and args.len >= 2:
        return strings.join_four(
            "mt_simd_",
            naming.type_c_key(unsafe: read(args.data + 0)),
            "x",
            naming.type_c_key(unsafe: read(args.data + 1)),
        )
    # array[T, N] in type position (e.g. sizeof) → <elem>[<N>]
    if name == "array" and args.len >= 2:
        return strings.join_three(
            c_type(unsafe: read(args.data + 0)),
            "[",
            strings.join_two(naming.type_c_key(unsafe: read(args.data + 1)), "]"),
        )
    # Generic variant: `<name>_<type0>_<type1>_...`.  The caller module prefix
    # is added by `qualified_c_name` when the type is `ty_imported`.
    # Prelude types (Option, Result) carry the prefix in their raw name from the
    # lowering (line 2008-2013), but `ty_generic` strips it.  Add it back here.
    if args.len > 0:
        var buf = string.String.create()
        if name == "Option":
            buf.append("std_option_")
        else if name == "Result":
            buf.append("std_result_")
        buf.append(name)
        var i: ptr_uint = 0
        while i < args.len:
            buf.append("_")
            unsafe:
                buf.append(naming.type_c_key(read(args.data + i)))
            i += 1
        return buf.as_str()
    fatal(c"c_backend: unsupported generic C type")


public function span_type_name(element: types.Type) -> str:
    return strings.join_two("mt_span_", naming.type_c_key(element))


public function const_span_type_name(element: types.Type) -> str:
    return strings.join_two("mt_const_span_", naming.type_c_key(element))


## The C struct name for either span kind.
public function any_span_type_name(t: types.Type) -> str:
    let elem = array_element_type(t)
    if is_const_span_type(t):
        return const_span_type_name(elem)
    return span_type_name(elem)

# =============================================================================
#  SIMD type collection + emission
# =============================================================================

## The C typedef name for a simd[E, N] type.
function simd_type_name(t: types.Type) -> str:
    return strings.join_four(
        "mt_simd_",
        naming.type_c_key(types.simd_element_type(t)),
        "x",
        long_to_str(types.simd_lane_count(t)),
    )


## The byte size of a primitive C scalar type, or 0 when it is not a scalar.
function primitive_byte_size(name: str) -> long:
    if name == "bool" or name == "byte" or name == "ubyte" or name == "char":
        return 1
    if name == "short" or name == "ushort":
        return 2
    if name == "int" or name == "uint" or name == "float":
        return 4
    if name == "long" or name == "ulong" or name == "double" or name == "ptr_int" or name == "ptr_uint":
        return 8
    return 0


## Distinct SIMD types used across the emitted functions and aggregate
## declarations, deduplicated by C typedef name.
public function collect_simd_types(functions: span[ir.Function], program: ir.Program) -> vec.Vec[types.Type]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[types.Type].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            let f = read(functions.data + i)
            maybe_add_simd(f.return_type, ref_of(seen), ref_of(collected))
            var j: ptr_uint = 0
            while j < f.params.len:
                maybe_add_simd(read(f.params.data + j).ty, ref_of(seen), ref_of(collected))
                j += 1
            simd_from_stmts(f.body, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.structs.len:
        unsafe:
            simd_from_fields(read(program.structs.data + i).fields, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.unions.len:
        unsafe:
            simd_from_fields(read(program.unions.data + i).fields, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.variants.len:
        unsafe:
            let vd = read(program.variants.data + i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                simd_from_fields(read(vd.arms.data + ai).fields, ref_of(seen), ref_of(collected))
                ai += 1
        i += 1
    return collected


function maybe_add_simd(t: types.Type, seen: ref[map_mod.Map[str, bool]], collected: ref[vec.Vec[types.Type]]) -> void:
    if not types.is_simd_type(t):
        return
    match types.simd_element_type(t):
        types.Type.ty_primitive as p:
            if primitive_byte_size(p.name) == 0:
                return
        _:
            return
    let name = simd_type_name(t)
    if not seen.contains(name):
        seen.set(name, true)
        collected.push(t)


function simd_from_fields(
    fields: span[ir.Field],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            maybe_add_simd(read(fields.data + i).ty, seen, collected)
        i += 1


function simd_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            simd_from_stmt(body.data + i, seen, collected)
        i += 1


function simd_from_stmt(
    sp: ptr[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                maybe_add_simd(loc.ty, seen, collected)
            ir.Stmt.stmt_block as blk:
                simd_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                simd_from_stmts(iff.then_body, seen, collected)
                simd_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                simd_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                simd_from_stmt(f.init, seen, collected)
                simd_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    simd_from_stmts(read(sw.cases.data + ci).body, seen, collected)
                    ci += 1
            _:
                pass


function emit_simd_typedefs(e: ref[Emitter], simd_types: vec.Vec[types.Type]) -> void:
    var i: ptr_uint = 0
    while i < simd_types.len():
        let ty_ptr = simd_types.get(i) else:
            break
        let t = unsafe: read(ty_ptr)
        var elem_c = "float"
        var elem_size: long = 0
        match types.simd_element_type(t):
            types.Type.ty_primitive as p:
                elem_c = primitive_c_type(p.name)
                elem_size = primitive_byte_size(p.name)
            _:
                pass
        if elem_size > 0:
            let width = types.simd_lane_count(t) * elem_size
            emit_line(
                e,
                strings.join_five(
                    "typedef ",
                    elem_c,
                    " ",
                    simd_type_name(t),
                    strings.join_three(" __attribute__((__vector_size__(", long_to_str(width), ")));"),
                ),
            )
        i += 1

# =============================================================================
#  Span type collection + emission
# =============================================================================

## Distinct span types used across the emitted functions (params, returns, and
## local declarations), deduplicated by span type name.
public function collect_variant_span_types(program: ir.Program, collected: ref[vec.Vec[types.Type]]) -> void:
    var seen = map_mod.Map[str, bool].create()
    var ci: ptr_uint = 0
    while ci < collected.len():
        let ty_ptr = collected.get(ci) else:
            break
        unsafe:
            seen.set(any_span_type_name(read(ty_ptr)), true)
        ci += 1
    var i: ptr_uint = 0
    while i < program.variants.len:
        unsafe:
            let vd = read(program.variants.data + i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                let arm = read(vd.arms.data + ai)
                var fi: ptr_uint = 0
                while fi < arm.fields.len:
                    maybe_add_span(read(arm.fields.data + fi).ty, ref_of(seen), collected)
                    fi += 1
                ai += 1
        i += 1


public function collect_global_span_types(program: ir.Program, collected: ref[vec.Vec[types.Type]]) -> void:
    var seen = map_mod.Map[str, bool].create()
    # Seed seen with already-collected types.
    var ci: ptr_uint = 0
    while ci < collected.len():
        let ty_ptr = collected.get(ci) else:
            break
        unsafe:
            seen.set(any_span_type_name(read(ty_ptr)), true)
        ci += 1
    var i: ptr_uint = 0
    while i < program.globals.len:
        unsafe:
            maybe_add_span(read(program.globals.data + i).ty, ref_of(seen), collected)
        i += 1
    var j: ptr_uint = 0
    while j < program.constants.len:
        unsafe:
            maybe_add_span(read(program.constants.data + j).ty, ref_of(seen), collected)
        j += 1


public function collect_struct_span_types(program: ir.Program, collected: ref[vec.Vec[types.Type]]) -> void:
    var seen = map_mod.Map[str, bool].create()
    # Seed seen with already-collected types.
    var ci: ptr_uint = 0
    while ci < collected.len():
        let ty_ptr = collected.get(ci) else:
            break
        unsafe:
            seen.set(any_span_type_name(read(ty_ptr)), true)
        ci += 1
    var i: ptr_uint = 0
    while i < program.structs.len:
        unsafe:
            let s = read(program.structs.data + i)
            var fi: ptr_uint = 0
            while fi < s.fields.len:
                maybe_add_span(read(s.fields.data + fi).ty, ref_of(seen), collected)
                fi += 1
        i += 1


public function collect_span_types(functions: span[ir.Function]) -> vec.Vec[types.Type]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[types.Type].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            let f = read(functions.data + i)
            maybe_add_span(f.return_type, ref_of(seen), ref_of(collected))
            var j: ptr_uint = 0
            while j < f.params.len:
                maybe_add_span(read(f.params.data + j).ty, ref_of(seen), ref_of(collected))
                j += 1
            span_from_stmts(f.body, ref_of(seen), ref_of(collected))
        i += 1
    return collected


function maybe_add_span(t: types.Type, seen: ref[map_mod.Map[str, bool]], collected: ref[vec.Vec[types.Type]]) -> void:
    if not is_any_span_type(t):
        # A span nested inside another type (`Option[span[X]]`, a struct field, a
        # variant arm, a proc signature) still needs its `mt_span_…` typedef: the
        # container's C struct embeds it by value.
        add_nested_spans(t, seen, collected)
        return
    let elem = array_element_type(t)
    if types.is_error(elem):
        return
    match elem:
        types.Type.ty_var:
            return
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            if is_raw_type_param_name(n_np.name):
                return
        _:
            pass
    let name = any_span_type_name(t)
    if not seen.contains(name):
        seen.set(name, true)
        collected.push(t)


## Recurse into a type's arguments so a span behind a generic, a nullable, a
## tuple, or a callable signature is collected too.
function add_nested_spans(
    t: types.Type,
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            add_span_args(g_bp.args, seen, collected)
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            add_span_args(im_bp.args, seen, collected)
        types.Type.ty_nullable as nl:
            maybe_add_span(unsafe: read(nl.base), seen, collected)
        types.Type.ty_tuple as tup:
            let tup_bp = unsafe: read(tup.payload)
            add_span_args(tup_bp.elements, seen, collected)
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            add_span_args(fnt_ft.params, seen, collected)
            maybe_add_span(unsafe: read(fnt_ft.return_type), seen, collected)
        _:
            pass


function add_span_args(
    args: span[types.Type],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < args.len:
        maybe_add_span(unsafe: read(args.data + i), seen, collected)
        i += 1


## True when `name` is a single-letter type parameter used in generic bodies.
function is_raw_type_param_name(name: str) -> bool:
    return name == "T" or name == "U" or name == "K" or name == "V" or name == "E"


function span_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            span_from_stmt(body.data + i, seen, collected)
        i += 1


function span_from_stmt(
    sp: ptr[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                maybe_add_span(loc.ty, seen, collected)
                span_from_expr(loc.value, seen, collected)
            ir.Stmt.stmt_assignment as asg:
                span_from_expr(asg.target, seen, collected)
                span_from_expr(asg.value, seen, collected)
            ir.Stmt.stmt_expression as ex:
                span_from_expr(ex.expression, seen, collected)
            ir.Stmt.stmt_return as r:
                let rv = r.value else:
                    return
                span_from_expr(rv, seen, collected)
            ir.Stmt.stmt_block as blk:
                span_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                span_from_expr(iff.condition, seen, collected)
                span_from_stmts(iff.then_body, seen, collected)
                span_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                span_from_expr(w.condition, seen, collected)
                span_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                span_from_stmt(f.init, seen, collected)
                span_from_expr(f.condition, seen, collected)
                span_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                span_from_expr(sw.expression, seen, collected)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    span_from_stmts(read(sw.cases.data + ci).body, seen, collected)
                    ci += 1
            _:
                pass


## Walk an IR expression for span-typed subexpressions, most importantly the
## local declarations inside a statement-expression (`({ mt_span_ubyte t = ...;
## ... })`) produced by inline foreign-mapping lowering, whose span typedefs
## would otherwise never be emitted.
function span_from_expr(
    ep: ptr[ir.Expr],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    maybe_add_span(expr_result_type(ep), seen, collected)
    unsafe:
        match read(ep):
            ir.Expr.expr_stmt_expr as se:
                span_from_stmts(se.setup, seen, collected)
                span_from_expr(se.result, seen, collected)
            ir.Expr.expr_assignment as asg:
                span_from_expr(asg.target, seen, collected)
                span_from_expr(asg.value, seen, collected)
            ir.Expr.expr_call as c:
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    span_from_expr(c.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_call_indirect as c:
                span_from_expr(c.callee, seen, collected)
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    span_from_expr(c.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_binary as b:
                span_from_expr(b.left, seen, collected)
                span_from_expr(b.right, seen, collected)
            ir.Expr.expr_unary as u:
                span_from_expr(u.operand, seen, collected)
            ir.Expr.expr_conditional as cd:
                span_from_expr(cd.condition, seen, collected)
                span_from_expr(cd.then_expression, seen, collected)
                span_from_expr(cd.else_expression, seen, collected)
            ir.Expr.expr_member as m:
                span_from_expr(m.receiver, seen, collected)
            ir.Expr.expr_index as ix:
                span_from_expr(ix.receiver, seen, collected)
                span_from_expr(ix.index, seen, collected)
            ir.Expr.expr_checked_index as ci:
                span_from_expr(ci.receiver, seen, collected)
                span_from_expr(ci.index, seen, collected)
            ir.Expr.expr_checked_span_index as ci:
                span_from_expr(ci.receiver, seen, collected)
                span_from_expr(ci.index, seen, collected)
            ir.Expr.expr_cast as cx:
                span_from_expr(cx.expression, seen, collected)
            ir.Expr.expr_address_of as ad:
                span_from_expr(ad.expression, seen, collected)
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    span_from_expr(read(agg.fields.data + i).value, seen, collected)
                    i += 1
            ir.Expr.expr_array_literal as arr:
                var i: ptr_uint = 0
                while i < arr.elements.len:
                    span_from_expr(arr.elements.data + i, seen, collected)
                    i += 1
            _:
                pass


public function emit_span_type(e: ref[Emitter], t: types.Type) -> void:
    let element = array_element_type(t)
    let name = any_span_type_name(t)
    let data_prefix = if is_const_span_type(t): "const " else: ""
    emit_line(e, strings.join_three("typedef struct ", name, " {"))
    emit_line(e, strings.join_three(strings.join_two("  ", data_prefix), c_type(element), " *data;"))
    emit_line(e, "  uintptr_t len;")
    emit_line(e, strings.join_three("} ", name, ";"))

# =============================================================================
#  Tuple type collection + emission
# =============================================================================

function is_tuple_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_tuple:
            return true
        _:
            return false


## Distinct tuple types across the emitted functions (params, returns, locals).
public function collect_tuple_types(
    functions: span[ir.Function],
    program: ir.Program,
    gen_variants: ref[vec.Vec[ir.VariantDecl]],
) -> vec.Vec[types.Type]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[types.Type].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            let f = read(functions.data + i)
            maybe_add_tuple(f.return_type, ref_of(seen), ref_of(collected))
            var j: ptr_uint = 0
            while j < f.params.len:
                maybe_add_tuple(read(f.params.data + j).ty, ref_of(seen), ref_of(collected))
                j += 1
            tuple_from_stmts(f.body, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.structs.len:
        unsafe:
            tuple_from_fields(read(program.structs.data + i).fields, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.unions.len:
        unsafe:
            tuple_from_fields(read(program.unions.data + i).fields, ref_of(seen), ref_of(collected))
        i += 1
    i = 0
    while i < program.variants.len:
        unsafe:
            let vd = read(program.variants.data + i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                tuple_from_fields(read(vd.arms.data + ai).fields, ref_of(seen), ref_of(collected))
                ai += 1
        i += 1
    i = 0
    while i < gen_variants.len():
        let gv_ptr = gen_variants.get(i) else:
            break
        unsafe:
            let gvd = read(gv_ptr)
            var gai: ptr_uint = 0
            while gai < gvd.arms.len:
                tuple_from_fields(read(gvd.arms.data + gai).fields, ref_of(seen), ref_of(collected))
                gai += 1
        i += 1
    return collected


## Drop tuples whose value struct the lowering already registered as a
## `Program.structs` declaration, so it is emitted once (from the IR, like the
## host) instead of through the backend's own collection.
public function filter_declared_tuple_types(
    tuple_types: vec.Vec[types.Type],
    program: ir.Program,
) -> vec.Vec[types.Type]:
    var declared = map_mod.Map[str, bool].create()
    var i: ptr_uint = 0
    while i < program.structs.len:
        unsafe:
            declared.set(read(program.structs.data + i).linkage_name, true)
        i += 1
    var kept = vec.Vec[types.Type].create()
    i = 0
    while i < tuple_types.len():
        let ty_ptr = tuple_types.get(i) else:
            break
        let ty = unsafe: read(ty_ptr)
        if not declared.contains(naming.tuple_type_c_name(ty)):
            kept.push(ty)
        i += 1
    return kept


function tuple_from_fields(
    fields: span[ir.Field],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            maybe_add_tuple(read(fields.data + i).ty, seen, collected)
        i += 1


function maybe_add_tuple(t: types.Type, seen: ref[map_mod.Map[str, bool]], collected: ref[vec.Vec[types.Type]]) -> void:
    if not is_tuple_type(t):
        return
    let name = naming.tuple_type_c_name(t)
    if not seen.contains(name):
        seen.set(name, true)
        collected.push(t)


function tuple_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            tuple_from_stmt(body.data + i, seen, collected)
        i += 1


function tuple_from_stmt(
    sp: ptr[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                maybe_add_tuple(loc.ty, seen, collected)
                tuple_from_expr(loc.value, seen, collected)
            ir.Stmt.stmt_assignment as asg:
                tuple_from_expr(asg.value, seen, collected)
            ir.Stmt.stmt_expression as ex:
                tuple_from_expr(ex.expression, seen, collected)
            ir.Stmt.stmt_return as r:
                let rv = r.value
                if rv != null:
                    tuple_from_expr(rv, seen, collected)
            ir.Stmt.stmt_block as blk:
                tuple_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                tuple_from_stmts(iff.then_body, seen, collected)
                tuple_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                tuple_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                tuple_from_stmt(f.init, seen, collected)
                tuple_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    tuple_from_stmts(read(sw.cases.data + ci).body, seen, collected)
                    ci += 1
            _:
                pass


## Walk an expression for tuple-typed aggregate literals (e.g. the tuple
## literal `(10, 20, 30, 40)` coerced into an array local).
function tuple_from_expr(
    ep: ptr[ir.Expr],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_aggregate_literal as agg:
                maybe_add_tuple(agg.ty, seen, collected)
                var fi: ptr_uint = 0
                while fi < agg.fields.len:
                    tuple_from_expr(read(agg.fields.data + fi).value, seen, collected)
                    fi += 1
            ir.Expr.expr_binary as bin:
                tuple_from_expr(bin.left, seen, collected)
                tuple_from_expr(bin.right, seen, collected)
            ir.Expr.expr_unary as un:
                tuple_from_expr(un.operand, seen, collected)
            ir.Expr.expr_conditional as cond:
                tuple_from_expr(cond.condition, seen, collected)
                tuple_from_expr(cond.then_expression, seen, collected)
                tuple_from_expr(cond.else_expression, seen, collected)
            ir.Expr.expr_call as call:
                var ai: ptr_uint = 0
                while ai < call.arguments.len:
                    tuple_from_expr(call.arguments.data + ai, seen, collected)
                    ai += 1
            ir.Expr.expr_call_indirect as call:
                tuple_from_expr(call.callee, seen, collected)
                var bi: ptr_uint = 0
                while bi < call.arguments.len:
                    tuple_from_expr(call.arguments.data + bi, seen, collected)
                    bi += 1
            ir.Expr.expr_cast as cast:
                tuple_from_expr(cast.expression, seen, collected)
            ir.Expr.expr_member as m:
                tuple_from_expr(m.receiver, seen, collected)
            ir.Expr.expr_index as ix:
                tuple_from_expr(ix.receiver, seen, collected)
                tuple_from_expr(ix.index, seen, collected)
            ir.Expr.expr_address_of as addr:
                tuple_from_expr(addr.expression, seen, collected)
            ir.Expr.expr_array_literal as arr:
                var ei: ptr_uint = 0
                while ei < arr.elements.len:
                    tuple_from_expr(arr.elements.data + ei, seen, collected)
                    ei += 1
            ir.Expr.expr_stmt_expr as se:
                tuple_from_stmts(se.setup, seen, collected)
                tuple_from_expr(se.result, seen, collected)
            ir.Expr.expr_assignment as asg:
                tuple_from_expr(asg.target, seen, collected)
                tuple_from_expr(asg.value, seen, collected)
            _:
                pass


public function emit_tuple_type_forward(e: ref[Emitter], t: types.Type) -> void:
    let name = naming.tuple_type_c_name(t)
    emit_line(e, strings.join_three("typedef struct ", name, strings.join_two(" ", strings.join_two(name, ";"))))


public function emit_tuple_type_def(e: ref[Emitter], t: types.Type) -> void:
    let name = naming.tuple_type_c_name(t)
    emit_line(e, strings.join_three("struct ", name, " {"))
    match t:
        types.Type.ty_tuple as tup:
            let tup_bp = unsafe: read(tup.payload)
            var i: ptr_uint = 0
            while i < tup_bp.elements.len:
                var fname = tuple_field_name(i)
                match tup_bp.field_names:
                    Option.some as names:
                        if i < names.value.len:
                            unsafe:
                                fname = read(names.value.data + i)
                    Option.none:
                        pass
                unsafe:
                    emit_line(e, strings.join_four("  ", c_decl(read(tup_bp.elements.data + i), fname), ";", ""))
                i += 1
        _:
            pass
    emit_line(e, "};")


function tuple_field_name(index: ptr_uint) -> str:
    return strings.join_two("_", ptr_uint_to_str(index))


## True when an array local has a brace-initializable value (array literal or
## zero-init); other array values (e.g. copying another array) need `memcpy`.
public function array_direct_initializer(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_array_literal:
                return true
            ir.Expr.expr_zero_init:
                return true
            _:
                return false


## True when `ep` is a direct call whose result type is an array — such a call is
## emitted through the `__mt_out` out-param convention rather than by value.
public function expr_is_array_call(e: ref[Emitter], ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_call as call:
                return is_array_type(call.ty)
            _:
                return false


## Emit an array-returning direct call with `out_arg` prepended as its first
## argument (the `__mt_out` out-param).  `out_arg` is already-rendered C (e.g.
## `&local`, `__mt_out`, or `&(target)`).
public function emit_array_call(e: ref[Emitter], ep: ptr[ir.Expr], out_arg: str) -> str:
    unsafe:
        match read(ep):
            ir.Expr.expr_call as call:
                var buf = string.String.create()
                buf.append(call.callee)
                buf.append("(")
                buf.append(out_arg)
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    buf.append(", ")
                    buf.append(render_expr(e, call.arguments.data + i))
                    i += 1
                buf.append(")")
                return buf.as_str()
            _:
                return render_expr(e, ep)


public function is_array_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return g_bp.name == "array" and g_bp.args.len == 2
        _:
            return false


public function is_span_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return g_bp.name == "span" and g_bp.args.len == 1
        _:
            return false


public function is_const_span_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return g_bp.name == "const_span" and g_bp.args.len == 1
        _:
            return false


public function is_any_span_type(t: types.Type) -> bool:
    return is_span_type(t) or is_const_span_type(t)


public function array_element_type(t: types.Type) -> types.Type:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            unsafe:
                return read(g_bp.args.data + 0)
        _:
            return types.Type.ty_error


public function array_length(t: types.Type) -> long:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            unsafe:
                match read(g_bp.args.data + 1):
                    types.Type.ty_literal_int as lit:
                        return lit.value
                    _:
                        return 0
        _:
            return 0


public function is_str_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_str:
            return true
        _:
            return false

## The C name of a module-qualified named type is `naming.qualified_c_name`.

function primitive_c_type(name: str) -> str:
    if name == "bool":
        return "bool"
    if name == "byte":
        return "int8_t"
    if name == "ubyte":
        return "uint8_t"
    if name == "char":
        return "char"
    if name == "short":
        return "int16_t"
    if name == "ushort":
        return "uint16_t"
    if name == "int":
        return "int32_t"
    if name == "uint":
        return "uint32_t"
    if name == "long":
        return "int64_t"
    if name == "ulong":
        return "uint64_t"
    if name == "ptr_int":
        return "intptr_t"
    if name == "ptr_uint":
        return "uintptr_t"
    if name == "float":
        return "float"
    if name == "double":
        return "double"
    if name == "void":
        return "void"
    if name == "cstr":
        return "const char*"
    if name == "vec2" or name == "ivec2":
        return strings.join_two("mt_", name)
    if name == "vec3" or name == "ivec3":
        return strings.join_two("mt_", name)
    if name == "vec4" or name == "ivec4":
        return strings.join_two("mt_", name)
    if name == "mat3" or name == "mat4":
        return strings.join_two("mt_", name)
    if name == "quat":
        return strings.join_two("mt_", name)
    fatal(c"c_backend: unsupported primitive type")


## Render a function-pointer declarator: `ret_type (*noname)(int32_t, int32_t)` or
## `ret_type (*name)(int32_t, int32_t)`.  When `name` is empty, produces the
## "type only" form used by `c_type`; otherwise produces the full declaration.
public function c_fn_ptr_declarator(t: types.Type, name: str) -> str:
    match t:
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            var buf = string.String.create()
            unsafe:
                buf.append(c_type(read(fnt_ft.return_type)))
            if name.len == 0:
                buf.append(" (*)(")
            else:
                buf.append(" (*")
                buf.append(name)
                buf.append(")(")
            var i: ptr_uint = 0
            while i < fnt_ft.params.len:
                if i > 0:
                    buf.append(", ")
                unsafe:
                    buf.append(c_type(read(fnt_ft.params.data + i)))
                # The host's `Types::Function#params` are named Parameters, so
                # its declarators carry the names (`int32_t (*f)(int32_t x)`).
                var pname = ""
                if i < fnt_ft.param_names.len:
                    unsafe:
                        pname = read(fnt_ft.param_names.data + i)
                if pname.len > 0:
                    buf.append(" ")
                    buf.append(pname)
                i += 1
            if fnt_ft.variadic:
                if fnt_ft.params.len > 0:
                    buf.append(", ")
                buf.append("...")
            if fnt_ft.params.len == 0 and not fnt_ft.variadic:
                buf.append("void")
            buf.append(")")
            return buf.as_str()
        _:
            fatal(c"c_backend: c_fn_ptr_declarator called on non-function type")


## A struct/variant field declaration: a void-typed field materializes as a
## `uint8_t` placeholder (the host's `c_field_decl`), since C forbids
## `void` members (`WorkState[void]`, `Result[void, E].success`).
function c_field_decl(t: types.Type, name: str) -> str:
    if is_void_type(t):
        return strings.join_three("uint8_t ", name, "")
    return c_decl(t, name)


## A C declaration `TYPE NAME`.  Array types place the length after the name
## (`int32_t xs[3]`); everything else in Phase 3 is a plain `TYPE NAME`.
public function c_decl(t: types.Type, name: str) -> str:
    if is_array_type(t):
        let inner_name = if name.len > 0 and name.byte_at(0) == '*': strings.join_three("(", name, ")") else: name
        let elem_t = array_element_type(t)
        # When the element is itself an array, emit correct C multi-dimensional
        # syntax with the OUTER dimension first: `array[array[float, M], N]`
        # declares as `float name[N][M]` (N rows of M), matching row-major
        # indexing `name[row][col]` and the Ruby backend.
        if is_array_type(elem_t):
            return c_decl(elem_t, strings.join_four(inner_name, "[", long_to_str(array_length(t)), "]"))
        # Array of function pointers needs the array declarator inside the
        # parenthesized name: `void (*slots[16])(int32_t)`, not
        # `void (*)(int32_t) slots[16]`.  A proc element is a plain struct value
        # (`mt_proc_x items[2]`).
        match elem_t:
            types.Type.ty_function as ef:
                let ef_ft = unsafe: read(ef.payload)
                if ef_ft.is_proc:
                    return strings.join_six(c_type(elem_t), " ", inner_name, "[", long_to_str(array_length(t)), "]")
                return c_fn_ptr_declarator(
                    elem_t,
                    strings.join_four(inner_name, "[", long_to_str(array_length(t)), "]"),
                )
            _:
                pass
        return strings.join_six(c_type(elem_t), " ", inner_name, "[", long_to_str(array_length(t)), "]")
    # Function-pointer types need declarator syntax: `ret_type (*name)(...)`.
    # A proc type is the synthesized `mt_proc_<sig>` struct (a plain value).
    # Pointer/reference types: `T*` instead of `ptr_T`.
    # Generic variants: build `name_type0_type1_...` directly.
    match t:
        types.Type.ty_function as f:
            let f_ft = unsafe: read(f.payload)
            if f_ft.is_proc:
                return strings.join_three(c_type(t), " ", name)
            return c_fn_ptr_declarator(t, name)
        types.Type.ty_nullable as nl:
            # A nullable function pointer (`fn(...)?`) lowers to a plain function
            # pointer, which needs declarator syntax `ret (*name)(...)` — the
            # generic fallthrough would wrongly emit `ret (*)(...) name`.  A proc
            # value is a struct and takes the ordinary value-optional path.
            let nbase = unsafe: read(nl.base)
            match nbase:
                types.Type.ty_function as nf:
                    let nf_payload = unsafe: read(nf.payload)
                    if not nf_payload.is_proc:
                        return c_fn_ptr_declarator(nbase, name)
                _:
                    pass
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if (g_bp.name == "ptr" or g_bp.name == "own" or g_bp.name == "ref") and g_bp.args.len >= 1:
                let inner = unsafe: read(g_bp.args.data + (g_bp.args.len - 1))
                if is_array_type(inner):
                    return c_decl(inner, strings.join_two("*", name))
                let base = c_type(inner)
                return strings.join_three(base, " *", name)
            if g_bp.name == "const_ptr" and g_bp.args.len == 1:
                let inner = unsafe: read(g_bp.args.data + 0)
                if is_array_type(inner):
                    return strings.join_two("const ", c_decl(inner, strings.join_two("*", name)))
                let base = c_type(inner)
                return strings.join_four("const ", base, "*", name)
            if g_bp.name == "str_buffer" and g_bp.args.len >= 1:
                let c_name = strings.join_three(
                    "mt_str_buffer_",
                    naming.type_c_key(unsafe: read(g_bp.args.data + 0)),
                    "",
                )
                return strings.join_three(c_name, " ", name)
            return strings.join_three(generic_c_type(g_bp.name, g_bp.args), " ", name)
        _:
            pass
    return strings.join_three(c_type(t), " ", name)

# =============================================================================
#  Enum emission (mirrors c_backend/type_declaration.rb emit_enum)
# =============================================================================

public function emit_enums_block(e: ref[Emitter], program: ir.Program) -> void:
    var i: ptr_uint = 0
    while i < program.enums.len:
        unsafe:
            emit_enum(e, read(program.enums.data + i))
        emit_line(e, "")
        i += 1


function emit_enum(e: ref[Emitter], enum_decl: ir.EnumDecl) -> void:
    emit_line(
        e,
        strings.join_four(
            "typedef ",
            c_type(enum_decl.backing_type),
            " ",
            strings.join_two(enum_decl.linkage_name, ";"),
        ),
    )
    if enum_decl.members.len == 0:
        return
    emit_line(e, "enum {")
    var i: ptr_uint = 0
    while i < enum_decl.members.len:
        unsafe:
            let m = read(enum_decl.members.data + i)
            let suffix = if i == enum_decl.members.len - 1: "" else: ","
            emit_line(e, strings.join_six("  ", m.linkage_name, " = ", render_expr(e, m.value), suffix, ""))
        i += 1
    emit_line(e, "};")

# =============================================================================
#  Struct emission (mirrors c_backend/type_declaration.rb emit_struct)
# =============================================================================

public function emit_struct(e: ref[Emitter], s: ir.StructDecl) -> void:
    emit_line(e, strings.join_three("struct ", s.linkage_name, " {"))
    var i: ptr_uint = 0
    while i < s.fields.len:
        unsafe:
            let f = read(s.fields.data + i)
            emit_line(e, strings.join_four("  ", c_field_decl(f.ty, c_safe_field_name(f.name)), ";", ""))
        i += 1
    emit_line(e, struct_closer(s.packed, s.alignment))


## The closing line of a struct definition, carrying GNU-style layout
## attributes for `@[packed]` / `@[align(N)]` declarations — `};`,
## `} __attribute__((packed));`, `} __attribute__((aligned(16)));`, or the
## combined `} __attribute__((packed, aligned(8)));` — matching Ruby's
## rendering exactly.
function struct_closer(packed: bool, alignment: int) -> str:
    if packed and alignment > 0:
        return strings.join_three("} __attribute__((packed, aligned(", long_to_str(long<-alignment), ")));")
    if packed:
        return "} __attribute__((packed));"
    if alignment > 0:
        return strings.join_three("} __attribute__((aligned(", long_to_str(long<-alignment), ")));")
    return "};"


public function emit_union(e: ref[Emitter], u: ir.UnionDecl) -> void:
    emit_line(e, strings.join_three("union ", u.linkage_name, " {"))
    var i: ptr_uint = 0
    while i < u.fields.len:
        unsafe:
            let f = read(u.fields.data + i)
            emit_line(e, strings.join_four("  ", c_field_decl(f.ty, c_safe_field_name(f.name)), ";", ""))
        i += 1
    emit_line(e, "};")


## Emit SoA (Structure-of-Arrays) struct definitions for every SoA type used in
## the program.  Each SoA struct has an array member per field of the element
## struct, e.g. `mt_soa_Point_4 { float x[4]; float y[4]; float z[4]; }`.
public function emit_soa_types(e: ref[Emitter], funcs: span[ir.Function], program: ir.Program) -> void:
    var seen = map_mod.Map[str, bool].create()
    # Collect SoA types from function signatures, local types, and struct fields.
    var fi: ptr_uint = 0
    while fi < funcs.len:
        unsafe:
            collect_soa_from_function(e, read(funcs.data + fi), ref_of(seen), program)
        fi += 1
    # Also check struct fields and variants for SoA types.
    var svi: ptr_uint = 0
    while svi < program.structs.len:
        unsafe:
            let s = read(program.structs.data + svi)
            var sfi: ptr_uint = 0
            while sfi < s.fields.len:
                collect_soa_from_type(e, read(s.fields.data + sfi).ty, ref_of(seen), program)
                sfi += 1
        svi += 1


## Emit a single SoA struct definition.
function emit_one_soa(e: ref[Emitter], elem_struct_name: str, count_str: str, structs: span[ir.StructDecl]) -> void:
    let soa_name = strings.join_four("mt_soa_", elem_struct_name, "_", count_str)
    emit_line(e, strings.join_three("typedef struct ", soa_name, " {"))
    var svi: ptr_uint = 0
    while svi < structs.len:
        unsafe:
            let s = read(structs.data + svi)
            if s.linkage_name == elem_struct_name:
                var sfi: ptr_uint = 0
                while sfi < s.fields.len:
                    let f = read(s.fields.data + sfi)
                    var decl_buf = string.String.create()
                    decl_buf.append("  ")
                    decl_buf.append(c_type(f.ty))
                    decl_buf.append(" ")
                    decl_buf.append(c_safe_field_name(f.name))
                    decl_buf.append("[")
                    decl_buf.append(count_str)
                    decl_buf.append("];")
                    emit_line(e, decl_buf.as_str())
                    sfi += 1
        svi += 1
    emit_line(e, strings.join_three("} ", soa_name, ";"))
    emit_line(e, "")


## Register an SoA type if it hasn't been emitted yet, keyed by its C name.
function register_soa(e: ref[Emitter], elem_c_name: str, count_str: str, seen: ref[map_mod.Map[str, bool]]) -> bool:
    let key = strings.join_three(elem_c_name, "_", count_str)
    if seen.contains(key):
        return false
    seen.set(key, true)
    return true


## Walk a function's IR and register every SoA type found.
function collect_soa_from_function(
    e: ref[Emitter],
    func: ir.Function,
    seen: ref[map_mod.Map[str, bool]],
    program: ir.Program,
) -> void:
    collect_soa_from_type(e, func.return_type, seen, program)
    var pi: ptr_uint = 0
    while pi < func.params.len:
        unsafe:
            collect_soa_from_type(e, read(func.params.data + pi).ty, seen, program)
        pi += 1
    collect_soa_from_stmts(e, func.body, seen, program)


## Walk statements looking for SoA types (local decls, assignments, returns).
function collect_soa_from_stmts(
    e: ref[Emitter],
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    program: ir.Program,
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            match read(body.data + i):
                ir.Stmt.stmt_local as loc:
                    collect_soa_from_type(e, loc.ty, seen, program)
                ir.Stmt.stmt_assignment as a:
                    collect_soa_from_type(e, expr_result_type(a.target), seen, program)
                ir.Stmt.stmt_return as r:
                    let v = r.value else:
                        i += 1
                        continue
                    collect_soa_from_type(e, expr_result_type(v), seen, program)
                ir.Stmt.stmt_if as ifs:
                    collect_soa_from_stmts(e, ifs.then_body, seen, program)
                    let soa_eb = else_stmts_or_empty(ifs.else_body)
                    if soa_eb.len > 0:
                        collect_soa_from_stmts(e, soa_eb, seen, program)
                ir.Stmt.stmt_while as w:
                    collect_soa_from_stmts(e, w.body, seen, program)
                ir.Stmt.stmt_for as fs:
                    collect_soa_from_stmts(e, fs.body, seen, program)
                _:
                    pass
        i += 1


## Register an SoA type from a types.Type if it is `ty_generic(name="SoA", ...)`.
function collect_soa_from_type(
    e: ref[Emitter],
    ty: types.Type,
    seen: ref[map_mod.Map[str, bool]],
    program: ir.Program,
) -> void:
    match ty:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "SoA" and g_bp.args.len >= 2:
                let elem_ty = unsafe: read(g_bp.args.data + 0)
                let count_ty = unsafe: read(g_bp.args.data + 1)
                let elem_c_name = soa_element_c_name(elem_ty)
                let count_str = naming.type_c_key(count_ty)
                if elem_c_name.len > 0 and register_soa(e, elem_c_name, count_str, seen):
                    emit_one_soa(e, elem_c_name, count_str, program.structs)
            # Recurse into child types
            if g_bp.args.len > 0:
                var ai: ptr_uint = 0
                while ai < g_bp.args.len:
                    collect_soa_from_type(e, unsafe: read(g_bp.args.data + ai), seen, program)
                    ai += 1
        types.Type.ty_named:
            pass
        _:
            pass


## The C struct name for the element type of an SoA.  For a named struct like
## `Point`, the element type resolves to its qualified C name.
function soa_element_c_name(ty: types.Type) -> str:
    match ty:
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            match n_np.linkage_name:
                Option.some as linked:
                    return linked.value
                Option.none:
                    pass
            if n_np.module_name.len > 0:
                return base_type_c_name(n_np.module_name, n_np.name)
            return n_np.name
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            return base_type_c_name(im_bp.module_name, im_bp.name)
        _:
            return c_type(ty)


## True when any arm of a variant carries payload fields (so a `__data` union and
## a `.data` member are needed).
function variant_has_payload(vd: ir.VariantDecl) -> bool:
    var i: ptr_uint = 0
    while i < vd.arms.len:
        unsafe:
            if read(vd.arms.data + i).fields.len > 0:
                return true
        i += 1
    return false


## Forward typedefs for a variant: the outer tagged struct plus one per payload
## arm (no-payload arms have no payload struct).  Mirrors emit_forward_declarations.
public function emit_variant_forward(e: ref[Emitter], vd: ir.VariantDecl) -> void:
    emit_line(
        e,
        strings.join_three(
            "typedef struct ",
            vd.linkage_name,
            strings.join_two(" ", strings.join_two(vd.linkage_name, ";")),
        ),
    )
    var i: ptr_uint = 0
    while i < vd.arms.len:
        unsafe:
            let arm = read(vd.arms.data + i)
            if arm.fields.len > 0:
                emit_line(
                    e,
                    strings.join_three(
                        "typedef struct ",
                        arm.linkage_name,
                        strings.join_two(" ", strings.join_two(arm.linkage_name, ";")),
                    ),
                )
        i += 1


## Emit a variant type: per-arm payload structs, the `_kind` discriminant enum,
## the `__data` union, and the outer tagged struct.  Mirrors Ruby's emit_variant.
## Append a trailing underscore to C keywords used as field/member names so
## the generated code compiles (e.g. `sizeof` → `sizeof_`, `switch` → `switch_`).
public function c_safe_field_name(name: str) -> str:
    if (
        name == "sizeof" or name == "switch" or name == "union" or name == "struct" or name == "enum"
        or name == "register" or name == "volatile" or name == "const" or name == "restrict"
        or name == "auto" or name == "extern" or name == "static" or name == "typedef"
        or name == "int" or name == "float" or name == "double" or name == "char"
        or name == "short" or name == "long" or name == "void" or name == "bool"
        or name == "default" or name == "case" or name == "break" or name == "continue"
        or name == "return" or name == "if" or name == "else" or name == "while"
        or name == "for" or name == "do" or name == "goto"
    ):
        return strings.join_two(name, "_")
    return name


public function emit_variant(e: ref[Emitter], vd: ir.VariantDecl) -> void:
    let outer_c = vd.linkage_name

    # Per-arm payload structs
    var i: ptr_uint = 0
    while i < vd.arms.len:
        unsafe:
            let arm = read(vd.arms.data + i)
            if arm.fields.len > 0:
                emit_line(e, strings.join_three("struct ", arm.linkage_name, " {"))
                var fi: ptr_uint = 0
                while fi < arm.fields.len:
                    let f = read(arm.fields.data + fi)
                    if not is_void_type(f.ty) and c_type(f.ty) == outer_c:
                        emit_line(
                            e,
                            strings.join_four(
                                "  ",
                                c_decl(f.ty, strings.join_two("*", c_safe_field_name(f.name))),
                                ";",
                                "",
                            ),
                        )
                    else:
                        emit_line(e, strings.join_four("  ", c_field_decl(f.ty, c_safe_field_name(f.name)), ";", ""))
                    fi += 1
                emit_line(e, "};")
                emit_line(
                    e,
                    strings.join_three(
                        "typedef struct ",
                        arm.linkage_name,
                        strings.join_two(" ", strings.join_two(arm.linkage_name, ";")),
                    ),
                )
        i += 1

    # Kind enum
    emit_line(e, strings.join_three("typedef int32_t ", outer_c, "_kind;"))
    if vd.arms.len > 0:
        emit_line(e, "enum {")
        i = 0
        while i < vd.arms.len:
            unsafe:
                let arm = read(vd.arms.data + i)
                let suffix = if i == vd.arms.len - 1: "" else: ","
                emit_line(
                    e,
                    strings.join_six(
                        "  ",
                        outer_c,
                        "_kind_",
                        arm.name,
                        strings.join_three(" = ", ptr_uint_to_str(i), suffix),
                        "",
                    ),
                )
            i += 1
        emit_line(e, "};")

    # Data union (only if at least one arm has payload)
    if variant_has_payload(vd):
        emit_line(e, strings.join_three("union ", outer_c, "__data {"))
        i = 0
        while i < vd.arms.len:
            unsafe:
                let arm = read(vd.arms.data + i)
                if arm.fields.len > 0:
                    emit_line(
                        e,
                        strings.join_six("  struct ", arm.linkage_name, " ", c_safe_field_name(arm.name), ";", ""),
                    )
            i += 1
        emit_line(e, "};")

    # Outer tagged struct
    emit_line(e, strings.join_three("struct ", outer_c, " {"))
    emit_line(e, strings.join_three("  ", outer_c, "_kind kind;"))
    if variant_has_payload(vd):
        emit_line(e, strings.join_three("  union ", outer_c, "__data data;"))
    emit_line(e, "};")


## Order struct definitions so a struct that embeds another (by value) is emitted
## after its dependency.  Depth-first post-order over struct-typed fields.
public function topo_sort_structs(structs: span[ir.StructDecl]) -> vec.Vec[ir.StructDecl]:
    var by_linkage = map_mod.Map[str, ptr_uint].create()
    var i: ptr_uint = 0
    while i < structs.len:
        unsafe:
            by_linkage.set(read(structs.data + i).linkage_name, i)
        i += 1
    var visited = map_mod.Map[str, bool].create()
    var result = vec.Vec[ir.StructDecl].create()
    i = 0
    while i < structs.len:
        topo_visit_struct(structs, i, ref_of(by_linkage), ref_of(visited), ref_of(result))
        i += 1
    return result


function topo_visit_struct(
    structs: span[ir.StructDecl],
    index: ptr_uint,
    by_linkage: ref[map_mod.Map[str, ptr_uint]],
    visited: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[ir.StructDecl]],
) -> void:
    var s: ir.StructDecl
    unsafe:
        s = read(structs.data + index)
    if visited.contains(s.linkage_name):
        return
    visited.set(s.linkage_name, true)
    var i: ptr_uint = 0
    while i < s.fields.len:
        unsafe:
            let f = read(s.fields.data + i)
            match struct_field_linkage(f.ty):
                Option.some as dep:
                    let dep_idx = by_linkage.get(dep.value)
                    if dep_idx != null:
                        topo_visit_struct(structs, read(dep_idx), by_linkage, visited, result)
                Option.none:
                    pass
        i += 1
    result.push(s)


function struct_field_linkage(ty: types.Type) -> Option[str]:
    match ty:
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            return Option[str].some(value = base_type_c_name(im_bp.module_name, im_bp.name))
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            # A nested struct embeds via its parent-qualified linkage name.
            match n_np.linkage_name:
                Option.some as linked:
                    return Option[str].some(value = linked.value)
                Option.none:
                    return Option[str].none
        _:
            return Option[str].none

# =============================================================================
#  Combined struct + variant topological ordering
#
#  A struct may embed a variant by value (e.g. `ir.Field { ty: Type }`) and a
#  variant arm may embed a struct by value (e.g. `Option[String]`), so their C
#  full definitions must be emitted in a single dependency order rather than
#  structs-then-variants or vice versa.  Pointer / ref / span fields need only a
#  forward declaration and so are not dependencies; array and value-nullable
#  fields embed their element by value and are.
# =============================================================================

## One aggregate type to emit: `kind` 0 = struct, 1 = generic variant,
## 2 = program variant; `index` selects it within its source collection.
struct TypeNode:
    key: str
    kind: ubyte
    index: ptr_uint


## The C name of the aggregate type a field embeds by value, or none for
## pointer-like fields (which need only a forward declaration).
function by_value_dep_key(ty: types.Type) -> Option[str]:
    match ty:
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            # A proc value embeds the synthesized closure struct by value.
            if fnt_ft.is_proc:
                return Option[str].some(value = naming.proc_type_c_name(ty))
            return Option[str].none
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            match n_np.linkage_name:
                Option.some as linked:
                    return Option[str].some(value = linked.value)
                Option.none:
                    pass
            if n_np.module_name.len > 0:
                return Option[str].some(value = base_type_c_name(n_np.module_name, n_np.name))
            return Option[str].some(value = n_np.name)
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            # The dependency key must equal the C name `c_type` renders, or a
            # by-value embedder can be ordered before the type it embeds.
            let base = base_type_c_name(im_bp.module_name, im_bp.name)
            if im_bp.args.len == 0:
                return Option[str].some(value = base)
            var buf = string.String.from_str(base)
            var ai: ptr_uint = 0
            while ai < im_bp.args.len:
                buf.push_byte('_')
                buf.append(naming.type_c_key(unsafe: read(im_bp.args.data + ai)))
                ai += 1
            return Option[str].some(value = buf.as_str())
        types.Type.ty_nullable as nl:
            unsafe:
                let base = read(nl.base)
                if is_pointer_like_for_nullable(base):
                    return Option[str].none
                return Option[str].some(value = strings.join_two("mt_opt_", naming.type_c_key(base)))
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "array" and g_bp.args.len >= 1:
                return by_value_dep_key(unsafe: read(g_bp.args.data + 0))
            # `str_buffer[N]` is embedded by value (`mt_str_buffer_N field;`), so
            # a struct field of that type depends on the full str_buffer struct
            # definition being ordered first.
            if g_bp.name == "str_buffer" and g_bp.args.len >= 1:
                return Option[str].some(value = strings.join_three(
                    "mt_str_buffer_",
                    naming.type_c_key(unsafe: read(g_bp.args.data + 0)),
                    "",
                ))
            # Pointer-like generics need only a forward declaration, not a
            # by-value dependency.
            if (
                g_bp.name == "ptr" or g_bp.name == "const_ptr" or g_bp.name == "own" or g_bp.name == "ref"
                or g_bp.name == "span" or g_bp.name == "const_span" or g_bp.name == "atomic"
                or g_bp.name == "SoA"
            ):
                return Option[str].none
            # Task[T] IS a by-value aggregate — the Task struct embeds `value:
            # T` and other vtable fields, so it must be ordered behind T's
            # definition.  The Task struct itself is also a dependency target
            # for variants that embed Task instances by value.
            if g_bp.name == "Task" and g_bp.args.len >= 1:
                return Option[str].some(value = strings.join_three(
                    "mt_task_",
                    naming.type_c_key(unsafe: read(g_bp.args.data + 0)),
                    "",
                ))
            # A generic variant instance embedded by value (e.g.
            # `Option[span[str]]` → `Option_span_str`): it depends on the concrete
            # instance's full definition being ordered first.  Uses the same name
            # `generic_c_type` emits so the topo edge matches the emitted type.
            if g_bp.args.len > 0:
                return Option[str].some(value = generic_c_type(g_bp.name, g_bp.args))
            return Option[str].none
        types.Type.ty_tuple:
            return Option[str].some(value = naming.tuple_type_c_name(ty))
        # An event field embeds the event's runtime struct by value, so the
        # struct must be ordered behind the runtime definition (`c_type` renders
        # the same linkage name).
        types.Type.ty_event as ev:
            let ev_bp = unsafe: read(ev.payload)
            return Option[str].some(value = ev_bp.linkage_name)
        # A match-arm payload binding (`Result[T, E].success as p`) is typed as
        # the arm-payload struct (`<variant>_success`) and embeds it by value —
        # e.g. an async frame field spilling the binding across an await.  The
        # arm name is registered as an alias of the owning variant node
        # (`register_variant_arm_aliases`), so this edge orders the variant's
        # full definition first.
        types.Type.ty_variant_arm_payload as ap:
            return Option[str].some(value = unsafe: read(ap.payload).c_name)
        _:
            return Option[str].none


function collect_field_deps(fields: span[ir.Field], deps: ref[vec.Vec[str]]) -> void:
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            match by_value_dep_key(read(fields.data + i).ty):
                Option.some as dep:
                    deps.push(dep.value)
                Option.none:
                    pass
        i += 1


function collect_variant_deps(vd: ir.VariantDecl, deps: ref[vec.Vec[str]]) -> void:
    var i: ptr_uint = 0
    while i < vd.arms.len:
        unsafe:
            collect_field_deps(read(vd.arms.data + i).fields, deps)
        i += 1


## Register each payload-bearing arm's C struct name (`<variant>_<arm>`) as an
## alias in `by_key` that points to the owning variant's node index, so a
## by-value dependency on the arm-payload struct (e.g. an async frame field for a
## `Result.success as p` binding, typed `<Variant>_success`) resolves to the
## whole variant node.  The variant defines the payload struct, so ordering the
## variant first guarantees the payload struct is complete before the embedder.
function register_variant_arm_aliases(vd: ir.VariantDecl, by_key: ref[map_mod.Map[str, ptr_uint]]) -> void:
    let owner_idx_ptr = by_key.get(vd.linkage_name)
    if owner_idx_ptr == null:
        return
    let owner_idx = unsafe: read(owner_idx_ptr)
    var i: ptr_uint = 0
    while i < vd.arms.len:
        unsafe:
            let arm = read(vd.arms.data + i)
            if arm.fields.len > 0 and not by_key.contains(arm.linkage_name):
                by_key.set(arm.linkage_name, owner_idx)
        i += 1


function type_node_deps(
    node: TypeNode,
    structs: span[ir.StructDecl],
    gen_variants: ref[vec.Vec[ir.VariantDecl]],
    program_variants: span[ir.VariantDecl],
    opt_structs: ref[vec.Vec[OptionStructEntry]],
    task_elements: ref[map_mod.Map[str, types.Type]],
    tuple_types: vec.Vec[types.Type],
) -> vec.Vec[str]:
    var deps = vec.Vec[str].create()
    if node.kind == 0:
        unsafe:
            collect_field_deps(read(structs.data + node.index).fields, ref_of(deps))
    else if node.kind == 1:
        let gv_ptr = gen_variants.get(node.index) else:
            return deps
        collect_variant_deps(unsafe: read(gv_ptr), ref_of(deps))
    else if node.kind == 2:
        unsafe:
            collect_variant_deps(read(program_variants.data + node.index), ref_of(deps))
    else if node.kind == 3:
        let opt_ptr = opt_structs.get(node.index) else:
            return deps
        unsafe:
            collect_field_deps(read(opt_ptr).decl.fields, ref_of(deps))
    else if node.kind == 4:
        # Task struct depends on its element type (e.g. Task[Result[X,E]]
        # must come after Result[X,E]).
        let te_ptr = task_elements.get(node.key)
        if te_ptr != null:
            match by_value_dep_key(unsafe: read(te_ptr)):
                Option.some as dep:
                    deps.push(dep.value)
                Option.none:
                    pass
    else if node.kind == 5:
        # A tuple struct embeds its element types by value.
        let tuple_ptr = tuple_types.get(node.index) else:
            return deps
        match unsafe: read(tuple_ptr):
            types.Type.ty_tuple as tup:
                let tup_bp = unsafe: read(tup.payload)
                var ti: ptr_uint = 0
                while ti < tup_bp.elements.len:
                    match by_value_dep_key(unsafe: read(tup_bp.elements.data + ti)):
                        Option.some as dep:
                            deps.push(dep.value)
                        Option.none:
                            pass
                    ti += 1
            _:
                pass
    return deps


public function topo_sort_types(
    structs: span[ir.StructDecl],
    gen_variants: ref[vec.Vec[ir.VariantDecl]],
    program_variants: span[ir.VariantDecl],
    opt_structs: ref[vec.Vec[OptionStructEntry]],
    task_seen: ref[map_mod.Map[str, bool]],
    task_elements: ref[map_mod.Map[str, types.Type]],
    tuple_types: vec.Vec[types.Type],
) -> vec.Vec[TypeNode]:
    var nodes = vec.Vec[TypeNode].create()
    var by_key = map_mod.Map[str, ptr_uint].create()
    var i: ptr_uint = 0
    while i < structs.len:
        let key = unsafe: read(structs.data + i).linkage_name
        by_key.set(key, nodes.len())
        nodes.push(TypeNode(key = key, kind = 0, index = i))
        i += 1
    i = 0
    while i < gen_variants.len():
        let gv_ptr = gen_variants.get(i) else:
            break
        let key = unsafe: read(gv_ptr).linkage_name
        by_key.set(key, nodes.len())
        nodes.push(TypeNode(key = key, kind = 1, index = i))
        i += 1
    i = 0
    while i < program_variants.len:
        let key = unsafe: read(program_variants.data + i).linkage_name
        by_key.set(key, nodes.len())
        nodes.push(TypeNode(key = key, kind = 2, index = i))
        i += 1
    i = 0
    while i < opt_structs.len():
        let os_ptr = opt_structs.get(i) else:
            break
        let key = unsafe: read(os_ptr).decl.linkage_name
        by_key.set(key, nodes.len())
        nodes.push(TypeNode(key = key, kind = 3, index = i))
        i += 1

    # Tuple struct nodes (kind 5) so a variant/struct that embeds a tuple by
    # value (e.g. `Option[(str, str)]`) is ordered behind the tuple definition.
    i = 0
    while i < tuple_types.len():
        let t_ptr = tuple_types.get(i) else:
            break
        let key = naming.tuple_type_c_name(unsafe: read(t_ptr))
        by_key.set(key, nodes.len())
        nodes.push(TypeNode(key = key, kind = 5, index = i))
        i += 1

    # Register each variant's per-arm payload struct name as an alias pointing
    # back to the owning variant node.  A struct that embeds an arm-payload
    # struct by value (e.g. an async frame field `Result[T,E].success as p`
    # binding, typed as `<Variant>_success`) then creates a dependency edge to
    # the variant node, so the whole variant — which defines the payload struct —
    # is ordered first.  Without this the frame struct can precede the payload
    # struct definition, yielding a C "field has incomplete type" error.
    i = 0
    while i < gen_variants.len():
        let gv_ptr = gen_variants.get(i) else:
            break
        register_variant_arm_aliases(unsafe: read(gv_ptr), ref_of(by_key))
        i += 1
    i = 0
    while i < program_variants.len:
        register_variant_arm_aliases(unsafe: read(program_variants.data + i), ref_of(by_key))
        i += 1

    # Add Task struct nodes (kind 4) so they participate in topological
    # ordering alongside regular structs and variants.  A Task struct
    # depends on its element type: Task[Result[X,E]] must come after
    # Result[X,E], and Option[Task[X]]_some must come after Task[X].
    var task_keys = vec.Vec[str].create()
    var task_indices = map_mod.Map[str, ptr_uint].create()
    var tk = task_seen.keys()
    while true:
        let tkp = tk.next() else:
            break
        let tname = unsafe: read(tkp)
        if not by_key.contains(tname):
            task_indices.set(tname, nodes.len())
            task_keys.push(tname)
            by_key.set(tname, nodes.len())
            nodes.push(TypeNode(key = tname, kind = 4, index = task_keys.len() - 1))
    var visited = map_mod.Map[str, bool].create()
    var result = vec.Vec[TypeNode].create()
    i = 0
    while i < nodes.len():
        topo_visit_type(
            ref_of(nodes),
            i,
            structs,
            gen_variants,
            program_variants,
            opt_structs,
            task_elements,
            tuple_types,
            ref_of(by_key),
            ref_of(visited),
            ref_of(result),
        )
        i += 1
    return result


function topo_visit_type(
    nodes: ref[vec.Vec[TypeNode]],
    index: ptr_uint,
    structs: span[ir.StructDecl],
    gen_variants: ref[vec.Vec[ir.VariantDecl]],
    program_variants: span[ir.VariantDecl],
    opt_structs: ref[vec.Vec[OptionStructEntry]],
    task_elements: ref[map_mod.Map[str, types.Type]],
    tuple_types: vec.Vec[types.Type],
    by_key: ref[map_mod.Map[str, ptr_uint]],
    visited: ref[map_mod.Map[str, bool]],
    result: ref[vec.Vec[TypeNode]],
) -> void:
    var node: TypeNode
    let node_ptr = nodes.get(index) else:
        return
    unsafe:
        node = read(node_ptr)
    if visited.contains(node.key):
        return
    visited.set(node.key, true)
    let deps = type_node_deps(node, structs, gen_variants, program_variants, opt_structs, task_elements, tuple_types)
    var di: ptr_uint = 0
    while di < deps.len():
        let dep_ptr = deps.get(di) else:
            break
        unsafe:
            let dep_idx = by_key.get(read(dep_ptr))
            if dep_idx != null:
                topo_visit_type(
                    nodes,
                    read(dep_idx),
                    structs,
                    gen_variants,
                    program_variants,
                    opt_structs,
                    task_elements,
                    tuple_types,
                    by_key,
                    visited,
                    result,
                )
        di += 1
    result.push(node)


## In multi-unit library builds, non-public module helpers stay hidden from the
## dynamic symbol table while remaining callable across the package's own
## translation units.  `@[export]` (and `@[link_name]` wrappers) stay visible.
public function function_visibility_hidden(
    unit_mode: bool,
    export_public: bool,
    public_export: bool,
    attrs: Option[ir.FunctionAttributes],
) -> bool:
    if not unit_mode or not export_public:
        return false
    if public_export:
        return false
    match attrs:
        Option.some as a:
            return not a.value.exported
        Option.none:
            return true


## `export_public` keeps a `public` top-level function's symbol external (the
## host's library intent); executables keep every non-entry function `static`.
public function function_signature(func: ir.Function, export_public: bool, force_external: bool) -> str:
    return function_signature_with_visibility(func, export_public, force_external, false)


## Function declaration with an optional hidden-visibility prefix for
## multi-unit library builds.
public function function_signature_with_visibility(
    func: ir.Function,
    export_public: bool,
    force_external: bool,
    hidden: bool,
) -> str:
    let prefix = if func.entry_point or force_external or (export_public and func.public_export): "" else: "static "
    var buf = string.String.create()
    buf.append(prefix)
    if hidden:
        buf.append("__attribute__((visibility(\"hidden\"))) ")
    let params = function_params(func)
    # A function returning `array[T, N]` cannot return it by value in C; it is
    # lowered to a `void` function with a leading `T (*__mt_out)[N]` out-param
    # (mirrors Ruby's c_function_declaration / array_out_param_decl).
    if is_array_type(func.return_type):
        buf.append("void ")
        buf.append(func.linkage_name)
        buf.append("(")
        buf.append(params)
        buf.append(")")
    else:
        let decl = function_declarator(func.return_type, func.linkage_name, params)
        buf.append(decl)
    return buf.as_str()


## C declarator for a function with the given return type, name, and rendered
## parameter list.  Function-pointer returns need the name inside the
## parenthesized declarator (`void (*f(void))(int)`), while ordinary returns
## keep the plain `TYPE name(params)` spelling.
function function_declarator(return_type: types.Type, name: str, params: str) -> str:
    match return_type:
        types.Type.ty_function as fnt:
            let fn_ft = unsafe: read(fnt.payload)
            if not fn_ft.is_proc:
                return c_fn_ptr_declarator(return_type, strings.join_four(name, "(", params, ")"))
        types.Type.ty_nullable as nl:
            let base = unsafe: read(nl.base)
            match base:
                types.Type.ty_function as fnt:
                    let fn_ft = unsafe: read(fnt.payload)
                    if not fn_ft.is_proc:
                        return c_fn_ptr_declarator(base, strings.join_four(name, "(", params, ")"))
                _:
                    pass
        _:
            pass
    var buf = string.String.create()
    buf.append(c_type(return_type))
    buf.append(" ")
    buf.append(name)
    buf.append("(")
    buf.append(params)
    buf.append(")")
    return buf.as_str()


## Prototype for an ordinary-module `external function` declaration.
public function external_function_signature(ext: ir.ExternalFunction) -> str:
    var params = string.String.create()
    var i: ptr_uint = 0
    while i < ext.params.len:
        if i > 0:
            params.append(", ")
        unsafe:
            let p = read(ext.params.data + i)
            params.append(c_decl(p.ty, p.linkage_name))
        i += 1
    if ext.variadic:
        if ext.params.len > 0:
            params.append(", ")
        params.append("...")
    else if ext.params.len == 0:
        params.append("void")
    var buf = string.String.create()
    buf.append("extern ")
    buf.append(function_declarator(ext.return_type, ext.c_name, params.as_str()))
    return buf.as_str()


## True when an array's element tree reaches a function/proc leaf.  Such an
## array needs the `const` inside the declarator (`RET (* const name[N])(…)`),
## which `c_decl` does not build, so array-parameter and checked-index helpers
## keep the mutable spelling for it.
public function array_leaf_is_function(t: types.Type) -> bool:
    match t:
        types.Type.ty_function:
            return true
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "array" and g_bp.args.len >= 1:
                return array_leaf_is_function(unsafe: read(g_bp.args.data + 0))
            return false
        _:
            return false


## A plain (non-pointer) array parameter is immutable in the language: the
## checker rejects writes through it.  Emitting a `const` element makes the C
## signature match, so passing a `const` module array no longer discards the
## qualifier.  Function-pointer leaves keep the mutable spelling (see
## `array_leaf_is_function`).
function array_param_is_const(t: types.Type) -> bool:
    return is_array_type(t) and not array_leaf_is_function(t)


function function_params(func: ir.Function) -> str:
    # Both the array out-param and the ordinary parameters are just declaration
    # text, so they go straight into one buffer: the intermediate `Vec[str]` was
    # never released and cost an allocation per function per emission.
    var buf = string.String.create()
    if is_array_type(func.return_type):
        buf.append(array_out_param_decl(func.return_type, "__mt_out"))
    var i: ptr_uint = 0
    while i < func.params.len:
        unsafe:
            let p = read(func.params.data + i)
            # A pointer-lowered parameter (e.g. an editable method receiver)
            # carries its base type with `pointer = true`; the `*` is added
            # here.  Mirrors Ruby's
            # `c_decl(param.pointer ? pointer_to(param.type) : param.type, ...)`
            # (a nil `pointer` — the async ctor params — is not a pointer).
            if buf.len > 0:
                buf.append(", ")
            let is_ptr = p.pointer.unwrap_or(false)
            let pty = if is_ptr: types.generic_type(name = "ptr", args = sp_elem(p.ty)) else: p.ty
            if not is_ptr and array_param_is_const(p.ty):
                buf.append("const ")
            buf.append(c_decl(pty, p.linkage_name))
        i += 1
    if buf.len == 0:
        return "void"
    return buf.as_str()


## The C declaration of an array out-parameter: `T (*name)[N]`.  Used for the
## synthetic `__mt_out` first parameter of an array-returning function.
function array_out_param_decl(t: types.Type, name: str) -> str:
    return c_decl(t, strings.join_three("(*", name, ")"))


## Low-level C attributes recorded for a top-level function, if any.
public function find_function_attributes(program: ir.Program, linkage_name: str) -> Option[ir.FunctionAttributes]:
    var i: ptr_uint = 0
    while i < program.function_attributes.len:
        unsafe:
            let attrs = read(program.function_attributes.data + i)
            if attrs.linkage_name == linkage_name:
                return Option[ir.FunctionAttributes].some(value = attrs)
        i += 1
    return Option[ir.FunctionAttributes].none


## True when an attribute-bearing function or its `@[link_name]` wrapper must
## have external C linkage instead of `static`.
public function function_attributes_force_external(attrs: Option[ir.FunctionAttributes]) -> bool:
    match attrs:
        Option.some as a:
            return a.value.exported or a.value.link_name.len > 0
        Option.none:
            return false


## Emit the exported forwarding wrapper for `@[link_name("...")]`.  The normal
## definition keeps its module-prefixed name for Milk Tea calls; the wrapper is
## the exact C ABI symbol requested by the user (boot assembly, runtime ABI
## shims, linker scripts).
public function emit_link_name_wrapper(
    e: ref[Emitter],
    func: ir.Function,
    wrapper_name: str,
) -> void:
    var wrapper = func
    wrapper.linkage_name = wrapper_name
    wrapper.entry_point = false
    wrapper.public_export = false
    var sig = function_signature(wrapper, false, true)
    emit_line(e, strings.join_three("__attribute__((used)) ", sig, " {"))
    var call = string.String.create()
    call.append(func.linkage_name)
    call.append("(")
    var first = true
    if is_array_type(func.return_type):
        call.append("__mt_out")
        first = false
    var pi: ptr_uint = 0
    while pi < func.params.len:
        unsafe:
            let p = read(func.params.data + pi)
            if not first:
                call.append(", ")
            call.append(p.linkage_name)
        first = false
        pi += 1
    call.append(")")
    if is_array_type(func.return_type) or types.is_void(func.return_type):
        emit_line(e, strings.join_three("  ", call.as_str(), ";"))
    else:
        emit_line(e, strings.join_three("  return ", call.as_str(), ";"))
    call.release()
    emit_line(e, "}")


function function_attribute_suffix(attrs: Option[ir.FunctionAttributes]) -> str:
    match attrs:
        Option.some as a:
            var parts = vec.Vec[string.String].create()
            if a.value.naked:
                parts.push(string.String.from_str("naked"))
            if a.value.interrupt:
                parts.push(string.String.from_str("interrupt"))
            if a.value.alignment > 0:
                var aligned = string.String.from_str("aligned(")
                aligned.append(ptr_uint_to_str(a.value.alignment))
                aligned.append(")")
                parts.push(aligned)
            if a.value.section.len > 0:
                var section = string.String.from_str("section(")
                section.append(c_string_literal(a.value.section))
                section.append(")")
                parts.push(section)
            if a.value.section.len > 0 or a.value.alignment > 0:
                # Keep the definition out-of-line and present so section/aligned
                # placement is honored instead of being inlined into a caller.
                parts.push(string.String.from_str("noinline"))
            parts.push(string.String.from_str("used"))
            if parts.len() == 0:
                parts.release()
                return ""
            var buf = string.String.create()
            buf.append("__attribute__((")
            var i: ptr_uint = 0
            while i < parts.len():
                if i > 0:
                    buf.append(", ")
                let part = parts.get(i) else:
                    break
                buf.append(unsafe: read(part).as_str())
                i += 1
            buf.append(")) ")
            var ri: ptr_uint = 0
            while ri < parts.len():
                let part = parts.get(ri) else:
                    break
                unsafe:
                    read(part).release()
                ri += 1
            parts.release()
            return buf.as_str()
        Option.none:
            return ""


public function emit_function(
    e: ref[Emitter],
    func: ir.Function,
    export_public: bool,
    force_external: bool,
    attrs: Option[ir.FunctionAttributes],
) -> void:
    e.used_labels.clear()
    collect_used_labels(func.body, ref_of(e.used_labels))
    e.current_fn_return_type = func.return_type
    e.current_fn_linkage = func.linkage_name
    e.current_fn_is_entry = func.entry_point
    e.array_call_temps = map_mod.Map[ptr_uint, str].create()
    let attr_prefix = function_attribute_suffix(attrs)
    let hidden = function_visibility_hidden(e.unit_mode, export_public, func.public_export, attrs)
    if attr_prefix.len > 0:
        var def_line = string.String.from_str(attr_prefix)
        def_line.append(function_signature_with_visibility(func, export_public, force_external, hidden))
        def_line.append(" {")
        emit_line(e, def_line.as_str())
    else:
        emit_line(
            e,
            strings.join_two(
                function_signature_with_visibility(func, export_public, force_external, hidden), " {"
            ),
        )
    # Debug profile: reserve one guard counter per loop and declare them all at
    # function scope, before any statement.  They must NOT be declared around
    # each loop: a CPS-async resume jumps into the loop body through a label,
    # which skips a declaration inside that block and leaves the counter
    # uninitialized.  `++counter` then starts at stack garbage and the hang
    # detector aborts a loop that would have finished in a few iterations
    # (`await` inside `while`).  Collecting first also keeps `loop_guard_id`
    # numbering identical to in-place emission, so C output stays diffable.
    if e.debug_guards:
        let first_guard_id = e.loop_guard_id + 1
        collect_loop_guards(e, func.body)
        emit_loop_guard_declarations(e, first_guard_id)
    statement.emit_stmts(e, func.body, 1)
    emit_line(e, "}")
    e.current_fn_return_type = types.primitive("void")
    e.current_fn_linkage = ""
    e.current_fn_is_entry = false
    e.loop_guards.clear()


## Assign a guard counter name to every loop statement in `body`, in the order
## `emit_statement` reaches them, so the `__mt_loop_N` numbering is unchanged
## from the old in-place scheme.
function collect_loop_guards(e: ref[Emitter], body: span[ir.Stmt]) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            collect_loop_guards_stmt(e, body.data + i)
        i += 1


function collect_loop_guards_stmt(e: ref[Emitter], sp: ptr[ir.Stmt]) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_while as w:
                reserve_loop_guard(e, sp)
                collect_loop_guards(e, w.body)
            ir.Stmt.stmt_for as f:
                reserve_loop_guard(e, sp)
                collect_loop_guards(e, f.body)
            ir.Stmt.stmt_block as blk:
                collect_loop_guards(e, blk.body)
            ir.Stmt.stmt_if as iff:
                collect_loop_guards(e, iff.then_body)
                collect_loop_guards(e, else_stmts_or_empty(iff.else_body))
            ir.Stmt.stmt_switch as sw:
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    collect_loop_guards(e, read(sw.cases.data + ci).body)
                    ci += 1
            _:
                pass


## Record the counter name for loop `sp` once, keyed by statement identity.
function reserve_loop_guard(e: ref[Emitter], sp: ptr[ir.Stmt]) -> void:
    let key = unsafe: reinterpret[ptr_uint](sp)
    if e.loop_guards.get(key) != null:
        return
    e.loop_guards.set(key, next_loop_guard_name(e))


## The counter name reserved for loop `sp`, or "" when it has none.
public function loop_guard_name(e: ref[Emitter], sp: ptr[ir.Stmt]) -> str:
    let key = unsafe: reinterpret[ptr_uint](sp)
    let found = e.loop_guards.get(key) else:
        return ""
    return unsafe: read(found)


## Emit the `uintptr_t __mt_loop_N = 0;` declarations reserved for this
## function, one statement per line so a long function stays readable.  Names
## are consecutive from `first_id` through the current `loop_guard_id`, because
## `reserve_loop_guard` is the only caller of `next_loop_guard_name`.
function emit_loop_guard_declarations(e: ref[Emitter], first_id: ptr_uint) -> void:
    var n = first_id
    while n <= e.loop_guard_id:
        var line = string.String.create()
        line.append("  uintptr_t __mt_loop_")
        line.append(long_to_str(long<-n))
        line.append(" = 0;")
        emit_line(e, line.as_str())
        n += 1


## Collect every label targeted by a `goto` anywhere in a statement body, so an
## emitted `stmt_label` that no `goto` references can be skipped.  Mirrors Ruby's
## collect_used_labels.
function collect_used_labels(body: span[ir.Stmt], labels: ref[map_mod.Map[str, bool]]) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            match read(body.data + i):
                ir.Stmt.stmt_goto as g:
                    labels.set(g.label, true)
                ir.Stmt.stmt_block as blk:
                    collect_used_labels(blk.body, labels)
                ir.Stmt.stmt_if as iff:
                    collect_used_labels(iff.then_body, labels)
                    collect_used_labels(else_stmts_or_empty(iff.else_body), labels)
                ir.Stmt.stmt_while as w:
                    collect_used_labels(w.body, labels)
                ir.Stmt.stmt_for as fr:
                    collect_used_labels(fr.body, labels)
                ir.Stmt.stmt_switch as sw:
                    var ci: ptr_uint = 0
                    while ci < sw.cases.len:
                        collect_used_labels(read(sw.cases.data + ci).body, labels)
                        ci += 1
                _:
                    pass
        i += 1

# =============================================================================
#  Statement emission (mirrors c_backend/statements.rb)
# =============================================================================

## Emit a `#line <n> "<path>"` directive for a line-carrying statement (debug
## builds only).  Mirrors Ruby's per-statement line directive.
public function emit_stmt_line_directive(e: ref[Emitter], line: ptr_uint, source_path: str) -> void:
    if line == 0 or source_path.len == 0:
        return
    var buf = string.String.create()
    buf.append("#line ")
    buf.append(long_to_str(long<-line))
    buf.append(" \"")
    buf.append(source_path)
    buf.append("\"")
    emit_line(e, buf.as_str())


## The next `__mt_loop_N` guard counter name (program-global, like Ruby's
## `@loop_guard_id`).
function next_loop_guard_name(e: ref[Emitter]) -> str:
    e.loop_guard_id += 1
    var buf = string.String.create()
    buf.append("__mt_loop_")
    buf.append(long_to_str(long<-e.loop_guard_id))
    return buf.as_str()


## Emit the per-iteration guard line for a debug-guarded loop.
public function emit_loop_guard(e: ref[Emitter], guard_name: str, level: ptr_uint) -> void:
    var buf = string.String.create()
    buf.append(indent_c(level))
    buf.append("if (++")
    buf.append(guard_name)
    buf.append(" > 50000000) mt_fatal(\"loop iteration limit exceeded in ")
    buf.append(e.current_fn_linkage)
    buf.append("\");")
    emit_line(e, buf.as_str())


## Hoist every array-returning call nested inside `sp`'s expressions (except a
## direct top-level array-call value, which the return/local/assignment emitters
## handle via the `__mt_out` convention) into a temp array local, emitting the
## declaration + out-param call at `level` and recording the substitution.
public function materialize_stmt_array_calls(e: ref[Emitter], sp: ptr[ir.Stmt], level: ptr_uint) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let v = r.value else:
                    return
                # A direct array-call return is handled by the emitter; only
                # descend into its sub-expressions.
                if expr_is_array_call(e, v):
                    materialize_array_calls_in_children(e, v, level)
                else:
                    materialize_array_calls_in_expr(e, v, level)
            ir.Stmt.stmt_local as loc:
                if expr_is_array_call(e, loc.value):
                    materialize_array_calls_in_children(e, loc.value, level)
                else:
                    materialize_array_calls_in_expr(e, loc.value, level)
            ir.Stmt.stmt_assignment as asg:
                materialize_array_calls_in_expr(e, asg.target, level)
                if expr_is_array_call(e, asg.value):
                    materialize_array_calls_in_children(e, asg.value, level)
                else:
                    materialize_array_calls_in_expr(e, asg.value, level)
            ir.Stmt.stmt_expression as ex:
                materialize_array_calls_in_expr(e, ex.expression, level)
            _:
                pass


## Recurse into an expression, hoisting any array-returning call found (including
## the expression itself) into a temp.
function materialize_array_calls_in_expr(e: ref[Emitter], ep: ptr[ir.Expr], level: ptr_uint) -> void:
    if expr_is_array_call(e, ep):
        materialize_array_calls_in_children(e, ep, level)
        hoist_array_call_to_temp(e, ep, level)
        return
    materialize_array_calls_in_children(e, ep, level)


## Recurse into an expression's children (not the node itself), hoisting nested
## array-returning calls.
function materialize_array_calls_in_children(e: ref[Emitter], ep: ptr[ir.Expr], level: ptr_uint) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    materialize_array_calls_in_expr(e, call.arguments.data + i, level)
                    i += 1
            ir.Expr.expr_call_indirect as call:
                materialize_array_calls_in_expr(e, call.callee, level)
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    materialize_array_calls_in_expr(e, call.arguments.data + i, level)
                    i += 1
            ir.Expr.expr_binary as bin:
                materialize_array_calls_in_expr(e, bin.left, level)
                materialize_array_calls_in_expr(e, bin.right, level)
            ir.Expr.expr_unary as un:
                materialize_array_calls_in_expr(e, un.operand, level)
            ir.Expr.expr_member as m:
                materialize_array_calls_in_expr(e, m.receiver, level)
            ir.Expr.expr_index as ix:
                materialize_array_calls_in_expr(e, ix.receiver, level)
                materialize_array_calls_in_expr(e, ix.index, level)
            ir.Expr.expr_cast as cast:
                materialize_array_calls_in_expr(e, cast.expression, level)
            ir.Expr.expr_address_of as addr:
                materialize_array_calls_in_expr(e, addr.expression, level)
            _:
                pass


## Emit `T tmp[N]; f(&tmp, args...);` for an array-returning call and record the
## call's temp so render_expr substitutes it.
function hoist_array_call_to_temp(e: ref[Emitter], ep: ptr[ir.Expr], level: ptr_uint) -> void:
    let key = unsafe: reinterpret[ptr_uint](ep)
    if e.array_call_temps.get(key) != null:
        return
    let arr_ty = expr_result_type(ep)
    e.array_call_temp_counter += 1
    var tname = string.String.create()
    tname.append("__mt_array_call_")
    fmt.append_ptr_uint(ref_of(tname), e.array_call_temp_counter)
    let temp = tname.as_str()
    let indent = indent_c(level)
    emit_line(e, strings.join_three(indent, c_decl(arr_ty, temp), ";"))
    emit_line(e, strings.join_three(indent, emit_array_call(e, ep, strings.join_two("&", temp)), ";"))
    e.array_call_temps.set(key, temp)


## True when a statement sequence always transfers control (mirrors
## control_flow_emission.rb body_terminates? / statement_terminates?).
public function body_terminates(body: span[ir.Stmt]) -> bool:
    if body.len == 0:
        return false
    unsafe:
        return statement_terminates(body.data + (body.len - 1))


function statement_terminates(sp: ptr[ir.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return:
                return true
            ir.Stmt.stmt_break:
                return true
            ir.Stmt.stmt_continue:
                return true
            ir.Stmt.stmt_goto:
                return true
            ir.Stmt.stmt_block as blk:
                return body_terminates(blk.body)
            ir.Stmt.stmt_if as iff:
                if else_stmts_or_empty(iff.else_body).len == 0:
                    return false
                return body_terminates(iff.then_body) and body_terminates(else_stmts_or_empty(iff.else_body))
            _:
                return false


## True when a block introduces a local declaration and therefore needs its own
## C scope (`{ ... }`) — mirrors c_backend/statements.rb block_requires_scope?.
public function block_requires_scope(body: span[ir.Stmt]) -> bool:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            match read(body.data + i):
                ir.Stmt.stmt_local:
                    return true
                _:
                    pass
        i += 1
    return false


## The else branch statements of an `if`, or an empty span when it has none.
public function else_stmts_or_empty(else_body: Option[span[ir.Stmt]]) -> span[ir.Stmt]:
    match else_body:
        Option.some as eb:
            return eb.value
        Option.none:
            pass
    return span[ir.Stmt]()


## Render a `for` init/post clause (no indent, no trailing `;`) — mirrors
## c_backend/statements.rb emit_for_clause_statement.
public function render_for_clause(e: ref[Emitter], sp: ptr[ir.Stmt]) -> str:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                return strings.join_five(
                    c_decl(loc.ty, loc.linkage_name),
                    " = ",
                    render_initializer(e, loc.value),
                    "",
                    "",
                )
            ir.Stmt.stmt_assignment as asg:
                return strings.join_five(render_expr(e, asg.target), " ", asg.operator, " ", render_expr(e, asg.value))
            ir.Stmt.stmt_expression as ex:
                return render_expr(e, ex.expression)
            _:
                fatal(c"c_backend: unsupported for-loop clause")

# =============================================================================
#  Expression emission (mirrors c_backend/expressions.rb)
# =============================================================================

## Render a GCC/Clang statement-expression `({ setup...; result; })`.  Only the
## statement kinds produced by dynamic format-string lowering are supported
## (local declaration, assignment, and expression statement); sub-expressions go
## through `render_expr` so their string literals still register globally.
## `_Static_assert(<condition>, "<message>");` — a string-literal message is
## emitted as a bare C string (the host's `emit_static_assert`), regardless of
## its IR type; any other message expression renders normally.
public function render_static_assert(e: ref[Emitter], condition: ptr[ir.Expr], message: ptr[ir.Expr]) -> str:
    var message_text = string.String.create()
    match unsafe: read(message):
        ir.Expr.expr_string_literal as lit:
            message_text.append(c_string_literal(lit.value))
        _:
            message_text.append(render_expr(e, message))
    return strings.join_five("_Static_assert(", render_expr(e, condition), ", ", message_text.as_str(), ");")


function render_stmt_expr_body(e: ref[Emitter], buf: ref[string.String], body: span[ir.Stmt]) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            let stmt = read(body.data + i)
            buf.append(render_stmt_expr_stmt(e, ptr_of(stmt)))
            buf.append(" ")
        i += 1


public function render_stmt_expr_stmt(e: ref[Emitter], sp: ptr[ir.Stmt]) -> str:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                return strings.join_four(c_decl(loc.ty, loc.linkage_name), " = ", render_initializer(e, loc.value), ";")
            ir.Stmt.stmt_assignment as asg:
                return strings.join_six(
                    render_expr(e, asg.target),
                    " ",
                    asg.operator,
                    " ",
                    render_expr(e, asg.value),
                    ";",
                )
            ir.Stmt.stmt_expression as ex:
                return strings.join_two(render_expr(e, ex.expression), ";")
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return "return;"
                return strings.join_four("return ", render_expr(e, value), ";", "")
            ir.Stmt.stmt_if as iff:
                var buf = string.String.create()
                buf.append("if (")
                buf.append(render_expr(e, iff.condition))
                buf.append(") { ")
                render_stmt_expr_body(e, ref_of(buf), iff.then_body)
                buf.append("}")
                match iff.else_body:
                    Option.some as else_stmts:
                        if else_stmts.value.len > 0:
                            buf.append(" else { ")
                            render_stmt_expr_body(e, ref_of(buf), else_stmts.value)
                            buf.append("}")
                    Option.none:
                        pass
                return buf.as_str()
            ir.Stmt.stmt_block as blk:
                var buf = string.String.create()
                buf.append("{ ")
                render_stmt_expr_body(e, ref_of(buf), blk.body)
                buf.append("}")
                return buf.as_str()
            ir.Stmt.stmt_switch as sw:
                var buf = string.String.create()
                buf.append("switch (")
                buf.append(render_expr(e, sw.expression))
                buf.append(") { ")
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    let sc = read(sw.cases.data + ci)
                    if sc.is_default:
                        buf.append("default: ")
                    else:
                        let scv = sc.value
                        if scv != null:
                            buf.append("case ")
                            buf.append(render_expr(e, scv))
                            buf.append(": ")
                    render_stmt_expr_body(e, ref_of(buf), sc.body)
                    if not body_terminates(sc.body):
                        buf.append("break; ")
                    ci += 1
                buf.append("}")
                return buf.as_str()
            ir.Stmt.stmt_label as lbl:
                return strings.join_two(lbl.name, ": ;")
            ir.Stmt.stmt_goto as gt:
                return strings.join_three("goto ", gt.label, ";")
            ir.Stmt.stmt_break:
                return "break;"
            ir.Stmt.stmt_continue:
                return "continue;"
            ir.Stmt.stmt_while as wl:
                var buf = string.String.create()
                buf.append("while (")
                buf.append(render_expr(e, wl.condition))
                buf.append(") { ")
                render_stmt_expr_body(e, ref_of(buf), wl.body)
                buf.append("}")
                return buf.as_str()
            ir.Stmt.stmt_for as fr:
                var buf = string.String.create()
                buf.append("for (")
                buf.append(render_stmt_expr_stmt(e, fr.init))
                buf.append(" ")
                buf.append(render_expr(e, fr.condition))
                buf.append("; ")
                var post_txt = render_stmt_expr_stmt(e, fr.post)
                if post_txt.ends_with(";"):
                    post_txt = post_txt.slice(0, post_txt.len - 1)
                buf.append(post_txt)
                buf.append(") { ")
                render_stmt_expr_body(e, ref_of(buf), fr.body)
                buf.append("}")
                return buf.as_str()
            _:
                fatal(c"c_backend: statement-expression supports only local/assignment/expression/return/if/block/switch/loop/goto/label statements")


public function render_address_of_operand(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    return strings.join_two("&", wrap_member_receiver(e, ep))

## One checked-index helper to emit: the receiver's array type and whether the
## receiver roots at `const` storage (which selects the `const`-correct helper).
public struct CheckedIndexType:
    receiver_type: types.Type
    read_only: bool


## Distinct array-index receiver types used across the emitted functions
## (deduplicated by helper name), one per generated bounds-checked accessor.
public function collect_checked_index_types(functions: span[ir.Function]) -> vec.Vec[CheckedIndexType]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[CheckedIndexType].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            checked_from_stmts(read(functions.data + i).body, ref_of(seen), ref_of(collected))
        i += 1
    return collected


function checked_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[CheckedIndexType]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            checked_from_stmt(body.data + i, seen, collected)
        i += 1


function checked_from_stmt(
    sp: ptr[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[CheckedIndexType]],
) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return
                checked_from_expr(value, seen, collected)
            ir.Stmt.stmt_local as loc:
                checked_from_expr(loc.value, seen, collected)
            ir.Stmt.stmt_assignment as asg:
                checked_from_expr(asg.target, seen, collected)
                checked_from_expr(asg.value, seen, collected)
            ir.Stmt.stmt_expression as ex:
                checked_from_expr(ex.expression, seen, collected)
            ir.Stmt.stmt_block as blk:
                checked_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                checked_from_expr(iff.condition, seen, collected)
                checked_from_stmts(iff.then_body, seen, collected)
                checked_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                checked_from_expr(w.condition, seen, collected)
                checked_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                checked_from_stmt(f.init, seen, collected)
                checked_from_expr(f.condition, seen, collected)
                checked_from_stmt(f.post, seen, collected)
                checked_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                checked_from_expr(sw.expression, seen, collected)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    checked_from_stmts(read(sw.cases.data + ci).body, seen, collected)
                    ci += 1
            _:
                pass


function checked_from_expr(
    ep: ptr[ir.Expr],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[CheckedIndexType]],
) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_checked_index as ci:
                let name = index_helpers.checked_array_index_helper_name(ci.receiver_type, ci.read_only)
                if not seen.contains(name):
                    seen.set(name, true)
                    collected.push(CheckedIndexType(receiver_type = ci.receiver_type, read_only = ci.read_only))
                checked_from_expr(ci.receiver, seen, collected)
                checked_from_expr(ci.index, seen, collected)
            ir.Expr.expr_index as ix:
                checked_from_expr(ix.receiver, seen, collected)
                checked_from_expr(ix.index, seen, collected)
            ir.Expr.expr_binary as bin:
                checked_from_expr(bin.left, seen, collected)
                checked_from_expr(bin.right, seen, collected)
            ir.Expr.expr_unary as un:
                checked_from_expr(un.operand, seen, collected)
            ir.Expr.expr_conditional as cond:
                checked_from_expr(cond.condition, seen, collected)
                checked_from_expr(cond.then_expression, seen, collected)
                checked_from_expr(cond.else_expression, seen, collected)
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    checked_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_call_indirect as call:
                # The callee is an expression too: `fns[i](…)` puts a
                # checked index there, so the walk must reach it or the
                # bounds-check helper is called but never emitted.
                checked_from_expr(call.callee, seen, collected)
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    checked_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_member as member:
                checked_from_expr(member.receiver, seen, collected)
            ir.Expr.expr_address_of as addr:
                checked_from_expr(addr.expression, seen, collected)
            ir.Expr.expr_cast as cast:
                checked_from_expr(cast.expression, seen, collected)
            ir.Expr.expr_reinterpret as rin:
                checked_from_expr(unsafe: read(rin.payload).expression, seen, collected)
            ir.Expr.expr_nullable_index as ni:
                let nn = index_helpers.nullable_array_index_helper_name(ni.receiver_type)
                if not seen.contains(nn):
                    seen.set(nn, true)
                    collected.push(CheckedIndexType(receiver_type = ni.receiver_type, read_only = false))
                checked_from_expr(ni.receiver, seen, collected)
                checked_from_expr(ni.index, seen, collected)
            ir.Expr.expr_nullable_span_index as ns:
                let nsn = index_helpers.nullable_span_index_helper_name(ns.receiver_type)
                if not seen.contains(nsn):
                    seen.set(nsn, true)
                    collected.push(CheckedIndexType(receiver_type = ns.receiver_type, read_only = false))
                checked_from_expr(ns.receiver, seen, collected)
                checked_from_expr(ns.index, seen, collected)
            ir.Expr.expr_array_literal as arr:
                var ai: ptr_uint = 0
                while ai < arr.elements.len:
                    checked_from_expr(arr.elements.data + ai, seen, collected)
                    ai += 1
            ir.Expr.expr_variant_literal as vl:
                var vi: ptr_uint = 0
                while vi < vl.fields.len:
                    checked_from_expr(read(vl.fields.data + vi).value, seen, collected)
                    vi += 1
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    checked_from_expr(read(agg.fields.data + i).value, seen, collected)
                    i += 1
            ir.Expr.expr_stmt_expr as se:
                checked_from_stmts(se.setup, seen, collected)
                checked_from_expr(se.result, seen, collected)
            ir.Expr.expr_assignment as asg:
                checked_from_expr(asg.target, seen, collected)
                checked_from_expr(asg.value, seen, collected)
            _:
                pass


## The bounds line of a checked/nullable index helper: abort or return NULL.
public function index_bounds_body(n: str, nullable: bool) -> str:
    var buf = string.String.create()
    buf.append("  if (index >= ")
    buf.append(n)
    buf.append(") ")
    if nullable:
        buf.append("return NULL;")
    else:
        buf.append("mt_fatal(\"array index out of bounds\");")
    return buf.as_str()


public function span_index_bounds_body(nullable: bool) -> str:
    if nullable:
        return "  if (index >= span.len) return NULL;"
    return "  if (index >= span.len) mt_fatal(\"span index out of bounds\");"


## Distinct span-index receiver types across the emitted functions.
public function collect_checked_span_index_types(functions: span[ir.Function]) -> vec.Vec[types.Type]:
    var seen = map_mod.Map[str, bool].create()
    var collected = vec.Vec[types.Type].create()
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            span_index_from_stmts(read(functions.data + i).body, ref_of(seen), ref_of(collected))
        i += 1
    return collected


function span_index_from_stmts(
    body: span[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            span_index_from_stmt(body.data + i, seen, collected)
        i += 1


function span_index_from_stmt(
    sp: ptr[ir.Stmt],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return
                span_index_from_expr(value, seen, collected)
            ir.Stmt.stmt_local as loc:
                span_index_from_expr(loc.value, seen, collected)
            ir.Stmt.stmt_assignment as asg:
                span_index_from_expr(asg.target, seen, collected)
                span_index_from_expr(asg.value, seen, collected)
            ir.Stmt.stmt_expression as ex:
                span_index_from_expr(ex.expression, seen, collected)
            ir.Stmt.stmt_block as blk:
                span_index_from_stmts(blk.body, seen, collected)
            ir.Stmt.stmt_if as iff:
                span_index_from_expr(iff.condition, seen, collected)
                span_index_from_stmts(iff.then_body, seen, collected)
                span_index_from_stmts(else_stmts_or_empty(iff.else_body), seen, collected)
            ir.Stmt.stmt_while as w:
                span_index_from_expr(w.condition, seen, collected)
                span_index_from_stmts(w.body, seen, collected)
            ir.Stmt.stmt_for as f:
                span_index_from_stmt(f.init, seen, collected)
                span_index_from_expr(f.condition, seen, collected)
                span_index_from_stmt(f.post, seen, collected)
                span_index_from_stmts(f.body, seen, collected)
            ir.Stmt.stmt_switch as sw:
                span_index_from_expr(sw.expression, seen, collected)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    span_index_from_stmts(read(sw.cases.data + ci).body, seen, collected)
                    ci += 1
            _:
                pass


function span_index_from_expr(
    ep: ptr[ir.Expr],
    seen: ref[map_mod.Map[str, bool]],
    collected: ref[vec.Vec[types.Type]],
) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_checked_span_index as cs:
                let name = index_helpers.checked_span_index_helper_name(cs.receiver_type)
                if not seen.contains(name):
                    seen.set(name, true)
                    collected.push(cs.receiver_type)
                span_index_from_expr(cs.receiver, seen, collected)
                span_index_from_expr(cs.index, seen, collected)
            ir.Expr.expr_checked_index as ci:
                span_index_from_expr(ci.receiver, seen, collected)
                span_index_from_expr(ci.index, seen, collected)
            ir.Expr.expr_index as ix:
                span_index_from_expr(ix.receiver, seen, collected)
                span_index_from_expr(ix.index, seen, collected)
            ir.Expr.expr_binary as bin:
                span_index_from_expr(bin.left, seen, collected)
                span_index_from_expr(bin.right, seen, collected)
            ir.Expr.expr_unary as un:
                span_index_from_expr(un.operand, seen, collected)
            ir.Expr.expr_conditional as cond:
                span_index_from_expr(cond.condition, seen, collected)
                span_index_from_expr(cond.then_expression, seen, collected)
                span_index_from_expr(cond.else_expression, seen, collected)
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    span_index_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_call_indirect as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    span_index_from_expr(call.arguments.data + i, seen, collected)
                    i += 1
            ir.Expr.expr_member as member:
                span_index_from_expr(member.receiver, seen, collected)
            ir.Expr.expr_address_of as addr:
                span_index_from_expr(addr.expression, seen, collected)
            ir.Expr.expr_cast as cast:
                span_index_from_expr(cast.expression, seen, collected)
            ir.Expr.expr_reinterpret as rin:
                span_index_from_expr(unsafe: read(rin.payload).expression, seen, collected)
            ir.Expr.expr_nullable_index as ni:
                span_index_from_expr(ni.receiver, seen, collected)
                span_index_from_expr(ni.index, seen, collected)
            ir.Expr.expr_nullable_span_index as ns:
                let nsn = index_helpers.nullable_span_index_helper_name(ns.receiver_type)
                if not seen.contains(nsn):
                    seen.set(nsn, true)
                    collected.push(ns.receiver_type)
                span_index_from_expr(ns.receiver, seen, collected)
                span_index_from_expr(ns.index, seen, collected)
            ir.Expr.expr_array_literal as arr:
                var ai: ptr_uint = 0
                while ai < arr.elements.len:
                    span_index_from_expr(arr.elements.data + ai, seen, collected)
                    ai += 1
            ir.Expr.expr_variant_literal as vl:
                var vi: ptr_uint = 0
                while vi < vl.fields.len:
                    span_index_from_expr(read(vl.fields.data + vi).value, seen, collected)
                    vi += 1
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    span_index_from_expr(read(agg.fields.data + i).value, seen, collected)
                    i += 1
            ir.Expr.expr_stmt_expr as se:
                span_index_from_stmts(se.setup, seen, collected)
                span_index_from_expr(se.result, seen, collected)
            ir.Expr.expr_assignment as asg:
                span_index_from_expr(asg.target, seen, collected)
                span_index_from_expr(asg.value, seen, collected)
            _:
                pass


## The initializer form of a value (aggregate literals use `{ ... }` without a
## compound-literal cast); everything else is an ordinary expression.  Mirrors
## c_backend/expressions.rb render_initializer.
public function render_initializer(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    unsafe:
        match read(ep):
            ir.Expr.expr_aggregate_literal as agg:
                if aggregate_has_array_fill_field(ep):
                    return expression.render_aggregate_with_array_fills(e, agg.ty, agg.fields)
                return render_aggregate_initializer(e, agg.fields)
            ir.Expr.expr_array_literal as arr:
                return render_array_literal_initializer(e, arr.elements)
            ir.Expr.expr_variant_literal as vl:
                return render_variant_initializer(e, vl.ty, vl.arm_name, vl.fields, false)
            ir.Expr.expr_zero_init as z:
                return render_zero_initializer(z.ty)
            _:
                return render_expr(e, ep)


## Render a variant literal in initializer position:
##   `{ .kind = <outer_c>_kind_<arm>, .data.<arm> = { .f = v, ... } }` (payload)
##   `{ .kind = <outer_c>_kind_<arm> }`                                (no payload)
## In expression context the payload aggregate is a compound literal
## `(struct <arm_c>){ ... }`, matching how a variant literal is used as a value.
public function render_variant_initializer(
    e: ref[Emitter],
    ty: types.Type,
    arm_name: str,
    fields: span[ir.AggregateField],
    as_expression: bool,
) -> str:
    # Resolve the outer C type name directly: `ty_generic` builds `<name>_<type0>_...`,
    # `ty_imported` uses `qualified_c_name`, everything else delegates to `c_type`.
    var outer_c: str
    match ty:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            var buf = string.String.create()
            if g_bp.name == "Option":
                buf.append("std_option_")
            else if g_bp.name == "Result":
                buf.append("std_result_")
            buf.append(g_bp.name)
            var i: ptr_uint = 0
            while i < g_bp.args.len:
                buf.append("_")
                unsafe:
                    buf.append(naming.type_c_key(read(g_bp.args.data + i)))
                i += 1
            outer_c = buf.as_str()
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            if im_bp.args.len > 0:
                # A concrete instance (`Result[int, str]`): the C name carries
                # the argument suffix.
                outer_c = c_type(ty)
            else:
                outer_c = base_type_c_name(im_bp.module_name, im_bp.name)
        _:
            outer_c = c_type(ty)
    var buf = string.String.create()
    buf.append("{ .kind = ")
    buf.append(outer_c)
    buf.append("_kind_")
    buf.append(arm_name)
    if fields.len > 0:
        buf.append(", .data.")
        buf.append(arm_name)
        buf.append(" = ")
        if as_expression:
            buf.append("(struct ")
            buf.append(outer_c)
            buf.append("_")
            buf.append(arm_name)
            buf.append(")")
        buf.append(render_aggregate_initializer(e, fields))
    buf.append(" }")
    return buf.as_str()


## The zero value of a type in initializer position (mirrors
## c_backend/expressions.rb render_zero_initializer).
public function render_zero_initializer(t: types.Type) -> str:
    match t:
        types.Type.ty_str:
            return "{ 0 }"
        types.Type.ty_opaque as op:
            let op_bp = unsafe: read(op.payload)
            # A re-exported opaque's value is a pointer (archived host behavior:
            # `ZeroInit` renders `NULL` for a non-external opaque).
            if module_is_raw(op_bp.module_name):
                return "{ 0 }"
            return "NULL"
        types.Type.ty_primitive as p:
            if p.name == "bool":
                return "false"
            if p.name == "float" or p.name == "double":
                return "0.0"
            if p.name == "void":
                return "{ 0 }"
            if is_vec_math_name(p.name):
                return "{ 0 }"
            return "0"
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            # Pointer-like instantiations are scalar C types: `{ 0 }` would be
            # braces around a scalar (`-Wmissing-braces`).
            if (
                g_bp.name == "ptr"
                or g_bp.name == "const_ptr"
                or g_bp.name == "own"
                or g_bp.name == "ref"
            ):
                return "0"
            return "{ 0 }"
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            # A proc value is a synthesized closure struct: aggregate zero init.
            # A raw function type renders as a pointer.
            return if fnt_ft.is_proc: "{ 0 }" else: "NULL"
        _:
            return "{ 0 }"


## True for an expression whose C form is a void expression (a cast to `void`,
## a void call).  A void expression cannot appear in a C initializer, so an
## aggregate field holding one renders `(expr, 0)` (the host's
## `emit_void_field_initializer`).
function is_void_value_expr(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_cast as c:
                return is_void_type(c.target_type)
            ir.Expr.expr_call as c:
                return is_void_type(c.ty)
            ir.Expr.expr_call_indirect as c:
                return is_void_type(c.ty)
            ir.Expr.expr_stmt_expr as se:
                return is_void_type(se.ty)
            _:
                return false


public function render_aggregate_initializer(e: ref[Emitter], fields: span[ir.AggregateField]) -> str:
    var buf = string.String.create()
    buf.append("{ ")
    # Detect positional fields (auto-generated names like _0, _1, ...) and render
    # without the `.name = ` prefix so they work as array/tuple initializers.
    let is_positional = fields.len > 0 and unsafe: read(fields.data + 0).name.starts_with("_")
    var i: ptr_uint = 0
    while i < fields.len:
        if i > 0:
            buf.append(", ")
        unsafe:
            let f = read(fields.data + i)
            if not is_positional:
                buf.append(".")
                buf.append(c_safe_field_name(f.name))
                buf.append(" = ")
            let rendered = render_initializer(e, f.value)
            if is_void_value_expr(f.value):
                buf.append("(")
                buf.append(rendered)
                buf.append(", 0)")
            else:
                buf.append(rendered)
        i += 1
    buf.append(" }")
    return buf.as_str()


## True when a field value cannot appear directly in a C initializer: an
## array-valued expression that is neither an array literal nor a zero init
## (another array, or an array-returning call).  C forbids array assignment, so
## such a field is filled after the struct is initialized.
public function needs_array_fill(ep: ptr[ir.Expr]) -> bool:
    if not is_array_type(expr_result_type(ep)):
        return false
    return not array_direct_initializer(ep)


## True when a named struct aggregate's field span has a value that needs an
## array fill.  Positional (tuple) aggregates are excluded: their fields are
## elements, not named members, and the direct initializer form stays in use.
public function fields_have_array_fill(fields: span[ir.AggregateField]) -> bool:
    if fields.len == 0:
        return false
    if unsafe: read(fields.data + 0).name.starts_with("_"):
        return false
    var i: ptr_uint = 0
    while i < fields.len:
        if needs_array_fill(unsafe: read(fields.data + i).value):
            return true
        i += 1
    return false


## True when `ep` is a named struct aggregate literal with a field that needs a
## post-initialization array fill.
public function aggregate_has_array_fill_field(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_aggregate_literal as agg:
                return fields_have_array_fill(agg.fields)
            _:
                return false


## Render a struct aggregate initializer that omits array-fill fields; the
## omitted fields are left zero-initialized by C's partial initialization.
public function render_aggregate_omitting_array_fills(e: ref[Emitter], fields: span[ir.AggregateField]) -> str:
    var buf = string.String.create()
    buf.append("{ ")
    var first = true
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            let f = read(fields.data + i)
            if not needs_array_fill(f.value):
                if not first:
                    buf.append(", ")
                first = false
                buf.append(".")
                buf.append(c_safe_field_name(f.name))
                buf.append(" = ")
                buf.append(render_initializer(e, f.value))
        i += 1
    if first:
        buf.append("0")
    buf.append(" }")
    return buf.as_str()


## One C statement (no newline) that fills `target_ref.field` from `field`:
## either the call's out-param convention or a `memcpy` for an array value.
public function render_array_fill_statement(
    e: ref[Emitter],
    target_ref: str,
    field: ir.AggregateField,
) -> str:
    let member = strings.join_three(target_ref, ".", c_safe_field_name(field.name))
    if expr_is_array_call(e, field.value):
        return strings.join_two(emit_array_call(e, field.value, strings.join_three("&(", member, ")")), ";")
    return strings.join_five(
        "memcpy(", member, ", ", render_expr(e, field.value), strings.join_three(", sizeof(", member, "));")
    )


## Emit `<decl> = { non-fill fields }; <fill each array field>` for a struct
## aggregate with array-valued fields.  `target_ref` is the C lvalue of the
## struct (e.g. `light`).
public function emit_aggregate_with_array_fills(
    e: ref[Emitter],
    indent: str,
    decl: str,
    target_ref: str,
    fields: span[ir.AggregateField],
) -> void:
    emit_line(e, strings.join_five(indent, decl, " = ", render_aggregate_omitting_array_fills(e, fields), ";"))
    var i: ptr_uint = 0
    while i < fields.len:
        unsafe:
            let f = read(fields.data + i)
            if needs_array_fill(f.value):
                emit_line(e, strings.join_three(indent, render_array_fill_statement(e, target_ref, f), ""))
        i += 1


## The C type for an array literal's compound-literal cast, e.g.
## `array[array[float, 2], 6]` -> `float[6][2]`.  `c_type` alone emits
## `float[2][6]` (inner dimensions first), which is invalid in a cast.
public function array_literal_cast_type(ty: types.Type, length: long) -> str:
    var dims = string.String.create()
    dims.append(long_to_str(length))
    var base = array_element_type(ty)
    while is_array_type(base):
        dims.append("][")
        dims.append(long_to_str(array_length(base)))
        base = array_element_type(base)
    var result = string.String.create()
    result.append(c_type(base))
    result.append("[")
    result.append(dims.as_str())
    result.append("]")
    return result.as_str()


public function render_array_literal_initializer(e: ref[Emitter], elements: span[ir.Expr]) -> str:
    if elements.len == 0:
        return "{ 0 }"
    var buf = string.String.create()
    buf.append("{ ")
    var i: ptr_uint = 0
    while i < elements.len:
        if i > 0:
            buf.append(", ")
        unsafe:
            buf.append(render_initializer(e, elements.data + i))
        i += 1
    buf.append(" }")
    return buf.as_str()


## `receiver.field` receivers that are postfix (name/member/index/call) need no
## parentheses; anything else is wrapped.  Mirrors wrap_member_receiver.
public function wrap_member_receiver(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    if is_postfix_expr(ep):
        return render_expr(e, ep)
    return strings.join_three("(", render_expr(e, ep), ")")


public function is_postfix_expr(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_name:
                return true
            ir.Expr.expr_member:
                return true
            ir.Expr.expr_index:
                return true
            ir.Expr.expr_call:
                return true
            _:
                return false


public function is_ptr_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_nullable as nl:
            # A pointer-like nullable is a bare C pointer (`T*`), so members are
            # reached with `->` (mirrors the host's `nullable_pointer_like_type?`).
            unsafe:
                return is_pointer_like_for_nullable(read(nl.base))
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            # A `ref` may carry an explicit lifetime (`ref[@a, T]`), so it is not
            # restricted to one argument (mirrors the host's `ref_type?`).
            if g_bp.name == "ref":
                return g_bp.args.len >= 1
            return (g_bp.name == "ptr" or g_bp.name == "own") and g_bp.args.len == 1
        _:
            return false


## Return the C struct name for a type if it corresponds to a variant, or the
## empty string otherwise.  Uses the same `c_type` path as variant struct
## emission, but only for nominally-named types: a literal's type (`null[T]`, a
## primitive, `str`) names no C struct and `c_type` rejects several of them.
public function variant_c_name_for_type(ty: types.Type) -> str:
    match ty:
        types.Type.ty_named:
            pass
        types.Type.ty_imported:
            pass
        types.Type.ty_generic:
            pass
        types.Type.ty_variant_arm_payload:
            pass
        _:
            return ""
    let name = c_type(ty)
    # `c_type` for a variant type (ty_named / ty_imported) returns the qualified
    # C struct name, e.g. `language_baseline_TokenKind`.  For primitive/str/etc.
    # it returns something else — keep those out.
    if name == "void" or name == "mt_str" or is_primitive_name_from_str(name):
        return ""
    return name


## True when the binary expression is a nullable-value `== null` or `!= null`.
public function is_nullable_null_comparison(operator: str, left: ptr[ir.Expr], right: ptr[ir.Expr]) -> bool:
    if not (operator == "==" or operator == "!="):
        return false
    let lt = expr_result_type(left)
    let rt = expr_result_type(right)
    return (
        is_value_nullable(lt) and is_null_literal_expr(right)
        or is_value_nullable(rt) and is_null_literal_expr(left)
    )


public function is_null_literal_expr(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_null_literal:
                return true
            _:
                return false


## Emit a comparison check for one variant payload field.  Recursively handles
## nested variant types by calling their own equality helpers.
public function emit_variant_field_compare(
    e: ref[Emitter],
    left_expr: str,
    right_expr: str,
    field_ty: types.Type,
) -> void:
    # Variant-arm fields use the same guard logic as struct fields (str,
    # nested struct/variant helpers, value nullables, arrays).
    equality.emit_eq_field_guard(e, left_expr, right_expr, field_ty, 3)


## The field layout `type` maps to, recorded by the lowering in
## `Program.external_structs` and keyed by `naming.type_c_key` (the same key the
## lowering used to register it).
public function external_struct_layout_for_type(program: ir.Program, ty: types.Type) -> Option[ir.ExternalStructLayout]:
    let key = naming.type_c_key(ty)
    var i: ptr_uint = 0
    while i < program.external_structs.len:
        unsafe:
            let layout = read(program.external_structs.data + i)
            if layout.key == key:
                return Option[ir.ExternalStructLayout].some(value = layout)
        i += 1
    return Option[ir.ExternalStructLayout].none


## Look a variant up by C linkage name in the generation-wide
## `variant_decl_by_name` map (built once in `generate_c`).  It covers
## `program.variants` and the concretely-instantiated `Option`/`Result` instances
## lowering keeps outside the IR's `:variants` section.
public function find_variant_decl_by_c_name(e: ref[Emitter], cname: str) -> Option[ir.VariantDecl]:
    let vd_ptr = e.variant_decl_by_name.get(cname) else:
        return Option[ir.VariantDecl].none
    return Option[ir.VariantDecl].some(value = unsafe: read(vd_ptr))


public function find_struct_decl_by_c_name(program: ir.Program, cname: str) -> Option[ir.StructDecl]:
    var i: ptr_uint = 0
    while i < program.structs.len:
        unsafe:
            let sd = read(program.structs.data + i)
            if sd.linkage_name == cname:
                return Option[ir.StructDecl].some(value = sd)
        i += 1
    return Option[ir.StructDecl].none


## True when `name` is a known primitive type name (mirrors types.mt
## `is_primitive_name` usage).  Used to filter out non-variant types.
function is_primitive_name_from_str(name: str) -> bool:
    return (
        name == "bool" or name == "byte" or name == "short" or name == "int"
        or name == "long" or name == "ubyte" or name == "ushort" or name == "uint"
        or name == "ulong" or name == "ptr_int" or name == "ptr_uint" or name == "float"
        or name == "double" or name == "void" or name == "str" or name == "cstr"
        or name == "char"
    )


## True when the type is pointer-like for nullable purposes: ptr, const_ptr, cstr,
## function types, procs, and opaque types.  Value nullable types become mt_opt_*
## structs; pointer-like nullable types stay as-is (null is the null pointer).
public function is_pointer_like_for_nullable(t: types.Type) -> bool:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return g_bp.name == "ptr" or g_bp.name == "const_ptr" or g_bp.name == "own" or g_bp.name == "ref"
        types.Type.ty_primitive as p:
            return p.name == "cstr"
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            # A proc value is a closure struct, not a pointer, so it is not
            # pointer-like for nullable collapse (it becomes mt_opt_*).
            return not fnt_ft.is_proc
        types.Type.ty_opaque:
            return true
        _:
            return false


## True when the type is a value-type nullable (non-pointer-like inner type).
public function is_value_nullable(t: types.Type) -> bool:
    match t:
        types.Type.ty_nullable as nl:
            unsafe:
                return not is_pointer_like_for_nullable(read(nl.base))
        _:
            return false


public function render_binary_operand(e: ref[Emitter], ep: ptr[ir.Expr], parent_precedence: int, is_right: bool) -> str:
    let text = render_expr(e, ep)
    unsafe:
        match read(ep):
            ir.Expr.expr_conditional:
                return strings.join_three("(", text, ")")
            ir.Expr.expr_binary as child:
                let child_precedence = binary_precedence(child.operator)
                if child_precedence < parent_precedence or (is_right and child_precedence == parent_precedence):
                    return strings.join_three("(", text, ")")
                return text
            _:
                return text


## The condition operand of a `? :` conditional: parenthesized only when the
## condition is itself a conditional (mirrors Ruby's emit_conditional_condition).
## All other kinds render bare because `?:` binds looser than every operator.
public function emit_conditional_condition(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    let text = render_expr(e, ep)
    unsafe:
        match read(ep):
            ir.Expr.expr_conditional:
                return strings.join_three("(", text, ")")
            _:
                return text


## True when a cast from the operand's type to `target_ty` is a no-op
## (the C type name is the same).  Null-literal operands are never elided
## (mirrors Ruby's no_op_cast?).
public function no_op_cast(ep: ptr[ir.Expr], target_ty: types.Type) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_null_literal:
                return false
            _:
                pass
    let source_ty = expr_result_type(ep)
    if types.is_error(source_ty):
        return false
    return c_type(target_ty) == c_type(source_ty)


## Render the operand of a cast, wrapping it in parentheses only when its
## top-level expression kind would be ambiguous without them in C (e.g.
## binary expressions, ternaries).  Otherwise emit it bare.  Mirrors the
## operands Ruby's emit_cast_operand passes through without parentheses.
public function emit_cast_operand(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    let text = render_expr(e, ep)
    unsafe:
        match read(ep):
            ir.Expr.expr_binary:
                return strings.join_three("(", text, ")")
            ir.Expr.expr_call_indirect:
                return strings.join_three("(", text, ")")
            ir.Expr.expr_conditional:
                return strings.join_three("(", text, ")")
            ir.Expr.expr_variant_literal:
                return strings.join_three("(", text, ")")
            _:
                return text


public function c_operator(operator: str) -> str:
    if operator == "and":
        return "&&"
    if operator == "or":
        return "||"
    return operator


public function binary_precedence(operator: str) -> int:
    if operator == "or":
        return 1
    if operator == "and":
        return 2
    if operator == "|":
        return 3
    if operator == "^":
        return 4
    if operator == "&":
        return 5
    if operator == "==" or operator == "!=":
        return 6
    if operator == "<" or operator == "<=" or operator == ">" or operator == ">=":
        return 7
    if operator == "<<" or operator == ">>":
        return 8
    if operator == "+" or operator == "-":
        return 9
    if operator == "*" or operator == "/" or operator == "%":
        return 10
    fatal(c"c_backend: unsupported binary operator")

# =============================================================================
#  IR expression result type (for str-equality detection)
# =============================================================================

public function expr_result_type(ep: ptr[ir.Expr]) -> types.Type:
    unsafe:
        match read(ep):
            ir.Expr.expr_name as x:
                return x.ty
            ir.Expr.expr_member as x:
                return x.ty
            ir.Expr.expr_index as x:
                return x.ty
            ir.Expr.expr_checked_index as x:
                return x.ty
            ir.Expr.expr_checked_span_index as x:
                return x.ty
            ir.Expr.expr_nullable_index as x:
                return x.ty
            ir.Expr.expr_nullable_span_index as x:
                return x.ty
            ir.Expr.expr_call as x:
                return x.ty
            ir.Expr.expr_call_indirect as x:
                return x.ty
            ir.Expr.expr_unary as x:
                return x.ty
            ir.Expr.expr_binary as x:
                return x.ty
            ir.Expr.expr_conditional as x:
                return x.ty
            ir.Expr.expr_reinterpret as x:
                return unsafe: read(x.payload).ty
            ir.Expr.expr_sizeof as x:
                return x.ty
            ir.Expr.expr_alignof as x:
                return x.ty
            ir.Expr.expr_offsetof as x:
                return x.ty
            ir.Expr.expr_integer_literal as x:
                return x.ty
            ir.Expr.expr_unsigned_integer_literal as x:
                return x.ty
            ir.Expr.expr_float_literal as x:
                return x.ty
            ir.Expr.expr_string_literal as x:
                return x.ty
            ir.Expr.expr_boolean_literal as x:
                return x.ty
            ir.Expr.expr_null_literal as x:
                return x.ty
            ir.Expr.expr_zero_init as x:
                return x.ty
            ir.Expr.expr_address_of as x:
                return x.ty
            ir.Expr.expr_cast as x:
                return x.ty
            ir.Expr.expr_aggregate_literal as x:
                return x.ty
            ir.Expr.expr_variant_literal as x:
                return x.ty
            ir.Expr.expr_array_literal as x:
                return x.ty
            ir.Expr.expr_stmt_expr as x:
                return x.ty
            ir.Expr.expr_simd_lane_with as x:
                return x.ty
            ir.Expr.expr_assignment as x:
                return expr_result_type(x.value)

# =============================================================================
#  Constant / data emission
# =============================================================================

## Low-level C attributes recorded for a module-level global or constant.
public function find_data_attributes(program: ir.Program, linkage_name: str) -> Option[ir.DataAttributes]:
    var i: ptr_uint = 0
    while i < program.data_attributes.len:
        unsafe:
            let attrs = read(program.data_attributes.data + i)
            if attrs.linkage_name == linkage_name:
                return Option[ir.DataAttributes].some(value = attrs)
        i += 1
    return Option[ir.DataAttributes].none


## True when data attributes explicitly ask for a public C symbol
## (`@[export]` or `@[link_name]`); those must not be hidden in shared builds.
public function data_attributes_explicitly_exposed(attrs: Option[ir.DataAttributes]) -> bool:
    match attrs:
        Option.some as a:
            return a.value.exported or a.value.link_name.len > 0
        Option.none:
            return false


## True when a data declaration must have external C linkage instead of
## `static` (for `@[export]` / `@[link_name]`).
public function data_attributes_force_external(attrs: Option[ir.DataAttributes]) -> bool:
    match attrs:
        Option.some as a:
            return a.value.exported or a.value.link_name.len > 0
        Option.none:
            return false


## GCC/Clang prefix attributes for a module-level global or constant:
## `section(...)`, `aligned(N)`, and `used` (retaining the definition and any
## `@[link_name]` alias).  Mirrors function_attribute_suffix.
public function data_attribute_suffix(attrs: Option[ir.DataAttributes]) -> str:
    match attrs:
        Option.some as a:
            var parts = vec.Vec[string.String].create()
            if a.value.section.len > 0:
                var section = string.String.from_str("section(")
                section.append(c_string_literal(a.value.section))
                section.append(")")
                parts.push(section)
            if a.value.alignment > 0:
                var aligned = string.String.from_str("aligned(")
                aligned.append(ptr_uint_to_str(a.value.alignment))
                aligned.append(")")
                parts.push(aligned)
            parts.push(string.String.from_str("used"))
            var buf = string.String.create()
            buf.append("__attribute__((")
            var i: ptr_uint = 0
            while i < parts.len():
                if i > 0:
                    buf.append(", ")
                let part = parts.get(i) else:
                    break
                buf.append(unsafe: read(part).as_str())
                i += 1
            buf.append(")) ")
            var ri: ptr_uint = 0
            while ri < parts.len():
                let part = parts.get(ri) else:
                    break
                unsafe:
                    read(part).release()
                ri += 1
            parts.release()
            return buf.as_str()
        Option.none:
            return ""


## Emit the C symbol alias for a data declaration carrying `@[link_name]`.
## The original module-qualified definition keeps its internal references;
## this alias exposes the exact symbol requested by boot/runtime assembly.
public function render_data_alias(linkage_name: str, alias_name: str) -> str:
    var buf = string.String.create()
    buf.append("extern __typeof__(")
    buf.append(linkage_name)
    buf.append(") ")
    buf.append(alias_name)
    buf.append(" __attribute__((alias(")
    buf.append(c_string_literal(linkage_name))
    buf.append(")));")
    return buf.as_str()


## Multi-unit declaration for an attributed constant.  Its owning module unit
## emits the single definition; every consumer unit sees only this `extern`
## declaration.
public function render_constant_extern(c: ir.Constant) -> str:
    var buf = string.String.create()
    buf.append("extern const ")
    buf.append(c_decl(c.ty, c.linkage_name))
    buf.append(";")
    return buf.as_str()


## Emit a global constant (vtable, etc.) as a static or exported const.
public function render_constant(
    e: ref[Emitter],
    c: ir.Constant,
    attrs: Option[ir.DataAttributes],
    force_external: bool,
) -> str:
    var buf = string.String.create()
    buf.append(data_attribute_suffix(attrs))
    let external_linkage = force_external or data_attributes_force_external(attrs) or (
        e.export_public and c.public_export
    )
    let data_exported = data_attributes_explicitly_exposed(attrs)
    if e.unit_mode and e.export_public and not c.public_export and not data_exported and external_linkage:
        buf.append("__attribute__((visibility(\"hidden\"))) ")
    if external_linkage:
        buf.append("const ")
    else:
        buf.append("static const ")
    # Use c_decl so array types get C-native `TYPE NAME[N]` syntax
    # (mirrors Ruby, which does not emit a struct typedef for arrays).
    buf.append(c_decl(c.ty, c.linkage_name))
    buf.append(" = ")
    buf.append(render_initializer_exp(e, c.value))
    buf.append(";")
    return buf.as_str()


## Render an expression in initializer position (no cast wrapper).
function render_initializer_exp(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    unsafe:
        match read(ep):
            ir.Expr.expr_aggregate_literal as agg:
                return render_aggregate_initializer(e, agg.fields)
            ir.Expr.expr_array_literal as arr:
                return render_array_literal_initializer(e, arr.elements)
            _:
                return render_expr(e, ep)


## Emit a module-level global variable (event, var, etc.).
public function render_global_extern(g: ir.Global) -> str:
    var buf = string.String.create()
    buf.append("extern ")
    buf.append(c_decl(g.ty, g.linkage_name))
    buf.append(";")
    return buf.as_str()


## Prototype for an ordinary-module `external var` declaration.
public function external_global_signature(g: ir.ExternalGlobal) -> str:
    var buf = string.String.create()
    buf.append("extern ")
    buf.append(c_decl(g.ty, g.c_name))
    return buf.as_str()


## Multi-unit definition: the owning module unit emits the one external
## storage definition.
public function render_global_definition(
    e: ref[Emitter],
    g: ir.Global,
    attrs: Option[ir.DataAttributes],
) -> str:
    var buf = string.String.create()
    buf.append(data_attribute_suffix(attrs))
    let data_exported = data_attributes_explicitly_exposed(attrs)
    if e.unit_mode and e.export_public and not g.public_export and not data_exported:
        buf.append("__attribute__((visibility(\"hidden\"))) ")
    buf.append(c_decl(g.ty, g.linkage_name))
    buf.append(" = ")
    buf.append(render_initializer(e, g.value))
    buf.append(";")
    return buf.as_str()


public function render_global(
    e: ref[Emitter],
    g: ir.Global,
    attrs: Option[ir.DataAttributes],
    force_external: bool,
) -> str:
    var buf = string.String.create()
    buf.append(data_attribute_suffix(attrs))
    if not force_external and not data_attributes_force_external(attrs) and not (
        e.export_public and g.public_export
    ):
        buf.append("static ")
    # Use c_decl so array types get C-native `TYPE NAME[N]` syntax
    # rather than the backend-internal `array_elem_N` struct type name (which
    # has no typedef emitted).
    buf.append(c_decl(g.ty, g.linkage_name))
    # Emit the static initializer.  Scalars zero-init to `0`, aggregates/arrays
    # to `{ 0 }`, and value-carrying initializers (e.g. a no-capture `proc`
    # aggregate of function pointers) render their concrete constant form.
    buf.append(" = ")
    buf.append(render_initializer(e, g.value))
    buf.append(";")
    return buf.as_str()

# =============================================================================
#  str_buffer runtime helpers
# =============================================================================

public function has_str_buffer_structs(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.structs.len:
        unsafe:
            if read(program.structs.data + i).linkage_name.starts_with("mt_str_buffer_"):
                return true
        i += 1
    return false


## True when any generated function emits a `memcpy` for array storage:
## array-valued locals, assignments, returns, or aggregate fields pasted in
## after initialization.  Drives `<string.h>` inclusion when present.
public function program_uses_array_memcpy(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            if is_array_type(f.return_type):
                return true
            if stmts_use_array_memcpy(f.body):
                return true
        i += 1
    return false


function stmts_use_array_memcpy(body: span[ir.Stmt]) -> bool:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            if stmt_uses_array_memcpy(body.data + i):
                return true
        i += 1
    return false


function stmt_uses_array_memcpy(sp: ptr[ir.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                if is_array_type(loc.ty) and not array_direct_initializer(loc.value):
                    return true
                return expr_uses_array_memcpy(loc.value)
            ir.Stmt.stmt_assignment as asg:
                if is_array_type(expr_result_type(asg.target)):
                    return true
                return expr_uses_array_memcpy(asg.target) or expr_uses_array_memcpy(asg.value)
            ir.Stmt.stmt_expression as ex:
                return expr_uses_array_memcpy(ex.expression)
            ir.Stmt.stmt_return as r:
                let rv = r.value
                if rv != null:
                    return expr_uses_array_memcpy(rv)
                return false
            ir.Stmt.stmt_block as blk:
                return stmts_use_array_memcpy(blk.body)
            ir.Stmt.stmt_if as iff:
                if expr_uses_array_memcpy(iff.condition) or stmts_use_array_memcpy(iff.then_body):
                    return true
                return stmts_use_array_memcpy(else_stmts_or_empty(iff.else_body))
            ir.Stmt.stmt_while as w:
                return expr_uses_array_memcpy(w.condition) or stmts_use_array_memcpy(w.body)
            ir.Stmt.stmt_for as f:
                if stmt_uses_array_memcpy(f.init) or expr_uses_array_memcpy(f.condition):
                    return true
                if stmt_uses_array_memcpy(f.post):
                    return true
                return stmts_use_array_memcpy(f.body)
            ir.Stmt.stmt_switch as sw:
                if expr_uses_array_memcpy(sw.expression):
                    return true
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    if stmts_use_array_memcpy(read(sw.cases.data + ci).body):
                        return true
                    ci += 1
                return false
            _:
                return false


function expr_uses_array_memcpy(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_aggregate_literal as agg:
                if fields_have_array_fill(agg.fields):
                    return true
                var fi: ptr_uint = 0
                while fi < agg.fields.len:
                    if expr_uses_array_memcpy(read(agg.fields.data + fi).value):
                        return true
                    fi += 1
                return false
            ir.Expr.expr_variant_literal as vl:
                var vi: ptr_uint = 0
                while vi < vl.fields.len:
                    if expr_uses_array_memcpy(read(vl.fields.data + vi).value):
                        return true
                    vi += 1
                return false
            ir.Expr.expr_array_literal as arr:
                var ei: ptr_uint = 0
                while ei < arr.elements.len:
                    if expr_uses_array_memcpy(arr.elements.data + ei):
                        return true
                    ei += 1
                return false
            ir.Expr.expr_call as call:
                var ai: ptr_uint = 0
                while ai < call.arguments.len:
                    if expr_uses_array_memcpy(call.arguments.data + ai):
                        return true
                    ai += 1
                return false
            ir.Expr.expr_call_indirect as call:
                if expr_uses_array_memcpy(call.callee):
                    return true
                var bi: ptr_uint = 0
                while bi < call.arguments.len:
                    if expr_uses_array_memcpy(call.arguments.data + bi):
                        return true
                    bi += 1
                return false
            ir.Expr.expr_unary as un:
                return expr_uses_array_memcpy(un.operand)
            ir.Expr.expr_binary as bin:
                return expr_uses_array_memcpy(bin.left) or expr_uses_array_memcpy(bin.right)
            ir.Expr.expr_conditional as cond:
                if expr_uses_array_memcpy(cond.condition) or expr_uses_array_memcpy(cond.then_expression):
                    return true
                return expr_uses_array_memcpy(cond.else_expression)
            ir.Expr.expr_member as member:
                return expr_uses_array_memcpy(member.receiver)
            ir.Expr.expr_index as ix:
                return expr_uses_array_memcpy(ix.receiver) or expr_uses_array_memcpy(ix.index)
            ir.Expr.expr_checked_index as ix:
                return expr_uses_array_memcpy(ix.receiver) or expr_uses_array_memcpy(ix.index)
            ir.Expr.expr_checked_span_index as ix:
                return expr_uses_array_memcpy(ix.receiver) or expr_uses_array_memcpy(ix.index)
            ir.Expr.expr_nullable_index as ix:
                return expr_uses_array_memcpy(ix.receiver) or expr_uses_array_memcpy(ix.index)
            ir.Expr.expr_nullable_span_index as ix:
                return expr_uses_array_memcpy(ix.receiver) or expr_uses_array_memcpy(ix.index)
            ir.Expr.expr_cast as cast:
                return expr_uses_array_memcpy(cast.expression)
            ir.Expr.expr_address_of as addr:
                return expr_uses_array_memcpy(addr.expression)
            ir.Expr.expr_reinterpret as rin:
                return expr_uses_array_memcpy(read(rin.payload).expression)
            ir.Expr.expr_stmt_expr as se:
                return stmts_use_array_memcpy(se.setup) or expr_uses_array_memcpy(se.result)
            ir.Expr.expr_assignment as asg:
                return expr_uses_array_memcpy(asg.target) or expr_uses_array_memcpy(asg.value)
            ir.Expr.expr_simd_lane_with as lw:
                return expr_uses_array_memcpy(lw.src) or expr_uses_array_memcpy(lw.value)
            _:
                return false


public function emit_str_buffer_helpers(e: ref[Emitter]) -> void:
    emit_line(e, "static uintptr_t mt_str_buffer_len(char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {")
    emit_line(e, "  if (*dirty) {")
    emit_line(e, "    uintptr_t current = 0;")
    emit_line(e, "    while (current < cap + 1 && data[current] != '\\0') {")
    emit_line(e, "      current++;")
    emit_line(e, "    }")
    emit_line(e, "    if (current > cap) mt_fatal(\"str_buffer text requires a trailing NUL within capacity\");")
    emit_line(e, "    *len = current;")
    emit_line(e, "    *dirty = false;")
    emit_line(e, "  }")
    emit_line(e, "  return *len;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static uintptr_t mt_str_buffer_capacity(uintptr_t cap) {")
    emit_line(e, "  return cap;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static void mt_str_buffer_clear(char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {")
    emit_line(e, "  memset(data, 0, cap + 1);")
    emit_line(e, "  *len = 0;")
    emit_line(e, "  *dirty = false;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        "static void mt_str_buffer_assign(mt_str value, char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {",
    )
    emit_line(e, "  if (value.len > cap) mt_fatal(\"str_buffer.assign exceeds capacity\");")
    emit_line(e, "  memcpy(data, value.data, value.len);")
    emit_line(e, "  data[value.len] = '\\0';")
    emit_line(e, "  *len = value.len;")
    emit_line(e, "  *dirty = false;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(
        e,
        "static void mt_str_buffer_append(mt_str suffix, char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {",
    )
    emit_line(e, "  uintptr_t current = mt_str_buffer_len(data, cap, len, dirty);")
    emit_line(e, "  uintptr_t total = current + suffix.len;")
    emit_line(e, "  if (total > cap) mt_fatal(\"str_buffer.append exceeds capacity\");")
    emit_line(e, "  memcpy(data + current, suffix.data, suffix.len);")
    emit_line(e, "  data[total] = '\\0';")
    emit_line(e, "  *len = total;")
    emit_line(e, "  *dirty = false;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static const char* mt_str_buffer_as_cstr(char* data, uintptr_t cap, uintptr_t* len, bool* dirty) {")
    emit_line(e, "  (void)mt_str_buffer_len(data, cap, len, dirty);")
    emit_line(e, "  return data;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_line(e, "static char* mt_str_buffer_prepare_write(char* data, uintptr_t cap, bool* dirty) {")
    emit_line(e, "  data[cap] = '\\0';")
    emit_line(e, "  *dirty = true;")
    emit_line(e, "  return data;")
    emit_line(e, "}")

# =============================================================================
#  Format string runtime helpers
# =============================================================================

public function uses_format_helpers(program: ir.Program) -> bool:
    # The dynamic format builder and the explicit sinks share one helper block;
    # a sink can call an append/len helper directly without ever calling
    # `mt_format_append_bytes` or `mt_format_str_make` (a text-only str_buffer
    # sink, for example), so detect every helper the lowering can emit.
    var names = vec.Vec[str].create()
    defer: names.release()
    names.push("mt_format_append_bytes")
    names.push("mt_format_str_make")
    names.push("mt_format_str_make_scratch")
    names.push("mt_format_str_make_compiler_temp")
    names.push("mt_format_str_release")
    names.push("mt_format_cstr_len")
    names.push("mt_format_append_str")
    names.push("mt_format_append_cstr")
    names.push("mt_format_append_int")
    names.push("mt_format_append_uint")
    names.push("mt_format_append_ptr_uint")
    names.push("mt_format_append_long")
    names.push("mt_format_append_ulong")
    names.push("mt_format_append_bool")
    names.push("mt_format_append_float")
    names.push("mt_format_append_double")
    names.push("mt_format_append_double_precision")
    names.push("mt_format_append_ulong_hex")
    names.push("mt_format_append_ulong_hex_upper")
    names.push("mt_format_append_long_hex")
    names.push("mt_format_append_long_hex_upper")
    names.push("mt_format_append_ulong_oct")
    names.push("mt_format_append_long_oct")
    names.push("mt_format_append_ulong_bin")
    names.push("mt_format_append_long_bin")
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            var ni: ptr_uint = 0
            while ni < names.len:
                let name_ptr = names.get(ni) else:
                    break
                if body_calls(f.body, read(name_ptr)):
                    return true
                ni += 1
        i += 1
    return false


function emit_format_string_helpers(e: ref[Emitter]) -> void:
    format_string.emit_format_string_core(e)
    format_string.emit_format_string_length_helpers(e)
    format_string.emit_format_string_append_helpers(e)


public function is_vec_math_name(name: str) -> bool:
    return (
        name == "vec2" or name == "vec3" or name == "vec4"
        or name == "ivec2" or name == "ivec3" or name == "ivec4"
        or name == "mat3" or name == "mat4" or name == "quat"
    )


## True when `t` is a built-in vector/matrix/quaternion: a primitive in the type
## system but a C struct in the generated code.  The equality emitter needs this
## to compare components; the fallback `left != right` is invalid C for them.
public function is_builtin_aggregate_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_primitive as p:
            return is_vec_math_name(p.name)
        _:
            return false


public function is_void_type(t: types.Type) -> bool:
    match t:
        types.Type.ty_primitive as p:
            return p.name == "void"
        types.Type.ty_error:
            return true
        _:
            return false


## Walk statements/expressions collecting native builtin (vec/mat/quat) types
## used only inside a function body (local declarations, expression results), so
## their typedefs are emitted.
function builtin_from_stmts(body: span[ir.Stmt], needed: ref[map_mod.Map[str, bool]]) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            builtin_from_stmt(body.data + i, needed)
        i += 1


function builtin_from_stmt(sp: ptr[ir.Stmt], needed: ref[map_mod.Map[str, bool]]) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                collect_builtin_types(needed, loc.ty)
                builtin_from_expr(loc.value, needed)
            ir.Stmt.stmt_assignment as asg:
                builtin_from_expr(asg.target, needed)
                builtin_from_expr(asg.value, needed)
            ir.Stmt.stmt_expression as ex:
                builtin_from_expr(ex.expression, needed)
            ir.Stmt.stmt_return as r:
                let rv = r.value else:
                    return
                builtin_from_expr(rv, needed)
            ir.Stmt.stmt_block as blk:
                builtin_from_stmts(blk.body, needed)
            ir.Stmt.stmt_if as iff:
                builtin_from_expr(iff.condition, needed)
                builtin_from_stmts(iff.then_body, needed)
                builtin_from_stmts(else_stmts_or_empty(iff.else_body), needed)
            ir.Stmt.stmt_while as w:
                builtin_from_expr(w.condition, needed)
                builtin_from_stmts(w.body, needed)
            ir.Stmt.stmt_for as f:
                builtin_from_stmt(f.init, needed)
                builtin_from_expr(f.condition, needed)
                builtin_from_stmts(f.body, needed)
            ir.Stmt.stmt_switch as sw:
                builtin_from_expr(sw.expression, needed)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    builtin_from_stmts(read(sw.cases.data + ci).body, needed)
                    ci += 1
            _:
                pass


function builtin_from_expr(ep: ptr[ir.Expr], needed: ref[map_mod.Map[str, bool]]) -> void:
    collect_builtin_types(needed, expr_result_type(ep))
    unsafe:
        match read(ep):
            ir.Expr.expr_stmt_expr as se:
                builtin_from_stmts(se.setup, needed)
                builtin_from_expr(se.result, needed)
            ir.Expr.expr_assignment as asg:
                builtin_from_expr(asg.target, needed)
                builtin_from_expr(asg.value, needed)
            ir.Expr.expr_call as c:
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    builtin_from_expr(c.arguments.data + i, needed)
                    i += 1
            ir.Expr.expr_call_indirect as c:
                builtin_from_expr(c.callee, needed)
                var i: ptr_uint = 0
                while i < c.arguments.len:
                    builtin_from_expr(c.arguments.data + i, needed)
                    i += 1
            ir.Expr.expr_binary as b:
                builtin_from_expr(b.left, needed)
                builtin_from_expr(b.right, needed)
            ir.Expr.expr_unary as u:
                builtin_from_expr(u.operand, needed)
            ir.Expr.expr_conditional as cd:
                builtin_from_expr(cd.condition, needed)
                builtin_from_expr(cd.then_expression, needed)
                builtin_from_expr(cd.else_expression, needed)
            ir.Expr.expr_member as m:
                builtin_from_expr(m.receiver, needed)
            ir.Expr.expr_cast as cx:
                builtin_from_expr(cx.expression, needed)
            ir.Expr.expr_address_of as ad:
                builtin_from_expr(ad.expression, needed)
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    builtin_from_expr(read(agg.fields.data + i).value, needed)
                    i += 1
            ir.Expr.expr_array_literal as arr:
                var i: ptr_uint = 0
                while i < arr.elements.len:
                    builtin_from_expr(arr.elements.data + i, needed)
                    i += 1
            _:
                pass


function emit_builtin_type_defs(e: ref[Emitter], program: ir.Program) -> void:
    var needed = map_mod.Map[str, bool].create()
    var fi: ptr_uint = 0
    while fi < program.functions.len:
        var f: ir.Function
        unsafe:
            f = read(program.functions.data + fi)
        collect_builtin_types(ref_of(needed), f.return_type)
        var pi: ptr_uint = 0
        while pi < f.params.len:
            unsafe:
                collect_builtin_types(ref_of(needed), read(f.params.data + pi).ty)
            pi += 1

        # Function bodies use native vector/matrix types in local declarations
        # and expressions that never appear in a signature (`let v = vec3(...)`),
        # so their typedefs must be collected from the body too.
        builtin_from_stmts(f.body, ref_of(needed))
        fi += 1

    # Also scan struct fields and type aliases

    var si: ptr_uint = 0
    while si < program.structs.len:
        var s: ir.StructDecl
        unsafe:
            s = read(program.structs.data + si)
        var sfi: ptr_uint = 0
        while sfi < s.fields.len:
            unsafe:
                collect_builtin_types(ref_of(needed), read(s.fields.data + sfi).ty)
            sfi += 1
        si += 1
    var ti: ptr_uint = 0
    while ti < program.type_aliases.len:
        var ta: ir.TypeAlias
        unsafe:
            ta = read(program.type_aliases.data + ti)
        collect_builtin_types(ref_of(needed), ta.target_type)
        ti += 1

    # Constants, globals, unions and variants can carry vector/matrix types
    # without any function referencing them (host feature detection).
    var ci: ptr_uint = 0
    while ci < program.constants.len:
        collect_builtin_types(ref_of(needed), unsafe: read(program.constants.data + ci).ty)
        ci += 1
    var gi: ptr_uint = 0
    while gi < program.globals.len:
        collect_builtin_types(ref_of(needed), unsafe: read(program.globals.data + gi).ty)
        gi += 1
    var ui: ptr_uint = 0
    while ui < program.unions.len:
        let u = unsafe: read(program.unions.data + ui)
        var ufi: ptr_uint = 0
        while ufi < u.fields.len:
            collect_builtin_types(ref_of(needed), unsafe: read(u.fields.data + ufi).ty)
            ufi += 1
        ui += 1
    var vi: ptr_uint = 0
    while vi < program.variants.len:
        let v = unsafe: read(program.variants.data + vi)
        var ai: ptr_uint = 0
        while ai < v.arms.len:
            let arm = unsafe: read(v.arms.data + ai)
            var afi: ptr_uint = 0
            while afi < arm.fields.len:
                collect_builtin_types(ref_of(needed), unsafe: read(arm.fields.data + afi).ty)
                afi += 1
            ai += 1
        vi += 1

    # Archived host behavior: the whole vector/matrix typedef set is emitted whenever any
    # vector-math type is used, and no blank line is emitted when none are.
    if needed.is_empty():
        return
    emit_line(e, "typedef struct mt_vec2 { float x; float y; } mt_vec2;")
    emit_line(e, "typedef struct mt_vec3 { float x; float y; float z; } mt_vec3;")
    emit_line(e, "typedef struct mt_vec4 { float x; float y; float z; float w; } mt_vec4;")
    emit_line(e, "typedef struct mt_ivec2 { int32_t x; int32_t y; } mt_ivec2;")
    emit_line(e, "typedef struct mt_ivec3 { int32_t x; int32_t y; int32_t z; } mt_ivec3;")
    emit_line(e, "typedef struct mt_ivec4 { int32_t x; int32_t y; int32_t z; int32_t w; } mt_ivec4;")
    emit_line(e, "")
    emit_line(e, "typedef struct mt_mat3 { mt_vec3 col0; mt_vec3 col1; mt_vec3 col2; } mt_mat3;")
    emit_line(e, "typedef struct mt_mat4 { mt_vec4 col0; mt_vec4 col1; mt_vec4 col2; mt_vec4 col3; } mt_mat4;")
    emit_line(e, "typedef struct mt_quat { float x; float y; float z; float w; } mt_quat;")
    emit_line(e, "")

## Collect and emit nullable opt struct definitions for value-type nullables.

function bare_opaque_name(base: types.Type) -> str:
    match base:
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            return im_bp.name
        types.Type.ty_named as n:
            let n_np = unsafe: read(n.payload)
            return n_np.name
        _:
            return ""


public function extract_bare_name(qname: str) -> str:
    var idx = qname.len
    while idx > 0:
        idx -= 1
        if qname.byte_at(idx) == '_':
            return qname.slice(idx + 1, qname.len - idx - 1)
    return qname


function collect_opt_type(
    needed: ref[map_mod.Map[str, types.Type]],
    opaques: ref[map_mod.Map[str, bool]],
    t: types.Type,
) -> void:
    match t:
        types.Type.ty_nullable as nl:
            unsafe:
                let base = read(nl.base)
                if not is_pointer_like_for_nullable(base):
                    let c_key = naming.type_c_key(base)
                    if opaques.get(c_key) != null:
                        return
                    let bare_key = bare_opaque_name(base)
                    if bare_key.len > 0 and opaques.get(bare_key) != null:
                        return
                    let opt_key = strings.join_two("mt_opt_", c_key)
                    if not needed.contains(opt_key):
                        needed.set(opt_key, types.Type.ty_nullable(base = types.alloc_type(base)))
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            var gi: ptr_uint = 0
            while gi < g_bp.args.len:
                unsafe:
                    collect_opt_type(needed, opaques, read(g_bp.args.data + gi))
                gi += 1
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            var ai: ptr_uint = 0
            while ai < im_bp.args.len:
                unsafe:
                    collect_opt_type(needed, opaques, read(im_bp.args.data + ai))
                ai += 1
        types.Type.ty_function as f:
            let f_ft = unsafe: read(f.payload)
            var fi: ptr_uint = 0
            while fi < f_ft.params.len:
                unsafe:
                    collect_opt_type(needed, opaques, read(f_ft.params.data + fi))
                fi += 1
            unsafe:
                collect_opt_type(needed, opaques, read(f_ft.return_type))
        types.Type.ty_tuple as tu:
            let tu_bp = unsafe: read(tu.payload)
            var ei: ptr_uint = 0
            while ei < tu_bp.elements.len:
                unsafe:
                    collect_opt_type(needed, opaques, read(tu_bp.elements.data + ei))
                ei += 1
        _:
            pass


public function collect_opt_struct_decls(
    program: ir.Program,
    opaques: ref[map_mod.Map[str, bool]],
) -> vec.Vec[OptionStructEntry]:
    var needed = map_mod.Map[str, types.Type].create()
    var fi: ptr_uint = 0
    while fi < program.functions.len:
        var f: ir.Function
        unsafe:
            f = read(program.functions.data + fi)
            collect_opt_type(ref_of(needed), opaques, f.return_type)
        var pi: ptr_uint = 0
        while pi < f.params.len:
            unsafe:
                collect_opt_type(ref_of(needed), opaques, read(f.params.data + pi).ty)
            pi += 1
        collect_opt_from_stmts(ref_of(needed), opaques, f.body)
        fi += 1
    var si: ptr_uint = 0
    while si < program.structs.len:
        var s: ir.StructDecl
        unsafe:
            s = read(program.structs.data + si)
        var sfi: ptr_uint = 0
        while sfi < s.fields.len:
            unsafe:
                collect_opt_type(ref_of(needed), opaques, read(s.fields.data + sfi).ty)
            sfi += 1
        si += 1
    var ti: ptr_uint = 0
    while ti < program.type_aliases.len:
        var ta: ir.TypeAlias
        unsafe:
            ta = read(program.type_aliases.data + ti)
        collect_opt_type(ref_of(needed), opaques, ta.target_type)
        ti += 1
    var ci: ptr_uint = 0
    while ci < program.constants.len:
        unsafe:
            collect_opt_type(ref_of(needed), opaques, read(program.constants.data + ci).ty)
        ci += 1
    var gi: ptr_uint = 0
    while gi < program.globals.len:
        unsafe:
            collect_opt_type(ref_of(needed), opaques, read(program.globals.data + gi).ty)
        gi += 1
    var result = vec.Vec[OptionStructEntry].create()
    if needed.len() > 0:
        var key_list = vec.Vec[str].create()
        defer: key_list.release()
        var kiter = needed.keys()
        while true:
            let key_ptr = kiter.next() else:
                break
            unsafe:
                key_list.push(read(key_ptr))
        var viter = key_list.iter()
        while true:
            let key_ptr = viter.next() else:
                break
            unsafe:
                let key_value = read(key_ptr)
                let opt_type = needed.at(key_value).unwrap()
                match opt_type:
                    types.Type.ty_nullable as nl:
                        unsafe:
                            let base_type = read(nl.base)
                            var fields = vec.Vec[ir.Field].create()
                            fields.push(ir.Field(name = "has_value", ty = types.primitive("bool")))
                            fields.push(ir.Field(name = "value", ty = base_type))
                            let decl = ir.StructDecl(
                                name = key_value,
                                linkage_name = key_value,
                                fields = fields.as_span(),
                                packed = false,
                                alignment = 0,
                                source_module = Option[str].none,
                            )
                            result.push(OptionStructEntry(decl = decl, field_store = fields))
                    _:
                        pass
    return result


## Walk statements to collect nullable value types from local variable declarations.
function collect_opt_from_stmts(
    needed: ref[map_mod.Map[str, types.Type]],
    opaques: ref[map_mod.Map[str, bool]],
    body: span[ir.Stmt],
) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            match read(body.data + i):
                ir.Stmt.stmt_local as loc:
                    collect_opt_type(needed, opaques, loc.ty)
                    collect_opt_from_expr(needed, opaques, loc.value)
                ir.Stmt.stmt_assignment as asg:
                    collect_opt_from_expr(needed, opaques, asg.value)
                ir.Stmt.stmt_expression as ex:
                    collect_opt_from_expr(needed, opaques, ex.expression)
                ir.Stmt.stmt_return as ret:
                    # ret.value is ptr[ir.Expr]? — skip for now to avoid prelude match issues

                    pass
                ir.Stmt.stmt_block as blk:
                    collect_opt_from_stmts(needed, opaques, blk.body)
                ir.Stmt.stmt_if as iff:
                    collect_opt_from_expr(needed, opaques, iff.condition)
                    collect_opt_from_stmts(needed, opaques, iff.then_body)
                    collect_opt_from_stmts(needed, opaques, else_stmts_or_empty(iff.else_body))
                ir.Stmt.stmt_while as w:
                    collect_opt_from_expr(needed, opaques, w.condition)
                    collect_opt_from_stmts(needed, opaques, w.body)
                ir.Stmt.stmt_for as f:
                    match read(f.init):
                        ir.Stmt.stmt_local as iloc:
                            collect_opt_type(needed, opaques, iloc.ty)
                            collect_opt_from_expr(needed, opaques, iloc.value)
                        ir.Stmt.stmt_expression as iex:
                            collect_opt_from_expr(needed, opaques, iex.expression)
                        _:
                            pass
                    collect_opt_from_expr(needed, opaques, f.condition)
                    match read(f.post):
                        ir.Stmt.stmt_expression as pex:
                            collect_opt_from_expr(needed, opaques, pex.expression)
                        _:
                            pass
                    collect_opt_from_stmts(needed, opaques, f.body)
                ir.Stmt.stmt_switch as sw:
                    collect_opt_from_expr(needed, opaques, sw.expression)
                    var ci: ptr_uint = 0
                    while ci < sw.cases.len:
                        unsafe:
                            collect_opt_from_stmts(needed, opaques, read(sw.cases.data + ci).body)
                        ci += 1
                _:
                    pass
        i += 1


## Walk expression sub-tree to collect nullable value types.
function collect_opt_from_expr(
    needed: ref[map_mod.Map[str, types.Type]],
    opaques: ref[map_mod.Map[str, bool]],
    ep: ptr[ir.Expr],
) -> void:
    collect_opt_type(needed, opaques, expr_result_type(ep))

## Scan all expressions in function bodies for nullable value types.

function collect_builtin_types(needed: ref[map_mod.Map[str, bool]], t: types.Type) -> void:
    match t:
        types.Type.ty_primitive as p:
            if (
                p.name == "vec2"
                or p.name == "ivec2"
                or p.name == "vec3"
                or p.name == "ivec3"
                or p.name == "vec4"
                or p.name == "ivec4"
                or p.name == "mat3"
                or p.name == "mat4"
                or p.name == "quat"
            ):
                needed.set(p.name, true)
        types.Type.ty_nullable as n:
            unsafe:
                collect_builtin_types(needed, read(n.base))
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            var gi: ptr_uint = 0
            while gi < g_bp.args.len:
                unsafe:
                    collect_builtin_types(needed, read(g_bp.args.data + gi))
                gi += 1
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            var ai: ptr_uint = 0
            while ai < im_bp.args.len:
                unsafe:
                    collect_builtin_types(needed, read(im_bp.args.data + ai))
                ai += 1
        types.Type.ty_function as f:
            let f_ft = unsafe: read(f.payload)
            var fi: ptr_uint = 0
            while fi < f_ft.params.len:
                unsafe:
                    collect_builtin_types(needed, read(f_ft.params.data + fi))
                fi += 1
            unsafe:
                collect_builtin_types(needed, read(f_ft.return_type))
        types.Type.ty_tuple as tu:
            let tu_bp = unsafe: read(tu.payload)
            var ei: ptr_uint = 0
            while ei < tu_bp.elements.len:
                unsafe:
                    collect_builtin_types(needed, read(tu_bp.elements.data + ei))
                ei += 1
        _:
            pass


## Emit `typedef struct <linkage> <linkage>;` for each forward-declarable
## opaque, deduped by linkage (the host's `emit_forward_declarations` opaque
## half).  A re-export's linkage is its backing C name, whose own header may
## already typedef it — C11 allows the identical redefinition.
function emit_opaque_forward_decls(e: ref[Emitter], program: ir.Program) -> void:
    var seen = map_mod.Map[str, bool].create()
    var emitted = false
    var i: ptr_uint = 0
    while i < program.opaques.len:
        var od: ir.OpaqueDecl
        unsafe:
            od = read(program.opaques.data + i)
        if od.forward_declarable and not seen.contains(od.linkage_name) and naming.is_c_identifier(od.linkage_name):
            seen.set(od.linkage_name, true)
            emit_line(e, strings.join_five("typedef struct ", od.linkage_name, " ", od.linkage_name, ";"))
            emitted = true
        i += 1
    if emitted:
        emit_line(e, "")
    seen.release()


public function emit_type_aliases(e: ref[Emitter], program: ir.Program) -> void:
    var ai: ptr_uint = 0
    while ai < program.type_aliases.len:
        var ta: ir.TypeAlias
        unsafe:
            ta = read(program.type_aliases.data + ai)
        var skip = false
        match ta.target_type:
            types.Type.ty_function:
                let mod_c_prefix = naming.module_c_prefix(program.module_name)
                if not ta.qualified_name.starts_with(mod_c_prefix):
                    skip = true
            _:
                pass
        if not skip:
            match ta.backing_c_name:
                Option.some as cname:
                    emit_line(e, strings.join_five("typedef ", cname.value, " ", ta.qualified_name, ";"))
                Option.none:
                    let c_type_str = c_decl(ta.target_type, ta.qualified_name)
                    emit_line(e, strings.join_three("typedef ", c_type_str, ";"))
        ai += 1
    if program.type_aliases.len > 0:
        emit_line(e, "")


## The C backing name of every declared opaque, keyed by the type's qualified C
## key (`std_sdl3_Window` -> `SDL_Window`), so `c_type` renders opaque values as
## the backing type (host `opaque_c_type_name`).
public function collect_opaque_backings(program: ir.Program) -> map_mod.Map[str, str]:
    var m = map_mod.Map[str, str].create()
    var i: ptr_uint = 0
    while i < program.opaques.len:
        var od: ir.OpaqueDecl
        unsafe:
            od = read(program.opaques.data + i)
        match od.source_module:
            Option.some as src:
                m.set(naming.qualified_c_name(src.value, od.name), od.linkage_name)
            Option.none:
                pass
        i += 1
    return m


public function collect_raw_modules(program: ir.Program) -> map_mod.Map[str, bool]:
    var m = map_mod.Map[str, bool].create()
    var i: ptr_uint = 0
    while i < program.raw_modules.len:
        unsafe:
            m.set(read(program.raw_modules.data + i), true)
        i += 1
    return m


public function collect_external_type_backings(program: ir.Program) -> map_mod.Map[str, str]:
    var m = map_mod.Map[str, str].create()
    var i: ptr_uint = 0
    while i < program.external_type_backings.len:
        var backing: ir.ExternalTypeBacking
        unsafe:
            backing = read(program.external_type_backings.data + i)
        m.set(naming.qualified_c_name(backing.module_name, backing.name), backing.c_name)
        i += 1
    return m


public function collect_std_c_backing(program: ir.Program) -> map_mod.Map[str, str]:
    var m = map_mod.Map[str, str].create()
    var ai: ptr_uint = 0
    while ai < program.type_aliases.len:
        var ta: ir.TypeAlias
        unsafe:
            ta = read(program.type_aliases.data + ai)
        match ta.backing_c_name:
            Option.some as cname:
                match ta.target_type:
                    types.Type.ty_imported as im:
                        let im_bp = unsafe: read(im.payload)
                        if im_bp.name != cname.value:
                            m.set(im_bp.name, cname.value)
                    _:
                        pass
            Option.none:
                pass
        ai += 1
    return m


## True when the include set contains the fs/tls support headers, which pull in
## POSIX APIs guarded by the _GNU_SOURCE / _POSIX_C_SOURCE feature-test macros.
function includes_need_feature_macros(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.includes.len:
        unsafe:
            let h = read(program.includes.data + i).header
            if h == "\"fs_support.h\"" or h == "\"tls_support.h\"":
                return true
        i += 1
    return false


## True when any lowered function references offset_of, which requires
## <stddef.h> (mirrors Ruby's program_uses_offsetof?).
function functions_use_offsetof(functions: span[ir.Function]) -> bool:
    var i: ptr_uint = 0
    while i < functions.len:
        if stmts_use_offsetof(unsafe: read(functions.data + i).body):
            return true
        i += 1
    return false


## Check if any IR constant uses offsetof — constants are not in function
## bodies so we must scan them separately.
function constants_use_offsetof(constants: span[ir.Constant]) -> bool:
    var i: ptr_uint = 0
    while i < constants.len:
        unsafe:
            if expr_uses_offsetof(read(constants.data + i).value):
                return true
        i += 1
    return false


function stmts_use_offsetof(body: span[ir.Stmt]) -> bool:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            if stmt_uses_offsetof(body.data + i):
                return true
        i += 1
    return false


function stmt_uses_offsetof(sp: ptr[ir.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return false
                return expr_uses_offsetof(value)
            ir.Stmt.stmt_local as loc:
                return expr_uses_offsetof(loc.value)
            ir.Stmt.stmt_assignment as asg:
                return expr_uses_offsetof(asg.target) or expr_uses_offsetof(asg.value)
            ir.Stmt.stmt_expression as ex:
                return expr_uses_offsetof(ex.expression)
            ir.Stmt.stmt_block as blk:
                return stmts_use_offsetof(blk.body)
            ir.Stmt.stmt_if as iff:
                return expr_uses_offsetof(iff.condition) or stmts_use_offsetof(iff.then_body) or stmts_use_offsetof(else_stmts_or_empty(iff.else_body))
            ir.Stmt.stmt_while as w:
                return expr_uses_offsetof(w.condition) or stmts_use_offsetof(w.body)
            ir.Stmt.stmt_for as f:
                return stmt_uses_offsetof(f.init) or expr_uses_offsetof(f.condition) or stmt_uses_offsetof(f.post) or stmts_use_offsetof(f.body)
            ir.Stmt.stmt_switch as sw:
                if expr_uses_offsetof(sw.expression):
                    return true
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    if stmts_use_offsetof(read(sw.cases.data + ci).body):
                        return true
                    ci += 1
                return false
            ir.Stmt.stmt_static_assert as sa:
                return expr_uses_offsetof(sa.condition) or expr_uses_offsetof(sa.message)
            _:
                return false


function expr_uses_offsetof(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_offsetof:
                return true
            ir.Expr.expr_member as m:
                return expr_uses_offsetof(m.receiver)
            ir.Expr.expr_index as ix:
                return expr_uses_offsetof(ix.receiver) or expr_uses_offsetof(ix.index)
            ir.Expr.expr_checked_index as ci:
                return expr_uses_offsetof(ci.receiver) or expr_uses_offsetof(ci.index)
            ir.Expr.expr_checked_span_index as cs:
                return expr_uses_offsetof(cs.receiver) or expr_uses_offsetof(cs.index)
            ir.Expr.expr_nullable_index as ni:
                return expr_uses_offsetof(ni.receiver) or expr_uses_offsetof(ni.index)
            ir.Expr.expr_nullable_span_index as ns:
                return expr_uses_offsetof(ns.receiver) or expr_uses_offsetof(ns.index)
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    if expr_uses_offsetof(call.arguments.data + i):
                        return true
                    i += 1
                return false
            ir.Expr.expr_call_indirect as call:
                if expr_uses_offsetof(call.callee):
                    return true
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    if expr_uses_offsetof(call.arguments.data + i):
                        return true
                    i += 1
                return false
            ir.Expr.expr_unary as un:
                return expr_uses_offsetof(un.operand)
            ir.Expr.expr_binary as bin:
                return expr_uses_offsetof(bin.left) or expr_uses_offsetof(bin.right)
            ir.Expr.expr_conditional as cond:
                return expr_uses_offsetof(cond.condition) or expr_uses_offsetof(cond.then_expression) or expr_uses_offsetof(cond.else_expression)
            ir.Expr.expr_reinterpret as rin:
                return expr_uses_offsetof(unsafe: read(rin.payload).expression)
            ir.Expr.expr_cast as cast:
                return expr_uses_offsetof(cast.expression)
            ir.Expr.expr_address_of as addr:
                return expr_uses_offsetof(addr.expression)
            ir.Expr.expr_aggregate_literal as agg:
                var i: ptr_uint = 0
                while i < agg.fields.len:
                    if expr_uses_offsetof(read(agg.fields.data + i).value):
                        return true
                    i += 1
                return false
            ir.Expr.expr_variant_literal as vl:
                var i: ptr_uint = 0
                while i < vl.fields.len:
                    if expr_uses_offsetof(read(vl.fields.data + i).value):
                        return true
                    i += 1
                return false
            ir.Expr.expr_array_literal as arr:
                var i: ptr_uint = 0
                while i < arr.elements.len:
                    if expr_uses_offsetof(arr.elements.data + i):
                        return true
                    i += 1
                return false
            _:
                return false


## True when any function allocates or frees an async frame/env through the
## host's refcounted allocator (`feature_detection.rb:161`).
public function uses_async_memory_helpers(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            if body_calls(f.body, "mt_async_alloc") or body_calls(f.body, "mt_async_free"):
                return true
        i += 1
    return false


function emit_async_memory_prototypes(e: ref[Emitter]) -> void:
    emit_line(e, "void* mt_async_alloc(uintptr_t size);")
    emit_line(e, "void mt_async_free(void* frame);")
    emit_line(e, "")


## Async frame/env allocation.  The block is a plain checked `calloc`; the
## earlier magic/refcount header was never retained (`mt_async_retain` had no
## call sites) and `mt_async_free` read the header before the pointer.
function emit_async_memory_helpers(e: ref[Emitter]) -> void:
    emit_helper_line(e, "static void* mt_async_alloc(uintptr_t size) {")
    emit_line(e, "  void* frame = calloc(1, size == 0 ? 1 : size);")
    emit_line(e, "  if (frame == NULL) {")
    emit_line(e, "    abort();")
    emit_line(e, "  }")
    emit_line(e, "  return frame;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_helper_line(e, "static void mt_async_free(void* frame) {")
    emit_line(e, "  free(frame);")
    emit_line(e, "}")
    emit_line(e, "")


function uses_builtin_helpers(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            if body_calls(
                f.body,
                "mt_order_func",
            ) or body_calls(f.body, "mt_equal_func") or body_calls(f.body, "mt_hash_func"):
                return true
        i += 1
    return false


function emit_builtin_helper_prototypes(e: ref[Emitter]) -> void:
    emit_line(e, "int32_t mt_order_func(void const* a, void const* b);")
    emit_line(e, "bool mt_equal_func(void const* a, void const* b);")
    emit_line(e, "uint32_t mt_hash_func(void const* value);")
    emit_line(e, "")


function emit_builtin_helpers(e: ref[Emitter]) -> void:
    emit_helper_line(e, "static int32_t mt_order_func(void const* a, void const* b) {")
    emit_line(e, "  intptr_t diff = (char const*)a - (char const*)b;")
    emit_line(e, "  return diff < 0 ? -1 : diff > 0 ? 1 : 0;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_helper_line(e, "static bool mt_equal_func(void const* a, void const* b) {")
    emit_line(e, "  return a == b;")
    emit_line(e, "}")
    emit_line(e, "")
    emit_helper_line(e, "static uint32_t mt_hash_func(void const* value) {")
    emit_line(e, "  return (uint32_t)(uintptr_t)value;")
    emit_line(e, "}")


## True when the entry point uses the argv → span[str] bridge.
public function uses_entry_argv(program: ir.Program) -> bool:
    var i: ptr_uint = 0
    while i < program.functions.len:
        unsafe:
            let f = read(program.functions.data + i)
            if body_calls(f.body, "mt_entry_argv_to_span_str") or body_calls(f.body, "mt_free_entry_argv_strs"):
                return true
        i += 1
    return false


## Emit the argv → span[str] entry bridge runtime helpers.  Mirrors Ruby's
## mt_entry_argv_to_span_str / mt_free_entry_argv_strs (runtime_helpers.rb).
public function emit_entry_argv_helpers(e: ref[Emitter]) -> void:
    if e.shared_runtime_helpers:
        emit_line(e, "mt_span_str mt_entry_argv_to_span_str(int32_t argc, char** argv, mt_str** items_out);")
        emit_line(e, "void mt_free_entry_argv_strs(mt_str* items);")
        return
    emit_helper_line(e, "static mt_span_str mt_entry_argv_to_span_str(int32_t argc, char** argv, mt_str** items_out) {")
    emit_line(e, "  uintptr_t len = argc > 0 ? (uintptr_t)argc : 0;")
    emit_line(e, "  mt_str* items = NULL;")
    emit_line(e, "  uintptr_t index = 0;")
    emit_line(e, "  if (len > UINTPTR_MAX / sizeof(mt_str)) abort();")
    emit_line(e, "  if (len > 0) {")
    emit_line(e, "    items = (mt_str*)malloc(len * sizeof(mt_str));")
    emit_line(e, "    if (items == NULL) abort();")
    emit_line(e, "  }")
    emit_line(e, "  while (index < len) {")
    emit_line(e, "    char* value = argv[index];")
    emit_line(e, "    items[index] = (mt_str){ .data = value, .len = (uintptr_t)strlen(value) };")
    emit_line(e, "    index++;")
    emit_line(e, "  }")
    emit_line(e, "  *items_out = items;")
    emit_line(e, "  return (mt_span_str){ .data = items, .len = len };")
    emit_line(e, "}")
    emit_line(e, "")
    emit_helper_line(e, "static void mt_free_entry_argv_strs(mt_str* items) {")
    emit_line(e, "  free(items);")
    emit_line(e, "}")


## True when any emitted function calls the foreign str-to-cstr temp helper.
public function uses_foreign_cstr_helper(functions: span[ir.Function]) -> bool:
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            if body_calls(read(functions.data + i).body, "mt_foreign_str_to_cstr_temp"):
                return true
        i += 1
    return false


## True when any emitted function frees a foreign str-to-cstr temporary.
function uses_free_foreign_cstr_helper(functions: span[ir.Function]) -> bool:
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            if body_calls(read(functions.data + i).body, "mt_free_foreign_cstr_temp"):
                return true
        i += 1
    return false


## Emit the `mt_foreign_str_to_cstr_temp` runtime helper: malloc's a
## null-terminated copy of a str value for passing to C foreign functions.
## Mirrors Ruby's c_backend/runtime_helpers.rb `mt_foreign_str_to_cstr_temp`.
function emit_foreign_cstr_helper(e: ref[Emitter]) -> void:
    emit_helper_line(e, "static const char* mt_foreign_str_to_cstr_temp(mt_str value) {")
    emit_line(e, "  if (value.len > UINTPTR_MAX - 1) mt_fatal(\"foreign str temporary size overflow\");")
    emit_line(e, "  char* data = (char*)malloc(value.len + 1);")
    emit_line(e, "  uintptr_t index = 0;")
    emit_line(e, "  if (data == NULL) mt_fatal(\"foreign str temporary allocation failed\");")
    emit_line(e, "  while (index < value.len) {")
    emit_line(e, "    data[index] = value.data[index];")
    emit_line(e, "    index++;")
    emit_line(e, "  }")
    emit_line(e, "  data[value.len] = '\\0';")
    emit_line(e, "  return data;")
    emit_line(e, "}")


## Emit the `mt_free_foreign_cstr_temp` runtime helper: frees a malloc'd
## str-to-cstr temporary after the foreign call returns.  Mirrors Ruby's
## c_backend/runtime_helpers.rb `mt_free_foreign_cstr_temp`.
function emit_free_foreign_cstr_helper(e: ref[Emitter]) -> void:
    emit_helper_line(e, "static void mt_free_foreign_cstr_temp(const char* value) {")
    emit_line(e, "  free((void*)value);")
    emit_line(e, "}")


## Expression rendering lives in c_backend/expression.mt.
public function render_expr(e: ref[Emitter], ep: ptr[ir.Expr]) -> str:
    return expression.render_expr(e, ep)
