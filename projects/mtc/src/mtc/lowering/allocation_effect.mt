## Shared allocation-effect classifier and exhaustive lowered-IR call scanner.
## Used by the `no_heap` contract proof and `mtc explain allocations`.
## Unclassified runtime helpers and external calls are unknown, never skipped.

import std.map as map_mod
import std.vec as vec

import mtc.ir as ir

public const KIND_HEAP: ubyte = 1
public const KIND_SCRATCH: ubyte = 2
public const KIND_TEMP: ubyte = 4

public const CLASS_NONE: ubyte = 0
public const CLASS_ALLOC: ubyte = 1
public const CLASS_UNKNOWN: ubyte = 2

public const CALL_DIRECT: ubyte = 1
public const CALL_INDIRECT: ubyte = 2
public const CALL_UNSUPPORTED: ubyte = 3

public struct CalleeEffect:
    status: ubyte
    kind: str
    mask: ubyte
    detail: str

public struct IrCallSite:
    kind: ubyte
    callee: str
    line: ptr_uint
    reason: str

public struct EffectSite:
    kind: str
    mask: ubyte
    operation: str
    detail: str
    line: ptr_uint

public struct CalleeEdge:
    callee_index: ptr_uint
    callee: str
    line: ptr_uint

public struct UnknownEffect:
    reason: str
    name: str
    line: ptr_uint

public struct FunctionEffectFacts:
    direct: vec.Vec[EffectSite]
    callees: vec.Vec[CalleeEdge]
    unknowns: vec.Vec[UnknownEffect]


function alloc_effect(kind: str, mask: ubyte, detail: str) -> CalleeEffect:
    return CalleeEffect(status = CLASS_ALLOC, kind = kind, mask = mask, detail = detail)


function none_effect() -> CalleeEffect:
    return CalleeEffect(status = CLASS_NONE, kind = "", mask = 0, detail = "")


function unknown_effect(detail: str) -> CalleeEffect:
    return CalleeEffect(status = CLASS_UNKNOWN, kind = "", mask = 0, detail = detail)


function is_libc_allocator(callee: str) -> bool:
    return (
        callee == "malloc" or callee == "calloc" or callee == "realloc"
        or callee == "reallocarray" or callee == "valloc"
        or callee == "aligned_alloc" or callee == "posix_memalign"
        or callee == "strdup" or callee == "strndup"
    )


function is_heap_gateway(callee: str) -> bool:
    return (
        callee == "mt_heap_alloc"
        or callee == "mt_heap_calloc"
        or callee == "mt_heap_realloc"
        or callee == "mt_heap_alloc_aligned"
    )


function is_heap_handle_allocator(callee: str) -> bool:
    return (
        callee == "mt_atomic_uint_create"
        or callee == "mt_mutex_create"
        or callee == "mt_mutex_create_recursive"
        or callee == "mt_condition_create"
        or callee == "mt_semaphore_create"
        or callee == "mt_thread_create"
        or callee == "mt_sha256_new"
    )


function is_heap_crypto_helper(callee: str) -> bool:
    return (
        callee == "mt_sha256"
        or callee == "mt_hmac_sha256"
        or callee == "mt_random_bytes"
    )


function is_heap_fs_helper(callee: str) -> bool:
    return (
        callee == "mt_fs_append_bytes"
        or callee == "mt_fs_append_text"
        or callee == "mt_fs_canonicalize"
        or callee == "mt_fs_close_file"
        or callee == "mt_fs_create_directories"
        or callee == "mt_fs_create_temporary_directory"
        or callee == "mt_fs_create_temporary_file"
        or callee == "mt_fs_create_text_exclusive"
        or callee == "mt_fs_current_directory"
        or callee == "mt_fs_ensure_directory"
        or callee == "mt_fs_file_close"
        or callee == "mt_fs_file_read"
        or callee == "mt_fs_get_metadata"
        or callee == "mt_fs_hardlink"
        or callee == "mt_fs_list_entries"
        or callee == "mt_fs_open"
        or callee == "mt_fs_read_bytes"
        or callee == "mt_fs_read_range"
        or callee == "mt_fs_read_text"
        or callee == "mt_fs_remove"
        or callee == "mt_fs_rename"
        or callee == "mt_fs_set_errno_error"
        or callee == "mt_fs_set_message"
        or callee == "mt_fs_set_permissions"
        or callee == "mt_fs_set_uv_error"
        or callee == "mt_fs_temporary_directory"
        or callee == "mt_fs_write_bytes"
        or callee == "mt_fs_write_text"
        or callee == "mt_fs_write_text_flags"
    )


function is_heap_process_helper(callee: str) -> bool:
    return (
        callee == "mt_process_batch_pump"
        or callee == "mt_process_batch_record_failure"
        or callee == "mt_process_batch_slot_finished"
        or callee == "mt_process_batch_start_one"
        or callee == "mt_process_buffer_append"
        or callee == "mt_process_capture"
        or callee == "mt_process_capture_alloc_cb"
        or callee == "mt_process_capture_batch"
        or callee == "mt_process_capture_complete_if_idle"
        or callee == "mt_process_capture_finish"
        or callee == "mt_process_capture_pipe_close_cb"
        or callee == "mt_process_capture_process_close_cb"
        or callee == "mt_process_capture_read_cb"
        or callee == "mt_process_capture_state_start"
        or callee == "mt_process_close_fd"
        or callee == "mt_process_kill"
        or callee == "mt_process_pty_resize"
        or callee == "mt_process_read_exec_error"
        or callee == "mt_process_read_fd"
        or callee == "mt_process_set_fd_cloexec"
        or callee == "mt_process_set_message"
        or callee == "mt_process_set_uv_error"
        or callee == "mt_process_spawn_detached"
        or callee == "mt_process_spawn_interactive"
        or callee == "mt_process_spawn_pty"
        or callee == "mt_process_try_wait"
        or callee == "mt_process_wait"
        or callee == "mt_process_wait_internal"
        or callee == "mt_process_write_fd"
    )


function is_heap_terminal_helper(callee: str) -> bool:
    return (
        callee == "mt_terminal_enter_raw_mode"
        or callee == "mt_terminal_flush_stderr"
        or callee == "mt_terminal_flush_stdout"
        or callee == "mt_terminal_get_size"
        or callee == "mt_terminal_leave_raw_mode"
        or callee == "mt_terminal_read_stdin"
        or callee == "mt_terminal_set_errno_error"
        or callee == "mt_terminal_set_message"
        or callee == "mt_terminal_set_windows_error"
        or callee == "mt_terminal_write_stderr"
        or callee == "mt_terminal_write_stdout"
        or callee == "mt_terminal_write_stream"
    )


function is_heap_durable_helper(callee: str) -> bool:
    return (
        callee == "mt_durable_close_fd"
        or callee == "mt_durable_fsync_fd"
        or callee == "mt_durable_lock_fd"
        or callee == "mt_durable_open_lock"
        or callee == "mt_durable_open_target"
        or callee == "mt_durable_open_temp"
        or callee == "mt_durable_set_errno_error"
        or callee == "mt_durable_set_message"
        or callee == "mt_durable_sync_directory"
        or callee == "mt_durable_unlock_fd"
        or callee == "mt_durable_write_all"
    )


function is_heap_tls_helper(callee: str) -> bool:
    return (
        callee == "mt_tls_client_create"
        or callee == "mt_tls_client_handshake"
        or callee == "mt_tls_client_read"
        or callee == "mt_tls_client_shutdown"
        or callee == "mt_tls_client_write"
        or callee == "mt_tls_configure_peer_name"
        or callee == "mt_tls_exchange"
        or callee == "mt_tls_exchange_impl"
        or callee == "mt_tls_grow_buffer"
        or callee == "mt_tls_load_verify_paths"
        or callee == "mt_tls_map_nonblocking_status"
        or callee == "mt_tls_set_errno_error"
        or callee == "mt_tls_set_gai_error"
        or callee == "mt_tls_set_mbed_error"
        or callee == "mt_tls_set_message"
        or callee == "mt_tls_set_ssl_error"
        or callee == "mt_tls_ssl_io_status"
    )


function is_heap_zlib_helper(callee: str) -> bool:
    return (
        callee == "mt_gzip_compress"
        or callee == "mt_gzip_decompress"
        or callee == "mt_zlib_set_message"
        or callee == "mt_zlib_set_zlib_error"
    )


function is_heap_clay_helper(callee: str) -> bool:
    return (
        callee == "mt_clay_create"
        or callee == "mt_clay_open"
        or callee == "mt_clay_open_id"
        or callee == "mt_clay_text"
    )


function is_heap_runtime_support(callee: str) -> bool:
    return (
        is_heap_fs_helper(callee)
        or is_heap_process_helper(callee)
        or is_heap_terminal_helper(callee)
        or is_heap_durable_helper(callee)
        or is_heap_tls_helper(callee)
        or is_heap_zlib_helper(callee)
        or is_heap_clay_helper(callee)
    )


function classify_allocation(callee: str) -> CalleeEffect:
    if callee == "mt_format_str_make":
        return alloc_effect(
            "heap", KIND_HEAP, "formatted string heap buffer (released by compiler cleanup)"
        )
    if callee == "mt_format_str_make_scratch":
        return alloc_effect(
            "scratch", KIND_SCRATCH, "formatted temporary in the thread scratch arena"
        )
    if callee == "mt_format_str_make_compiler_temp":
        return alloc_effect(
            "compiler-temp", KIND_TEMP, "statement-scoped compiler-temporary formatted buffer"
        )
    if callee == "mt_str_concat":
        return alloc_effect("scratch", KIND_SCRATCH, "concatenated str in the thread scratch arena")
    if callee == "mt_async_alloc":
        return alloc_effect(
            "heap", KIND_HEAP, "async frame or proc capture environment allocated with calloc"
        )
    if callee == "mt_detach_run":
        return alloc_effect("heap", KIND_HEAP, "detached-thread handle allocated with malloc")
    if callee == "mt_entry_argv_to_span_str":
        return alloc_effect(
            "heap", KIND_HEAP, "process argv span backing array allocated with malloc"
        )
    if callee == "mt_foreign_str_to_cstr_temp":
        return alloc_effect(
            "heap", KIND_HEAP, "foreign str-to-cstr temporary allocated with malloc for one call"
        )
    if callee == "mt_scratch_alloc":
        return alloc_effect("scratch", KIND_SCRATCH, "thread-local scratch arena allocation")
    if callee == "mt_compiler_temp_alloc":
        return alloc_effect(
            "compiler-temp", KIND_TEMP, "statement-scoped compiler-temporary arena allocation"
        )
    if is_heap_gateway(callee):
        return alloc_effect(
            "heap", KIND_HEAP, "heap allocator request through the compiler heap gateway"
        )
    if is_libc_allocator(callee):
        return alloc_effect(
            "heap", KIND_HEAP, "C heap allocator request from the standard library"
        )
    if is_heap_handle_allocator(callee):
        return alloc_effect(
            "heap", KIND_HEAP, "runtime handle allocated with malloc"
        )
    if is_heap_crypto_helper(callee):
        return alloc_effect(
            "heap", KIND_HEAP, "runtime cryptographic helper allocates or may allocate heap state"
        )
    if is_heap_runtime_support(callee):
        return alloc_effect(
            "heap", KIND_HEAP, "runtime support buffer allocated with malloc or realloc"
        )
    if (
        callee == "mt_parallel_for" or callee == "mt_spawn_all"
        or callee == "mt_spawn_tasks"
    ):
        return alloc_effect(
            "heap", KIND_HEAP, "worker-thread startup allocates runtime state"
        )
    return CalleeEffect(status = CLASS_NONE, kind = "", mask = 0, detail = "")


function is_safe_heap_gateway(callee: str) -> bool:
    return (
        callee == "mt_heap_free"
        or callee == "mt_heap_get_active_region"
        or callee == "mt_heap_set_active_region"
        or callee == "mt_heap_get_live_regions"
        or callee == "mt_heap_set_live_regions"
    )


function is_safe_sync_or_thread_primitive(callee: str) -> bool:
    return (
        callee == "mt_mutex_destroy" or callee == "mt_mutex_lock"
        or callee == "mt_mutex_try_lock" or callee == "mt_mutex_unlock"
        or callee == "mt_condition_destroy" or callee == "mt_condition_signal"
        or callee == "mt_condition_broadcast" or callee == "mt_condition_wait"
        or callee == "mt_semaphore_destroy" or callee == "mt_semaphore_post"
        or callee == "mt_semaphore_wait" or callee == "mt_semaphore_try_wait"
        or callee == "mt_atomic_uint_destroy" or callee == "mt_atomic_uint_load"
        or callee == "mt_atomic_uint_store" or callee == "mt_atomic_uint_fetch_add"
        or callee == "mt_atomic_uint_fetch_sub"
        or callee == "mt_atomic_uint_compare_exchange"
        or callee == "mt_thread_handle_size" or callee == "mt_thread_join"
        or callee == "mt_thread_detach" or callee == "mt_thread_sleep_ms"
        or callee == "mt_thread_error_text"
    )


function is_safe_runtime_support(callee: str) -> bool:
    if (
        callee == "mt_fs_default_temporary_directory"
        or callee == "mt_fs_path_kind"
    ):
        return true
    if (
        callee == "mt_process_cpu_count"
        or callee == "mt_process_environ_accessor"
        or callee == "mt_process_environ_length"
    ):
        return true
    if (
        callee == "mt_terminal_stdin_is_tty"
        or callee == "mt_terminal_stdout_is_tty"
        or callee == "mt_terminal_stderr_is_tty"
    ):
        return true
    if callee == "mt_sha256_update" or callee == "mt_sha256_final":
        return true
    return false


function is_safe_compiler_primitive(callee: str) -> bool:
    if callee == "mt_fatal" or callee == "mt_fatal_str":
        return true
    if (
        callee == "mt_str_index" or callee == "mt_str_slice"
        or callee == "mt_format_str_release"
        or callee == "mt_async_free" or callee == "mt_detach_join"
        or callee == "mt_scratch_mark_state_v2" or callee == "mt_scratch_reset_v2"
        or callee == "mt_scratch_reserved_bytes" or callee == "mt_scratch_used_bytes"
        or callee == "mt_scratch_release_all"
        or callee == "mt_compiler_temp_mark_state"
        or callee == "mt_compiler_temp_reset"
        or callee == "mt_compiler_temp_reserved_bytes"
        or callee == "mt_compiler_temp_used_bytes"
        or callee == "mt_compiler_temp_release_all"
    ):
        return true
    if (
        callee == "mt_str_buffer_append" or callee == "mt_str_buffer_assign"
        or callee == "mt_str_buffer_as_cstr" or callee == "mt_str_buffer_capacity"
        or callee == "mt_str_buffer_clear" or callee == "mt_str_buffer_len"
        or callee == "mt_str_buffer_prepare_write"
    ):
        return true
    if (
        callee == "mt_format_check_capacity"
        or callee.starts_with("mt_format_append_")
        or (callee.starts_with("mt_format_") and callee.ends_with("_len"))
    ):
        return true
    if (
        callee.starts_with("mt_checked_index_array_")
        or callee.starts_with("mt_checked_span_index_")
        or callee.starts_with("mt_nullable_index_array_")
        or callee.starts_with("mt_nullable_span_index_")
        or callee.starts_with("mt_span_slice_")
        or callee.starts_with("mt_const_span_slice_")
        or callee.starts_with("mt_struct_eq_")
        or callee.starts_with("mt_variant_eq_")
    ):
        return true
    if (
        callee.starts_with("mt_ctype_") or callee.starts_with("mt_math_")
        or callee.starts_with("mt_errno_")
    ):
        return true
    if callee.starts_with("mt_free_") or callee == "mt_sha256_free":
        return true
    if (
        callee == "mt_thread_id"
        or callee == "mt_string_memcpy" or callee == "mt_string_memmove"
        or callee == "mt_string_memset" or callee == "mt_string_memcmp"
        or callee == "mt_string_memchr" or callee == "mt_string_strlen"
        or callee == "mt_string_strcmp" or callee == "mt_string_strncmp"
        or callee == "mt_string_strchr" or callee == "mt_string_strrchr"
        or callee == "mt_string_strstr"
    ):
        return true
    if is_safe_heap_gateway(callee):
        return true
    if is_safe_sync_or_thread_primitive(callee):
        return true
    if is_safe_runtime_support(callee):
        return true
    if (
        callee == "memcpy" or callee == "memmove" or callee == "memset"
        or callee == "memcmp" or callee == "strlen"
        or callee == "__mt_volatile_read" or callee == "__mt_volatile_write"
        or callee == "__mt_inline_asm"
        or callee == "__atomic_load_n" or callee == "__atomic_store_n"
        or callee == "__atomic_fetch_add" or callee == "__atomic_fetch_sub"
        or callee == "__atomic_exchange_n" or callee == "__atomic_compare_exchange_n"
    ):
        return true
    return false


public function classify_callee(callee: str) -> CalleeEffect:
    let allocation = classify_allocation(callee)
    if allocation.status == CLASS_ALLOC:
        return allocation
    if is_safe_compiler_primitive(callee):
        return none_effect()
    if callee.starts_with("mt_"):
        return unknown_effect("unclassified-runtime-call")
    return unknown_effect("external-call")


function push_call_site(
    sites: ref[vec.Vec[IrCallSite]],
    kind: ubyte,
    callee: str,
    line: ptr_uint,
    reason: str,
) -> void:
    sites.push(IrCallSite(kind = kind, callee = callee, line = line, reason = reason))


function scan_expr_calls(ep: ptr[ir.Expr], line: ptr_uint, sites: ref[vec.Vec[IrCallSite]]) -> void:
    let expr = unsafe: read(ep)
    match expr:
        ir.Expr.expr_call as call:
            push_call_site(sites, CALL_DIRECT, call.callee, line, "")
            if call.callee == "mt_detach_run" and call.arguments.len > 0:
                let first_arg = unsafe: read(call.arguments.data + 0)
                match first_arg:
                    ir.Expr.expr_name as worker:
                        push_call_site(sites, CALL_DIRECT, worker.name, line, "")
                    _:
                        pass
            var ai: ptr_uint = 0
            while ai < call.arguments.len:
                unsafe: scan_expr_calls(call.arguments.data + ai, line, sites)
                ai += 1
        ir.Expr.expr_call_indirect as call:
            push_call_site(sites, CALL_INDIRECT, "", line, "indirect-call")
            scan_expr_calls(call.callee, line, sites)
            var ai: ptr_uint = 0
            while ai < call.arguments.len:
                unsafe: scan_expr_calls(call.arguments.data + ai, line, sites)
                ai += 1
        ir.Expr.expr_member as item:
            scan_expr_calls(item.receiver, line, sites)
        ir.Expr.expr_index as item:
            scan_expr_calls(item.receiver, line, sites)
            scan_expr_calls(item.index, line, sites)
        ir.Expr.expr_checked_index as item:
            scan_expr_calls(item.receiver, line, sites)
            scan_expr_calls(item.index, line, sites)
        ir.Expr.expr_checked_span_index as item:
            scan_expr_calls(item.receiver, line, sites)
            scan_expr_calls(item.index, line, sites)
        ir.Expr.expr_nullable_index as item:
            scan_expr_calls(item.receiver, line, sites)
            scan_expr_calls(item.index, line, sites)
        ir.Expr.expr_nullable_span_index as item:
            scan_expr_calls(item.receiver, line, sites)
            scan_expr_calls(item.index, line, sites)
        ir.Expr.expr_unary as item:
            scan_expr_calls(item.operand, line, sites)
        ir.Expr.expr_binary as item:
            scan_expr_calls(item.left, line, sites)
            scan_expr_calls(item.right, line, sites)
        ir.Expr.expr_conditional as item:
            scan_expr_calls(item.condition, line, sites)
            scan_expr_calls(item.then_expression, line, sites)
            scan_expr_calls(item.else_expression, line, sites)
        ir.Expr.expr_reinterpret as item:
            let payload = unsafe: read(item.payload)
            scan_expr_calls(payload.expression, line, sites)
        ir.Expr.expr_address_of as item:
            scan_expr_calls(item.expression, line, sites)
        ir.Expr.expr_cast as item:
            scan_expr_calls(item.expression, line, sites)
        ir.Expr.expr_aggregate_literal as item:
            var fi: ptr_uint = 0
            while fi < item.fields.len:
                unsafe: scan_expr_calls(read(item.fields.data + fi).value, line, sites)
                fi += 1
        ir.Expr.expr_variant_literal as item:
            var fi: ptr_uint = 0
            while fi < item.fields.len:
                unsafe: scan_expr_calls(read(item.fields.data + fi).value, line, sites)
                fi += 1
        ir.Expr.expr_array_literal as item:
            var ei: ptr_uint = 0
            while ei < item.elements.len:
                unsafe: scan_expr_calls(item.elements.data + ei, line, sites)
                ei += 1
        ir.Expr.expr_stmt_expr as item:
            var si: ptr_uint = 0
            while si < item.setup.len:
                unsafe: scan_stmt_calls(item.setup.data + si, line, sites)
                si += 1
            scan_expr_calls(item.result, line, sites)
        ir.Expr.expr_assignment as item:
            scan_expr_calls(item.target, line, sites)
            scan_expr_calls(item.value, line, sites)
        ir.Expr.expr_simd_lane_with as item:
            scan_expr_calls(item.src, line, sites)
            scan_expr_calls(item.index, line, sites)
            scan_expr_calls(item.value, line, sites)
        ir.Expr.expr_name:
            pass
        ir.Expr.expr_sizeof:
            pass
        ir.Expr.expr_alignof:
            pass
        ir.Expr.expr_offsetof:
            pass
        ir.Expr.expr_integer_literal:
            pass
        ir.Expr.expr_unsigned_integer_literal:
            pass
        ir.Expr.expr_float_literal:
            pass
        ir.Expr.expr_string_literal:
            pass
        ir.Expr.expr_boolean_literal:
            pass
        ir.Expr.expr_null_literal:
            pass
        ir.Expr.expr_zero_init:
            pass
        _:
            push_call_site(sites, CALL_UNSUPPORTED, "", line, "unsupported-ir-node")


function scan_stmt_calls(sp: ptr[ir.Stmt], line: ptr_uint, sites: ref[vec.Vec[IrCallSite]]) -> void:
    let stmt = unsafe: read(sp)
    match stmt:
        ir.Stmt.stmt_local as item:
            scan_expr_calls(item.value, item.line, sites)
        ir.Stmt.stmt_assignment as item:
            scan_expr_calls(item.target, line, sites)
            scan_expr_calls(item.value, line, sites)
        ir.Stmt.stmt_block as item:
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe: scan_stmt_calls(item.body.data + i, line, sites)
                i += 1
        ir.Stmt.stmt_if as item:
            scan_expr_calls(item.condition, line, sites)
            var i: ptr_uint = 0
            while i < item.then_body.len:
                unsafe: scan_stmt_calls(item.then_body.data + i, line, sites)
                i += 1
            match item.else_body:
                Option.some as else_body:
                    var ei: ptr_uint = 0
                    while ei < else_body.value.len:
                        unsafe: scan_stmt_calls(else_body.value.data + ei, line, sites)
                        ei += 1
                Option.none:
                    pass
        ir.Stmt.stmt_switch as item:
            scan_expr_calls(item.expression, line, sites)
            var ci: ptr_uint = 0
            while ci < item.cases.len:
                unsafe:
                    let sc = read(item.cases.data + ci)
                    if sc.value != null:
                        scan_expr_calls(ptr[ir.Expr]<-sc.value, line, sites)
                    var bi: ptr_uint = 0
                    while bi < sc.body.len:
                        scan_stmt_calls(sc.body.data + bi, line, sites)
                        bi += 1
                ci += 1
        ir.Stmt.stmt_while as item:
            scan_expr_calls(item.condition, line, sites)
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe: scan_stmt_calls(item.body.data + i, line, sites)
                i += 1
        ir.Stmt.stmt_for as item:
            scan_stmt_calls(item.init, line, sites)
            scan_expr_calls(item.condition, line, sites)
            scan_stmt_calls(item.post, line, sites)
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe: scan_stmt_calls(item.body.data + i, line, sites)
                i += 1
        ir.Stmt.stmt_static_assert as item:
            scan_expr_calls(item.condition, line, sites)
            scan_expr_calls(item.message, line, sites)
        ir.Stmt.stmt_return as item:
            if item.value != null:
                unsafe: scan_expr_calls(ptr[ir.Expr]<-item.value, item.line, sites)
        ir.Stmt.stmt_expression as item:
            scan_expr_calls(item.expression, item.line, sites)
        ir.Stmt.stmt_break:
            pass
        ir.Stmt.stmt_continue:
            pass
        ir.Stmt.stmt_goto:
            pass
        ir.Stmt.stmt_label:
            pass
        _:
            push_call_site(sites, CALL_UNSUPPORTED, "", line, "unsupported-ir-node")


public function scan_function_calls(func: ir.Function) -> vec.Vec[IrCallSite]:
    var sites = vec.Vec[IrCallSite].create()
    var i: ptr_uint = 0
    while i < func.body.len:
        unsafe: scan_stmt_calls(func.body.data + i, 0, ref_of(sites))
        i += 1
    return sites


public function collect_effect_facts(
    func: ir.Function,
    by_linkage: ref[map_mod.Map[str, ptr_uint]],
) -> FunctionEffectFacts:
    var direct = vec.Vec[EffectSite].create()
    var callees = vec.Vec[CalleeEdge].create()
    var unknowns = vec.Vec[UnknownEffect].create()
    var sites = scan_function_calls(func)
    defer: sites.release()
    var i: ptr_uint = 0
    while i < sites.len():
        let site_ptr = sites.get(i) else:
            break
        let site = unsafe: read(site_ptr)
        i += 1
        if site.kind == CALL_INDIRECT:
            unknowns.push(UnknownEffect(reason = "indirect-call", name = "", line = site.line))
            continue
        if site.kind == CALL_UNSUPPORTED:
            unknowns.push(UnknownEffect(reason = site.reason, name = "", line = site.line))
            continue
        let found = by_linkage.get(site.callee)
        if found != null:
            let stored = unsafe: read(found)
            callees.push(CalleeEdge(
                callee_index = stored - 1, callee = site.callee, line = site.line,
            ))
            continue
        let effect = classify_callee(site.callee)
        if effect.status == CLASS_ALLOC:
            direct.push(EffectSite(
                kind = effect.kind, mask = effect.mask, operation = site.callee,
                detail = effect.detail, line = site.line,
            ))
            continue
        if effect.status == CLASS_NONE:
            continue
        unknowns.push(UnknownEffect(
            reason = effect.detail, name = site.callee, line = site.line,
        ))
    return FunctionEffectFacts(direct = direct, callees = callees, unknowns = unknowns)


public function release_effect_facts(facts: ref[FunctionEffectFacts]) -> void:
    facts.direct.release()
    facts.callees.release()
    facts.unknowns.release()
