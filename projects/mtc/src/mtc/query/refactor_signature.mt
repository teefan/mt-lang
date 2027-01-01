## Function and method signature refactoring (`mtc refactor change-signature`,
## `mtc.refactor.v1`).
##
## Supports renaming parameters (and named-argument call labels), appending
## trailing parameters that have defaults, and setting/replacing parameter
## defaults.  Preview derives and validates every candidate through the shared
## multi-file transaction; apply uses the exact previewed plan id.

import std.string as string
import std.vec as vec

import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk
import mtc.loader.path_resolver as resolver
import mtc.lsp.scope as scope_mod
import mtc.parser.ast as ast
import mtc.query.output as output_mod
import mtc.query.refactor_source as refactor_source
import mtc.query.refactor_transaction as transaction
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public struct SignatureChange:
    kind: string.String
    name: string.String
    detail: string.String


extending SignatureChange:
    public editable function release() -> void:
        this.kind.release()
        this.name.release()
        this.detail.release()

public struct RefactorSignaturePlan:
    ok: bool
    complete: bool
    status: string.String
    plan_id: string.String
    symbol_name: string.String
    qualified_name: string.String
    module_name: string.String
    path_rel: string.String
    signature_before: string.String
    options_key: string.String
    call_sites_updated: ptr_uint
    changes: vec.Vec[SignatureChange]
    files: vec.Vec[transaction.RefactorFilePlan]
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RefactorSignaturePlan:
    public editable function release() -> void:
        this.status.release()
        this.plan_id.release()
        this.symbol_name.release()
        this.qualified_name.release()
        this.module_name.release()
        this.path_rel.release()
        this.signature_before.release()
        this.options_key.release()
        var index: ptr_uint = 0
        while index < this.changes.len():
            let item = this.changes.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.changes.release()
        index = 0
        while index < this.files.len():
            let item = this.files.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.files.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


struct SignatureRename:
    old_name: string.String
    new_name: string.String


extending SignatureRename:
    public editable function release() -> void:
        this.old_name.release()
        this.new_name.release()


struct SignatureAdd:
    text: string.String
    name: string.String


extending SignatureAdd:
    public editable function release() -> void:
        this.text.release()
        this.name.release()


struct SignatureDefault:
    name: string.String
    value: string.String


extending SignatureDefault:
    public editable function release() -> void:
        this.name.release()
        this.value.release()


struct SignatureParam:
    name: str
    name_start: ptr_uint
    name_end: ptr_uint
    has_default: bool
    default_start: ptr_uint
    default_end: ptr_uint
    segment_end: ptr_uint


struct SignaturePendingFile:
    path_abs: string.String
    path_rel: string.String
    source: str
    edits: vec.Vec[transaction.RefactorEdit]


extending SignaturePendingFile:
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


struct ParamSearchResult:
    found: bool
    params: span[ast.Param]
    body: ptr[ast.Stmt]?


struct SignatureWorkspace:
    snapshot: ref[snapshot_mod.Snapshot]
    symbol: symbols.Symbol
    module_name: string.String
    module_path_abs: string.String
    module_path_rel: string.String
    source: str
    source_file: ast.SourceFile
    ast_params: span[ast.Param]
    body: ptr[ast.Stmt]?
    tokens: vec.Vec[token_mod.Token]
    open_index: ptr_uint
    close_index: ptr_uint
    params: vec.Vec[SignatureParam]


extending SignatureWorkspace:
    public editable function release() -> void:
        this.module_name.release()
        this.module_path_abs.release()
        this.module_path_rel.release()
        this.tokens.release()
        this.params.release()


function empty_signature_plan(options_key: str) -> RefactorSignaturePlan:
    return RefactorSignaturePlan(
        ok = false,
        complete = false,
        status = string.String.from_str("refused"),
        plan_id = string.String.create(),
        symbol_name = string.String.create(),
        qualified_name = string.String.create(),
        module_name = string.String.create(),
        path_rel = string.String.create(),
        signature_before = string.String.create(),
        options_key = string.String.from_str(options_key),
        call_sites_updated = 0,
        changes = vec.Vec[SignatureChange].create(),
        files = vec.Vec[transaction.RefactorFilePlan].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function clear_signature_files(plan: ref[RefactorSignaturePlan]) -> void:
    var index: ptr_uint = 0
    while index < plan.files.len():
        let item = plan.files.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    plan.files.clear()


function clear_signature_changes(plan: ref[RefactorSignaturePlan]) -> void:
    var index: ptr_uint = 0
    while index < plan.changes.len():
        let item = plan.changes.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    plan.changes.clear()


function refuse_signature(
    plan: ref[RefactorSignaturePlan],
    path_rel: str,
    line: ptr_uint,
    column: ptr_uint,
    code: str,
    message: str,
) -> void:
    clear_signature_files(plan)
    clear_signature_changes(plan)
    plan.ok = false
    plan.complete = false
    plan.status = string.String.from_str("refused")
    plan.call_sites_updated = 0
    plan.diagnostics.push(output_mod.create_diagnostic(
        path_rel, line, column, 0, "error", code, message,
    ))


function push_change(
    plan: ref[RefactorSignaturePlan],
    kind: str,
    name: str,
    detail: str,
) -> void:
    plan.changes.push(SignatureChange(
        kind = string.String.from_str(kind),
        name = string.String.from_str(name),
        detail = string.String.from_str(detail),
    ))


function release_renames(items: ref[vec.Vec[SignatureRename]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_adds(items: ref[vec.Vec[SignatureAdd]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_defaults(items: ref[vec.Vec[SignatureDefault]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_signature_pending(items: ref[vec.Vec[SignaturePendingFile]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function split_spec_pair(spec: str) -> Option[RefactorSplitPair]:
    var index: ptr_uint = 0
    while index < spec.len:
        if spec.byte_at(index) == 61:
            return Option[RefactorSplitPair].some(value = RefactorSplitPair(
                left = spec.slice(0, index),
                right = spec.slice(index + 1, spec.len - index - 1),
            ))
        index += 1
    return Option[RefactorSplitPair].none()

public struct RefactorSplitPair:
    left: str
    right: str


function parse_renames(
    specs: span[str],
    errors: ref[vec.Vec[SignatureRename]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < specs.len:
        let spec = unsafe: read(specs.data + index)
        index += 1
        match split_spec_pair(spec):
            Option.none:
                return Option[string.String].some(value = string.String.from_str(
                    "--rename-param requires OLD=NEW",
                ))
            Option.some as pair_opt:
                let pair = pair_opt.value
                let old_name = trim_text(pair.left)
                let new_name = trim_text(pair.right)
                if not refactor_source.valid_refactor_identifier(old_name):
                    return Option[string.String].some(value = string.String.from_str(
                        "old parameter name must be one Milk Tea identifier",
                    ))
                if not refactor_source.valid_refactor_identifier(new_name):
                    return Option[string.String].some(value = string.String.from_str(
                        "new parameter name must be one Milk Tea identifier",
                    ))
                if old_name.equal(new_name):
                    return Option[string.String].some(value = string.String.from_str(
                        "parameter rename requires a different new name",
                    ))
                var duplicate = false
                var existing_index: ptr_uint = 0
                while existing_index < errors.len():
                    let existing_ptr = errors.get(existing_index) else:
                        break
                    let existing = unsafe: read(existing_ptr)
                    if existing.old_name.as_str().equal(old_name):
                        duplicate = true
                        break
                    existing_index += 1
                if duplicate:
                    return Option[string.String].some(value = string.String.from_str(
                        "parameter was renamed more than once",
                    ))
                errors.push(SignatureRename(
                    old_name = string.String.from_str(old_name),
                    new_name = string.String.from_str(new_name),
                ))
    return Option[string.String].none


function trim_text(text: str) -> str:
    let range = refactor_source.trim_ascii_span(text)
    if range.end <= range.start:
        return ""
    return text.slice(range.start, range.end - range.start)


function parse_add_specs(
    specs: span[str],
    output: ref[vec.Vec[SignatureAdd]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < specs.len:
        let raw = unsafe: read(specs.data + index)
        index += 1
        let trimmed = trim_text(raw)
        if trimmed.len == 0:
            return Option[string.String].some(value = string.String.from_str(
                "--add-param requires NAME: TYPE = DEFAULT",
            ))
        var diags = vec.Vec[token_mod.LexDiagnostic].create()
        defer: diags.release()
        var tokens = lexer_mod.lex_reporting(trimmed, ref_of(diags))
        defer: tokens.release()
        if diags.len() > 0:
            return Option[string.String].some(value = string.String.from_str(
                "--add-param declaration is not lexically valid",
            ))
        var first_ptr = tokens.get(0) else:
            return Option[string.String].some(value = string.String.from_str(
                "--add-param declaration is empty",
            ))
        let first = unsafe: read(first_ptr)
        if first.kind != tk.TokenKind.identifier:
            return Option[string.String].some(value = string.String.from_str(
                "--add-param must start with a parameter name",
            ))
        let name = trimmed.slice(first.start_offset, first.end_offset - first.start_offset)
        var colon_seen = false
        var equal_seen = false
        var default_has_token = false
        var depth: ptr_uint = 0
        var token_index: ptr_uint = 1
        while token_index < tokens.len():
            let token_ptr = tokens.get(token_index) else:
                break
            let token = unsafe: read(token_ptr)
            token_index += 1
            if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
                depth += 1
                continue
            if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
                if depth > 0:
                    depth -= 1
                continue
            if depth > 0:
                continue
            if token.kind == tk.TokenKind.eof:
                break
            if token.kind == tk.TokenKind.comma:
                return Option[string.String].some(value = string.String.from_str(
                    "--add-param must describe exactly one parameter",
                ))
            if token.kind == tk.TokenKind.colon and not colon_seen and not equal_seen:
                colon_seen = true
                continue
            if token.kind == tk.TokenKind.equal and colon_seen and not equal_seen:
                equal_seen = true
                continue
            if (
                equal_seen
                and token.kind != tk.TokenKind.newline
                and token.kind != tk.TokenKind.indent
                and token.kind != tk.TokenKind.dedent
            ):
                default_has_token = true
        if not colon_seen or not equal_seen or not default_has_token:
            return Option[string.String].some(value = string.String.from_str(
                "--add-param requires `NAME: TYPE = DEFAULT`",
            ))
        output.push(SignatureAdd(
            text = string.String.from_str(trimmed),
            name = string.String.from_str(name),
        ))
    return Option[string.String].none


function parse_default_specs(
    specs: span[str],
    output: ref[vec.Vec[SignatureDefault]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < specs.len:
        let spec = unsafe: read(specs.data + index)
        index += 1
        match split_spec_pair(spec):
            Option.none:
                return Option[string.String].some(value = string.String.from_str(
                    "--set-default requires NAME=EXPR",
                ))
            Option.some as pair_opt:
                let name = trim_text(pair_opt.value.left)
                let value = trim_text(pair_opt.value.right)
                if not refactor_source.valid_refactor_identifier(name):
                    return Option[string.String].some(value = string.String.from_str(
                        "parameter name must be one Milk Tea identifier",
                    ))
                if value.len == 0:
                    return Option[string.String].some(value = string.String.from_str(
                        "--set-default requires a non-empty expression",
                    ))
                output.push(SignatureDefault(
                    name = string.String.from_str(name),
                    value = string.String.from_str(value),
                ))
    return Option[string.String].none


function find_decl_params_in(
    decls: span[ast.Decl],
    symbol_name: str,
    line: ptr_uint,
    result: ref[ParamSearchResult],
) -> void:
    var index: ptr_uint = 0
    while index < decls.len and not result.found:
        let decl = unsafe: read(decls.data + index)
        index += 1
        match decl:
            ast.Decl.decl_function as item:
                if item.line == line and item.name.equal(symbol_name):
                    result.found = true
                    result.params = item.method_params
                    result.body = item.body
            ast.Decl.decl_struct as item:
                find_decl_params_in(item.nested_types, symbol_name, line, ref_of(result))
                if not result.found:
                    find_decl_params_in(item.struct_events, symbol_name, line, ref_of(result))
            ast.Decl.decl_extending_block as item:
                var method_index: ptr_uint = 0
                while method_index < item.methods.len and not result.found:
                    let method = unsafe: read(item.methods.data + method_index)
                    method_index += 1
                    if method.line == line and method.name.equal(symbol_name):
                        result.found = true
                        result.params = method.method_params
                        result.body = method.body
            _:
                pass


function find_decl_params(
    file: ast.SourceFile,
    symbol_name: str,
    line: ptr_uint,
) -> ParamSearchResult:
    var result = ParamSearchResult(found = false, params = span[ast.Param](), body = null)
    find_decl_params_in(file.declarations, symbol_name, line, ref_of(result))
    return result


function is_layout_token(kind: tk.TokenKind) -> bool:
    return (
        kind == tk.TokenKind.newline
        or kind == tk.TokenKind.indent
        or kind == tk.TokenKind.dedent
    )


function find_declaration_name_token(
    tokens: vec.Vec[token_mod.Token],
    name_start: ptr_uint,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.start_offset == name_start and token.kind == tk.TokenKind.identifier:
            return Option[ptr_uint].some(value = index)
        if token.start_offset > name_start:
            break
        index += 1
    return Option[ptr_uint].none


function find_parameter_list(
    tokens: vec.Vec[token_mod.Token],
    name_token_index: ptr_uint,
) -> Option[RefactorParenSpan]:
    var index = name_token_index + 1
    var bracket_depth: ptr_uint = 0
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.kind == tk.TokenKind.lbracket:
            bracket_depth += 1
            index += 1
            continue
        if token.kind == tk.TokenKind.rbracket:
            if bracket_depth > 0:
                bracket_depth -= 1
            index += 1
            continue
        if bracket_depth > 0:
            index += 1
            continue
        if token.kind == tk.TokenKind.lparen:
            var close = match_parameter_close(tokens, index)
            match close:
                Option.some as close_idx:
                    return Option[RefactorParenSpan].some(value = RefactorParenSpan(
                        open_index = index, close_index = close_idx.value,
                    ))
                Option.none:
                    return Option[RefactorParenSpan].none()
        if token.kind == tk.TokenKind.newline or token.kind == tk.TokenKind.eof:
            index += 1
            continue
        index += 1
    return Option[RefactorParenSpan].none()


struct RefactorParenSpan:
    open_index: ptr_uint
    close_index: ptr_uint


function match_parameter_close(
    tokens: vec.Vec[token_mod.Token],
    open_index: ptr_uint,
) -> Option[ptr_uint]:
    var depth: ptr_uint = 1
    var index = open_index + 1
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.kind == tk.TokenKind.lparen:
            depth += 1
        else if token.kind == tk.TokenKind.rparen:
            depth -= 1
            if depth == 0:
                return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function build_signature_params(
    tokens: vec.Vec[token_mod.Token],
    source: str,
    open_index: ptr_uint,
    close_index: ptr_uint,
    ast_params: span[ast.Param],
) -> Result[vec.Vec[SignatureParam], string.String]:
    var segments = vec.Vec[RefactorParenSpan].create()
    defer: segments.release()
    var depth: ptr_uint = 0
    var index = open_index + 1
    var segment_start: Option[ptr_uint] = Option[ptr_uint].none
    var segment_last: Option[ptr_uint] = Option[ptr_uint].none
    while index < close_index:
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if is_layout_token(token.kind):
            index += 1
            continue
        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            depth += 1
        else if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            if depth > 0:
                depth -= 1
        if token.kind == tk.TokenKind.comma and depth == 0:
            match segment_start:
                Option.some as start_opt:
                    match segment_last:
                        Option.some as last_opt:
                            segments.push(RefactorParenSpan(
                                open_index = start_opt.value, close_index = last_opt.value + 1,
                            ))
                        Option.none:
                            pass
                Option.none:
                    pass
            segment_start = Option[ptr_uint].none()
            segment_last = Option[ptr_uint].none()
            index += 1
            continue
        match segment_start:
            Option.none:
                segment_start = Option[ptr_uint].some(value = index)
            Option.some:
                pass
        segment_last = Option[ptr_uint].some(value = index)
        index += 1
    match segment_start:
        Option.some as start_opt:
            match segment_last:
                Option.some as last_opt:
                    segments.push(RefactorParenSpan(
                        open_index = start_opt.value, close_index = last_opt.value + 1,
                    ))
                Option.none:
                    pass
        Option.none:
            pass
    if segments.len() != ast_params.len:
        return Result[vec.Vec[SignatureParam], string.String].failure(error = string.String.from_str(
            "parameter list layout does not match parsed declaration parameters",
        ))
    var result = vec.Vec[SignatureParam].create()
    var seg_index: ptr_uint = 0
    while seg_index < segments.len():
        let seg_ptr = segments.get(seg_index) else:
            break
        let segment = unsafe: read(seg_ptr)
        let ast_param = unsafe: read(ast_params.data + seg_index)
        let info = scan_signature_param(
            tokens, source, segment, ast_param,
        ) else as error:
            result.release()
            return Result[vec.Vec[SignatureParam], string.String].failure(error = error)
        result.push(info)
        seg_index += 1
    return Result[vec.Vec[SignatureParam], string.String].success(value = result)


function scan_signature_param(
    tokens: vec.Vec[token_mod.Token],
    source: str,
    segment: RefactorParenSpan,
    ast_param: ast.Param,
) -> Result[SignatureParam, string.String]:
    var name_index: Option[ptr_uint] = Option[ptr_uint].none
    var colon_seen = false
    var equal_index: Option[ptr_uint] = Option[ptr_uint].none
    var depth: ptr_uint = 0
    var index = segment.open_index
    var last_non_layout: ptr_uint = segment.open_index
    while index < segment.close_index:
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if not is_layout_token(token.kind):
            last_non_layout = index
        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            depth += 1
            index += 1
            continue
        if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            if depth > 0:
                depth -= 1
            index += 1
            continue
        if depth == 0 and token.kind == tk.TokenKind.colon and not colon_seen:
            colon_seen = true
            index += 1
            continue
        if (
            depth == 0 and token.kind == tk.TokenKind.equal and colon_seen and equal_index.is_none()
        ):
            equal_index = Option[ptr_uint].some(value = index)
            index += 1
            continue
        if name_index.is_none() and token.kind == tk.TokenKind.identifier:
            if refactor_source.token_is_identifier_text(token, source, ast_param.name):
                name_index = Option[ptr_uint].some(value = index)
        index += 1
    let name_idx = name_index else:
        return Result[SignatureParam, string.String].failure(error = string.String.from_str(
            "declaration parameter name token could not be located",
        ))
    let name_ptr = tokens.get(name_idx) else:
        return Result[SignatureParam, string.String].failure(error = string.String.from_str(
            "declaration parameter name token is unavailable",
        ))
    let last_ptr = tokens.get(last_non_layout) else:
        return Result[SignatureParam, string.String].failure(error = string.String.from_str(
            "declaration parameter end token is unavailable",
        ))
    let name_token = unsafe: read(name_ptr)
    let last_token = unsafe: read(last_ptr)
    let segment_end = last_token.end_offset
    var has_default = false
    var default_start: ptr_uint = segment_end
    var default_end: ptr_uint = segment_end
    match equal_index:
        Option.some as eq_opt:
            has_default = true
            var scan = eq_opt.value + 1
            var found_value = false
            var last_value_end = segment_end
            while scan < segment.close_index:
                let ptr = tokens.get(scan) else:
                    break
                let token = unsafe: read(ptr)
                if not is_layout_token(token.kind) and token.kind != tk.TokenKind.eof:
                    if not found_value:
                        default_start = token.start_offset
                        found_value = true
                    last_value_end = token.end_offset
                scan += 1
            default_end = last_value_end
        Option.none:
            pass
    let ast_has_default = ast_param.default_value != null
    if has_default != ast_has_default:
        return Result[SignatureParam, string.String].failure(error = string.String.from_str(
            "declaration default-value layout could not be proven",
        ))
    return Result[SignatureParam, string.String].success(value = SignatureParam(
        name = ast_param.name,
        name_start = name_token.start_offset,
        name_end = name_token.end_offset,
        has_default = has_default,
        default_start = default_start,
        default_end = default_end,
        segment_end = segment_end,
    ))


function open_signature_workspace(
    snapshot: ref[snapshot_mod.Snapshot],
    sym: symbols.Symbol,
) -> Result[SignatureWorkspace, string.String]:
    let module_ptr = snapshot.find_module(sym.module_name.as_str()) else:
        return Result[SignatureWorkspace, string.String].failure(error = string.String.from_str(
            "function module is unavailable",
        ))
    let module_info = unsafe: read(module_ptr)
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    var tokens = lexer_mod.lex_reporting(module_info.source, ref_of(diags))
    if diags.len() > 0:
        tokens.release()
        return Result[SignatureWorkspace, string.String].failure(error = string.String.from_str(
            "module source does not lex cleanly",
        ))
    let found = find_decl_params(module_info.source_file, sym.name.as_str(), sym.line)
    if not found.found:
        tokens.release()
        return Result[SignatureWorkspace, string.String].failure(error = string.String.from_str(
            "declaration parameters could not be matched to the parsed declaration",
        ))
    let name_idx = find_declaration_name_token(tokens, sym.start_offset) else:
        tokens.release()
        return Result[SignatureWorkspace, string.String].failure(error = string.String.from_str(
            "declaration name token could not be located",
        ))
    let paren_opt = find_parameter_list(tokens, name_idx)
    let paren = paren_opt else:
        tokens.release()
        return Result[SignatureWorkspace, string.String].failure(error = string.String.from_str(
            "declaration parameter list could not be located",
        ))
    match build_signature_params(
        tokens, module_info.source, paren.open_index, paren.close_index, found.params,
    ):
        Result.failure as failure:
            var error = failure.error
            tokens.release()
            return Result[SignatureWorkspace, string.String].failure(error = error)
        Result.success as success:
            var ws = SignatureWorkspace(
                snapshot = snapshot,
                symbol = sym,
                module_name = string.String.from_str(sym.module_name.as_str()),
                module_path_abs = string.String.from_str(module_info.path_abs.as_str()),
                module_path_rel = string.String.from_str(module_info.path_rel.as_str()),
                source = module_info.source,
                source_file = module_info.source_file,
                ast_params = found.params,
                body = found.body,
                tokens = tokens,
                open_index = paren.open_index,
                close_index = paren.close_index,
                params = success.value,
            )
            return Result[SignatureWorkspace, string.String].success(value = ws)


function find_param_index(ws: ref[SignatureWorkspace], name: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < ws.params.len():
        let ptr = ws.params.get(index) else:
            break
        if unsafe: read(ptr).name.equal(name):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function final_param_name_for(
    ws: ref[SignatureWorkspace],
    rename_specs: ref[vec.Vec[SignatureRename]],
    param_index: ptr_uint,
) -> string.String:
    let param_ptr = ws.params.get(param_index) else:
        return string.String.create()
    let original = unsafe: read(param_ptr).name
    var index: ptr_uint = 0
    while index < rename_specs.len():
        let spec_ptr = rename_specs.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        if spec.old_name.as_str().equal(original):
            return string.String.from_str(spec.new_name.as_str())
        index += 1
    return string.String.from_str(original)


function validate_parameter_changes(
    ws: ref[SignatureWorkspace],
    renames: ref[vec.Vec[SignatureRename]],
    adds: ref[vec.Vec[SignatureAdd]],
    defaults: ref[vec.Vec[SignatureDefault]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < renames.len():
        let spec_ptr = renames.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        if find_param_index(ref_of(ws), spec.old_name.as_str()).is_none():
            return Option[string.String].some(value = string.String.from_str(
                "renamed parameter does not exist in the declaration",
            ))
        index += 1
    var final_names = vec.Vec[string.String].create()
    defer: release_string_names(ref_of(final_names))
    index = 0
    while index < ws.params.len():
        final_names.push(final_param_name_for(ref_of(ws), renames, index))
        index += 1
    index = 0
    while index < adds.len():
        let spec_ptr = adds.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        var duplicate = false
        var check: ptr_uint = 0
        while check < final_names.len():
            let existing_ptr = final_names.get(check) else:
                break
            if unsafe: read(existing_ptr).as_str().equal(spec.name.as_str()):
                duplicate = true
                break
            check += 1
        if duplicate:
            return Option[string.String].some(value = string.String.from_str(
                "added parameter duplicates an existing parameter name",
            ))
        final_names.push(string.String.from_str(spec.name.as_str()))
        index += 1
    var seen_names = vec.Vec[string.String].create()
    defer: release_string_names(ref_of(seen_names))
    index = 0
    while index < final_names.len():
        let name_ptr = final_names.get(index) else:
            break
        let name = unsafe: read(name_ptr).as_str()
        var duplicate = false
        var check: ptr_uint = 0
        while check < seen_names.len():
            let existing_ptr = seen_names.get(check) else:
                break
            if unsafe: read(existing_ptr).as_str().equal(name):
                duplicate = true
                break
            check += 1
        if duplicate:
            return Option[string.String].some(value = string.String.from_str(
                "parameter changes produce duplicate parameter names",
            ))
        seen_names.push(string.String.from_str(name))
        index += 1
    index = 0
    while index < defaults.len():
        let spec_ptr = defaults.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        let found_original = find_param_index(ref_of(ws), spec.name.as_str()).is_some()
        var found_final = false
        var fi: ptr_uint = 0
        while fi < final_names.len():
            let name_ptr = final_names.get(fi) else:
                break
            if unsafe: read(name_ptr).as_str().equal(spec.name.as_str()):
                found_final = true
                break
            fi += 1
        if not found_original and not found_final:
            return Option[string.String].some(value = string.String.from_str(
                "parameter for --set-default does not exist",
            ))
        var duplicate_default = false
        var di: ptr_uint = 0
        while di < index:
            let prev_ptr = defaults.get(di) else:
                break
            if unsafe: read(prev_ptr).name.as_str().equal(spec.name.as_str()):
                duplicate_default = true
                break
            di += 1
        if duplicate_default:
            return Option[string.String].some(value = string.String.from_str(
                "parameter default was specified more than once",
            ))
        index += 1
    return Option[string.String].none


function release_string_names(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function find_pending_signature_index(
    files: ref[vec.Vec[SignaturePendingFile]],
    path_rel: str,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < files.len():
        let item = files.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function add_signature_edit(
    files: ref[vec.Vec[SignaturePendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    edit: transaction.RefactorEdit,
) -> Option[string.String]:
    var owned = edit
    let module_ptr = snapshot.find_module(module_name) else:
        owned.release()
        return Option[string.String].some(value = string.String.from_str(
            "module is unavailable",
        ))
    let module_info = unsafe: read(module_ptr)
    let pending_idx = find_pending_signature_index(files, module_info.path_rel.as_str())
    match pending_idx:
        Option.some as idx:
            let pending_ptr = files.get(idx.value) else:
                owned.release()
                return Option[string.String].some(value = string.String.create())
            unsafe: read(pending_ptr).edits.push(owned)
            return Option[string.String].none()
        Option.none:
            var pending = SignaturePendingFile(
                path_abs = string.String.from_str(module_info.path_abs.as_str()),
                path_rel = string.String.from_str(module_info.path_rel.as_str()),
                source = module_info.source,
                edits = vec.Vec[transaction.RefactorEdit].create(),
            )
            pending.edits.push(owned)
            files.push(pending)
            return Option[string.String].none()


function add_declaration_edits(
    ws: ref[SignatureWorkspace],
    renames: ref[vec.Vec[SignatureRename]],
    adds: ref[vec.Vec[SignatureAdd]],
    defaults: ref[vec.Vec[SignatureDefault]],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < renames.len():
        let spec_ptr = renames.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        let param_idx = find_param_index(ref_of(ws), spec.old_name.as_str()) else:
            index += 1
            continue
        let param_ptr = ws.params.get(param_idx) else:
            break
        let param = unsafe: read(param_ptr)
        let pos = refactor_source.position_at_offset(ws.source, param.name_start)
        let edit = transaction.make_edit(
            param.name_start, param.name_end, spec.new_name.as_str(), pos.line, pos.column,
        )
        match add_signature_edit(
            pending_files, ws.snapshot, ws.module_name.as_str(), edit,
        ):
            Option.some as error:
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
        index += 1
    index = 0
    while index < defaults.len():
        let spec_ptr = defaults.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        var param_idx_opt = find_param_index(ref_of(ws), spec.name.as_str())
        if param_idx_opt.is_none():
            var p: ptr_uint = 0
            while p < ws.params.len():
                let param_ptr = ws.params.get(p) else:
                    break
                var final_name = final_param_name_for(ref_of(ws), renames, p)
                let matches = final_name.as_str().equal(spec.name.as_str())
                final_name.release()
                if matches:
                    param_idx_opt = Option[ptr_uint].some(value = p)
                    break
                p += 1
        let param_idx = param_idx_opt else:
            index += 1
            continue
        let param_ptr = ws.params.get(param_idx) else:
            break
        let param = unsafe: read(param_ptr)
        var start = param.segment_end
        var end = param.segment_end
        var replacement = string.String.create()
        defer: replacement.release()
        if param.has_default:
            start = param.default_start
            end = param.default_end
            replacement.append(spec.value.as_str())
        else:
            replacement.append(" = ")
            replacement.append(spec.value.as_str())
        let pos = refactor_source.position_at_offset(ws.source, start)
        let edit = transaction.make_edit(
            start, end, replacement.as_str(), pos.line, pos.column,
        )
        match add_signature_edit(
            pending_files, ws.snapshot, ws.module_name.as_str(), edit,
        ):
            Option.some as error:
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
        index += 1
    if adds.len() > 0:
        match build_add_parameter_edits(
            ref_of(ws), adds, pending_files,
        ):
            Option.some as error:
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
    return Option[string.String].none()


function preceding_non_layout_index(
    tokens: vec.Vec[token_mod.Token],
    index: ptr_uint,
) -> Option[ptr_uint]:
    if index == 0:
        return Option[ptr_uint].none()
    var scan = index
    while scan > 0:
        scan -= 1
        let ptr = tokens.get(scan) else:
            break
        if not is_layout_token(unsafe: read(ptr).kind):
            return Option[ptr_uint].some(value = scan)
    return Option[ptr_uint].none()


function leading_whitespace_of_line(source: str, line: ptr_uint) -> string.String:
    var result = string.String.create()
    var index = refactor_source.line_start_offset(source, line)
    while index < source.len:
        let current = source.byte_at(index)
        if current == 32 or current == 9:
            result.push_byte(current)
            index += 1
            continue
        break
    return result


function append_join_specs(
    output: ref[string.String],
    adds: ref[vec.Vec[SignatureAdd]],
) -> void:
    var index: ptr_uint = 0
    while index < adds.len():
        if index > 0:
            output.append(", ")
        let spec_ptr = adds.get(index) else:
            break
        output.append(unsafe: read(spec_ptr).text.as_str())
        index += 1


function build_add_parameter_edits(
    ws: ref[SignatureWorkspace],
    adds: ref[vec.Vec[SignatureAdd]],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
) -> Option[string.String]:
    let close_ptr = ws.tokens.get(ws.close_index) else:
        return Option[string.String].some(value = string.String.from_str(
            "parameter list closing token is unavailable",
        ))
    let close_token = unsafe: read(close_ptr)
    let prev_opt = preceding_non_layout_index(ws.tokens, ws.close_index)
    let prev_index = prev_opt else:
        return Option[string.String].some(value = string.String.from_str(
            "parameter list closing token is unavailable",
        ))
    let prev_ptr = ws.tokens.get(prev_index) else:
        return Option[string.String].some(value = string.String.from_str(
            "parameter separator token is unavailable",
        ))
    let prev_token = unsafe: read(prev_ptr)
    let open_ptr = ws.tokens.get(ws.open_index) else:
        return Option[string.String].some(value = string.String.from_str(
            "parameter list opening token is unavailable",
        ))
    let open_token = unsafe: read(open_ptr)
    let single_line = open_token.line == close_token.line
    var start = close_token.start_offset
    var end = close_token.start_offset
    var replacement = string.String.create()
    defer: replacement.release()
    if single_line:
        if prev_token.kind == tk.TokenKind.comma:
            start = prev_token.end_offset
            end = prev_token.end_offset
            replacement.append(" ")
            append_join_specs(ref_of(replacement), adds)
        else:
            if ws.params.len() > 0:
                replacement.append(", ")
            append_join_specs(ref_of(replacement), adds)
    else:
        let close_line_start = refactor_source.line_start_offset(ws.source, close_token.line)
        var param_indent = string.String.create()
        defer: param_indent.release()
        if ws.params.len() > 0:
            let last_param_ptr = ws.params.get(ws.params.len() - 1) else:
                return Option[string.String].some(value = string.String.from_str(
                    "last parameter token is unavailable",
                ))
            let last_param = unsafe: read(last_param_ptr)
            let last_line = refactor_source.position_at_offset(ws.source, last_param.name_start).line
            var indent = leading_whitespace_of_line(ws.source, last_line)
            param_indent.append(indent.as_str())
            indent.release()
        else:
            var close_indent = leading_whitespace_of_line(ws.source, close_token.line)
            param_indent.append(close_indent.as_str())
            param_indent.append("    ")
            close_indent.release()
        let trailing_comma = prev_token.kind == tk.TokenKind.comma
        if not trailing_comma:
            let comma_pos = refactor_source.position_at_offset(ws.source, prev_token.end_offset)
            var comma_edit = transaction.make_edit(
                prev_token.end_offset, prev_token.end_offset, ",",
                comma_pos.line, comma_pos.column,
            )
            match add_signature_edit(
                pending_files, ws.snapshot, ws.module_name.as_str(), comma_edit,
            ):
                Option.some as error:
                    return Option[string.String].some(value = error.value)
                Option.none:
                    pass
        start = close_line_start
        end = close_line_start
        var add_index: ptr_uint = 0
        while add_index < adds.len():
            let spec_ptr = adds.get(add_index) else:
                break
            replacement.append(param_indent.as_str())
            replacement.append(unsafe: read(spec_ptr).text.as_str())
            if trailing_comma or add_index + 1 < adds.len():
                replacement.push_byte(44)
            replacement.push_byte(10)
            add_index += 1
    let pos = refactor_source.position_at_offset(ws.source, start)
    var edit = transaction.make_edit(start, end, replacement.as_str(), pos.line, pos.column)
    return add_signature_edit(pending_files, ws.snapshot, ws.module_name.as_str(), edit)


function call_callee_index(
    tokens: vec.Vec[token_mod.Token],
    edge: symbols.Edge,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.start_offset == edge.start_offset and token.kind == tk.TokenKind.identifier:
            return Option[ptr_uint].some(value = index)
        if token.line == edge.line and token.column == edge.column and token.kind == tk.TokenKind.identifier:
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function call_open_paren_index(
    tokens: vec.Vec[token_mod.Token],
    callee_index: ptr_uint,
) -> Option[ptr_uint]:
    var index = callee_index + 1
    var bracket_depth: ptr_uint = 0
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.kind == tk.TokenKind.lbracket:
            bracket_depth += 1
            index += 1
            continue
        if token.kind == tk.TokenKind.rbracket:
            if bracket_depth > 0:
                bracket_depth -= 1
            index += 1
            continue
        if bracket_depth > 0:
            index += 1
            continue
        if token.kind == tk.TokenKind.lparen:
            return Option[ptr_uint].some(value = index)
        if (
            token.kind == tk.TokenKind.newline
            or token.kind == tk.TokenKind.indent
            or token.kind == tk.TokenKind.dedent
        ):
            index += 1
            continue
        return Option[ptr_uint].none()
    return Option[ptr_uint].none()


function apply_named_arg_rename_to_segment(
    tokens: vec.Vec[token_mod.Token],
    source: str,
    first_index: ptr_uint,
    second_index: ptr_uint,
    renames: vec.Vec[SignatureRename],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    changed: ref[ptr_uint],
) -> Option[string.String]:
    let first_ptr = tokens.get(first_index) else:
        return Option[string.String].none()
    let second_ptr = tokens.get(second_index) else:
        return Option[string.String].none()
    let first = unsafe: read(first_ptr)
    let second = unsafe: read(second_ptr)
    if first.kind != tk.TokenKind.identifier or second.kind != tk.TokenKind.equal:
        return Option[string.String].none()
    var index: ptr_uint = 0
    while index < renames.len():
        let spec_ptr = renames.get(index) else:
            break
        let spec = unsafe: read(spec_ptr)
        let matches = refactor_source.token_is_identifier_text(
            first, source, spec.old_name.as_str(),
        )
        if matches and spec.new_name.as_str().len > 0:
            let pos = refactor_source.position_at_offset(source, first.start_offset)
            let edit = transaction.make_edit(
                first.start_offset, first.end_offset, spec.new_name.as_str(),
                pos.line, pos.column,
            )
            match add_signature_edit(pending_files, snapshot, module_name, edit):
                Option.some as error:
                    return Option[string.String].some(value = error.value)
                Option.none:
                    read(changed) += 1
            return Option[string.String].none()
        index += 1
    return Option[string.String].none()


function scan_call_named_arguments(
    tokens: vec.Vec[token_mod.Token],
    open_index: ptr_uint,
    source: str,
    renames: vec.Vec[SignatureRename],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
    changed: ref[ptr_uint],
) -> Option[string.String]:
    var index = open_index + 1
    var paren_depth: ptr_uint = 0
    var bracket_depth: ptr_uint = 0
    var first_index: Option[ptr_uint] = Option[ptr_uint].none
    var second_index: Option[ptr_uint] = Option[ptr_uint].none
    while index < tokens.len():
        let ptr = tokens.get(index) else:
            break
        let token = unsafe: read(ptr)
        if token.kind == tk.TokenKind.eof:
            break
        if token.kind == tk.TokenKind.lparen:
            paren_depth += 1
            index += 1
            continue
        if token.kind == tk.TokenKind.rparen:
            if paren_depth == 0 and bracket_depth == 0:
                match first_index:
                    Option.some as first_opt:
                        match second_index:
                            Option.some as second_opt:
                                match apply_named_arg_rename_to_segment(
                                    tokens, source, first_opt.value, second_opt.value,
                                    renames, pending_files, snapshot, module_name, changed,
                                ):
                                    Option.some as error:
                                        return Option[string.String].some(value = error.value)
                                    Option.none:
                                        pass
                            Option.none:
                                pass
                    Option.none:
                        pass
                break
            if paren_depth > 0:
                paren_depth -= 1
            index += 1
            continue
        if token.kind == tk.TokenKind.lbracket:
            bracket_depth += 1
            index += 1
            continue
        if token.kind == tk.TokenKind.rbracket:
            if bracket_depth > 0:
                bracket_depth -= 1
            index += 1
            continue
        if (
            paren_depth == 0
            and bracket_depth == 0
            and token.kind == tk.TokenKind.comma
        ):
            match first_index:
                Option.some as first_opt:
                    match second_index:
                        Option.some as second_opt:
                            match apply_named_arg_rename_to_segment(
                                tokens, source, first_opt.value, second_opt.value,
                                renames, pending_files, snapshot, module_name, changed,
                            ):
                                Option.some as error:
                                    return Option[string.String].some(value = error.value)
                                Option.none:
                                    pass
                        Option.none:
                            pass
                Option.none:
                    pass
            first_index = Option[ptr_uint].none()
            second_index = Option[ptr_uint].none()
            index += 1
            continue
        if (
            paren_depth == 0
            and bracket_depth == 0
            and not is_layout_token(token.kind)
        ):
            if first_index.is_none():
                first_index = Option[ptr_uint].some(value = index)
            else if second_index.is_none():
                second_index = Option[ptr_uint].some(value = index)
        index += 1
    return Option[string.String].none()


struct ParamIdentifierOccurrence:
    name: str
    line: ptr_uint
    column: ptr_uint


function walk_ident_expr(
    expr: ptr[ast.Expr]?,
    occurrences: ref[vec.Vec[ParamIdentifierOccurrence]],
) -> void:
    let node = expr else:
        return
    match unsafe: read(node):
        ast.Expr.expr_identifier as id:
            occurrences.push(ParamIdentifierOccurrence(
                name = id.name, line = id.line, column = id.column,
            ))
        ast.Expr.expr_format_string as item:
            walk_format_string_parts(item.parts, occurrences)
        ast.Expr.expr_binary_op as item:
            walk_ident_expr(item.left, occurrences)
            walk_ident_expr(item.right, occurrences)
        ast.Expr.expr_unary_op as item:
            walk_ident_expr(item.operand, occurrences)
        ast.Expr.expr_member_access as item:
            walk_ident_expr(item.receiver, occurrences)
        ast.Expr.expr_call as item:
            walk_ident_expr(item.callee, occurrences)
            walk_call_arguments(item.args, occurrences)
        ast.Expr.expr_index_access as item:
            walk_ident_expr(item.receiver, occurrences)
            walk_ident_expr(item.index, occurrences)
        ast.Expr.expr_specialization as item:
            walk_ident_expr(item.callee, occurrences)
        ast.Expr.expr_if as item:
            walk_ident_expr(item.condition, occurrences)
            walk_ident_expr(item.then_expr, occurrences)
            walk_ident_expr(item.else_expr, occurrences)
        ast.Expr.expr_match as item:
            walk_ident_expr(item.scrutinee, occurrences)
            var ai: ptr_uint = 0
            while ai < item.arms.len:
                let arm = unsafe: read(item.arms.data + ai)
                walk_ident_expr(arm.pattern, occurrences)
                walk_ident_expr(arm.value, occurrences)
                ai += 1
        ast.Expr.expr_proc as item:
            var pi: ptr_uint = 0
            while pi < item.method_params.len:
                let param = unsafe: read(item.method_params.data + pi)
                walk_ident_expr(param.default_value, occurrences)
                pi += 1
            walk_ident_stmt(item.body, occurrences)
        ast.Expr.expr_await as item:
            walk_ident_expr(item.expression, occurrences)
        ast.Expr.expr_detach as item:
            walk_ident_expr(item.expression, occurrences)
        ast.Expr.expr_expression_list as item:
            var ei: ptr_uint = 0
            while ei < item.elements.len:
                walk_ident_expr(unsafe: item.elements.data + ei, occurrences)
                ei += 1
        ast.Expr.expr_named as item:
            walk_ident_expr(item.value, occurrences)
        ast.Expr.expr_range as item:
            walk_ident_expr(item.start_expr, occurrences)
            walk_ident_expr(item.end_expr, occurrences)
        ast.Expr.expr_prefix_cast as item:
            walk_ident_expr(item.expression, occurrences)
        ast.Expr.expr_unsafe as item:
            walk_ident_expr(item.expression, occurrences)
        _:
            pass


function walk_format_string_parts(
    parts: span[ast.FormatStringPart],
    occurrences: ref[vec.Vec[ParamIdentifierOccurrence]],
) -> void:
    var index: ptr_uint = 0
    while index < parts.len:
        match unsafe: read(parts.data + index):
            ast.FormatStringPart.fmt_expr as item:
                walk_ident_expr(item.expression, occurrences)
            _:
                pass
        index += 1


function walk_call_arguments(
    args: span[ast.Argument],
    occurrences: ref[vec.Vec[ParamIdentifierOccurrence]],
) -> void:
    var index: ptr_uint = 0
    while index < args.len:
        let arg = unsafe: read(args.data + index)
        walk_ident_expr(arg.arg_value, occurrences)
        index += 1


function walk_ident_stmt(
    stmt: ptr[ast.Stmt]?,
    occurrences: ref[vec.Vec[ParamIdentifierOccurrence]],
) -> void:
    let node = stmt else:
        return
    match unsafe: read(node):
        ast.Stmt.stmt_block as item:
            var index: ptr_uint = 0
            while index < item.statements.len:
                walk_ident_stmt(unsafe: item.statements.data + index, occurrences)
                index += 1
        ast.Stmt.stmt_local as item:
            walk_ident_expr(item.value, occurrences)
            walk_ident_stmt(item.else_body, occurrences)
        ast.Stmt.stmt_assignment as item:
            walk_ident_expr(item.target, occurrences)
            walk_ident_expr(item.value, occurrences)
        ast.Stmt.stmt_if as item:
            var bi: ptr_uint = 0
            while bi < item.branches.len:
                let branch = unsafe: read(item.branches.data + bi)
                walk_ident_expr(branch.condition, occurrences)
                walk_ident_stmt(branch.body, occurrences)
                bi += 1
            walk_ident_stmt(item.else_body, occurrences)
        ast.Stmt.stmt_while as item:
            walk_ident_expr(item.condition, occurrences)
            walk_ident_stmt(item.body, occurrences)
        ast.Stmt.stmt_for as item:
            var fi: ptr_uint = 0
            while fi < item.iterables.len:
                walk_ident_expr(unsafe: item.iterables.data + fi, occurrences)
                fi += 1
            walk_ident_stmt(item.body, occurrences)
        ast.Stmt.stmt_match as item:
            walk_ident_expr(item.scrutinee, occurrences)
            var mi: ptr_uint = 0
            while mi < item.arms.len:
                let arm = unsafe: read(item.arms.data + mi)
                walk_ident_expr(arm.pattern, occurrences)
                walk_ident_stmt(arm.body, occurrences)
                mi += 1
        ast.Stmt.stmt_ret as item:
            walk_ident_expr(item.value, occurrences)
        ast.Stmt.stmt_defer as item:
            walk_ident_expr(item.expression, occurrences)
            walk_ident_stmt(item.body, occurrences)
        ast.Stmt.stmt_unsafe as item:
            walk_ident_stmt(item.body, occurrences)
        ast.Stmt.stmt_expression as item:
            walk_ident_expr(item.expression, occurrences)
        ast.Stmt.stmt_static_assert as item:
            walk_ident_expr(item.condition, occurrences)
            walk_ident_expr(item.message, occurrences)
        ast.Stmt.stmt_when as item:
            walk_ident_expr(item.discriminant, occurrences)
            var wi: ptr_uint = 0
            while wi < item.branches.len:
                let branch = unsafe: read(item.branches.data + wi)
                walk_ident_expr(branch.pattern, occurrences)
                var si: ptr_uint = 0
                while si < branch.body.len:
                    walk_ident_stmt(unsafe: branch.body.data + si, occurrences)
                    si += 1
                wi += 1
            walk_ident_stmt(item.else_body, occurrences)
        ast.Stmt.stmt_parallel_block as item:
            var pi: ptr_uint = 0
            while pi < item.bodies.len:
                walk_ident_stmt(unsafe: item.bodies.data + pi, occurrences)
                pi += 1
        ast.Stmt.stmt_gather as item:
            var gi: ptr_uint = 0
            while gi < item.handles.len:
                walk_ident_expr(unsafe: item.handles.data + gi, occurrences)
                gi += 1
        ast.Stmt.stmt_error_block as item:
            walk_ident_stmt(item.body, occurrences)
        _:
            pass


function offset_at_line_column(
    source: str,
    line: ptr_uint,
    column: ptr_uint,
) -> Option[ptr_uint]:
    if line == 0 or column == 0:
        return Option[ptr_uint].none()
    let start = refactor_source.line_start_offset(source, line)
    let end = refactor_source.line_content_end_offset(source, line)
    let offset = start + column - 1
    if offset > end:
        return Option[ptr_uint].none()
    return Option[ptr_uint].some(value = offset)


function occurrence_resolves_to_parameter(
    bindings: vec.Vec[scope_mod.Binding],
    name: str,
    line: ptr_uint,
    target_param_line: ptr_uint,
) -> bool:
    var best_line: ptr_uint = 0
    var best_kind: ptr_uint = scope_mod.BINDING_TOPLEVEL
    var found = false
    var index: ptr_uint = 0
    while index < bindings.len():
        let ptr = bindings.get(index) else:
            break
        let binding = unsafe: read(ptr)
        index += 1
        if not binding.name.equal(name):
            continue
        if line < binding.line or line > binding.scope_end:
            continue
        if not found or binding.line > best_line:
            best_line = binding.line
            best_kind = binding.kind
            found = true
    if not found:
        return false
    return best_kind == scope_mod.BINDING_PARAM and best_line == target_param_line


function find_param_rename(
    renames: vec.Vec[SignatureRename],
    name: str,
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < renames.len():
        let ptr = renames.get(index) else:
            break
        let spec = unsafe: read(ptr)
        if spec.old_name.as_str().equal(name):
            return Option[string.String].some(value = string.String.from_str(
                spec.new_name.as_str(),
            ))
        index += 1
    return Option[string.String].none()


function update_parameter_body_references(
    ws: ref[SignatureWorkspace],
    renames: vec.Vec[SignatureRename],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
) -> Option[string.String]:
    if renames.len() == 0:
        return Option[string.String].none()
    var occurrences = vec.Vec[ParamIdentifierOccurrence].create()
    defer: occurrences.release()
    if ws.body != null:
        walk_ident_stmt(ws.body, ref_of(occurrences))
    var pi: ptr_uint = 0
    while pi < ws.ast_params.len:
        let param = unsafe: read(ws.ast_params.data + pi)
        walk_ident_expr(param.default_value, ref_of(occurrences))
        pi += 1
    if occurrences.len() == 0:
        return Option[string.String].none()
    var bindings = scope_mod.collect_bindings(ws.source, ws.source_file)
    defer: bindings.release()
    var seen_offsets = vec.Vec[ptr_uint].create()
    defer: seen_offsets.release()
    var occ_index: ptr_uint = 0
    while occ_index < occurrences.len():
        let occ_ptr = occurrences.get(occ_index) else:
            break
        let occ = unsafe: read(occ_ptr)
        occ_index += 1
        var rename_opt = find_param_rename(renames, occ.name)
        var new_name = rename_opt else:
            continue
        defer: new_name.release()
        let ast_param_index = find_param_index(ref_of(ws), occ.name) else:
            continue
        let ast_param_ptr = unsafe: ws.ast_params.data + ast_param_index
        let ast_param = unsafe: read(ast_param_ptr)
        if not occurrence_resolves_to_parameter(
            bindings, occ.name, occ.line, ast_param.line,
        ):
            continue
        let offset_opt = offset_at_line_column(ws.source, occ.line, occ.column)
        let start = offset_opt else:
            continue
        let name_len = occ.name.len
        if (
            start + name_len > ws.source.len
            or not ws.source.slice(start, name_len).equal(occ.name)
        ):
            continue
        var duplicate = false
        var si: ptr_uint = 0
        while si < seen_offsets.len():
            let existing_ptr = seen_offsets.get(si) else:
                break
            if unsafe: read(existing_ptr) == start:
                duplicate = true
                break
            si += 1
        if duplicate:
            continue
        seen_offsets.push(start)
        let pos = refactor_source.position_at_offset(ws.source, start)
        let edit = transaction.make_edit(
            start, start + name_len, new_name.as_str(), pos.line, pos.column,
        )
        match add_signature_edit(
            pending_files, ws.snapshot, ws.module_name.as_str(), edit,
        ):
            Option.some as error:
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
    return Option[string.String].none()


function update_named_argument_sites(
    ws: ref[SignatureWorkspace],
    facts: ref[symbols.FactSet],
    renames: vec.Vec[SignatureRename],
    pending_files: ref[vec.Vec[SignaturePendingFile]],
    changed: ref[ptr_uint],
) -> Option[string.String]:
    if renames.len() == 0:
        return Option[string.String].none()
    var edge_index: ptr_uint = 0
    while edge_index < facts.edges.len():
        let edge_ptr = facts.edges.get(edge_index) else:
            break
        let edge = unsafe: read(edge_ptr)
        edge_index += 1
        if not edge.target.as_str().equal(ws.symbol.qualified_name.as_str()):
            continue
        if edge.kind != "call" and edge.kind != "method_call":
            if edge.kind == "value_reference" and not edge.certainty.equal("proven"):
                return Option[string.String].some(value = string.String.from_str(
                    "declaration has an uncertain reference; signature rewrite would be incomplete",
                ))
            continue
        if not edge.certainty.equal("proven"):
            return Option[string.String].some(value = string.String.from_str(
                "declaration has an uncertain call; named-argument rewrite would be incomplete",
            ))
        let caller_ptr = ws.snapshot.find_module(edge.module_name.as_str()) else:
            return Option[string.String].some(value = string.String.from_str(
                "caller module is unavailable",
            ))
        let caller_info = unsafe: read(caller_ptr)
        var diags = vec.Vec[token_mod.LexDiagnostic].create()
        defer: diags.release()
        var tokens = lexer_mod.lex_reporting(caller_info.source, ref_of(diags))
        defer: tokens.release()
        if diags.len() > 0:
            return Option[string.String].some(value = string.String.from_str(
                "caller module source does not lex cleanly",
            ))
        let callee_index = call_callee_index(tokens, edge) else:
            continue
        let open_index = call_open_paren_index(tokens, callee_index) else:
            continue
        match scan_call_named_arguments(
            tokens, open_index, caller_info.source, renames, pending_files,
            ws.snapshot, edge.module_name.as_str(), changed,
        ):
            Option.some as error:
                return Option[string.String].some(value = error.value)
            Option.none:
                pass
    return Option[string.String].none()


function signature_detail_key(
    renames: vec.Vec[SignatureRename],
    adds: vec.Vec[SignatureAdd],
    defaults: vec.Vec[SignatureDefault],
) -> string.String:
    var key = string.String.create()
    var index: ptr_uint = 0
    while index < renames.len():
        let ptr = renames.get(index) else:
            break
        let item = unsafe: read(ptr)
        key.append("rename:")
        key.append(item.old_name.as_str())
        key.append(">")
        key.append(item.new_name.as_str())
        key.push_byte(59)
        index += 1
    index = 0
    while index < adds.len():
        let ptr = adds.get(index) else:
            break
        key.append("add:")
        key.append(unsafe: read(ptr).text.as_str())
        key.push_byte(59)
        index += 1
    index = 0
    while index < defaults.len():
        let ptr = defaults.get(index) else:
            break
        let item = unsafe: read(ptr)
        key.append("default:")
        key.append(item.name.as_str())
        key.append("=")
        key.append(item.value.as_str())
        key.push_byte(59)
        index += 1
    return key


function record_signature_changes(
    plan: ref[RefactorSignaturePlan],
    renames: vec.Vec[SignatureRename],
    adds: vec.Vec[SignatureAdd],
    defaults: vec.Vec[SignatureDefault],
) -> void:
    var index: ptr_uint = 0
    while index < renames.len():
        let ptr = renames.get(index) else:
            break
        let item = unsafe: read(ptr)
        var detail = string.String.create()
        defer: detail.release()
        detail.append(item.old_name.as_str())
        detail.append(" -> ")
        detail.append(item.new_name.as_str())
        push_change(
            plan, "rename-parameter", item.old_name.as_str(), detail.as_str(),
        )
        index += 1
    index = 0
    while index < adds.len():
        let ptr = adds.get(index) else:
            break
        let item = unsafe: read(ptr)
        push_change(plan, "add-parameter", item.name.as_str(), item.text.as_str())
        index += 1
    index = 0
    while index < defaults.len():
        let ptr = defaults.get(index) else:
            break
        let item = unsafe: read(ptr)
        var detail = string.String.create()
        defer: detail.release()
        detail.append(item.name.as_str())
        detail.append(" = ")
        detail.append(item.value.as_str())
        push_change(plan, "set-default", item.name.as_str(), detail.as_str())
        index += 1


function sort_signature_plan_files(
    files: ref[vec.Vec[transaction.RefactorFilePlan]],
) -> void:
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


function build_signature_file_plans(
    pending_files: ref[vec.Vec[SignaturePendingFile]],
    output: ref[vec.Vec[transaction.RefactorFilePlan]],
    diff_limit: ptr_uint,
) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < pending_files.len():
        let pending_ptr = pending_files.get(index) else:
            break
        let pending = unsafe: read(pending_ptr)
        index += 1
        if pending.edits.len() == 0:
            continue
        match transaction.make_file_plan(
            pending.path_abs.as_str(), pending.path_rel.as_str(), pending.source,
            pending.edits.as_span(), diff_limit,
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
    sort_signature_plan_files(output)
    return Option[string.String].none()


public function preview_signature(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
    rename_specs: span[str],
    add_specs: span[str],
    default_specs: span[str],
    options_key: str,
    diff_limit: ptr_uint,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RefactorSignaturePlan:
    var plan = empty_signature_plan(options_key)
    let sym_ptr = facts.symbols.get(symbol_index) else:
        refuse_signature(ref_of(plan), "", 1, 1, "refactor/unknown-symbol",
            "symbol index is unavailable")
        return plan
    let sym = unsafe: read(sym_ptr)
    plan.symbol_name = string.String.from_str(sym.name.as_str())
    plan.qualified_name = string.String.from_str(sym.qualified_name.as_str())
    plan.module_name = string.String.from_str(sym.module_name.as_str())
    plan.path_rel = string.String.from_str(sym.path_rel.as_str())
    plan.signature_before = string.String.from_str(sym.signature.as_str())
    if sym.is_external or sym.is_test or not sym.has_body:
        refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unsupported-declaration",
            "only ordinary project functions and methods with a body can change signatures")
        return plan
    if sym.kind != "function" and sym.kind != "method":
        refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unsupported-declaration",
            "signature changes support functions and methods only")
        return plan
    var renames = vec.Vec[SignatureRename].create()
    defer: release_renames(ref_of(renames))
    var adds = vec.Vec[SignatureAdd].create()
    defer: release_adds(ref_of(adds))
    var defaults = vec.Vec[SignatureDefault].create()
    defer: release_defaults(ref_of(defaults))
    match parse_renames(rename_specs, ref_of(renames)):
        Option.some as error:
            refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/invalid-change", error.value.as_str())
            error.value.release()
            return plan
        Option.none:
            pass
    match parse_add_specs(add_specs, ref_of(adds)):
        Option.some as error:
            refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/invalid-change", error.value.as_str())
            error.value.release()
            return plan
        Option.none:
            pass
    match parse_default_specs(default_specs, ref_of(defaults)):
        Option.some as error:
            refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/invalid-change", error.value.as_str())
            error.value.release()
            return plan
        Option.none:
            pass
    var ws = open_signature_workspace(ref_of(snapshot), sym) else as error:
        refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
            "refactor/unsupported-declaration", error.as_str())
        error.release()
        return plan
    defer: ws.release()
    match validate_parameter_changes(ref_of(ws), ref_of(renames), ref_of(adds), ref_of(defaults)):
        Option.some as error:
            refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                "refactor/invalid-change", error.value.as_str())
            error.value.release()
            return plan
        Option.none:
            pass
    var pending_files = vec.Vec[SignaturePendingFile].create()
    defer: release_signature_pending(ref_of(pending_files))
    var edited_sites: ptr_uint = 0
    if renames.len() > 0 or adds.len() > 0 or defaults.len() > 0:
        match add_declaration_edits(
            ref_of(ws), ref_of(renames), ref_of(adds), ref_of(defaults),
            ref_of(pending_files),
        ):
            Option.some as error:
                refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                    "refactor/edit-conflict", error.value.as_str())
                error.value.release()
                return plan
            Option.none:
                pass
        match update_parameter_body_references(
            ref_of(ws), renames, ref_of(pending_files),
        ):
            Option.some as error:
                refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                    "refactor/unsupported-reference", error.value.as_str())
                error.value.release()
                return plan
            Option.none:
                pass
        match update_named_argument_sites(
            ref_of(ws), facts, renames, ref_of(pending_files), ref_of(edited_sites),
        ):
            Option.some as error:
                refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                    "refactor/unsupported-reference", error.value.as_str())
                error.value.release()
                return plan
            Option.none:
                pass
        record_signature_changes(ref_of(plan), renames, adds, defaults)
        match build_signature_file_plans(
            ref_of(pending_files), ref_of(plan.files), diff_limit,
        ):
            Option.some as error:
                refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                    "refactor/edit-conflict", error.value.as_str())
                error.value.release()
                return plan
            Option.none:
                pass
        if plan.files.len() > 0:
            let file_span = plan.files.as_span()
            match transaction.validate_candidates(
                file_span, package_root, platform, mode, roots,
            ):
                Option.some as error:
                    refuse_signature(ref_of(plan), sym.path_rel.as_str(), sym.line, sym.column,
                        "refactor/validation-failed", error.value.as_str())
                    error.value.release()
                    return plan
                Option.none:
                    pass
    var detail_key = signature_detail_key(renames, adds, defaults)
    defer: detail_key.release()
    let plan_files = plan.files.as_span()
    plan.plan_id = transaction.compute_plan_id(
        "change-signature",
        sym.qualified_name.as_str(),
        detail_key.as_str(),
        plan.options_key.as_str(),
        plan_files,
    )
    plan.call_sites_updated = edited_sites
    plan.complete = true
    plan.ok = true
    plan.status = string.String.from_str("preview")
    return plan
