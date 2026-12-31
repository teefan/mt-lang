## Owned dependency snapshot for transaction-safe semantic rename.
##
## Captures the resolved dependency identity of an inspected program so apply
## can refuse when dependencies drift after preview (including inside the
## pre-replacement hook). The snapshot is independent of rename transport and
## plan formatting.
import std.fs as fs
import std.string as string
import std.vec as vec

import mtc.loader.module_loader as loader
import mtc.parser.ast as ast

public struct DependencySnapshotEntry:
    ## Canonical provider path on disk (or the resolved loader path when
    ## canonicalization is unavailable).
    path: string.String
    ## Resolved module identity.
    module_name: string.String
    ## Hash of the module's original source bytes.
    source_hash: string.String


extending DependencySnapshotEntry:
    public editable function release() -> void:
        this.path.release()
        this.module_name.release()
        this.source_hash.release()

public struct DependencySnapshot:
    entries: vec.Vec[DependencySnapshotEntry]


extending DependencySnapshot:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let item = this.entries.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        this.entries.release()


public function canonical_path_or_same(path: str) -> string.String:
    match fs.canonicalize(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var err = failure.error
            err.release()
            return string.String.from_str(path)


function entry_less(left: ref[DependencySnapshotEntry], right: ref[DependencySnapshotEntry]) -> bool:
    let path_order = left.path.as_str().compare(right.path.as_str())
    if path_order < 0:
        return true
    if path_order > 0:
        return false
    let name_order = left.module_name.as_str().compare(right.module_name.as_str())
    if name_order < 0:
        return true
    if name_order > 0:
        return false
    return left.source_hash.as_str().compare(right.source_hash.as_str()) < 0


function sort_entries(entries: ref[vec.Vec[DependencySnapshotEntry]]) -> void:
    ## Small n (program modules); insertion sort keeps it deterministic and
    ## avoids extra dependencies.
    var i: ptr_uint = 1
    while i < entries.len():
        var j: ptr_uint = i
        while j > 0:
            let left = entries.get(j - 1) else:
                break
            let right = entries.get(j) else:
                break
            if not entry_less(ref_of(unsafe: read(right)), ref_of(unsafe: read(left))):
                break
            entries.swap(j - 1, j)
            j -= 1
        i += 1


## True when any resolved dependency module (excluding the rename target) has
## lex or parse diagnostics.  A malformed provider means the dependency graph is
## not structurally provable for rename authorization.
public function has_malformed_dependency(program: ref[loader.Program], target_path_abs: str) -> bool:
    var detail = malformed_dependency_detail(program, target_path_abs)
    match detail:
        Option.some as d:
            var msg = d.value
            msg.release()
            return true
        Option.none:
            return false


function malformed_dependency_detail(program: ref[loader.Program], target_path_abs: str) -> Option[string.String]:
    var target = canonical_path_or_same(target_path_abs)
    defer:
        target.release()
    var index: ptr_uint = 0
    while index < program.modules.len():
        let module_ptr = program.modules.get(index) else:
            break
        let loaded = unsafe: read(module_ptr)
        var module_path = canonical_path_or_same(loaded.path.as_str())
        let is_target = module_path.as_str().equal(target.as_str())
        if is_target:
            module_path.release()
            index += 1
            continue
        let lex_count = loaded.lex_diagnostics.len()
        let parse_count = loaded.parse_diagnostics.len()
        if lex_count > 0 or parse_count > 0:
            var detail = string.String.from_str("required dependency is structurally malformed: ")
            detail.append(module_path.as_str())
            detail.append(" (")
            if lex_count > 0:
                detail.append("lex diagnostics")
            if lex_count > 0 and parse_count > 0:
                detail.append(", ")
            if parse_count > 0:
                detail.append("parse diagnostics")
            detail.append(")")
            module_path.release()
            return Option[string.String].some(value = detail)
        module_path.release()
        index += 1
    return Option[string.String].none


## Stable refusal message when the dependency closure is not provable.
public function malformed_dependency_message(program: ref[loader.Program], target_path_abs: str) -> string.String:
    match malformed_dependency_detail(program, target_path_abs):
        Option.some as detail:
            return detail.value
        Option.none:
            return string.String.from_str("required dependency is structurally malformed")


public function has_override_conflict(program: ref[loader.Program]) -> bool:
    var i: ptr_uint = 0
    while i < program.diagnostics.len():
        let item = program.diagnostics.get(i) else:
            break
        let diag = unsafe: read(item)
        if diag.code.equal("module/override-conflict"):
            return true
        i += 1
    return false

public struct DependencyProofStatus:
    proven: bool
    code: string.String
    message: string.String


extending DependencyProofStatus:
    public editable function release() -> void:
        this.code.release()
        this.message.release()


public function dependency_proof_ok() -> DependencyProofStatus:
    return DependencyProofStatus(proven = true, code = string.String.create(), message = string.String.create())


public function has_import_dependencies(ast_file: ast.SourceFile) -> bool:
    if ast_file.imports.len > 0:
        return true
    var index: ptr_uint = 0
    while index < ast_file.directives.len:
        var decl: ast.Decl
        unsafe:
            decl = read(ast_file.directives.data + index)
        match decl:
            ast.Decl.decl_include:
                return true
            _:
                pass
        index += 1
    return false


## Prove the original dependency closure for a loaded program.  Checks the
## full program once: unresolved imports/override conflicts first, then
## malformed dependency providers.  Returns a structured status so callers
## (binding projection, rename) adapt diagnostics without duplicating the
## decision logic.
public function prove_program_dependencies(program: ref[loader.Program], target_path_abs: str) -> DependencyProofStatus:
    if program.unresolved_import_paths.len() > 0 or has_override_conflict(program):
        return DependencyProofStatus(
            proven = false,
            code = string.String.from_str("rename/incomplete-graph"),
            message = string.String.from_str(
                "required dependency evidence is unavailable; resolve imports/modules and run preview again",
            ),
        )
    var malformed = malformed_dependency_detail(program, target_path_abs)
    match malformed:
        Option.some as detail:
            return DependencyProofStatus(
                proven = false,
                code = string.String.from_str("rename/malformed-dependency"),
                message = detail.value,
            )
        Option.none:
            pass
    return dependency_proof_ok()


## Proof for a document with no loaded program.  Provable only when it
## declares no imports/includes.
public function prove_no_program_dependencies(ast_file: ast.SourceFile) -> DependencyProofStatus:
    if has_import_dependencies(ast_file):
        return DependencyProofStatus(
            proven = false,
            code = string.String.from_str("rename/incomplete-graph"),
            message = string.String.from_str(
                "required dependency evidence is unavailable; resolve imports/modules and run preview again",
            ),
        )
    return dependency_proof_ok()


## True when the resolved dependency closure is provable for rename: no
## unresolved imports and no malformed (lex/parse-diagnosed) dependency module.
public function dependency_closure_is_proven(program: ref[loader.Program], target_path_abs: str) -> bool:
    var proof = prove_program_dependencies(program, target_path_abs)
    let ok = proof.proven
    proof.release()
    return ok


## Capture an owned snapshot of every resolved module except the rename target.
## `target_path_abs` is the target file path; exclusion is by canonical path
## identity so the renamed file itself does not count as a dependency drift.
public function capture(program: ref[loader.Program], target_path_abs: str) -> DependencySnapshot:
    var snapshot = DependencySnapshot(entries = vec.Vec[DependencySnapshotEntry].create())
    var target = canonical_path_or_same(target_path_abs)
    defer:
        target.release()
    var seen = vec.Vec[string.String].create()
    defer:
        var si: ptr_uint = 0
        while si < seen.len():
            let item = seen.get(si) else:
                break
            unsafe: read(item).release()
            si += 1
        seen.release()
    var index: ptr_uint = 0
    while index < program.modules.len():
        let module_ptr = program.modules.get(index) else:
            break
        let loaded = unsafe: read(module_ptr)
        var module_path = canonical_path_or_same(loaded.path.as_str())
        let is_target = module_path.as_str().equal(target.as_str())
        if is_target:
            module_path.release()
            index += 1
            continue
        ## Deduplicate by canonical provider path + module identity.
        var dedupe_key = string.String.from_str(module_path.as_str())
        dedupe_key.push_byte(0)
        dedupe_key.append(loaded.module_name.as_str())
        defer:
            dedupe_key.release()
        var duplicate = false
        var ki: ptr_uint = 0
        while ki < seen.len():
            let key = seen.get(ki) else:
                break
            if unsafe: read(key).as_str().equal(dedupe_key.as_str()):
                duplicate = true
                break
            ki += 1
        if duplicate:
            module_path.release()
            index += 1
            continue
        seen.push(string.String.from_str(dedupe_key.as_str()))
        snapshot.entries.push(DependencySnapshotEntry(
            path = module_path,
            module_name = string.String.from_str(loaded.module_name.as_str()),
            source_hash = string.String.from_str(loaded.source_hash.as_str()),
        ))
        index += 1
    sort_entries(ref_of(snapshot.entries))
    return snapshot


## Deterministic owned key for an already-captured snapshot. Used to carry the
## authorized dependency identity across a proc boundary without borrowing the
## snapshot.
public function encode(snapshot: ref[DependencySnapshot]) -> string.String:
    var encoded = string.String.create()
    var index: ptr_uint = 0
    while index < snapshot.entries.len():
        let entry_ptr = snapshot.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        encoded.append(entry.path.as_str())
        encoded.push_byte(0)
        encoded.append(entry.module_name.as_str())
        encoded.push_byte(0)
        encoded.append(entry.source_hash.as_str())
        encoded.push_byte(0)
        index += 1
    return encoded


function mismatch(detail: str) -> Option[string.String]:
    return Option[string.String].some(value = string.String.from_str(detail))


## Compare snapshots captured from the same authorized target. Order is
## deterministic; any missing, added, changed, or redirected dependency is a
## refusal. Returns none when identical.
public function compare(expected: ref[DependencySnapshot], actual: ref[DependencySnapshot]) -> Option[string.String]:
    if expected.entries.len() != actual.entries.len():
        if actual.entries.len() < expected.entries.len():
            return mismatch("a resolved dependency was removed or became unavailable after preview")
        return mismatch("a resolved dependency was added or redirected after preview")
    var index: ptr_uint = 0
    while index < expected.entries.len():
        let e_ptr = expected.entries.get(index) else:
            break
        let a_ptr = actual.entries.get(index) else:
            break
        let e = unsafe: read(e_ptr)
        let a = unsafe: read(a_ptr)
        if not e.path.as_str().equal(a.path.as_str()):
            return mismatch("a resolved dependency path changed or was redirected after preview")
        if not e.module_name.as_str().equal(a.module_name.as_str()):
            return mismatch("a resolved dependency module identity changed after preview")
        if not e.source_hash.as_str().equal(a.source_hash.as_str()):
            return mismatch("a resolved dependency source changed after preview")
        index += 1
    return Option[string.String].none
