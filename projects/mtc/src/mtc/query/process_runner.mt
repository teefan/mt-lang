## Sandboxed child-process capture for verify stages: wall-clock timeout, memory
## cap through prlimit, bounded separate UTF-8-safe stdout/stderr capture and
## process-group cleanup on timeout.

import std.fs as fs
import std.process as process_mod
import std.string as string
import std.time as time
import std.vec as vec

public const CHILD_CAPTURE_LIMIT: ptr_uint = 65536


type InterruptHandler = fn(signum: int) -> void


external function signal(signum: int, handler: InterruptHandler) -> InterruptHandler

var interrupt_flag: bool = false


function interrupt_handler(signum: int) -> void:
    interrupt_flag = true


public function install_interrupt_handler() -> void:
    interrupt_flag = false
    let _ = signal(2, interrupt_handler)


public function interrupt_requested() -> bool:
    return interrupt_flag

public struct ChildCapture:
    started: bool
    timed_out: bool
    cancelled: bool
    exit_code: long
    term_signal: int
    spawn_error: string.String
    stdout: string.String
    stderr: string.String
    stdout_bytes: ptr_uint
    stderr_bytes: ptr_uint
    truncated: bool
    report_stdout: string.String
    report_truncated: bool


extending ChildCapture:
    public editable function release() -> void:
        this.spawn_error.release()
        this.stdout.release()
        this.stderr.release()
        this.report_stdout.release()

    public function success() -> bool:
        return (
            this.started and not this.timed_out and not this.cancelled
            and this.term_signal == 0 and this.exit_code == 0
        )


function monotonic_ms() -> double:
    var ts = zero[time.TimeSpec]
    if time.monotonic(ref_of(ts)) != 0:
        return 0.0
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1000000.0


function memory_limit_text(mem_mb: ptr_uint) -> string.String:
    var result = string.String.create()
    result.append("--as=")
    var byte_count = mem_mb * 1024 * 1024
    if byte_count == 0:
        result.append("1073741824")
    else:
        var number = byte_count
        var digits = vec.Vec[ubyte].create()
        defer: digits.release()
        while number > 0:
            digits.push(ubyte<-(number % 10) + 48)
            number = number / 10
        var index = digits.len()
        while index > 0:
            index -= 1
            let item = digits.get(index) else:
                break
            result.push_byte(unsafe: read(item))
    return result


function is_cont(byte_value: ubyte) -> bool:
    return byte_value >= 128 and byte_value <= 191


## Length of a valid UTF-8 scalar starting at `offset`, or 0 when invalid.
function utf8_sequence_length(data: ptr[ubyte], length: ptr_uint, offset: ptr_uint) -> ptr_uint:
    let b0 = unsafe: read(data + offset)
    if b0 < 128:
        return 1
    if b0 >= 194 and b0 <= 223:
        if offset + 1 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        if is_cont(b1):
            return 2
        return 0
    if b0 == 224:
        if offset + 2 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        if b1 >= 160 and b1 <= 191 and is_cont(b2):
            return 3
        return 0
    if b0 >= 225 and b0 <= 236:
        if offset + 2 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        if is_cont(b1) and is_cont(b2):
            return 3
        return 0
    if b0 == 237:
        if offset + 2 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        if b1 >= 128 and b1 <= 159 and is_cont(b2):
            return 3
        return 0
    if b0 >= 238 and b0 <= 239:
        if offset + 2 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        if is_cont(b1) and is_cont(b2):
            return 3
        return 0
    if b0 == 240:
        if offset + 3 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        let b3 = unsafe: read(data + offset + 3)
        if b1 >= 144 and b1 <= 191 and is_cont(b2) and is_cont(b3):
            return 4
        return 0
    if b0 >= 241 and b0 <= 243:
        if offset + 3 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        let b3 = unsafe: read(data + offset + 3)
        if is_cont(b1) and is_cont(b2) and is_cont(b3):
            return 4
        return 0
    if b0 == 244:
        if offset + 3 >= length:
            return 0
        let b1 = unsafe: read(data + offset + 1)
        let b2 = unsafe: read(data + offset + 2)
        let b3 = unsafe: read(data + offset + 3)
        if b1 >= 128 and b1 <= 143 and is_cont(b2) and is_cont(b3):
            return 4
        return 0
    return 0


## Copy raw bytes into an owned String, repairing invalid UTF-8 with U+FFFD and
## never exceeding CHILD_CAPTURE_LIMIT bytes.  This keeps JSON/TAP output valid
## even when a child emits arbitrary binary noise.
function append_capture_bytes_limited(
    target: ref[string.String],
    source: string.String,
    limit: ptr_uint,
    truncated: ref[bool],
) -> void:
    let data_ptr = source.data else:
        return
    var cursor: ptr_uint = 0
    while cursor < source.len:
        let sequence_len = utf8_sequence_length(data_ptr, source.len, cursor)
        let output_len = if sequence_len > 0: sequence_len else: 3
        if target.len > limit or target.len + output_len > limit:
            read(truncated) = true
            return
        if sequence_len > 0:
            var bi: ptr_uint = 0
            while bi < sequence_len:
                target.push_byte(unsafe: read(data_ptr + cursor + bi))
                bi += 1
            cursor += sequence_len
        else:
            target.push_byte(239)
            target.push_byte(191)
            target.push_byte(189)
            cursor += 1


function append_capture_bytes(
    target: ref[string.String],
    source: string.String,
    truncated: ref[bool],
) -> void:
    append_capture_bytes_limited(target, source, CHILD_CAPTURE_LIMIT, truncated)


function append_int_text(target: ref[string.String], value: int) -> void:
    if value == 0:
        target.push_byte(48)
        return
    var magnitude = value
    if magnitude < 0:
        target.push_byte(45)
        magnitude = -magnitude
    var digits = vec.Vec[ubyte].create()
    defer: digits.release()
    while magnitude > 0:
        digits.push(ubyte<-((magnitude % 10) + 48))
        magnitude = magnitude / 10
    var index = digits.len()
    while index > 0:
        index -= 1
        let item = digits.get(index) else:
            break
        target.push_byte(unsafe: read(item))


## Best-effort process-group signal via util-linux `kill`; the child is started
## under `setsid` when available so descendants (e.g. a compiled test binary)
## are cleaned up with the wrapper.
function signal_process_group(pid: int, signal: int, have_setsid: bool) -> void:
    if not have_setsid or pid <= 0 or not fs.is_file("/usr/bin/kill"):
        return
    var target = string.String.from_str("-")
    defer: target.release()
    append_int_text(ref_of(target), pid)
    var args = vec.Vec[str].create()
    defer: args.release()
    args.push("/usr/bin/kill")
    args.push("-s")
    if signal == 9:
        args.push("KILL")
    else:
        args.push("TERM")
    args.push("--")
    args.push(target.as_str())
    match process_mod.capture(args.as_span()):
        Result.success as payload:
            var captured = payload.value
            captured.release()
        Result.failure as failure:
            var proc_error = failure.error
            proc_error.release()


## Run one child command with a wall-clock timeout and address-space cap.
## Output is captured separately, bounded and repaired to valid UTF-8; a
## timeout terminates the process group and reaps the child before returning.
public function run_capture_limited(
    args: vec.Vec[str],
    cwd: str,
    timeout_ms: double,
    mem_mb: ptr_uint,
) -> ChildCapture:
    return run_capture_limited_report(args, cwd, timeout_ms, mem_mb, 0)


public function run_capture_limited_report(
    args: vec.Vec[str],
    cwd: str,
    timeout_ms: double,
    mem_mb: ptr_uint,
    report_limit: ptr_uint,
) -> ChildCapture:
    var command = vec.Vec[str].create()
    defer: command.release()
    var have_setsid = false
    if fs.is_file("/usr/bin/setsid"):
        command.push("/usr/bin/setsid")
        have_setsid = true
    var prlimit_bin = "/usr/bin/prlimit"
    if not fs.is_file(prlimit_bin):
        prlimit_bin = "prlimit"
    command.push(prlimit_bin)
    var as_arg = memory_limit_text(mem_mb)
    defer: as_arg.release()
    command.push(as_arg.as_str())
    command.push("--")
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        command.push(unsafe: read(item))
        index += 1

    if interrupt_requested():
        return ChildCapture(
            started = false, timed_out = false, cancelled = true, exit_code = -1, term_signal = 0,
            spawn_error = string.String.create(), stdout = string.String.create(),
            stderr = string.String.create(), stdout_bytes = 0, stderr_bytes = 0,
            truncated = false, report_stdout = string.String.create(), report_truncated = false,
        )
    match process_mod.spawn_in(command.as_span(), cwd):
        Result.failure as failure:
            var proc_error = failure.error
            var message = string.String.from_str(proc_error.message.as_str())
            proc_error.release()
            return ChildCapture(
                started = false, timed_out = false, cancelled = false, exit_code = -1, term_signal = 0,
                spawn_error = message, stdout = string.String.create(),
                stderr = string.String.create(), stdout_bytes = 0, stderr_bytes = 0,
                truncated = false, report_stdout = string.String.create(), report_truncated = false,
            )
        Result.success as spawned:
            var child = spawned.value
            defer: child.release()
            let child_pid = child.pid
            let _ = child.close_stdin()
            var stdout_buf = string.String.create()
            var stderr_buf = string.String.create()
            var report_buf = string.String.create()
            var stdout_open = true
            var stderr_open = true
            var stdout_total: ptr_uint = 0
            var stderr_total: ptr_uint = 0
            var truncated = false
            var report_truncated = false
            var timed_out = false
            var cancelled = false
            var deadline = monotonic_ms() + timeout_ms
            var exit_code: long = -1
            var term_signal: int = 0
            var waited = false
            while not waited:
                if interrupt_requested() and not cancelled:
                    cancelled = true
                    signal_process_group(child_pid, 15, have_setsid)
                    let _ = child.kill(15)
                    time.sleep(time.milliseconds(20))
                    signal_process_group(child_pid, 9, have_setsid)
                    let _ = child.kill(9)
                    break
                if timeout_ms > 0.0 and monotonic_ms() >= deadline:
                    timed_out = true
                    signal_process_group(child_pid, 15, have_setsid)
                    let _ = child.kill(15)
                    time.sleep(time.milliseconds(20))
                    signal_process_group(child_pid, 9, have_setsid)
                    let _ = child.kill(9)
                    break
                var did_read = false
                if stdout_open:
                    did_read = true
                    match child.read_stdout(5):
                        Result.success as payload:
                            var data = payload.value
                            stdout_total += data.data.len
                            append_capture_bytes(ref_of(stdout_buf), data.data, ref_of(truncated))
                            if report_limit > 0 and not report_truncated:
                                append_capture_bytes_limited(
                                    ref_of(report_buf), data.data, report_limit, ref_of(report_truncated),
                                )
                            let closed = data.closed
                            data.release()
                            if closed:
                                stdout_open = false
                                let _ = child.close_stdout()
                        Result.failure:
                            stdout_open = false
                if stderr_open:
                    did_read = true
                    match child.read_stderr(5):
                        Result.success as payload:
                            var data = payload.value
                            stderr_total += data.data.len
                            append_capture_bytes(ref_of(stderr_buf), data.data, ref_of(truncated))
                            let closed = data.closed
                            data.release()
                            if closed:
                                stderr_open = false
                                let _ = child.close_stderr()
                        Result.failure:
                            stderr_open = false
                if not stdout_open and not stderr_open:
                    match child.try_wait():
                        Result.success as status_option:
                            match status_option.value:
                                Option.some as status_some:
                                    exit_code = status_some.value.exit_code
                                    term_signal = status_some.value.term_signal
                                    waited = true
                                Option.none:
                                    time.sleep(time.milliseconds(2))
                        Result.failure as wait_failure:
                            var wait_error = wait_failure.error
                            wait_error.release()
                            time.sleep(time.milliseconds(2))
                else if not did_read:
                    time.sleep(time.milliseconds(2))
            if not waited:
                match child.wait():
                    Result.success as status_payload:
                        exit_code = status_payload.value.exit_code
                        term_signal = status_payload.value.term_signal
                    Result.failure as wait_failure:
                        var wait_error = wait_failure.error
                        wait_error.release()
            else if have_setsid and not timed_out and not cancelled:
                # Clean up any descendant still alive in the former group.
                signal_process_group(child_pid, 9, true)
            return ChildCapture(
                started = true, timed_out = timed_out, cancelled = cancelled,
                exit_code = exit_code, term_signal = term_signal,
                spawn_error = string.String.create(), stdout = stdout_buf,
                stderr = stderr_buf, stdout_bytes = stdout_total, stderr_bytes = stderr_total,
                truncated = truncated, report_stdout = report_buf, report_truncated = report_truncated,
            )
