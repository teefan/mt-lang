## Cross-module declaration move (`mtc refactor move`, `mtc.refactor.v1`).
##
## Moves one public top-level function to another module in the same package:
## removes the declaration (with attached documentation), inserts it at the
## destination, rewrites every proven call/value reference to a qualified
## destination reference, and adds/removes imports deterministically.

import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk
import mtc.loader.path_resolver as resolver
import mtc.parser.ast as ast
import mtc.query.output as output_mod
import mtc.query.refactor_source as refactor_source
import mtc.query.refactor_transaction as transaction
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public struct RefactorMovePlan:
    ok: bool
    complete: bool
    status: string.String
    plan_id: string.String
    symbol_name: string.String
    old_qualified_name: string.String
    new_qualified_name: string.String
    from_module: string.String
    to_module: string.String
    source_path: string.String
    destination_path: string.String
    options_key: string.String
    references_updated: ptr_uint
    files: vec.Vec[transaction.RefactorFilePlan]
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RefactorMovePlan:
    public editable function release() -> void:
        this.status.release()
        this.plan_id.release()
        this.symbol_name.release()
        this.old_qualified_name.release()
        this.new_qualified_name.release()
        this.from_module.release()
        this.to_module.release()
        this.source_path.release()
        this.destination_path.release()
        this.options_key.release()
        var index: ptr_uint = 0
        while index < this.files.len():
            let item = this.files.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.files.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


struct PendingFile:
    path_abs: string.String
    path_rel: string.String
    source: str
    edits: vec.Vec[transaction.RefactorEdit]


extending PendingFile:
    public editable function release() -> void:
        this.path_abs.release()
        this.path_rel.release()
        var index: ptr_uint = 0
        while index < this.edits.len():
            let item = this.edits.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.edits.release()


struct CallerPlan:
    module_name: string.String
    qualified_mode: bool


extending CallerPlan:
    public editable function release() -> void:
        this.module_name.release()


struct OldImportInfo:
    module_name: string.String
    alias: string.String
    line: ptr_uint


extending OldImportInfo:
    public editable function release() -> void:
        this.module_name.release()
        this.alias.release()


struct PlannedImport:
    module_name: string.String
    alias: string.String


extending PlannedImport:
    public editable function release() -> void:
        this.module_name.release()
        this.alias.release()


function empty_move_plan(options_key: str) -> RefactorMovePlan:
    return RefactorMovePlan(
        ok = false,
        complete = false,
        status = string.String.from_str("refused"),
        plan_id = string.String.create(),
        symbol_name = string.String.create(),
        old_qualified_name = string.String.create(),
        new_qualified_name = string.String.create(),
        from_module = string.String.create(),
        to_module = string.String.create(),
        source_path = string.String.create(),
        destination_path = string.String.create(),
        options_key = string.String.from_str(options_key),
        references_updated = 0,
        files = vec.Vec[transaction.RefactorFilePlan].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function clear_move_files(plan: ref[RefactorMovePlan]) -> void:
    var index: ptr_uint = 0
    while index < plan.files.len():
        let item = plan.files.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    plan.files.clear()


function refuse_move(
    plan: ref[RefactorMovePlan],
    path_rel: str,
    line: ptr_uint,
    column: ptr_uint,
    code: str,
    message: str,
) -> void:
    clear_move_files(plan)
    plan.ok = false
    plan.complete = false
    plan.status = string.String.from_str("refused")
    plan.references_updated = 0
    plan.diagnostics.push(output_mod.create_diagnostic(
        path_rel, line, column, 0, "error", code, message,
    ))


function release_pending_files(items: ref[vec.Vec[PendingFile]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_caller_plans(items: ref[vec.Vec[CallerPlan]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_old_imports(items: ref[vec.Vec[OldImportInfo]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_planned_imports(items: ref[vec.Vec[PlannedImport]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_move_text_edits(edits: ref[vec.Vec[transaction.RefactorEdit]]) -> void:
    var index: ptr_uint = 0
    while index < edits.len():
        let item = edits.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    edits.release()


function find_pending_index(files: ref[vec.Vec[PendingFile]], path_rel: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < files.len():
        let item = files.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function add_edit_for_module(
    files: ref[vec.Vec[PendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    edit: transaction.RefactorEdit,
) -> Option[string.String]:
    var owned = edit
    let module_ptr = snapshot.find_module(module_name) else:
        owned.release()
        return Option[string.String].some(value = string.String.from_str(
            "caller module is unavailable",
        ))
    let module_info = unsafe: read(module_ptr)
    let existing = find_pending_index(files, module_info.path_rel.as_str())
    match existing:
        Option.some as index_opt:
            let item = files.get(index_opt.value) else:
                owned.release()
                return Option[string.String].some(value = string.String.create())
            unsafe: read(item).edits.push(owned)
            return Option[string.String].none()
        Option.none:
            var pending = PendingFile(
                path_abs = string.String.from_str(module_info.path_abs.as_str()),
                path_rel = string.String.from_str(module_info.path_rel.as_str()),
                source = module_info.source,
                edits = vec.Vec[transaction.RefactorEdit].create(),
            )
            pending.edits.push(owned)
            files.push(pending)
            return Option[string.String].none()


function import_module_name(parts: span[str]) -> string.String:
    var target = string.String.create()
    var index: ptr_uint = 0
    while index < parts.len:
        if index > 0:
            target.push_byte(46)
        target.append(unsafe: read(parts.data + index))
        index += 1
    return target


function import_alias_text(alias_name: Option[str], parts: span[str]) -> string.String:
    match alias_name:
        Option.some as named:
            return string.String.from_str(named.value)
        Option.none:
            if parts.len == 0:
                return string.String.create()
            let last = unsafe: read(parts.data + (parts.len - 1))
            return string.String.from_str(last)


function existing_import_alias(file: ast.SourceFile, target_module: str) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        index += 1
        match decl:
            ast.Decl.decl_import as imported:
                var target = import_module_name(imported.path.parts)
                let matches = target.as_str().equal(target_module)
                target.release()
                if matches:
                    return Option[string.String].some(value = import_alias_text(
                        imported.alias_name, imported.path.parts,
                    ))
            _:
                pass
    return Option[string.String].none


function alias_occupied(file: ast.SourceFile, alias: str) -> bool:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        index += 1
        match decl:
            ast.Decl.decl_import as imported:
                var existing = import_alias_text(imported.alias_name, imported.path.parts)
                let same = existing.as_str().equal(alias)
                existing.release()
                if same:
                    return true
            _:
                pass
    return false


function choose_import_alias(file: ast.SourceFile, destination_module: str) -> string.String:
    let base = refactor_source.last_segment(destination_module)
    var candidate = string.String.from_str(base)
    if not alias_occupied(file, candidate.as_str()):
        return candidate
    candidate.release()
    candidate = string.String.create()
    candidate.append(base)
    candidate.append("_refactor")
    var suffix: ptr_uint = 2
    while alias_occupied(file, candidate.as_str()):
        candidate.release()
        candidate = string.String.create()
        candidate.append(base)
        candidate.append("_refactor")
        candidate.append_format(f"#{suffix}")
        suffix += 1
    return candidate


function source_import_target(file: ast.SourceFile, alias: str) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        index += 1
        match decl:
            ast.Decl.decl_import as imported:
                var candidate = import_alias_text(imported.alias_name, imported.path.parts)
                let matches = candidate.as_str().equal(alias)
                candidate.release()
                if matches:
                    return Option[string.String].some(value = import_module_name(imported.path.parts))
            _:
                pass
    return Option[string.String].none()


function planned_import_alias(
    planned: ref[vec.Vec[PlannedImport]],
    module_name: str,
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < planned.len():
        let item_ptr = planned.get(index) else:
            break
        let item = unsafe: read(item_ptr)
        if item.module_name.as_str().equal(module_name):
            return Option[string.String].some(value = string.String.from_str(item.alias.as_str()))
        index += 1
    return Option[string.String].none()


function planned_alias_occupied(planned: ref[vec.Vec[PlannedImport]], alias: str) -> bool:
    var index: ptr_uint = 0
    while index < planned.len():
        let item_ptr = planned.get(index) else:
            break
        if unsafe: read(item_ptr).alias.as_str().equal(alias):
            return true
        index += 1
    return false


function identifier_used_in_text(text: str, name: str) -> bool:
    var index: ptr_uint = 0
    while index < text.len:
        if not refactor_source.identifier_byte(text.byte_at(index)):
            index += 1
            continue
        let start = index
        while index < text.len and refactor_source.identifier_byte(text.byte_at(index)):
            index += 1
        if index - start == name.len and text.slice(start, index - start).equal(name):
            return true
    return false


function planned_import_occupied(
    planned: ref[vec.Vec[PlannedImport]],
    file: ast.SourceFile,
    alias: str,
    avoid_text: str,
) -> bool:
    return (
        alias_occupied(file, alias)
        or planned_alias_occupied(planned, alias)
        or identifier_used_in_text(avoid_text, alias)
    )


function ensure_planned_import(
    planned: ref[vec.Vec[PlannedImport]],
    file: ast.SourceFile,
    module_name: str,
    avoid_text: str,
) -> string.String:
    match planned_import_alias(planned, module_name):
        Option.some as existing:
            return existing.value
        Option.none:
            pass
    match existing_import_alias(file, module_name):
        Option.some as existing:
            return existing.value
        Option.none:
            pass
    let base = refactor_source.last_segment(module_name)
    var candidate = string.String.from_str(base)
    if planned_import_occupied(planned, file, candidate.as_str(), avoid_text):
        candidate.release()
        candidate = string.String.create()
        candidate.append(base)
        candidate.append("_refactor")
        var suffix: ptr_uint = 2
        while planned_import_occupied(planned, file, candidate.as_str(), avoid_text):
            candidate.release()
            candidate = string.String.create()
            candidate.append(base)
            candidate.append("_refactor")
            candidate.append_format(f"#{suffix}")
            suffix += 1
    planned.push(PlannedImport(
        module_name = string.String.from_str(module_name),
        alias = string.String.from_str(candidate.as_str()),
    ))
    return candidate


function add_planned_imports_edit(
    files: ref[vec.Vec[PendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    file: ast.SourceFile,
    source: str,
    planned: span[PlannedImport],
) -> Option[string.String]:
    if planned.len == 0:
        return Option[string.String].none()
    var offset: ptr_uint = 0
    var has_imports = false
    if file.imports.len > 0:
        has_imports = true
        let last_decl = unsafe: read(file.imports.data + (file.imports.len - 1))
        match last_decl:
            ast.Decl.decl_import as imported:
                offset = refactor_source.after_line_offset(source, imported.line)
            _:
                offset = 0
    var replacement = string.String.create()
    defer: replacement.release()
    if offset > 0 and source.byte_at(offset - 1) != 10:
        replacement.push_byte(10)
    var index: ptr_uint = 0
    while index < planned.len:
        let item = unsafe: read(planned.data + index)
        index += 1
        replacement.append("import ")
        replacement.append(item.module_name.as_str())
        replacement.append(" as ")
        replacement.append(item.alias.as_str())
        replacement.push_byte(10)
    if not has_imports:
        replacement.push_byte(10)
        replacement.push_byte(10)
    let pos = refactor_source.position_at_offset(source, offset)
    let edit = transaction.make_edit(
        offset, offset, replacement.as_str(), pos.line, pos.column,
    )
    return add_edit_for_module(files, snapshot, module_name, edit)


function identifier_end_at(source: str, start: ptr_uint) -> ptr_uint:
    var end = start
    while end < source.len and refactor_source.identifier_byte(source.byte_at(end)):
        end += 1
    return end


struct ReferenceRootInfo:
    kind: str
    start: ptr_uint


function classify_reference_root(source: str, token_start: ptr_uint) -> ReferenceRootInfo:
    var cursor = token_start
    while cursor > 0 and (
        source.byte_at(cursor - 1) == 32 or source.byte_at(cursor - 1) == 9
    ):
        cursor -= 1
    if cursor == 0 or source.byte_at(cursor - 1) != 46:
        return ReferenceRootInfo(kind = "bare", start = token_start)
    cursor -= 1
    while cursor > 0 and (
        source.byte_at(cursor - 1) == 32 or source.byte_at(cursor - 1) == 9
    ):
        cursor -= 1
    while true:
        while true:
            var before = cursor
            while before > 0 and (
                source.byte_at(before - 1) == 32 or source.byte_at(before - 1) == 9
            ):
                before -= 1
            if before == 0 or source.byte_at(before - 1) != 93:
                break
            var scan = before
            var depth: ptr_uint = 0
            var matched = false
            while scan > 0:
                scan -= 1
                let value = source.byte_at(scan)
                if value == 93:
                    depth += 1
                else if value == 91:
                    if depth > 0:
                        depth -= 1
                    if depth == 0:
                        matched = true
                        cursor = scan
                        break
            if not matched:
                return ReferenceRootInfo(kind = "complex", start = token_start)
        let ident_end = cursor
        while cursor > 0 and refactor_source.identifier_byte(source.byte_at(cursor - 1)):
            cursor -= 1
        if cursor == ident_end:
            return ReferenceRootInfo(kind = "complex", start = token_start)
        var look = cursor
        while look > 0 and (
            source.byte_at(look - 1) == 32 or source.byte_at(look - 1) == 9
        ):
            look -= 1
        if look > 0 and source.byte_at(look - 1) == 46:
            cursor = look - 1
            while cursor > 0 and (
                source.byte_at(cursor - 1) == 32 or source.byte_at(cursor - 1) == 9
            ):
                cursor -= 1
            continue
        return ReferenceRootInfo(kind = "chain", start = cursor)


function qualifier_prefix_end(source: str, root_end: ptr_uint) -> ptr_uint:
    var pos = root_end
    while pos < source.len and (
        source.byte_at(pos) == 32 or source.byte_at(pos) == 9
    ):
        pos += 1
    if pos < source.len and source.byte_at(pos) == 46:
        pos += 1
        while pos < source.len and (
            source.byte_at(pos) == 32 or source.byte_at(pos) == 9
        ):
            pos += 1
    return pos


function append_move_text_edit(
    edits: ref[vec.Vec[transaction.RefactorEdit]],
    start: ptr_uint,
    end: ptr_uint,
    replacement: str,
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < edits.len():
        let item_ptr = edits.get(index) else:
            break
        let item = unsafe: read(item_ptr)
        index += 1
        if item.start_byte == start and item.end_byte == end:
            if item.replacement.as_str().equal(replacement):
                return Option[string.String].none()
            var conflict = string.String.from_str("conflicting reference rewrites")
            return Option[string.String].some(value = conflict)
        if item.start_byte < end and start < item.end_byte:
            var overlap = string.String.from_str("overlapping reference rewrites")
            return Option[string.String].some(value = overlap)
    edits.push(transaction.make_edit(start, end, replacement, 1, 1))
    return Option[string.String].none()


function add_import_edit(
    files: ref[vec.Vec[PendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    file: ast.SourceFile,
    source: str,
    destination_module: str,
    alias: str,
) -> Option[string.String]:
    var offset: ptr_uint = 0
    var has_imports = false
    if file.imports.len > 0:
        has_imports = true
        let last_decl = unsafe: read(file.imports.data + (file.imports.len - 1))
        match last_decl:
            ast.Decl.decl_import as imported:
                offset = refactor_source.after_line_offset(source, imported.line)
            _:
                offset = 0
    var replacement = string.String.create()
    defer: replacement.release()
    if offset > 0 and source.byte_at(offset - 1) != 10:
        replacement.push_byte(10)
    replacement.append("import ")
    replacement.append(destination_module)
    replacement.append(" as ")
    replacement.append(alias)
    replacement.push_byte(10)
    if not has_imports:
        replacement.push_byte(10)
        replacement.push_byte(10)
    let pos = refactor_source.position_at_offset(source, offset)
    let edit = transaction.make_edit(
        offset, offset, replacement.as_str(), pos.line, pos.column,
    )
    return add_edit_for_module(files, snapshot, module_name, edit)


function ensure_caller_plan(
    caller_plans: ref[vec.Vec[CallerPlan]],
    files: ref[vec.Vec[PendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    file: ast.SourceFile,
    source: str,
    destination_module: str,
    destination_unqualified: bool,
) -> Result[ptr_uint, string.String]:
    var index: ptr_uint = 0
    while index < caller_plans.len():
        let ptr = caller_plans.get(index) else:
            break
        if unsafe: read(ptr).module_name.as_str().equal(module_name):
            return Result[ptr_uint, string.String].success(value = index)
        index += 1
    var qualified_mode = true
    if module_name.equal(destination_module) and destination_unqualified:
        qualified_mode = false
    if qualified_mode:
        match existing_import_alias(file, destination_module):
            Option.some as existing:
                existing.value.release()
            Option.none:
                var alias = choose_import_alias(file, destination_module)
                defer: alias.release()
                match add_import_edit(
                    files, snapshot, module_name, file, source, destination_module, alias.as_str(),
                ):
                    Option.some as error:
                        return Result[ptr_uint, string.String].failure(error = error.value)
                    Option.none:
                        pass
    caller_plans.push(CallerPlan(
        module_name = string.String.from_str(module_name),
        qualified_mode = qualified_mode,
    ))
    return Result[ptr_uint, string.String].success(value = caller_plans.len() - 1)


function module_plan_alias(
    caller_plans: ref[vec.Vec[CallerPlan]],
    index: ptr_uint,
    file: ast.SourceFile,
    destination_module: str,
) -> string.String:
    let plan_ptr = caller_plans.get(index) else:
        return string.String.create()
    let plan = unsafe: read(plan_ptr)
    if not plan.qualified_mode:
        return string.String.create()
    match existing_import_alias(file, destination_module):
        Option.some as existing:
            return existing.value
        Option.none:
            return choose_import_alias(file, destination_module)


function line_looks_like_doc(source: str, line: ptr_uint) -> bool:
    let text = refactor_source.line_text(source, line)
    let range = refactor_source.trim_ascii_span(text)
    if range.end - range.start < 2:
        return false
    return text.byte_at(range.start) == 35 and text.byte_at(range.start + 1) == 35


function declaration_start_line(source: str, declaration_line: ptr_uint) -> ptr_uint:
    var start = declaration_line
    while start > 1 and line_looks_like_doc(source, start - 1):
        start -= 1
    return start


function declaration_remove_range(
    source: str,
    decl_start: ptr_uint,
    last_line: ptr_uint,
) -> refactor_source.RefactorSourceRange:
    var start = decl_start
    var end = refactor_source.after_line_offset(source, last_line)
    while end < source.len and source.byte_at(end) == 10:
        end += 1
    if end >= source.len:
        var newline_count: ptr_uint = 0
        var probe = start
        while probe > 0 and source.byte_at(probe - 1) == 10:
            newline_count += 1
            probe -= 1
        if newline_count > 1:
            start -= newline_count - 1
    return refactor_source.RefactorSourceRange(start = start, end = end)


function build_moved_declaration_text(source: str, start: ptr_uint, end: ptr_uint) -> string.String:
    var text = string.String.create()
    if end > start:
        text.append(source.slice(start, end - start))
    let text_view = text.as_str()
    if text_view.len == 0 or text_view.byte_at(text_view.len - 1) != 10:
        text.push_byte(10)
    return text


function insertion_prefix(target: str) -> string.String:
    var prefix = string.String.create()
    if target.len == 0:
        return prefix
    var trailing_newlines: ptr_uint = 0
    var probe = target.len
    while probe > 0 and target.byte_at(probe - 1) == 10:
        trailing_newlines += 1
        probe -= 1
    var needed: ptr_uint = if trailing_newlines < 3: 3 - trailing_newlines else: 0
    while needed > 0:
        prefix.push_byte(10)
        needed -= 1
    return prefix


function qualifier_start_offset(source: str, name_start: ptr_uint) -> Option[ptr_uint]:
    if name_start == 0:
        return Option[ptr_uint].none
    var before = name_start
    while before > 0 and (
        source.byte_at(before - 1) == 32 or source.byte_at(before - 1) == 9
    ):
        before -= 1
    if before == 0 or source.byte_at(before - 1) != 46:
        return Option[ptr_uint].none
    before -= 1
    while before > 0 and (
        source.byte_at(before - 1) == 32 or source.byte_at(before - 1) == 9
    ):
        before -= 1
    let alias_end = before
    while before > 0 and refactor_source.identifier_byte(source.byte_at(before - 1)):
        before -= 1
    if alias_end == before:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = before)


function destination_has_capturing_name(
    source: str,
    name: str,
    ranges: span[refactor_source.RefactorSourceRange],
) -> bool:
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(diags))
    defer: tokens.release()
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if not refactor_source.token_is_identifier_text(token, source, name):
            continue
        if refactor_source.offset_in_ranges(token.start_offset, ranges):
            continue
        return true
    return false


function old_import_for_module(
    file: ast.SourceFile,
    caller_module: str,
    source_module: str,
) -> Option[OldImportInfo]:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        index += 1
        match decl:
            ast.Decl.decl_import as imported:
                var target = import_module_name(imported.path.parts)
                let matches = target.as_str().equal(source_module)
                target.release()
                if matches:
                    var alias = import_alias_text(imported.alias_name, imported.path.parts)
                    return Option[OldImportInfo].some(value = OldImportInfo(
                        module_name = string.String.from_str(caller_module),
                        alias = alias,
                        line = imported.line,
                    ))
            _:
                pass
    return Option[OldImportInfo].none


function remember_old_import(
    imports: ref[vec.Vec[OldImportInfo]],
    candidate: OldImportInfo,
) -> void:
    var owned = candidate
    var index: ptr_uint = 0
    while index < imports.len():
        let item = imports.get(index) else:
            break
        let existing = unsafe: read(item)
        if (
            existing.module_name.as_str().equal(owned.module_name.as_str())
            and existing.alias.as_str().equal(owned.alias.as_str())
        ):
            owned.release()
            return
        index += 1
    imports.push(owned)


function import_line_ranges(
    candidate_source: str,
) -> vec.Vec[refactor_source.RefactorSourceRange]:
    var ranges = vec.Vec[refactor_source.RefactorSourceRange].create()
    var line_start: ptr_uint = 0
    while line_start < candidate_source.len:
        var line_end = line_start
        while line_end < candidate_source.len and candidate_source.byte_at(line_end) != 10:
            line_end += 1
        let content = candidate_source.slice(line_start, line_end - line_start)
        let trimmed = refactor_source.trim_ascii_span(content)
        var is_import = false
        if trimmed.end - trimmed.start >= 6:
            is_import = content.starts_with_at(trimmed.start, "import")
        if is_import:
            let range_end = if line_end < candidate_source.len: line_end + 1 else: line_end
            ranges.push(refactor_source.RefactorSourceRange(
                start = line_start, end = range_end,
            ))
        if line_end >= candidate_source.len:
            break
        line_start = line_end + 1
    return ranges


function alias_used_outside_imports(
    candidate_source: str,
    alias: str,
    import_ranges: span[refactor_source.RefactorSourceRange],
) -> bool:
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    var tokens = lexer_mod.lex_reporting(candidate_source, ref_of(diags))
    defer: tokens.release()
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if not refactor_source.token_is_identifier_text(token, candidate_source, alias):
            continue
        if refactor_source.offset_in_ranges(token.start_offset, import_ranges):
            continue
        return true
    return false


function cleanup_unused_old_imports(
    old_imports: ref[vec.Vec[OldImportInfo]],
    files: ref[vec.Vec[PendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < old_imports.len():
        let info_ptr = old_imports.get(index) else:
            break
        let info = unsafe: read(info_ptr)
        index += 1
        let module_ptr = snapshot.find_module(info.module_name.as_str()) else:
            continue
        let module_info = unsafe: read(module_ptr)
        let pending_opt = find_pending_index(files, module_info.path_rel.as_str())
        match pending_opt:
            Option.none:
                continue
            Option.some as pending_idx:
                let pending_ptr = files.get(pending_idx.value) else:
                    continue
                let pending = unsafe: read(pending_ptr)
                var candidate = string.String.create()
                defer: candidate.release()
                match transaction.apply_edits(
                    pending.source, pending.edits.as_span(), ref_of(candidate),
                ):
                    Option.some:
                        continue
                    Option.none:
                        pass
                var ranges = import_line_ranges(candidate.as_str())
                defer: ranges.release()
                if alias_used_outside_imports(
                    candidate.as_str(), info.alias.as_str(), ranges.as_span(),
                ):
                    continue
                let start = refactor_source.line_start_offset(pending.source, info.line)
                var end = refactor_source.after_line_offset(pending.source, info.line)
                var insertion_at_end = false
                var ei: ptr_uint = 0
                while ei < pending.edits.len():
                    let edit_ptr = pending.edits.get(ei) else:
                        break
                    let existing_edit = unsafe: read(edit_ptr)
                    ei += 1
                    if existing_edit.start_byte == end and existing_edit.end_byte == end:
                        insertion_at_end = true
                        break
                if not insertion_at_end:
                    while end < pending.source.len and pending.source.byte_at(end) == 10:
                        end += 1
                let edit = transaction.make_edit(start, end, "", info.line, 1)
                match add_edit_for_module(
                    files, snapshot, info.module_name.as_str(), edit,
                ):
                    Option.some as error:
                        return Option[string.String].some(value = error.value)
                    Option.none:
                        pass
    return Option[string.String].none


function sort_plan_files(files: ref[vec.Vec[transaction.RefactorFilePlan]]) -> void:
    var index: ptr_uint = 1
    while index < files.len():
        var at = index
        while at > 0:
            let left_ptr = files.get(at - 1) else:
                break
            let right_ptr = files.get(at) else:
                break
            let left = unsafe: read(left_ptr)
            let right = unsafe: read(right_ptr)
            if left.path_rel.as_str().compare(right.path_rel.as_str()) <= 0:
                break
            unsafe:
                read(left_ptr) = right
                read(right_ptr) = left
            at -= 1
        index += 1


function build_pending_file_plans(
    files: ref[vec.Vec[PendingFile]],
    output: ref[vec.Vec[transaction.RefactorFilePlan]],
    diff_limit: ptr_uint,
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < files.len():
        let pending_ptr = files.get(index) else:
            break
        let pending = unsafe: read(pending_ptr)
        index += 1
        if pending.edits.len() == 0:
            continue
        match transaction.make_file_plan(
            pending.path_abs.as_str(),
            pending.path_rel.as_str(),
            pending.source,
            pending.edits.as_span(),
            diff_limit,
        ):
            Result.failure as failure:
                var error = failure.error
                var message = string.String.create()
                message.append(pending.path_rel.as_str())
                message.append(": ")
                message.append(error.as_str())
                error.release()
                return Option[string.String].some(value = message)
            Result.success as success:
                output.push(success.value)
    sort_plan_files(output)
    return Option[string.String].none


function collect_target_edges(
    facts: ref[symbols.FactSet],
    qualified_name: str,
    edges: ref[vec.Vec[ptr_uint]],
) -> Option[str]:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.target.as_str().equal(qualified_name):
            if edge.kind != "call" and edge.kind != "value_reference" and edge.kind != "method_call":
                return Option[str].some(value = "declaration is referenced through an unsupported relationship")
            if not edge.certainty.equal("proven"):
                return Option[str].some(value = "declaration has an uncertain reference; move would be incomplete")
            edges.push(index)
        index += 1
    return Option[str].none()


public function preview_move(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
    destination_module: str,
    options_key: str,
    diff_limit: ptr_uint,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RefactorMovePlan:
    var plan = empty_move_plan(options_key)
    let sym_ptr = facts.symbols.get(symbol_index) else:
        refuse_move(ref_of(plan), "", 1, 1, "refactor/unknown-symbol", "symbol index is unavailable")
        return plan
    let sym = unsafe: read(sym_ptr)
    plan.symbol_name = string.String.from_str(sym.name.as_str())
    plan.old_qualified_name = string.String.from_str(sym.qualified_name.as_str())
    plan.from_module = string.String.from_str(sym.module_name.as_str())
    plan.source_path = string.String.from_str(sym.path_rel.as_str())
    var new_q = string.String.create()
    new_q.append(destination_module)
    new_q.push_byte(46)
    new_q.append(sym.name.as_str())
    plan.new_qualified_name = new_q
    plan.to_module = string.String.from_str(destination_module)
    if sym.is_external or sym.is_test:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unsupported-declaration",
            "only ordinary project functions can be moved between modules",
        )
        return plan
    if sym.kind != "function" or sym.parent.len > 0 or not sym.has_body:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unsupported-declaration",
            "only top-level functions with a body can be moved between modules",
        )
        return plan
    if not sym.is_public:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/visibility",
            "a function moved to another module must be public",
        )
        return plan
    if sym.module_name.as_str().equal(destination_module):
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/same-module",
            "source and destination modules are identical",
        )
        return plan
    let dest_mod_ptr = snapshot.find_module(destination_module) else:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unknown-module",
            "destination module is not part of the analyzed project",
        )
        return plan
    let dest_mod = unsafe: read(dest_mod_ptr)
    plan.destination_path = string.String.from_str(dest_mod.path_rel.as_str())
    if dest_mod.is_external:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unknown-module",
            "destination module is external to the package",
        )
        return plan
    let dest_idx = facts.find_module(destination_module) else:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unknown-module",
            "destination module facts are unavailable",
        )
        return plan
    let dest_facts_ptr = facts.module_at(dest_idx) else:
        refuse_move(
            ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unknown-module", "destination module facts are unavailable",
        )
        return plan
    let dest_facts = unsafe: read(dest_facts_ptr)
    if (
        dest_facts.functions.contains(sym.name.as_str())
        or dest_facts.types.contains(sym.name.as_str())
        or dest_facts.values.contains(sym.name.as_str())
        or facts.find_qname(plan.new_qualified_name.as_str()).is_some()
    ):
        refuse_move(
            ref_of(plan), dest_mod.path_rel.as_str(), 1, 1,
            "refactor/collision",
            "destination module already declares a symbol with this name",
        )
        return plan
    preview_move_checked(
        ref_of(plan), snapshot, facts, sym, dest_mod,
        destination_module, diff_limit, package_root, platform, mode, roots,
    )
    return plan


function rewrite_moved_decl(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    sym: symbols.Symbol,
    source_mod: snapshot_mod.ModuleInfo,
    dest_mod: snapshot_mod.ModuleInfo,
    destination_module: str,
    decl_start: ptr_uint,
    decl_content_end: ptr_uint,
    moved_text: ref[string.String],
    pending_files: ref[vec.Vec[PendingFile]],
) -> Option[string.String]:
    let source = source_mod.source
    let source_file = source_mod.source_file
    let dest_file = dest_mod.source_file
    let source_idx = facts.find_module(sym.module_name.as_str()) else:
        return Option[string.String].some(value = string.String.from_str(
            "source module facts are unavailable",
        ))
    let source_facts_ptr = facts.module_at(source_idx) else:
        return Option[string.String].some(value = string.String.from_str(
            "source module facts are unavailable",
        ))
    let source_facts = unsafe: read(source_facts_ptr)
    var planned = vec.Vec[PlannedImport].create()
    defer: release_planned_imports(ref_of(planned))
    var edits = vec.Vec[transaction.RefactorEdit].create()
    defer: release_move_text_edits(ref_of(edits))
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        index += 1
        if not edge.source.as_str().equal(sym.qualified_name.as_str()):
            continue
        if not edge.module_name.as_str().equal(sym.module_name.as_str()):
            continue
        if edge.start_offset < decl_start or edge.end_offset > decl_content_end:
            continue
        if edge.target.as_str().len == 0:
            continue
        if edge.target.as_str().equal(sym.qualified_name.as_str()):
            continue
        let target_idx = facts.find_qname(edge.target.as_str()) else:
            continue
        let target_ptr = facts.symbols.get(target_idx) else:
            continue
        let target_sym = unsafe: read(target_ptr)
        let target_module = target_sym.module_name.as_str()
        if (
            target_module.equal(sym.module_name.as_str())
            and not target_sym.is_public
        ):
            var private_message = string.String.from_str(
                "moved declaration references private source declaration '",
            )
            private_message.append(target_sym.qualified_name.as_str())
            private_message.append("'")
            return Option[string.String].some(value = private_message)
        var root_start: ptr_uint = edge.start_offset
        var root_end: ptr_uint = 0
        if edge.kind == "type_reference":
            root_start = edge.start_offset
            root_end = identifier_end_at(source, root_start)
            if root_end <= root_start:
                continue
        else:
            let root_info = classify_reference_root(source, edge.start_offset)
            root_start = root_info.start
            if root_info.kind == "complex":
                if target_module.equal(sym.module_name.as_str()):
                    var method_alias = ensure_planned_import(
                        ref_of(planned), dest_file, sym.module_name.as_str(),
                        moved_text.as_str(),
                    )
                    method_alias.release()
                continue
            root_end = identifier_end_at(source, root_start)
            if root_end <= root_start:
                continue
        if root_start < decl_start or root_end > decl_content_end:
            var range_message = string.String.from_str(
                "reference qualifier lies outside the moved declaration",
            )
            return Option[string.String].some(value = range_message)
        var root_owned = string.String.from_str(
            source.slice(root_start, root_end - root_start),
        )
        defer: root_owned.release()
        let root_text = root_owned.as_str()
        match source_import_target(source_file, root_text):
            Option.some as imported_owned:
                var imported_target = imported_owned.value
                defer: imported_target.release()
                if imported_target.as_str().equal(destination_module):
                    let prefix_end = qualifier_prefix_end(source, root_end)
                    if prefix_end <= root_end or prefix_end > edge.end_offset:
                        return Option[string.String].some(value = string.String.from_str(
                            "module-qualified reference has no member qualifier",
                        ))
                    if prefix_end > decl_content_end:
                        return Option[string.String].some(value = string.String.from_str(
                            "reference qualifier lies outside the moved declaration",
                        ))
                    match append_move_text_edit(
                        ref_of(edits),
                        root_start - decl_start,
                        prefix_end - decl_start,
                        "",
                    ):
                        Option.some as problem:
                            return Option[string.String].some(value = problem.value)
                        Option.none:
                            pass
                else:
                    var dest_alias = ensure_planned_import(
                        ref_of(planned), dest_file, target_module,
                        moved_text.as_str(),
                    )
                    defer: dest_alias.release()
                    if not root_text.equal(dest_alias.as_str()):
                        match append_move_text_edit(
                            ref_of(edits),
                            root_start - decl_start,
                            root_end - decl_start,
                            dest_alias.as_str(),
                        ):
                            Option.some as problem:
                                return Option[string.String].some(value = problem.value)
                            Option.none:
                                pass
            Option.none:
                let is_source_root = (
                    source_facts.functions.contains(root_text)
                    or source_facts.types.contains(root_text)
                    or source_facts.values.contains(root_text)
                )
                if is_source_root:
                    var source_alias = ensure_planned_import(
                        ref_of(planned), dest_file, sym.module_name.as_str(),
                        moved_text.as_str(),
                    )
                    defer: source_alias.release()
                    var replacement = string.String.create()
                    defer: replacement.release()
                    replacement.append(source_alias.as_str())
                    replacement.push_byte(46)
                    replacement.append(root_text)
                    match append_move_text_edit(
                        ref_of(edits),
                        root_start - decl_start,
                        root_end - decl_start,
                        replacement.as_str(),
                    ):
                        Option.some as problem:
                            return Option[string.String].some(value = problem.value)
                        Option.none:
                            pass
                else if target_module.equal(sym.module_name.as_str()):
                    var source_alias = ensure_planned_import(
                        ref_of(planned), dest_file, sym.module_name.as_str(),
                        moved_text.as_str(),
                    )
                    source_alias.release()
    if edits.len() > 0:
        var rewritten = string.String.create()
        match transaction.apply_edits(moved_text.as_str(), edits.as_span(), ref_of(rewritten)):
            Option.some as error:
                rewritten.release()
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
        moved_text.release()
        read(moved_text) = rewritten
    match add_planned_imports_edit(
        pending_files,
        snapshot,
        destination_module,
        dest_file,
        dest_mod.source,
        planned.as_span(),
    ):
        Option.some as error:
            return Option[string.String].some(value = error.value)
        Option.none:
            pass
    return Option[string.String].none()


function preview_move_checked(
    plan: ref[RefactorMovePlan],
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    sym: symbols.Symbol,
    dest_mod: snapshot_mod.ModuleInfo,
    destination_module: str,
    diff_limit: ptr_uint,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> void:
    let source_mod_ptr = snapshot.find_module(sym.module_name.as_str()) else:
        refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unknown-module", "source module analysis is unavailable")
        return
    let source_mod = unsafe: read(source_mod_ptr)
    var edges = vec.Vec[ptr_uint].create()
    defer: edges.release()
    match collect_target_edges(facts, sym.qualified_name.as_str(), ref_of(edges)):
        Option.some as problem:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/unsupported-reference", problem.value)
            return
        Option.none:
            pass
    var dest_ranges = vec.Vec[refactor_source.RefactorSourceRange].create()
    defer: dest_ranges.release()
    var ei: ptr_uint = 0
    while ei < edges.len():
        let edge_idx_ptr = edges.get(ei) else:
            break
        let edge_idx = unsafe: read(edge_idx_ptr)
        ei += 1
        let edge_ptr = facts.edges.get(edge_idx) else:
            continue
        let edge = unsafe: read(edge_ptr)
        if not edge.target.as_str().equal(sym.qualified_name.as_str()):
            continue
        if edge.module_name.as_str().equal(destination_module):
            dest_ranges.push(refactor_source.RefactorSourceRange(
                start = edge.start_offset, end = edge.end_offset,
            ))
    let destination_unqualified = not destination_has_capturing_name(
        dest_mod.source, sym.name.as_str(), dest_ranges.as_span(),
    )
    var pending_files = vec.Vec[PendingFile].create()
    defer: release_pending_files(ref_of(pending_files))
    var caller_plans = vec.Vec[CallerPlan].create()
    defer: release_caller_plans(ref_of(caller_plans))
    var old_imports = vec.Vec[OldImportInfo].create()
    defer: release_old_imports(ref_of(old_imports))
    let decl_start_line = declaration_start_line(source_mod.source, sym.line)
    let decl_start = refactor_source.line_start_offset(source_mod.source, decl_start_line)
    let decl_content_end = refactor_source.after_line_offset(source_mod.source, sym.end_line)
    let remove_range = declaration_remove_range(
        source_mod.source, decl_start, sym.end_line,
    )
    var moved_text = build_moved_declaration_text(
        source_mod.source, decl_start, decl_content_end,
    )
    defer: moved_text.release()
    match rewrite_moved_decl(
        snapshot, facts, sym, source_mod, dest_mod, destination_module,
        decl_start, decl_content_end, ref_of(moved_text), ref_of(pending_files),
    ):
        Option.some as problem:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/unsupported-reference", problem.value.as_str())
            problem.value.release()
            return
        Option.none:
            pass
    var remove_edit = transaction.make_edit(
        remove_range.start, remove_range.end, "", decl_start_line, 1,
    )
    match add_edit_for_module(
        ref_of(pending_files), snapshot, sym.module_name.as_str(), remove_edit,
    ):
        Option.some as error:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/edit-conflict", error.value.as_str())
            error.value.release()
            return
        Option.none:
            pass
    var dest_block = string.String.create()
    defer: dest_block.release()
    var prefix = insertion_prefix(dest_mod.source)
    defer: prefix.release()
    dest_block.append(prefix.as_str())
    dest_block.append(moved_text.as_str())
    let dest_pos = refactor_source.position_at_offset(dest_mod.source, dest_mod.source.len)
    var insert_edit = transaction.make_edit(
        dest_mod.source.len, dest_mod.source.len, dest_block.as_str(),
        dest_pos.line, dest_pos.column,
    )
    match add_edit_for_module(
        ref_of(pending_files), snapshot, destination_module, insert_edit,
    ):
        Option.some as error:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/edit-conflict", error.value.as_str())
            error.value.release()
            return
        Option.none:
            pass
    match rewrite_move_references(
        plan, snapshot, facts, sym, destination_module, destination_unqualified,
        edges.as_span(), ref_of(pending_files), ref_of(caller_plans),
        ref_of(old_imports),
    ):
        Option.some as problem:
            var message = problem.value
            if message.len > 0:
                refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                    "refactor/edit-conflict", message.as_str())
            message.release()
            return
        Option.none:
            pass
    match cleanup_unused_old_imports(
        ref_of(old_imports), ref_of(pending_files), snapshot,
    ):
        Option.some as error:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/edit-conflict", error.value.as_str())
            error.value.release()
            return
        Option.none:
            pass
    match build_pending_file_plans(
        ref_of(pending_files), ref_of(plan.files), diff_limit,
    ):
        Option.some as error:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/edit-conflict", error.value.as_str())
            error.value.release()
            return
        Option.none:
            pass
    if plan.files.len() == 0:
        refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/edit-conflict", "the move produced no file edits")
        return
    let file_span = plan.files.as_span()
    match transaction.validate_candidates(
        file_span, package_root, platform, mode, roots,
    ):
        Option.some as error:
            refuse_move(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/validation-failed", error.value.as_str())
            error.value.release()
            return
        Option.none:
            pass
    plan.references_updated = edges.len()
    plan.complete = true
    plan.ok = true
    plan.status = string.String.from_str("preview")
    let file_span_again = plan.files.as_span()
    plan.plan_id = transaction.compute_plan_id(
        "move",
        sym.qualified_name.as_str(),
        plan.new_qualified_name.as_str(),
        plan.options_key.as_str(),
        file_span_again,
    )
    return


function rewrite_move_references(
    plan: ref[RefactorMovePlan],
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    sym: symbols.Symbol,
    destination_module: str,
    destination_unqualified: bool,
    edges: span[ptr_uint],
    pending_files: ref[vec.Vec[PendingFile]],
    caller_plans: ref[vec.Vec[CallerPlan]],
    old_imports: ref[vec.Vec[OldImportInfo]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < edges.len:
        let edge_idx = unsafe: read(edges.data + index)
        index += 1
        let edge_ptr = facts.edges.get(edge_idx) else:
            return Option[string.String].some(value = string.String.from_str(
                "reference edge is unavailable",
            ))
        let edge = unsafe: read(edge_ptr)
        let module_ptr = snapshot.find_module(edge.module_name.as_str()) else:
            return Option[string.String].some(value = string.String.from_str(
                "reference module is unavailable",
            ))
        let module_info = unsafe: read(module_ptr)
        if edge.end_offset > module_info.source.len or edge.start_offset > edge.end_offset:
            return Option[string.String].some(value = string.String.from_str(
                "reference range lies outside its module source",
            ))
        let token_len = edge.end_offset - edge.start_offset
        if (
            token_len != sym.name.len
            or not module_info.source.slice(edge.start_offset, token_len).equal(sym.name.as_str())
        ):
            return Option[string.String].some(value = string.String.from_str(
                "reference token does not match the selected declaration",
            ))
        match ensure_caller_plan(
            caller_plans, pending_files, snapshot, edge.module_name.as_str(),
            module_info.source_file, module_info.source, destination_module,
            destination_unqualified,
        ):
            Result.failure as failure:
                var error = failure.error
                return Option[string.String].some(value = error)
            Result.success as success:
                let caller_index = success.value
                let caller_plan_ptr = caller_plans.get(caller_index) else:
                    return Option[string.String].some(value = string.String.from_str(
                        "caller plan is unavailable",
                    ))
                let caller_plan = unsafe: read(caller_plan_ptr)
                var range_start = edge.start_offset
                match qualifier_start_offset(module_info.source, edge.start_offset):
                    Option.some as found:
                        range_start = found.value
                    Option.none:
                        pass
                var replacement = string.String.create()
                if caller_plan.qualified_mode:
                    var alias = module_plan_alias(
                        caller_plans, caller_index, module_info.source_file,
                        destination_module,
                    )
                    defer: alias.release()
                    replacement.append(alias.as_str())
                    replacement.push_byte(46)
                replacement.append(sym.name.as_str())
                let pos = refactor_source.position_at_offset(module_info.source, range_start)
                let edit = transaction.make_edit(
                    range_start, edge.end_offset, replacement.as_str(),
                    pos.line, pos.column,
                )
                replacement.release()
                match add_edit_for_module(
                    pending_files, snapshot, edge.module_name.as_str(), edit,
                ):
                    Option.some as error:
                        return Option[string.String].some(value = error.value)
                    Option.none:
                        pass
                if not edge.module_name.as_str().equal(sym.module_name.as_str()):
                    match old_import_for_module(
                        module_info.source_file, edge.module_name.as_str(),
                        sym.module_name.as_str(),
                    ):
                        Option.some as old_info:
                            remember_old_import(old_imports, old_info.value)
                        Option.none:
                            pass
    return Option[string.String].none()
