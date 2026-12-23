## Structured TAP parsing and coverage checks shared by `mtc verify`.
##
## The parser consumes the complete (bounded) test-runner report, not the
## truncated display capture, distinguishes reported rows from executed
## cases, validates IDs/plans/duplicates, and enforces exact expected test
## names including compile-fail fixture rows.

import std.string as string
import std.vec as vec

public struct TapRow:
    id: ptr_uint
    name: string.String
    ## "passed", "skipped" or "failed".
    status: str
    detail: string.String
    timed_out: bool


extending TapRow:
    public editable function release() -> void:
        this.name.release()
        this.detail.release()

public struct TapReport:
    valid: bool
    error_code: str
    error_message: string.String
    has_version: bool
    has_plan: bool
    plan_count: ptr_uint
    rows: vec.Vec[TapRow]
    reported: ptr_uint
    executed: ptr_uint
    passed: ptr_uint
    skipped: ptr_uint
    failed: ptr_uint
    timed_out: ptr_uint


extending TapReport:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.rows.len():
            let item = this.rows.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.rows.release()
        this.error_message.release()

public struct TapCheck:
    ok: bool
    code: str
    message: string.String


extending TapCheck:
    public editable function release() -> void:
        this.message.release()


function set_error(report: ref[TapReport], code: str, message: str) -> void:
    report.valid = false
    report.error_code = code
    report.error_message.release()
    report.error_message = string.String.from_str(message)


function trim_cr(line: str) -> str:
    var end = line.len
    while end > 0 and line.byte_at(end - 1) == 13:
        end -= 1
    return line.slice(0, end)


function parse_unsigned(text: str) -> Option[ptr_uint]:
    if text.len == 0:
        return Option[ptr_uint].none
    var value: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        let b = text.byte_at(index)
        if b < 48 or b > 57:
            return Option[ptr_uint].none
        value = value * 10 + ptr_uint<-(b - 48)
        index += 1
    return Option[ptr_uint].some(value = value)


function row_name_matches(found: str, expected: str) -> bool:
    if found.equal(expected):
        return true
    if found.len != expected.len + 15:
        return false
    if not found.starts_with(expected):
        return false
    return found.slice(expected.len, 15).equal(" (expect_fatal)")


function find_duplicate_name(rows: ref[vec.Vec[TapRow]], name: str) -> bool:
    var index: ptr_uint = 0
    while index < rows.len():
        let item = rows.get(index) else:
            break
        if unsafe: read(item).name.as_str().equal(name):
            return true
        index += 1
    return false


function attach_detail(report: ref[TapReport], detail_text: str) -> bool:
    if report.rows.len() == 0:
        return false
    let row_ptr = report.rows.get(report.rows.len() - 1) else:
        return false
    if unsafe: read(row_ptr).status != "failed":
        return false
    let detail = detail_text.trim_ascii_whitespace()
    unsafe:
        read(row_ptr).detail.release()
        read(row_ptr).detail = string.String.from_str(detail)
        if not read(row_ptr).timed_out and detail.contains_substring("timed out"):
            read(row_ptr).timed_out = true
            report.timed_out += 1
    return true


public function parse_tap(text: str) -> TapReport:
    var report = TapReport(
        valid = true,
        error_code = "",
        error_message = string.String.create(),
        has_version = false,
        has_plan = false,
        plan_count = 0,
        rows = vec.Vec[TapRow].create(),
        reported = 0,
        executed = 0,
        passed = 0,
        skipped = 0,
        failed = 0,
        timed_out = 0,
    )
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text.len:
        if index == text.len or text.byte_at(index) == 10:
            let line = trim_cr(text.slice(start, index - start))
            if line.len > 0:
                if line.starts_with("#"):
                    pass
                else if line.starts_with("TAP version "):
                    if report.has_version:
                        set_error(ref_of(report), "test-report-duplicate-version", "duplicate TAP version line")
                        return report
                    let version_text = line.slice(12, line.len - 12)
                    let version_opt = parse_unsigned(version_text)
                    let version = version_opt else:
                        set_error(ref_of(report), "test-report-invalid-version", "malformed TAP version line")
                        return report
                    if version != 13 and version != 14:
                        set_error(ref_of(report), "test-report-invalid-version", "unsupported TAP version")
                        return report
                    report.has_version = true
                else if line.starts_with("1.."):
                    if report.has_plan:
                        set_error(ref_of(report), "test-report-duplicate-plan", "duplicate TAP plan line")
                        return report
                    let plan_text = line.slice(3, line.len - 3)
                    let plan_count_opt = parse_unsigned(plan_text)
                    let plan_count = plan_count_opt else:
                        set_error(ref_of(report), "test-report-invalid-plan", "malformed TAP plan line")
                        return report
                    report.has_plan = true
                    report.plan_count = plan_count
                else if line.starts_with("ok ") or line.starts_with("not ok "):
                    let is_ok = line.starts_with("ok ")
                    let prefix_len: ptr_uint = if is_ok: 3 else: 7
                    let rest = line.slice(prefix_len, line.len - prefix_len)
                    var scan: ptr_uint = 0
                    while scan < rest.len:
                        let b = rest.byte_at(scan)
                        if b < 48 or b > 57:
                            break
                        scan += 1
                    if scan == 0:
                        set_error(ref_of(report), "test-report-malformed", "TAP result row is missing its test number")
                        return report
                    let id_opt = parse_unsigned(rest.slice(0, scan))
                    let id = id_opt else:
                        set_error(ref_of(report), "test-report-malformed", "TAP result row has an invalid test number")
                        return report
                    if id != report.rows.len() + 1:
                        set_error(
                            ref_of(report), "test-report-duplicate-id",
                            "TAP result IDs must be unique and sequential starting at 1",
                        )
                        return report
                    let remainder = rest.slice(scan, rest.len - scan)
                    if not remainder.starts_with(" - ") or remainder.len <= 3:
                        set_error(ref_of(report), "test-report-malformed", "TAP result row is missing its test name")
                        return report
                    var name_text = remainder.slice(3, remainder.len - 3)
                    var skipped = false
                    match name_text.find_substring(" # SKIP"):
                        Option.some as skip_at:
                            if not is_ok:
                                set_error(
                                    ref_of(report), "test-report-malformed",
                                    "TAP failure row cannot carry a SKIP directive",
                                )
                                return report
                            name_text = name_text.slice(0, skip_at.value)
                            skipped = true
                        Option.none:
                            pass
                    if name_text.len == 0:
                        set_error(ref_of(report), "test-report-malformed", "TAP result row has an empty test name")
                        return report
                    if find_duplicate_name(ref_of(report.rows), name_text):
                        set_error(ref_of(report), "test-report-duplicate-name", "duplicate TAP test name")
                        return report
                    var status = "passed"
                    if not is_ok:
                        status = "failed"
                    else if skipped:
                        status = "skipped"
                    report.rows.push(TapRow(
                        id = id,
                        name = string.String.from_str(name_text),
                        status = status,
                        detail = string.String.create(),
                        timed_out = false,
                    ))
                    report.reported += 1
                    if status == "skipped":
                        report.skipped += 1
                    else if status == "failed":
                        report.failed += 1
                        report.executed += 1
                    else:
                        report.passed += 1
                        report.executed += 1
                else if line.equal("  ---") or line.equal("  ..."):
                    pass
                else if line.starts_with("  message: "):
                    let detail_text = line.slice(11, line.len - 11)
                    if not attach_detail(ref_of(report), detail_text):
                        set_error(
                            ref_of(report), "test-report-malformed",
                            "TAP diagnostic line does not follow a failing result",
                        )
                        return report
                else:
                    set_error(ref_of(report), "test-report-malformed", "unexpected line in TAP report")
                    return report
            start = index + 1
        index += 1
    if not report.has_version:
        set_error(ref_of(report), "test-report-missing-version", "TAP report is missing its version line")
        return report
    if not report.has_plan:
        set_error(ref_of(report), "test-report-missing-plan", "TAP report is missing its plan line")
        return report
    if report.rows.len() != report.plan_count:
        set_error(
            ref_of(report), "test-report-incomplete",
            "TAP plan count does not match the number of result rows",
        )
        return report
    return report


public function check_tap_coverage(
    report: ref[TapReport],
    expected_names: ref[vec.Vec[string.String]],
) -> TapCheck:
    if not report.valid:
        return TapCheck(
            ok = false,
            code = report.error_code,
            message = string.String.from_str(report.error_message.as_str()),
        )
    if report.reported != expected_names.len():
        return TapCheck(
            ok = false,
            code = "test-report-incomplete",
            message = string.String.from_str("TAP report row count does not match the selected test set"),
        )
    var expected_index: ptr_uint = 0
    while expected_index < expected_names.len():
        let expected_ptr = expected_names.get(expected_index) else:
            break
        let expected = unsafe: read(expected_ptr).as_str()
        var matches: ptr_uint = 0
        var row_index: ptr_uint = 0
        while row_index < report.rows.len():
            let row_ptr = report.rows.get(row_index) else:
                break
            if row_name_matches(unsafe: read(row_ptr).name.as_str(), expected):
                matches += 1
            row_index += 1
        if matches != 1:
            var message = string.String.from_str("missing or duplicate result for selected test: ")
            message.append(expected)
            return TapCheck(ok = false, code = "test-report-incomplete", message = message)
        expected_index += 1
    if report.executed == 0:
        if report.skipped > 0:
            return TapCheck(
                ok = false,
                code = "all-tests-skipped",
                message = string.String.from_str("all selected test rows were skipped"),
            )
        return TapCheck(
            ok = false,
            code = "no-executed-tests",
            message = string.String.from_str("no selected test rows were executed"),
        )
    return TapCheck(ok = true, code = "", message = string.String.create())
