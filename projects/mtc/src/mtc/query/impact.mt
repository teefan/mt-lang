## Conservative change-impact analysis for `mtc impact` (symbol and
## `--since REV` modes), comparing checked declaration facts and reverse
## reference edges never executing project code.

import std.fmt as fmt
import std.map as map_mod
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.query.facts as facts_mod
import mtc.query.impact_git as impact_git
import mtc.query.inputs as inputs_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public const IMPACT_SCHEMA: str = "mtc.impact.v1"

const MAX_REACH_DEPTH: ptr_uint = 32
const MAX_REACH_NODES: ptr_uint = 4096

public struct ReportEdge:
    from: string.String
    to: string.String
    kind: str
    certainty: str
    reason: str
    path: string.String
    line: ptr_uint
    column: ptr_uint
    start_offset: ptr_uint
    end_offset: ptr_uint


extending ReportEdge:
    public editable function release() -> void:
        this.from.release()
        this.to.release()
        this.path.release()

public struct ReportSymbol:
    qualified_name: string.String
    name: string.String
    kind: string.String
    module_name: string.String
    path_rel: string.String
    signature: string.String
    doc: string.String
    line: ptr_uint
    column: ptr_uint
    start_offset: ptr_uint
    end_line: ptr_uint
    end_column: ptr_uint
    end_offset: ptr_uint
    depth: ptr_uint
    is_public: bool
    is_external: bool
    is_test: bool
    has_body: bool
    chain: vec.Vec[ReportEdge]


extending ReportSymbol:
    public editable function release() -> void:
        this.qualified_name.release()
        this.name.release()
        this.kind.release()
        this.module_name.release()
        this.path_rel.release()
        this.signature.release()
        this.doc.release()
        var index: ptr_uint = 0
        while index < this.chain.len():
            let item = this.chain.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.chain.release()

public struct ChangeRecord:
    qualified_name: string.String
    name: string.String
    kind: string.String
    module_name: string.String
    path_rel: string.String
    previous_path: string.String
    categories: vec.Vec[string.String]
    is_public: bool
    is_test: bool
    has_current: bool
    has_base: bool


extending ChangeRecord:
    public editable function release() -> void:
        this.qualified_name.release()
        this.name.release()
        this.kind.release()
        this.module_name.release()
        this.path_rel.release()
        this.previous_path.release()
        var index: ptr_uint = 0
        while index < this.categories.len():
            let item = this.categories.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.categories.release()

public struct FileChangeRecord:
    path_rel: string.String
    status: str
    categories: vec.Vec[string.String]
    ## True when the changed path is a proven build input or needs a
    ## conservative fallback; False for a known unrelated file such as README.
    relevant: bool


extending FileChangeRecord:
    public editable function release() -> void:
        this.path_rel.release()
        var index: ptr_uint = 0
        while index < this.categories.len():
            let item = this.categories.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.categories.release()

public struct TestRecord:
    qualified_name: string.String
    name: string.String
    path_rel: string.String
    runner: string.String
    reason: string.String
    symbol: ReportSymbol


extending TestRecord:
    public editable function release() -> void:
        this.qualified_name.release()
        this.name.release()
        this.path_rel.release()
        this.runner.release()
        this.reason.release()
        this.symbol.release()

public struct ImpactReport:
    complete: bool
    has_changes: bool
    mode: str
    base_revision: string.String
    base_commit: string.String
    target: Option[ReportSymbol]
    changes: vec.Vec[ChangeRecord]
    file_changes: vec.Vec[FileChangeRecord]
    affected_files: vec.Vec[string.String]
    affected_symbols: vec.Vec[ReportSymbol]
    tests: vec.Vec[TestRecord]
    runner_files: vec.Vec[string.String]
    fallback_required: bool
    fallback_reasons: vec.Vec[string.String]
    selected_test_files: ptr_uint
    full_test_files: ptr_uint
    abi_impact: str
    abi_reasons: vec.Vec[string.String]
    layout_changes: vec.Vec[string.String]
    scope_note: string.String


extending ImpactReport:
    public editable function release() -> void:
        this.base_revision.release()
        this.base_commit.release()
        match this.target:
            Option.some as target:
                target.value.release()
            Option.none:
                pass
        release_changes(ref_of(this.changes))
        var index: ptr_uint = 0
        while index < this.file_changes.len():
            let item = this.file_changes.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.file_changes.release()
        release_owned_strings(ref_of(this.affected_files))
        release_report_symbols(ref_of(this.affected_symbols))
        index = 0
        while index < this.tests.len():
            let item = this.tests.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.tests.release()
        release_owned_strings(ref_of(this.runner_files))
        release_owned_strings(ref_of(this.fallback_reasons))
        release_owned_strings(ref_of(this.abi_reasons))
        release_owned_strings(ref_of(this.layout_changes))
        this.scope_note.release()


public function release_changes(items: ref[vec.Vec[ChangeRecord]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


public function release_report_symbols(items: ref[vec.Vec[ReportSymbol]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function release_owned_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function add_owned(list: ref[vec.Vec[string.String]], text: str) -> void:
    var index: ptr_uint = 0
    while index < list.len():
        let item = list.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text):
            return
        index += 1
    list.push(string.String.from_str(text))


function add_category(item: ref[ChangeRecord], category: str) -> void:
    var existing = false
    var index: ptr_uint = 0
    while index < item.categories.len():
        let cat = item.categories.get(index) else:
            break
        if unsafe: read(cat).as_str().equal(category):
            existing = true
            break
        index += 1
    if existing:
        return
    item.categories.push(string.String.from_str(category))


function add_file_category(item: ref[FileChangeRecord], category: str) -> void:
    var existing = false
    var index: ptr_uint = 0
    while index < item.categories.len():
        let cat = item.categories.get(index) else:
            break
        if unsafe: read(cat).as_str().equal(category):
            existing = true
            break
        index += 1
    if existing:
        return
    item.categories.push(string.String.from_str(category))


function is_type_kind(kind: str) -> bool:
    return (
        kind == "struct" or kind == "union" or kind == "enum" or kind == "flags"
        or kind == "variant" or kind == "opaque" or kind == "type_alias" or kind == "interface"
    )


function kind_category(kind: str) -> str:
    if kind == "function" or kind == "method" or kind == "interface_method":
        return "signature"
    if kind == "field" or kind == "variant_arm" or kind == "union_field":
        return "type-layout"
    if is_type_kind(kind):
        return "type-layout"
    if kind == "const" or kind == "enum_member" or kind == "flags_member":
        return "compile-time-value"
    if kind == "var":
        return "value"
    if kind == "attribute":
        return "attribute"
    return "declaration"


function symbol_has_missing_body_interface(sym: symbols.Symbol) -> bool:
    if sym.is_external:
        return true
    return (sym.kind == "function" or sym.kind == "method" or sym.kind == "interface_method") and not sym.has_body


function change_for_symbol(sym: symbols.Symbol, has_current: bool, has_base: bool) -> ChangeRecord:
    return ChangeRecord(
        qualified_name = string.String.from_str(sym.qualified_name.as_str()),
        name = string.String.from_str(sym.name.as_str()),
        kind = string.String.from_str(sym.kind),
        module_name = string.String.from_str(sym.module_name.as_str()),
        path_rel = string.String.from_str(sym.path_rel.as_str()),
        previous_path = string.String.create(),
        categories = vec.Vec[string.String].create(),
        is_public = sym.is_public,
        is_test = sym.is_test,
        has_current = has_current,
        has_base = has_base,
    )


function impact_symbol_ptr(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Symbol]:
    let found = facts.symbols.get(index) else:
        fatal(c"impact missing symbol")
    return found


function impact_entity_ptr(points: ref[vec.Vec[ChangeRecord]], index: ptr_uint) -> ref[ChangeRecord]:
    let found = points.get(index) else:
        fatal(c"impact missing change record")
    return unsafe: ref_of(read(found))


function impact_u32_at(items: ref[vec.Vec[ptr_uint]], index: ptr_uint) -> ptr_uint:
    let found = items.get(index) else:
        fatal(c"impact missing scalar entry")
    return unsafe: read(found)


function owned_string_at(items: ref[vec.Vec[string.String]], index: ptr_uint) -> ptr[string.String]:
    let found = items.get(index) else:
        fatal(c"impact missing string entry")
    return found


function report_edge_at(items: ref[vec.Vec[ReportEdge]], index: ptr_uint) -> ptr[ReportEdge]:
    let found = items.get(index) else:
        fatal(c"impact missing chain edge")
    return found


function report_symbol_at(items: ref[vec.Vec[ReportSymbol]], index: ptr_uint) -> ptr[ReportSymbol]:
    let found = items.get(index) else:
        fatal(c"impact missing report symbol")
    return found


function test_record_at(items: ref[vec.Vec[TestRecord]], index: ptr_uint) -> ptr[TestRecord]:
    let found = items.get(index) else:
        fatal(c"impact missing test record")
    return found


function change_at(items: ref[vec.Vec[ChangeRecord]], index: ptr_uint) -> ptr[ChangeRecord]:
    let found = items.get(index) else:
        fatal(c"impact missing change record")
    return found


function file_change_at(items: ref[vec.Vec[FileChangeRecord]], index: ptr_uint) -> ptr[FileChangeRecord]:
    let found = items.get(index) else:
        fatal(c"impact missing file change")
    return found


function git_changed_at(
    items: ref[vec.Vec[impact_git.GitChangedFile]],
    index: ptr_uint,
) -> ptr[impact_git.GitChangedFile]:
    let found = items.get(index) else:
        fatal(c"impact missing git file")
    return found


function find_change_report(changes: ref[vec.Vec[ChangeRecord]], qualified: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < changes.len():
        let item = changes.get(index) else:
            break
        if unsafe: read(item).qualified_name.as_str().equal(qualified):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function ensure_parent_type_change(
    changes: ref[vec.Vec[ChangeRecord]],
    current_facts: ref[symbols.FactSet],
    base_facts: ref[symbols.FactSet],
    owner_qualified: str,
) -> void:
    if owner_qualified.len == 0:
        return
    if find_change_report(ref_of(changes), owner_qualified).is_some():
        return
    match current_facts.find_qname(owner_qualified):
        Option.some as cur_idx:
            let sym_ptr = current_facts.symbols.get(cur_idx.value) else:
                return
            let sym = unsafe: read(sym_ptr)
            var rec = change_for_symbol(sym, true, false)
            add_category(ref_of(rec), "type-layout")
            if sym.is_public:
                add_category(ref_of(rec), "public-api")
            changes.push(rec)
            return
        Option.none:
            pass
    match base_facts.find_qname(owner_qualified):
        Option.some as base_idx:
            let sym_ptr = base_facts.symbols.get(base_idx.value) else:
                return
            let sym = unsafe: read(sym_ptr)
            var rec = change_for_symbol(sym, false, true)
            add_category(ref_of(rec), "type-layout")
            if sym.is_public:
                add_category(ref_of(rec), "public-api")
            changes.push(rec)
        Option.none:
            pass


function append_change(
    changes: ref[vec.Vec[ChangeRecord]],
    current_facts: ref[symbols.FactSet],
    base_facts: ref[symbols.FactSet],
    qualified: str,
) -> void:
    match find_change_report(ref_of(changes), qualified):
        Option.some as existing:
            let item_ptr = changes.get(existing.value) else:
                return
            let item_ref = unsafe: ref_of(read(item_ptr))
            match current_facts.find_qname(qualified):
                Option.some as cur_idx:
                    let sym = unsafe: read(impact_symbol_ptr(ref_of(current_facts), cur_idx.value))
                    add_category(item_ref, kind_category(sym.kind))
                    if sym.is_public:
                        add_category(item_ref, "public-api")
                Option.none:
                    match base_facts.find_qname(qualified):
                        Option.some as base_idx:
                            let sym = unsafe: read(impact_symbol_ptr(ref_of(base_facts), base_idx.value))
                            add_category(item_ref, kind_category(sym.kind))
                            if sym.is_public:
                                add_category(item_ref, "public-api")
                        Option.none:
                            pass
        Option.none:
            match current_facts.find_qname(qualified):
                Option.some as cur_idx:
                    let sym = unsafe: read(impact_symbol_ptr(ref_of(current_facts), cur_idx.value))
                    var rec = change_for_symbol(sym, true, false)
                    add_category(ref_of(rec), kind_category(sym.kind))
                    if sym.is_public:
                        add_category(ref_of(rec), "public-api")
                    changes.push(rec)
                Option.none:
                    match base_facts.find_qname(qualified):
                        Option.some as base_idx:
                            let sym = unsafe: read(impact_symbol_ptr(ref_of(base_facts), base_idx.value))
                            var rec = change_for_symbol(sym, false, true)
                            add_category(ref_of(rec), kind_category(sym.kind))
                            if sym.is_public:
                                add_category(ref_of(rec), "public-api")
                            changes.push(rec)
                        Option.none:
                            pass


function compare_symbols_into_changes(
    base_facts: ref[symbols.FactSet],
    current_facts: ref[symbols.FactSet],
    changes: ref[vec.Vec[ChangeRecord]],
) -> void:
    var bi: ptr_uint = 0
    while bi < base_facts.symbols.len():
        let old_ptr = base_facts.symbols.get(bi) else:
            break
        bi += 1
        let old = unsafe: read(old_ptr)
        if old.is_external:
            continue
        let cur_ptr = current_facts.by_qname.get(old.qualified_name.as_str())
        if cur_ptr == null:
            var rec = change_for_symbol(old, false, true)
            add_category(ref_of(rec), "removed")
            add_category(ref_of(rec), kind_category(old.kind))
            if old.is_public:
                add_category(ref_of(rec), "public-api")
            if symbol_has_missing_body_interface(old):
                add_category(ref_of(rec), "external-missing-body")
            changes.push(rec)
            continue
        let cur_idx = unsafe: read(cur_ptr)
        let new_ptr = current_facts.symbols.get(cur_idx) else:
            continue
        let new = unsafe: read(new_ptr)
        var changed = false
        var rec = change_for_symbol(new, true, true)
        if old.path_rel.as_str() != new.path_rel.as_str():
            add_category(ref_of(rec), "moved")
            rec.previous_path.release()
            rec.previous_path = string.String.from_str(old.path_rel.as_str())
            changed = true
        if old.kind != new.kind:
            add_category(ref_of(rec), "kind")
            changed = true
        if old.is_public != new.is_public:
            add_category(ref_of(rec), "visibility")
            add_category(ref_of(rec), "public-api")
            changed = true
        if old.is_test != new.is_test:
            add_category(ref_of(rec), "test-attribute")
            changed = true
        if old.signature.as_str() != new.signature.as_str():
            if new.kind == "function" or new.kind == "method" or new.kind == "interface_method":
                add_category(ref_of(rec), "signature")
            else if is_type_kind(new.kind) or new.kind == "field" or new.kind == "variant_arm":
                add_category(ref_of(rec), "type-layout")
            else:
                add_category(ref_of(rec), "type")
            if new.is_public:
                add_category(ref_of(rec), "public-api")
            changed = true
        if old.decl_hash != new.decl_hash:
            if new.kind == "function" or new.kind == "method":
                add_category(ref_of(rec), "body")
            else if new.kind == "const" or new.kind == "enum_member" or new.kind == "flags_member":
                add_category(ref_of(rec), "compile-time-value")
            else if new.kind == "var":
                add_category(ref_of(rec), "value")
            else if new.kind == "enum" or new.kind == "flags":
                add_category(ref_of(rec), "compile-time-value")
            else if new.kind == "field" or new.kind == "variant_arm" or is_type_kind(new.kind):
                add_category(ref_of(rec), "type-layout")
            else:
                add_category(ref_of(rec), "declaration")
            changed = true
        if old.attributes_hash != new.attributes_hash or old.attribute_count != new.attribute_count:
            add_category(ref_of(rec), "attribute")
            changed = true
        if changed:
            if symbol_has_missing_body_interface(old) or symbol_has_missing_body_interface(new):
                add_category(ref_of(rec), "external-missing-body")
            changes.push(rec)
        else:
            rec.release()
    var ci: ptr_uint = 0
    while ci < current_facts.symbols.len():
        let new_ptr = current_facts.symbols.get(ci) else:
            break
        ci += 1
        let new = unsafe: read(new_ptr)
        if new.is_external:
            continue
        let old_ptr = base_facts.by_qname.get(new.qualified_name.as_str())
        if old_ptr != null:
            continue
        var rec = change_for_symbol(new, true, false)
        add_category(ref_of(rec), "added")
        add_category(ref_of(rec), kind_category(new.kind))
        if new.is_public:
            add_category(ref_of(rec), "public-api")
        if symbol_has_missing_body_interface(new):
            add_category(ref_of(rec), "external-missing-body")
        changes.push(rec)

    # A changed layout member makes its owning type layout change too.
    var index: ptr_uint = 0
    var change_count = changes.len()
    while index < change_count:
        let item_ptr = changes.get(index) else:
            break
        let item = unsafe: read(item_ptr)
        if item.kind.as_str().equal("field") or item.kind.as_str().equal("variant_arm"):
            match current_facts.find_qname(item.qualified_name.as_str()):
                Option.some as cur_idx:
                    let sym = unsafe: read(impact_symbol_ptr(ref_of(current_facts), cur_idx.value))
                    ensure_parent_type_change(
                        ref_of(changes), ref_of(current_facts), ref_of(base_facts), sym.owner_type.as_str()
                    )
                Option.none:
                    match base_facts.find_qname(item.qualified_name.as_str()):
                        Option.some as base_idx:
                            let sym = unsafe: read(impact_symbol_ptr(ref_of(base_facts), base_idx.value))
                            ensure_parent_type_change(
                                ref_of(changes), ref_of(current_facts), ref_of(base_facts), sym.owner_type.as_str()
                            )
                        Option.none:
                            pass
        index += 1


function is_native_source_path(path: str) -> bool:
    if path.ends_with(".h") or path.ends_with(".hpp") or path.ends_with(".hh"):
        return true
    if path.ends_with(".c") or path.ends_with(".cc") or path.ends_with(".cpp"):
        return true
    if path.ends_with(".ld") or path.ends_with(".def") or path.ends_with(".S"):
        return true
    return false


function is_asset_path(path: str) -> bool:
    if path.ends_with(".png") or path.ends_with(".jpg") or path.ends_with(".jpeg"):
        return true
    if path.ends_with(".bmp") or path.ends_with(".tga") or path.ends_with(".wav"):
        return true
    if path.ends_with(".ogg") or path.ends_with(".mp3") or path.ends_with(".flac"):
        return true
    if path.ends_with(".ttf") or path.ends_with(".otf") or path.ends_with(".glsl"):
        return true
    if path.ends_with(".frag") or path.ends_with(".vert") or path.ends_with(".gltf"):
        return true
    return path.starts_with("assets/")


function is_platform_path(path: str) -> bool:
    if path.ends_with(".linux.mt") or path.ends_with(".windows.mt"):
        return true
    if path.ends_with(".wasm.mt") or path.ends_with(".android.mt"):
        return true
    return false


function file_categories(path: str) -> vec.Vec[string.String]:
    var cats = vec.Vec[string.String].create()
    let base = path_ops_basename(path)
    if base.equal("package.toml"):
        cats.push(string.String.from_str("manifest"))
    if base.equal("package.lock"):
        cats.push(string.String.from_str("lockfile"))
    if path.ends_with(".mt"):
        cats.push(string.String.from_str("source"))
    if is_native_source_path(path):
        cats.push(string.String.from_str("native-source"))
    if is_asset_path(path):
        cats.push(string.String.from_str("asset"))
    if is_platform_path(path):
        cats.push(string.String.from_str("platform"))
    return cats


function path_ops_basename(path: str) -> str:
    var index = path.len
    while index > 0:
        if path.byte_at(index - 1) == 47:
            return path.slice(index, path.len - index)
        index -= 1
    return path


function path_has_category(path: str, category: str) -> bool:
    var cats = file_categories(path)
    defer:
        var ci: ptr_uint = 0
        while ci < cats.len():
            let item = cats.get(ci) else:
                break
            unsafe: read(item).release()
            ci += 1
        cats.release()
    var index: ptr_uint = 0
    while index < cats.len():
        let item = cats.get(index) else:
            break
        if unsafe: read(item).as_str().equal(category):
            return true
        index += 1
    return false


function is_expect_error_fixture(
    snapshot: ref[snapshot_mod.Snapshot],
    path: str,
) -> bool:
    var pi: ptr_uint = 0
    while pi < snapshot.project_files.len():
        let item = snapshot.project_files.get(pi) else:
            break
        let pf = unsafe: read(item)
        if pf.is_expect_error and pf.path_rel.as_str().equal(path):
            return true
        pi += 1
    return false


function find_file_change_index(
    files: ref[vec.Vec[FileChangeRecord]],
    path_rel: str,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < files.len():
        let item = files.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function record_input_change(
    report: ref[ImpactReport],
    current_snapshot: ref[snapshot_mod.Snapshot],
    base_snapshot: ref[snapshot_mod.Snapshot],
    path_rel: str,
    status: str,
) -> void:
    match find_file_change_index(ref_of(report.file_changes), path_rel):
        Option.some as found:
            let item = report.file_changes.get(found.value) else:
                return
            unsafe:
                read(item).relevant = true
            add_owned(ref_of(report.affected_files), path_rel)
        Option.none:
            var git_file = impact_git.GitChangedFile(
                path_rel = string.String.from_str(path_rel), status = status,
            )
            defer: git_file.release()
            if add_file_change(
                ref_of(report.file_changes),
                current_snapshot,
                base_snapshot,
                git_file,
                ref_of(current_snapshot.build_inputs),
                ref_of(base_snapshot.build_inputs),
            ):
                add_owned(ref_of(report.affected_files), path_rel)


## Compare resolved base/current build-input membership and raw fingerprints.
## Returns true when a stable logical path appeared, disappeared or changed
## content.  Incomplete coverage returns false and leaves the existing
## build-inputs-incomplete fallback in charge.
function merge_resolved_input_changes(
    report: ref[ImpactReport],
    base_snapshot: ref[snapshot_mod.Snapshot],
    current_snapshot: ref[snapshot_mod.Snapshot],
) -> bool:
    if not base_snapshot.build_inputs.complete or not current_snapshot.build_inputs.complete:
        return false
    var changed = false
    var base_index: ptr_uint = 0
    var current_index: ptr_uint = 0
    let base_entries = base_snapshot.build_inputs.entries
    let current_entries = current_snapshot.build_inputs.entries
    while base_index < base_entries.len() or current_index < current_entries.len():
        var path_rel = ""
        var status = ""
        if current_index >= current_entries.len():
            let base_ptr = base_entries.get(base_index) else:
                break
            path_rel = unsafe: read(base_ptr).path_rel.as_str()
            status = "deleted"
            base_index += 1
        else if base_index >= base_entries.len():
            let current_ptr = current_entries.get(current_index) else:
                break
            path_rel = unsafe: read(current_ptr).path_rel.as_str()
            status = "added"
            current_index += 1
        else:
            let base_ptr = base_entries.get(base_index) else:
                break
            let current_ptr = current_entries.get(current_index) else:
                break
            let base_entry = unsafe: read(base_ptr)
            let current_entry = unsafe: read(current_ptr)
            let by_path = base_entry.path_rel.as_str().compare(current_entry.path_rel.as_str())
            if by_path < 0:
                path_rel = base_entry.path_rel.as_str()
                status = "deleted"
                base_index += 1
            else if by_path > 0:
                path_rel = current_entry.path_rel.as_str()
                status = "added"
                current_index += 1
            else:
                base_index += 1
                current_index += 1
                if base_entry.content_hash.as_str().equal(current_entry.content_hash.as_str()):
                    continue
                path_rel = current_entry.path_rel.as_str()
                status = "modified"
        record_input_change(report, current_snapshot, base_snapshot, path_rel, status)
        changed = true
    return changed


## Build and append one file-level change record.  Returns false when the
## changed path lies outside the target package and outside every proven
## external build input, so unrelated repository edits are not reported.
function add_file_change(
    files: ref[vec.Vec[FileChangeRecord]],
    current_snapshot: ref[snapshot_mod.Snapshot],
    base_snapshot: ref[snapshot_mod.Snapshot],
    git_file: impact_git.GitChangedFile,
    current_inputs: ref[inputs_mod.BuildInputSet],
    base_inputs: ref[inputs_mod.BuildInputSet],
) -> bool:
    let path = git_file.path_rel.as_str()
    var rec = FileChangeRecord(
        path_rel = string.String.from_str(path),
        status = git_file.status,
        categories = file_categories(path),
        relevant = false,
    )
    var matched_input = inputs_mod.classify_path(
        ref_of(current_inputs), path, ref_of(rec.categories),
    )
    if inputs_mod.classify_path(ref_of(base_inputs), path, ref_of(rec.categories)):
        matched_input = true
    # A changed # expect-error fixture is its own compile-fail test runner.
    if (
        is_expect_error_fixture(ref_of(current_snapshot), path)
        or is_expect_error_fixture(ref_of(base_snapshot), path)
    ):
        add_file_category(ref_of(rec), "test-fixture")
    let inputs_complete = current_inputs.complete and base_inputs.complete
    let has_categories = rec.categories.len() > 0
    rec.relevant = matched_input or has_categories or not inputs_complete
    if path.starts_with("../") and not matched_input and inputs_complete:
        rec.release()
        return false
    files.push(rec)
    return true


struct ReachEntry:
    symbol_index: ptr_uint
    depth: ptr_uint
    ## 1-based parent entry index, or 0 for a seed.
    parent_entry: ptr_uint
    edge_index: ptr_uint


struct ReachSet:
    entries: vec.Vec[ReachEntry]
    by_symbol: map_mod.Map[ptr_uint, ptr_uint]
    depth_limited: bool


extending ReachSet:
    public editable function release() -> void:
        this.entries.release()
        this.by_symbol.release()


function seeds_contain(seeds: ref[vec.Vec[ptr_uint]], idx: ptr_uint) -> bool:
    var index: ptr_uint = 0
    while index < seeds.len():
        let item = seeds.get(index) else:
            break
        if unsafe: read(item) == idx:
            return true
        index += 1
    return false


function add_seed_symbol(
    facts: ref[symbols.FactSet],
    seeds: ref[vec.Vec[ptr_uint]],
    idx: ptr_uint,
) -> void:
    if seeds_contain(ref_of(seeds), idx):
        return
    seeds.push(idx)
    let sym_ptr = facts.symbols.get(idx) else:
        return
    let sym = unsafe: read(sym_ptr)
    if is_type_kind(sym.kind):
        var ei: ptr_uint = 0
        while ei < facts.edges.len():
            let edge_ptr = facts.edges.get(ei) else:
                break
            let edge = unsafe: read(edge_ptr)
            if edge.kind == "member" and edge.source.as_str().equal(sym.qualified_name.as_str()):
                match facts.find_qname(edge.target.as_str()):
                    Option.some as member_idx:
                        add_seed_symbol(ref_of(facts), ref_of(seeds), member_idx.value)
                    Option.none:
                        pass
            ei += 1
    if (
        sym.kind == "field" or sym.kind == "variant_arm" or sym.kind == "enum_member"
        or sym.kind == "flags_member"
    ) and sym.owner_type.as_str().len > 0:
        match facts.find_qname(sym.owner_type.as_str()):
            Option.some as owner_idx:
                add_seed_symbol(ref_of(facts), ref_of(seeds), owner_idx.value)
            Option.none:
                pass


function seed_symbols_for_qnames(
    facts: ref[symbols.FactSet],
    qnames: span[str],
) -> vec.Vec[ptr_uint]:
    var seeds = vec.Vec[ptr_uint].create()
    var index: ptr_uint = 0
    while index < qnames.len:
        let q = unsafe: read(qnames.data + index)
        match facts.find_qname(q):
            Option.some as idx:
                add_seed_symbol(ref_of(facts), ref_of(seeds), idx.value)
            Option.none:
                pass
        index += 1
    return seeds


function build_reach(facts: ref[symbols.FactSet], seeds: vec.Vec[ptr_uint]) -> ReachSet:
    var entries = vec.Vec[ReachEntry].create()
    var by_symbol = map_mod.Map[ptr_uint, ptr_uint].create()
    var si: ptr_uint = 0
    while si < seeds.len():
        let idx = impact_u32_at(ref_of(seeds), si)
        if by_symbol.get(idx) == null:
            entries.push(ReachEntry(
                symbol_index = idx, depth = 0, parent_entry = 0, edge_index = 0,
            ))
            by_symbol.set(idx, entries.len())
        si += 1
    var depth_limited = false
    var level: ptr_uint = 0
    while level < MAX_REACH_DEPTH:
        var added_any = false
        var ei: ptr_uint = 0
        while ei < facts.edges.len():
            let edge_ptr = facts.edges.get(ei) else:
                break
            let edge = unsafe: read(edge_ptr)
            ei += 1
            if edge.source.as_str().len == 0 or edge.target.as_str().len == 0:
                continue
            let target_idx_ptr = facts.by_qname.get(edge.target.as_str())
            if target_idx_ptr == null:
                continue
            let target_idx = unsafe: read(target_idx_ptr)
            let entry_no_ptr = by_symbol.get(target_idx)
            if entry_no_ptr == null:
                continue
            let entry_no = unsafe: read(entry_no_ptr)
            let entry_ptr = entries.get(entry_no - 1) else:
                continue
            if unsafe: read(entry_ptr).depth != level:
                continue
            let source_idx_ptr = facts.by_qname.get(edge.source.as_str())
            if source_idx_ptr == null:
                continue
            let source_idx = unsafe: read(source_idx_ptr)
            if by_symbol.get(source_idx) != null:
                continue
            if entries.len() >= MAX_REACH_NODES:
                depth_limited = true
                break
            entries.push(ReachEntry(
                symbol_index = source_idx,
                depth = level + 1,
                parent_entry = entry_no,
                edge_index = ei - 1,
            ))
            by_symbol.set(source_idx, entries.len())
            added_any = true
        if depth_limited or not added_any:
            break
        level += 1
    return ReachSet(entries = entries, by_symbol = by_symbol, depth_limited = depth_limited)


function make_report_edge(edge: symbols.Edge) -> ReportEdge:
    return ReportEdge(
        from = string.String.from_str(edge.source.as_str()),
        to = string.String.from_str(edge.target.as_str()),
        kind = edge.kind,
        certainty = edge.certainty,
        reason = edge.reason,
        path = string.String.from_str(edge.path_rel.as_str()),
        line = edge.line,
        column = edge.column,
        start_offset = edge.start_offset,
        end_offset = edge.end_offset,
    )


function build_chain_for_entry(
    facts: ref[symbols.FactSet],
    reach: ref[ReachSet],
    entry_index: ptr_uint,
) -> vec.Vec[ReportEdge]:
    var chain = vec.Vec[ReportEdge].create()
    var entry_no = entry_index + 1
    while true:
        let entry_ptr = reach.entries.get(entry_no - 1) else:
            break
        let entry = unsafe: read(entry_ptr)
        if entry.parent_entry == 0:
            break
        let edge_ptr = facts.edges.get(entry.edge_index) else:
            break
        chain.push(make_report_edge(unsafe: read(edge_ptr)))
        entry_no = entry.parent_entry
    return chain


function make_report_symbol(
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
    depth: ptr_uint,
    chain: vec.Vec[ReportEdge],
) -> ReportSymbol:
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return ReportSymbol(
            qualified_name = string.String.create(), name = string.String.create(),
            kind = string.String.create(), module_name = string.String.create(),
            path_rel = string.String.create(), signature = string.String.create(),
            doc = string.String.create(), line = 0, column = 0, start_offset = 0,
            end_line = 0, end_column = 0, end_offset = 0, depth = depth,
            is_public = false, is_external = false, is_test = false, has_body = false,
            chain = chain,
        )
    let sym = unsafe: read(sym_ptr)
    return ReportSymbol(
        qualified_name = string.String.from_str(sym.qualified_name.as_str()),
        name = string.String.from_str(sym.name.as_str()),
        kind = string.String.from_str(sym.kind),
        module_name = string.String.from_str(sym.module_name.as_str()),
        path_rel = string.String.from_str(sym.path_rel.as_str()),
        signature = string.String.from_str(sym.signature.as_str()),
        doc = string.String.from_str(sym.doc.as_str()),
        line = sym.line, column = sym.column, start_offset = sym.start_offset,
        end_line = sym.end_line, end_column = sym.end_column, end_offset = sym.end_offset,
        depth = depth, is_public = sym.is_public, is_external = sym.is_external,
        is_test = sym.is_test, has_body = sym.has_body, chain = chain,
    )


function chain_reason(chain: vec.Vec[ReportEdge], fallback_text: str) -> string.String:
    if chain.len() == 0:
        return string.String.from_str(fallback_text)
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < chain.len():
        let edge = unsafe: read(report_edge_at(ref_of(chain), index))
        if index == 0:
            result.append(edge.from.as_str())
        result.append(" -> ")
        result.append(edge.to.as_str())
        index += 1
    return result


function report_has_affected_symbol(report: ref[ImpactReport], qualified: str) -> bool:
    var index: ptr_uint = 0
    while index < report.affected_symbols.len():
        let item = report.affected_symbols.get(index) else:
            break
        if unsafe: read(item).qualified_name.as_str().equal(qualified):
            return true
        index += 1
    return false


function report_has_test(report: ref[ImpactReport], qualified: str) -> bool:
    var index: ptr_uint = 0
    while index < report.tests.len():
        let item = report.tests.get(index) else:
            break
        if unsafe: read(item).qualified_name.as_str().equal(qualified):
            return true
        index += 1
    return false


function report_add_affected(
    report: ref[ImpactReport],
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
    depth: ptr_uint,
    chain: vec.Vec[ReportEdge],
) -> void:
    let sym = unsafe: read(impact_symbol_ptr(ref_of(facts), symbol_index))
    if report_has_affected_symbol(ref_of(report), sym.qualified_name.as_str()):
        release_report_chain(ref_of(chain))
        return
    add_owned(ref_of(report.affected_files), sym.path_rel.as_str())
    report.affected_symbols.push(make_report_symbol(ref_of(facts), symbol_index, depth, chain))


function report_add_test(
    report: ref[ImpactReport],
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
    depth: ptr_uint,
    chain: vec.Vec[ReportEdge],
) -> void:
    let sym = unsafe: read(impact_symbol_ptr(ref_of(facts), symbol_index))
    if report_has_test(ref_of(report), sym.qualified_name.as_str()):
        release_report_chain(ref_of(chain))
        return
    var reason = chain_reason(chain, "test declaration changed")
    var runner = string.String.create()
    runner.append("mtc test ")
    runner.append(sym.path_rel.as_str())
    add_owned(ref_of(report.affected_files), sym.path_rel.as_str())
    add_owned(ref_of(report.runner_files), sym.path_rel.as_str())
    let report_sym = make_report_symbol(ref_of(facts), symbol_index, depth, chain)
    report.tests.push(TestRecord(
        qualified_name = string.String.from_str(sym.qualified_name.as_str()),
        name = string.String.from_str(sym.name.as_str()),
        path_rel = string.String.from_str(sym.path_rel.as_str()),
        runner = runner,
        reason = reason,
        symbol = report_sym,
    ))


function release_report_chain(chain: ref[vec.Vec[ReportEdge]]) -> void:
    var index: ptr_uint = 0
    while index < chain.len():
        let item = chain.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    chain.release()


function append_reach_to_report(
    report: ref[ImpactReport],
    facts: ref[symbols.FactSet],
    reach: ref[ReachSet],
    skip_seeds: bool,
) -> void:
    var index: ptr_uint = 0
    while index < reach.entries.len():
        let entry_ptr = reach.entries.get(index) else:
            break
        index += 1
        let entry = unsafe: read(entry_ptr)
        let sym_ptr = facts.symbols.get(entry.symbol_index) else:
            continue
        let sym = unsafe: read(sym_ptr)
        if sym.is_external:
            continue
        if skip_seeds and entry.depth == 0 and not sym.is_test:
            continue
        var chain = build_chain_for_entry(ref_of(facts), ref_of(reach), index - 1)
        if sym.is_test:
            report_add_test(ref_of(report), ref_of(facts), entry.symbol_index, entry.depth, chain)
        else:
            report_add_affected(ref_of(report), ref_of(facts), entry.symbol_index, entry.depth, chain)


function compare_strings(left: ptr[string.String], right: ptr[string.String]) -> int:
    return unsafe: read(left).as_str().compare(unsafe: read(right).as_str())


function compare_report_symbols(left: ptr[ReportSymbol], right: ptr[ReportSymbol]) -> int:
    return unsafe: read(left).qualified_name.as_str().compare(unsafe: read(right).qualified_name.as_str())


function compare_test_records(left: ptr[TestRecord], right: ptr[TestRecord]) -> int:
    let by_path = unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())
    if by_path != 0:
        return by_path
    return unsafe: read(left).qualified_name.as_str().compare(unsafe: read(right).qualified_name.as_str())


function compare_change_records(left: ptr[ChangeRecord], right: ptr[ChangeRecord]) -> int:
    return unsafe: read(left).qualified_name.as_str().compare(unsafe: read(right).qualified_name.as_str())


function compare_file_records(left: ptr[FileChangeRecord], right: ptr[FileChangeRecord]) -> int:
    return unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())


function compare_report_edges(left: ptr[ReportEdge], right: ptr[ReportEdge]) -> int:
    return unsafe: read(left).path.as_str().compare(unsafe: read(right).path.as_str())


function finalize_report_order(report: ref[ImpactReport]) -> void:
    report.changes.sort_by(compare_change_records)
    report.file_changes.sort_by(compare_file_records)
    report.affected_files.sort_by(compare_strings)
    report.affected_symbols.sort_by(compare_report_symbols)
    report.tests.sort_by(compare_test_records)
    report.runner_files.sort_by(compare_strings)
    report.fallback_reasons.sort_by(compare_strings)
    report.abi_reasons.sort_by(compare_strings)
    report.layout_changes.sort_by(compare_strings)


function add_reason(list: ref[vec.Vec[string.String]], code: str, message: str) -> void:
    var text = string.String.create()
    text.append(code)
    text.append(": ")
    text.append(message)
    var existing = false
    var index: ptr_uint = 0
    while index < list.len():
        let item = list.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text.as_str()):
            existing = true
            break
        index += 1
    if existing:
        text.release()
        return
    list.push(text)


function add_reason_code_only(list: ref[vec.Vec[string.String]], code: str) -> void:
    add_reason(ref_of(list), code, code)


function path_has_test_function(facts: ref[symbols.FactSet], path: str) -> bool:
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.is_test and sym.path_rel.as_str().equal(path):
            return true
        index += 1
    return false


function full_test_paths(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    output: ref[vec.Vec[string.String]],
) -> void:
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        let item = snapshot.project_files.get(index) else:
            break
        let pf = unsafe: read(item)
        var should_include = pf.is_expect_error
        if not should_include and pf.path_rel.as_str().ends_with(".mt"):
            should_include = path_has_test_function(ref_of(facts), pf.path_rel.as_str())
        if should_include:
            add_owned(ref_of(output), pf.path_rel.as_str())
        index += 1


function clear_affected_symbols(report: ref[ImpactReport]) -> void:
    var index: ptr_uint = 0
    while index < report.affected_symbols.len():
        let item = report.affected_symbols.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    report.affected_symbols.release()
    report.affected_symbols = vec.Vec[ReportSymbol].create()


function clear_tests(report: ref[ImpactReport]) -> void:
    var index: ptr_uint = 0
    while index < report.tests.len():
        let item = report.tests.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    report.tests.release()
    report.tests = vec.Vec[TestRecord].create()


function clear_runner_files(report: ref[ImpactReport]) -> void:
    release_owned_strings(ref_of(report.runner_files))
    report.runner_files = vec.Vec[string.String].create()


function apply_full_fallback(
    report: ref[ImpactReport],
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
) -> void:
    report.fallback_required = true
    report.complete = false
    clear_affected_symbols(ref_of(report))
    clear_tests(ref_of(report))
    var all_runner_paths = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(all_runner_paths))
    full_test_paths(ref_of(snapshot), ref_of(facts), ref_of(all_runner_paths))
    report.full_test_files = all_runner_paths.len()
    report.selected_test_files = all_runner_paths.len()
    clear_runner_files(ref_of(report))
    var pi: ptr_uint = 0
    while pi < all_runner_paths.len():
        let path = unsafe: read(owned_string_at(ref_of(all_runner_paths), pi)).as_str()
        add_owned(ref_of(report.runner_files), path)
        pi += 1
    var si: ptr_uint = 0
    while si < facts.symbols.len():
        let sym_ptr = facts.symbols.get(si) else:
            break
        si += 1
        let sym = unsafe: read(sym_ptr)
        if sym.is_test:
            var empty_chain = vec.Vec[ReportEdge].create()
            report_add_test(ref_of(report), ref_of(facts), si - 1, 0, empty_chain)
    # All project files are in the full verification scope.
    release_owned_strings(ref_of(report.affected_files))
    report.affected_files = vec.Vec[string.String].create()
    var fi: ptr_uint = 0
    while fi < snapshot.project_files.len():
        let item = snapshot.project_files.get(fi) else:
            break
        add_owned(ref_of(report.affected_files), unsafe: read(item).path_rel.as_str())
        fi += 1


function has_unresolved_calls(facts: ref[symbols.FactSet]) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.certainty == "unresolved" and (edge.kind == "call" or edge.kind == "method_call"):
            return true
        index += 1
    return false


function symbol_has_callable_value_use(facts: ref[symbols.FactSet], qualified: str) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.kind != "value_reference" or not edge.target.as_str().equal(qualified):
            index += 1
            continue
        if (
            edge.reason == "callable-value"
            or edge.reason == "imported-callable-value"
            or edge.reason == "global-callable"
        ):
            return true
        index += 1
    return false


function change_touches_callable_value(
    changes: ref[vec.Vec[ChangeRecord]],
    current_facts: ref[symbols.FactSet],
    base_facts: ref[symbols.FactSet],
) -> bool:
    var index: ptr_uint = 0
    while index < changes.len():
        let item = unsafe: read(change_at(ref_of(changes), index))
        if symbol_has_callable_value_use(ref_of(current_facts), item.qualified_name.as_str()):
            return true
        if symbol_has_callable_value_use(ref_of(base_facts), item.qualified_name.as_str()):
            return true
        index += 1
    return false


function evaluate_abi(
    report: ref[ImpactReport],
    current_facts: ref[symbols.FactSet],
    base_facts: ref[symbols.FactSet],
) -> void:
    var public_layout = false
    var public_signature = false
    var public_behavior = false
    var public_attribute = false
    var index: ptr_uint = 0
    while index < report.changes.len():
        let change = unsafe: read(change_at(ref_of(report.changes), index))
        let has_layout = change_has_category(change, "type-layout")
        let has_signature = (
            change_has_category(change, "signature")
            or change_has_category(change, "public-api")
            or change_has_category(change, "visibility")
            or change_has_category(change, "added") or change_has_category(change, "removed")
        )
        let has_behavior = (
            change_has_category(change, "body") or change_has_category(change, "value")
            or change_has_category(change, "compile-time-value")
        )
        if change.is_public:
            if has_layout:
                public_layout = true
                add_owned(ref_of(report.layout_changes), change.qualified_name.as_str())
            if has_signature:
                public_signature = true
            if has_behavior:
                public_behavior = true
            if change_has_category(change, "attribute"):
                public_attribute = true
        index += 1
    if public_layout:
        report.abi_impact = "proven"
        add_reason(ref_of(report.abi_reasons), "public-layout-changed", "a public type or field layout changed")
    else if public_signature:
        report.abi_impact = "proven"
        add_reason(
            ref_of(report.abi_reasons),
            "public-signature-changed",
            "a public declaration signature or visibility changed",
        )
    else if public_behavior:
        report.abi_impact = "possible"
        add_reason(
            ref_of(report.abi_reasons),
            "public-behavior-changed",
            "a public body or value changed; ABI is unchanged but behavior may differ",
        )
    else if public_attribute:
        report.abi_impact = "possible"
        add_reason(
            ref_of(report.abi_reasons),
            "public-attribute-changed",
            "a public declaration attribute changed; binary layout or code generation may differ",
        )
    else:
        report.abi_impact = "none"
    if report.abi_reasons.len() == 0:
        add_reason(
            ref_of(report.abi_reasons),
            "no-public-abi-change",
            "no public layout or signature change was detected in this checkout",
        )


function change_has_category(change: ChangeRecord, category: str) -> bool:
    var index: ptr_uint = 0
    while index < change.categories.len():
        let item = change.categories.get(index) else:
            break
        if unsafe: read(item).as_str().equal(category):
            return true
        index += 1
    return false


function add_hypothetical_change(report: ref[ImpactReport], sym: symbols.Symbol) -> void:
    var rec = change_for_symbol(sym, true, true)
    if sym.kind == "function" or sym.kind == "method":
        add_category(ref_of(rec), "body")
        add_category(ref_of(rec), "signature")
    else if sym.kind == "field" or sym.kind == "variant_arm" or is_type_kind(sym.kind):
        add_category(ref_of(rec), "type-layout")
    else if sym.kind == "const" or sym.kind == "enum_member" or sym.kind == "flags_member":
        add_category(ref_of(rec), "compile-time-value")
    else:
        add_category(ref_of(rec), "value")
    if sym.is_public:
        add_category(ref_of(rec), "public-api")
    report.changes.push(rec)


public function analyze_symbol_impact(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    symbol_index: ptr_uint,
) -> ImpactReport:
    var report = ImpactReport(
        complete = true, has_changes = true, mode = "symbol",
        base_revision = string.String.create(), base_commit = string.String.create(),
        target = Option[ReportSymbol].none,
        changes = vec.Vec[ChangeRecord].create(),
        file_changes = vec.Vec[FileChangeRecord].create(),
        affected_files = vec.Vec[string.String].create(),
        affected_symbols = vec.Vec[ReportSymbol].create(),
        tests = vec.Vec[TestRecord].create(),
        runner_files = vec.Vec[string.String].create(),
        fallback_required = false,
        fallback_reasons = vec.Vec[string.String].create(),
        selected_test_files = 0,
        full_test_files = 0,
        abi_impact = "none",
        abi_reasons = vec.Vec[string.String].create(),
        layout_changes = vec.Vec[string.String].create(),
        scope_note = string.String.from_str(
            "Static analysis covers this checkout only; a public API change can affect external users absent from this checkout.",
        ),
    )
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return report
    let sym = unsafe: read(sym_ptr)
    report.target = Option[ReportSymbol].some(
        value = make_report_symbol(ref_of(facts), symbol_index, 0, vec.Vec[ReportEdge].create()),
    )
    add_owned(ref_of(report.affected_files), sym.path_rel.as_str())
    add_hypothetical_change(ref_of(report), sym)
    var qnames = vec.Vec[str].create()
    defer: scalar_qnames_release(ref_of(qnames))
    add_scalar_qname(ref_of(qnames), sym.qualified_name.as_str())
    var seeds = seed_symbols_for_qnames(ref_of(facts), qnames.as_span())
    defer: seeds.release()
    var reach = build_reach(ref_of(facts), seeds)
    defer: reach.release()
    append_reach_to_report(ref_of(report), ref_of(facts), ref_of(reach), true)
    if reach.depth_limited:
        add_reason(
            ref_of(report.fallback_reasons), "traversal-limit", "reverse traversal reached the fixed node/depth bound"
        )
    if symbol_has_callable_value_use(ref_of(facts), sym.qualified_name.as_str()):
        add_reason(
            ref_of(report.fallback_reasons),
            "callable-value",
            "this symbol is used as a callable value; pointer callers are unknown",
        )
    if (sym.kind == "function" or sym.kind == "method") and has_unresolved_calls(ref_of(facts)):
        add_reason(
            ref_of(report.fallback_reasons),
            "unresolved-call-edges",
            "unresolved indirect or dynamic calls exist in the project",
        )
    if symbol_has_missing_body_interface(sym):
        add_reason(
            ref_of(report.fallback_reasons),
            "external-missing-body",
            "the declaration has no project body; external consumers/callers are not present",
        )
    if report.fallback_reasons.len() > 0:
        apply_full_fallback(ref_of(report), ref_of(snapshot), ref_of(facts))
    var all_full = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(all_full))
    full_test_paths(ref_of(snapshot), ref_of(facts), ref_of(all_full))
    report.full_test_files = all_full.len()
    report.selected_test_files = report.runner_files.len()
    evaluate_abi(ref_of(report), ref_of(facts), ref_of(facts))
    finalize_report_order(ref_of(report))
    return report


function scalar_qnames_release(items: ref[vec.Vec[str]]) -> void:
    items.release()


function add_scalar_qname(items: ref[vec.Vec[str]], name: str) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        if unsafe: read(item).equal(name):
            return
        index += 1
    items.push(name)


function gather_change_qnames(
    changes: ref[vec.Vec[ChangeRecord]],
    use_current: bool,
    output: ref[vec.Vec[str]],
) -> void:
    var index: ptr_uint = 0
    while index < changes.len():
        let item = unsafe: read(change_at(ref_of(changes), index))
        if (use_current and item.has_current) or (not use_current and item.has_base):
            add_scalar_qname(ref_of(output), item.qualified_name.as_str())
        index += 1


function append_base_reach_to_report(
    report: ref[ImpactReport],
    base_facts: ref[symbols.FactSet],
    current_facts: ref[symbols.FactSet],
    base_reach: ref[ReachSet],
) -> void:
    var index: ptr_uint = 0
    while index < base_reach.entries.len():
        let entry_ptr = base_reach.entries.get(index) else:
            break
        index += 1
        let entry = unsafe: read(entry_ptr)
        if entry.depth == 0:
            continue
        let sym_ptr = base_facts.symbols.get(entry.symbol_index) else:
            continue
        let sym = unsafe: read(sym_ptr)
        if sym.is_external:
            continue
        if sym.is_test:
            match current_facts.find_qname(sym.qualified_name.as_str()):
                Option.some as cur_idx:
                    let cur_sym = unsafe: read(impact_symbol_ptr(ref_of(current_facts), cur_idx.value))
                    if cur_sym.is_test:
                        var chain = build_chain_for_entry(ref_of(base_facts), ref_of(base_reach), index - 1)
                        report_add_test(ref_of(report), ref_of(current_facts), cur_idx.value, entry.depth, chain)
                Option.none:
                    pass
        else:
            var chain = build_chain_for_entry(ref_of(base_facts), ref_of(base_reach), index - 1)
            report_add_affected(ref_of(report), ref_of(base_facts), entry.symbol_index, entry.depth, chain)


function evaluate_input_coverage_fallbacks(
    report: ref[ImpactReport],
    base_snapshot: ref[snapshot_mod.Snapshot],
    current_snapshot: ref[snapshot_mod.Snapshot],
) -> void:
    let inputs_complete = current_snapshot.build_inputs.complete and base_snapshot.build_inputs.complete
    if inputs_complete:
        return
    var detail = string.String.from_str("build input coverage is incomplete: ")
    let current_error = current_snapshot.build_inputs.error.as_str()
    let base_error = base_snapshot.build_inputs.error.as_str()
    if current_error.len > 0:
        detail.append(current_error)
    else:
        detail.append(base_error)
    add_reason(ref_of(report.fallback_reasons), "build-inputs-incomplete", detail.as_str())
    detail.release()
    var unclassified = false
    var fi: ptr_uint = 0
    while fi < report.file_changes.len():
        let file = unsafe: read(file_change_at(ref_of(report.file_changes), fi))
        if file.relevant and file.categories.len() == 0:
            unclassified = true
            break
        fi += 1
    if unclassified:
        add_reason(
            ref_of(report.fallback_reasons),
            "unclassified-build-input",
            "a changed path could not be classified without complete build input coverage",
        )


function evaluate_revision_fallbacks(
    report: ref[ImpactReport],
    base_snapshot: ref[snapshot_mod.Snapshot],
    base_facts: ref[symbols.FactSet],
    current_snapshot: ref[snapshot_mod.Snapshot],
    current_facts: ref[symbols.FactSet],
) -> void:
    var source_category_fallback = false
    var index: ptr_uint = 0
    while index < report.file_changes.len():
        let file = unsafe: read(file_change_at(ref_of(report.file_changes), index))
        let path = file.path_rel.as_str()
        if file_has_category(file, "manifest"):
            add_reason(ref_of(report.fallback_reasons), "manifest-changed", "package manifest changed")
        if file_has_category(file, "lockfile"):
            add_reason(ref_of(report.fallback_reasons), "lockfile-changed", "package lockfile changed")
        if file_has_category(file, "native-source"):
            if path.ends_with(".h") or path.ends_with(".hpp") or path.ends_with(".hh"):
                add_reason(ref_of(report.fallback_reasons), "native-header-changed", "native C header changed")
            else:
                add_reason(
                    ref_of(report.fallback_reasons), "native-source-changed", "native C source or linker input changed"
                )
        if file_has_category(file, "asset"):
            add_reason(ref_of(report.fallback_reasons), "asset-changed", "asset input changed")
        if file_has_category(file, "platform"):
            add_reason(
                ref_of(report.fallback_reasons), "platform-file-changed", "platform-specific source file changed"
            )
        if file_has_category(file, "source"):
            var path_is_symbol = false
            var ci: ptr_uint = 0
            while ci < report.changes.len():
                let change = unsafe: read(change_at(ref_of(report.changes), ci))
                if change.path_rel.as_str().equal(path) or change.previous_path.as_str().equal(path):
                    path_is_symbol = true
                    break
                ci += 1
            if not path_is_symbol and not file_has_category(file, "test-fixture"):
                source_category_fallback = true
        index += 1
    if source_category_fallback:
        add_reason(
            ref_of(report.fallback_reasons),
            "unclassified-source-change",
            "a changed source file has no symbol-level fact classification",
        )
    if change_touches_callable_value(ref_of(report.changes), ref_of(current_facts), ref_of(base_facts)):
        add_reason(
            ref_of(report.fallback_reasons),
            "callable-value",
            "a changed symbol is used as a callable value; pointer callers are unknown",
        )
    if has_unresolved_calls(ref_of(current_facts)) or has_unresolved_calls(ref_of(base_facts)):
        add_reason(
            ref_of(report.fallback_reasons),
            "unresolved-call-edges",
            "unresolved indirect or dynamic calls exist in the project",
        )
    var has_external_decl = false
    var has_attribute_change = false
    var ei: ptr_uint = 0
    while ei < report.changes.len():
        let change = unsafe: read(change_at(ref_of(report.changes), ei))
        if change_has_category(change, "external-missing-body"):
            has_external_decl = true
        if change_has_category(change, "attribute"):
            has_attribute_change = true
        ei += 1
    if has_external_decl:
        add_reason(
            ref_of(report.fallback_reasons), "external-interface-changed", "a changed declaration has no project body"
        )
    if has_attribute_change:
        add_reason(
            ref_of(report.fallback_reasons),
            "attribute-changed",
            "a changed declaration attribute may alter code generation or ABI beyond direct call edges",
        )


function file_has_category(file: FileChangeRecord, category: str) -> bool:
    var index: ptr_uint = 0
    while index < file.categories.len():
        let item = file.categories.get(index) else:
            break
        if unsafe: read(item).as_str().equal(category):
            return true
        index += 1
    return false


public function analyze_revision_impact(
    base_checkout: ref[impact_git.BaseCheckout],
    base_snapshot: ref[snapshot_mod.Snapshot],
    base_facts: ref[symbols.FactSet],
    current_snapshot: ref[snapshot_mod.Snapshot],
    current_facts: ref[symbols.FactSet],
) -> ImpactReport:
    var report = ImpactReport(
        complete = true, has_changes = false, mode = "revision",
        base_revision = string.String.from_str(base_checkout.revision.as_str()),
        base_commit = string.String.from_str(base_checkout.resolved_commit.as_str()),
        target = Option[ReportSymbol].none,
        changes = vec.Vec[ChangeRecord].create(),
        file_changes = vec.Vec[FileChangeRecord].create(),
        affected_files = vec.Vec[string.String].create(),
        affected_symbols = vec.Vec[ReportSymbol].create(),
        tests = vec.Vec[TestRecord].create(),
        runner_files = vec.Vec[string.String].create(),
        fallback_required = false,
        fallback_reasons = vec.Vec[string.String].create(),
        selected_test_files = 0,
        full_test_files = 0,
        abi_impact = "none",
        abi_reasons = vec.Vec[string.String].create(),
        layout_changes = vec.Vec[string.String].create(),
        scope_note = string.String.from_str(
            "Static analysis compares the specified Git revision with the working tree (including staged and unstaged edits); a public change can affect external users absent from this checkout.",
        ),
    )
    var any_relevant_file = false
    var fi: ptr_uint = 0
    while fi < base_checkout.changed_files.len():
        let git_file = unsafe: read(git_changed_at(ref_of(base_checkout.changed_files), fi))
        if add_file_change(
            ref_of(report.file_changes),
            ref_of(current_snapshot),
            ref_of(base_snapshot),
            git_file,
            ref_of(current_snapshot.build_inputs),
            ref_of(base_snapshot.build_inputs),
        ):
            let added = unsafe: read(file_change_at(ref_of(report.file_changes), report.file_changes.len() - 1))
            if added.relevant:
                add_owned(ref_of(report.affected_files), git_file.path_rel.as_str())
                any_relevant_file = true
        fi += 1
    compare_symbols_into_changes(ref_of(base_facts), ref_of(current_facts), ref_of(report.changes))
    let input_changed = merge_resolved_input_changes(
        ref_of(report), ref_of(base_snapshot), ref_of(current_snapshot),
    )
    report.has_changes = report.changes.len() > 0 or any_relevant_file or input_changed
    evaluate_input_coverage_fallbacks(
        ref_of(report), ref_of(base_snapshot), ref_of(current_snapshot),
    )
    if not report.has_changes and report.fallback_reasons.len() > 0:
        report.complete = false
        report.fallback_required = true
        apply_full_fallback(ref_of(report), ref_of(current_snapshot), ref_of(current_facts))
    if report.has_changes:
        var current_qnames = vec.Vec[str].create()
        defer: scalar_qnames_release(ref_of(current_qnames))
        gather_change_qnames(ref_of(report.changes), true, ref_of(current_qnames))
        var current_seeds = seed_symbols_for_qnames(ref_of(current_facts), current_qnames.as_span())
        var current_reach = build_reach(ref_of(current_facts), current_seeds)
        defer:
            current_reach.release()
            current_seeds.release()
        append_reach_to_report(ref_of(report), ref_of(current_facts), ref_of(current_reach), true)
        if current_reach.depth_limited:
            add_reason(
                ref_of(report.fallback_reasons),
                "traversal-limit",
                "reverse traversal reached the fixed node/depth bound",
            )

        var base_qnames = vec.Vec[str].create()
        defer: scalar_qnames_release(ref_of(base_qnames))
        gather_change_qnames(ref_of(report.changes), false, ref_of(base_qnames))
        var base_seeds = seed_symbols_for_qnames(ref_of(base_facts), base_qnames.as_span())
        var base_reach = build_reach(ref_of(base_facts), base_seeds)
        defer:
            base_reach.release()
            base_seeds.release()
        append_base_reach_to_report(ref_of(report), ref_of(base_facts), ref_of(current_facts), ref_of(base_reach))
        if base_reach.depth_limited:
            add_reason(
                ref_of(report.fallback_reasons),
                "traversal-limit",
                "reverse traversal reached the fixed node/depth bound",
            )

        # Changed compile-fail fixtures are direct test-runner inputs.
        var fci: ptr_uint = 0
        while fci < report.file_changes.len():
            let file = unsafe: read(file_change_at(ref_of(report.file_changes), fci))
            if file_has_category(file, "test-fixture") and file.status != "deleted":
                add_owned(ref_of(report.runner_files), file.path_rel.as_str())
                add_owned(ref_of(report.affected_files), file.path_rel.as_str())
            fci += 1

        evaluate_revision_fallbacks(
            ref_of(report), ref_of(base_snapshot), ref_of(base_facts),
            ref_of(current_snapshot), ref_of(current_facts),
        )
        evaluate_abi(ref_of(report), ref_of(current_facts), ref_of(base_facts))
        if report.fallback_reasons.len() > 0:
            apply_full_fallback(ref_of(report), ref_of(current_snapshot), ref_of(current_facts))
        var all_full = vec.Vec[string.String].create()
        defer: release_owned_strings(ref_of(all_full))
        full_test_paths(ref_of(current_snapshot), ref_of(current_facts), ref_of(all_full))
        report.full_test_files = all_full.len()
        report.selected_test_files = report.runner_files.len()
    finalize_report_order(ref_of(report))
    return report


function write_range_numbers(
    output: ref[string.String],
    line: ptr_uint,
    column: ptr_uint,
    start_offset: ptr_uint,
    end_line: ptr_uint,
    end_column: ptr_uint,
    end_offset: ptr_uint,
) -> void:
    output.append("{\"start\":{\"line\":")
    inspect_json.value_uint(output, line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, start_offset)
    output.append("},\"end\":{\"line\":")
    inspect_json.value_uint(output, end_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, end_column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, end_offset)
    output.append("}}")


function write_report_edge_json(output: ref[string.String], edge: ReportEdge) -> void:
    output.push_byte(123)
    var first = true
    if edge.from.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "from", edge.from.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "from")
    if edge.to.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "to", edge.to.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "to")
    inspect_json.key_string(output, ref_of(first), "kind", edge.kind)
    inspect_json.key_string(output, ref_of(first), "certainty", edge.certainty)
    inspect_json.key_string(output, ref_of(first), "reason", edge.reason)
    inspect_json.key_string(output, ref_of(first), "path", edge.path.as_str())
    inspect_json.key(output, ref_of(first), "range")
    let width = if edge.end_offset >= edge.start_offset: edge.end_offset - edge.start_offset else: 0
    write_range_numbers(
        output, edge.line, edge.column, edge.start_offset,
        edge.line, edge.column + width, edge.end_offset,
    )
    output.push_byte(125)


function write_chain_array(output: ref[string.String], chain: vec.Vec[ReportEdge]) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < chain.len():
        if index > 0:
            output.push_byte(44)
        let edge = unsafe: read(report_edge_at(ref_of(chain), index))
        write_report_edge_json(output, edge)
        index += 1
    output.push_byte(93)


function write_report_symbol_json(
    output: ref[string.String],
    sym: ReportSymbol,
    include_chain: bool,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "qualified_name", sym.qualified_name.as_str())
    inspect_json.key_string(output, ref_of(first), "name", sym.name.as_str())
    inspect_json.key_string(output, ref_of(first), "kind", sym.kind.as_str())
    inspect_json.key_string(output, ref_of(first), "module", sym.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", sym.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_range_numbers(
        output, sym.line, sym.column, sym.start_offset,
        sym.end_line, sym.end_column, sym.end_offset,
    )
    inspect_json.key_string(output, ref_of(first), "signature", sym.signature.as_str())
    inspect_json.key_string(output, ref_of(first), "doc", sym.doc.as_str())
    inspect_json.key_string(
        output, ref_of(first), "visibility",
        if sym.is_public: "public" else: "private",
    )
    inspect_json.key_bool(output, ref_of(first), "external", sym.is_external)
    inspect_json.key_bool(output, ref_of(first), "is_test", sym.is_test)
    inspect_json.key_bool(output, ref_of(first), "has_body", sym.has_body)
    inspect_json.key_int(output, ref_of(first), "depth", int<-sym.depth)
    if include_chain:
        inspect_json.key(output, ref_of(first), "chain")
        write_chain_array(output, sym.chain)
    output.push_byte(125)


function write_test_record_json(output: ref[string.String], test_record: TestRecord) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "qualified_name", test_record.qualified_name.as_str())
    inspect_json.key_string(output, ref_of(first), "name", test_record.name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", test_record.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    let sym = test_record.symbol
    write_range_numbers(
        output, sym.line, sym.column, sym.start_offset,
        sym.end_line, sym.end_column, sym.end_offset,
    )
    inspect_json.key_string(output, ref_of(first), "runner", test_record.runner.as_str())
    inspect_json.key_string(output, ref_of(first), "reason", test_record.reason.as_str())
    inspect_json.key(output, ref_of(first), "chain")
    write_chain_array(output, sym.chain)
    output.push_byte(125)


function write_change_json(output: ref[string.String], change: ChangeRecord) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "qualified_name", change.qualified_name.as_str())
    inspect_json.key_string(output, ref_of(first), "name", change.name.as_str())
    inspect_json.key_string(output, ref_of(first), "kind", change.kind.as_str())
    inspect_json.key_string(output, ref_of(first), "module", change.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", change.path_rel.as_str())
    if change.previous_path.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "previous_path", change.previous_path.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "previous_path")
    var status_text = "removed"
    if change.has_current and change.has_base:
        status_text = "modified"
    else if change.has_current:
        status_text = "added"
    inspect_json.key_string(output, ref_of(first), "status", status_text)
    inspect_json.key_string(
        output, ref_of(first), "visibility",
        if change.is_public: "public" else: "private",
    )
    inspect_json.key_bool(output, ref_of(first), "is_test", change.is_test)
    inspect_json.key(output, ref_of(first), "categories")
    output.push_byte(91)
    var ci: ptr_uint = 0
    while ci < change.categories.len():
        if ci > 0:
            output.push_byte(44)
        let category = unsafe: read(owned_string_at(ref_of(change.categories), ci))
        inspect_json.value_string(output, category.as_str())
        ci += 1
    output.push_byte(93)
    output.push_byte(125)


function write_file_change_json(output: ref[string.String], file: FileChangeRecord) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "path", file.path_rel.as_str())
    inspect_json.key_string(output, ref_of(first), "status", file.status)
    inspect_json.key(output, ref_of(first), "categories")
    output.push_byte(91)
    var ci: ptr_uint = 0
    while ci < file.categories.len():
        if ci > 0:
            output.push_byte(44)
        let category = unsafe: read(owned_string_at(ref_of(file.categories), ci))
        inspect_json.value_string(output, category.as_str())
        ci += 1
    output.push_byte(93)
    output.push_byte(125)


function write_string_array(output: ref[string.String], items: vec.Vec[string.String]) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < items.len():
        if index > 0:
            output.push_byte(44)
        let item = unsafe: read(owned_string_at(ref_of(items), index))
        inspect_json.value_string(output, item.as_str())
        index += 1
    output.push_byte(93)


function collect_all_categories(report: ref[ImpactReport], output: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < report.changes.len():
        let change = unsafe: read(change_at(ref_of(report.changes), index))
        var ci: ptr_uint = 0
        while ci < change.categories.len():
            let category = unsafe: read(owned_string_at(ref_of(change.categories), ci))
            add_owned(ref_of(output), category.as_str())
            ci += 1
        index += 1
    index = 0
    while index < report.file_changes.len():
        let file = unsafe: read(file_change_at(ref_of(report.file_changes), index))
        var ci: ptr_uint = 0
        while ci < file.categories.len():
            let category = unsafe: read(owned_string_at(ref_of(file.categories), ci))
            add_owned(ref_of(output), category.as_str())
            ci += 1
        index += 1
    output.sort_by(compare_strings)


function write_reason_codes(output: ref[string.String], reasons: vec.Vec[string.String]) -> void:
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var index: ptr_uint = 0
    while index < reasons.len():
        let item = unsafe: read(owned_string_at(ref_of(reasons), index))
        let text = item.as_str()
        var colon = text.len
        var scan: ptr_uint = 0
        while scan < text.len:
            if text.byte_at(scan) == 58:
                colon = scan
                break
            scan += 1
        if emitted > 0:
            output.push_byte(44)
        inspect_json.value_string(output, text.slice(0, colon))
        emitted += 1
        index += 1
    output.push_byte(93)


public function render_impact_json(
    report: ref[ImpactReport],
    snapshot: ref[snapshot_mod.Snapshot],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(ref_of(output), IMPACT_SCHEMA, true, report.complete, snapshot)
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", report.mode)
    if report.mode == "revision":
        inspect_json.key(ref_of(output), ref_of(first), "base")
        output.push_byte(123)
        var base_first = true
        inspect_json.key_string(ref_of(output), ref_of(base_first), "revision", report.base_revision.as_str())
        inspect_json.key_string(ref_of(output), ref_of(base_first), "commit", report.base_commit.as_str())
        output.push_byte(125)
    else:
        match report.target:
            Option.some as target:
                inspect_json.key(ref_of(output), ref_of(first), "target")
                write_report_symbol_json(ref_of(output), target.value, false)
            Option.none:
                inspect_json.key_null(ref_of(output), ref_of(first), "target")
    inspect_json.key(ref_of(output), ref_of(first), "change")
    output.push_byte(123)
    var change_first = true
    inspect_json.key_bool(ref_of(output), ref_of(change_first), "hypothetical", report.mode == "symbol")
    inspect_json.key_bool(ref_of(output), ref_of(change_first), "changed", report.has_changes)
    var all_categories = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(all_categories))
    collect_all_categories(ref_of(report), ref_of(all_categories))
    inspect_json.key(ref_of(output), ref_of(change_first), "categories")
    write_string_array(ref_of(output), all_categories)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "changes")
    output.push_byte(91)
    var ci: ptr_uint = 0
    while ci < report.changes.len():
        if ci > 0:
            output.push_byte(44)
        write_change_json(ref_of(output), unsafe: read(change_at(ref_of(report.changes), ci)))
        ci += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "file_changes")
    output.push_byte(91)
    ci = 0
    while ci < report.file_changes.len():
        if ci > 0:
            output.push_byte(44)
        write_file_change_json(
            ref_of(output), unsafe: read(file_change_at(ref_of(report.file_changes), ci)),
        )
        ci += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "affected")
    output.push_byte(123)
    var affected_first = true
    inspect_json.key(ref_of(output), ref_of(affected_first), "files")
    write_string_array(ref_of(output), report.affected_files)
    inspect_json.key(ref_of(output), ref_of(affected_first), "symbols")
    output.push_byte(91)
    var si: ptr_uint = 0
    while si < report.affected_symbols.len():
        if si > 0:
            output.push_byte(44)
        write_report_symbol_json(
            ref_of(output), unsafe: read(report_symbol_at(ref_of(report.affected_symbols), si)), true,
        )
        si += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(affected_first), "tests")
    output.push_byte(91)
    var ti: ptr_uint = 0
    while ti < report.tests.len():
        if ti > 0:
            output.push_byte(44)
        write_test_record_json(ref_of(output), unsafe: read(test_record_at(ref_of(report.tests), ti)))
        ti += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(affected_first), "abi")
    output.push_byte(123)
    var abi_first = true
    inspect_json.key_string(ref_of(output), ref_of(abi_first), "impact", report.abi_impact)
    inspect_json.key(ref_of(output), ref_of(abi_first), "reasons")
    write_string_array(ref_of(output), report.abi_reasons)
    inspect_json.key(ref_of(output), ref_of(abi_first), "layout_changes")
    write_string_array(ref_of(output), report.layout_changes)
    output.push_byte(125)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "test_plan")
    output.push_byte(123)
    var plan_first = true
    inspect_json.key_string(
        ref_of(output), ref_of(plan_first), "discovery",
        "all active .mt files under the package root (ignoring generated/cache directories and nested packages) are parsed for @[test] functions; # expect-error: fixtures are run as compile-fail tests",
    )
    inspect_json.key(ref_of(output), ref_of(plan_first), "runners")
    output.push_byte(91)
    var ri: ptr_uint = 0
    while ri < report.runner_files.len():
        if ri > 0:
            output.push_byte(44)
        let path = unsafe: read(owned_string_at(ref_of(report.runner_files), ri))
        output.push_byte(123)
        var runner_first = true
        inspect_json.key_string(ref_of(output), ref_of(runner_first), "path", path.as_str())
        var runner_cmd = string.String.create()
        defer: runner_cmd.release()
        runner_cmd.append("mtc test ")
        runner_cmd.append(path.as_str())
        inspect_json.key_string(ref_of(output), ref_of(runner_first), "runner", runner_cmd.as_str())
        inspect_json.key(ref_of(output), ref_of(runner_first), "tests")
        output.push_byte(91)
        var test_emitted: ptr_uint = 0
        var ti2: ptr_uint = 0
        while ti2 < report.tests.len():
            let test_rec = unsafe: read(test_record_at(ref_of(report.tests), ti2))
            if test_rec.path_rel.as_str().equal(path.as_str()):
                if test_emitted > 0:
                    output.push_byte(44)
                inspect_json.value_string(ref_of(output), test_rec.qualified_name.as_str())
                test_emitted += 1
            ti2 += 1
        output.push_byte(93)
        output.push_byte(125)
        ri += 1
    output.push_byte(93)
    inspect_json.key_int(ref_of(output), ref_of(plan_first), "selected_test_files", int<-report.selected_test_files)
    inspect_json.key_int(ref_of(output), ref_of(plan_first), "full_test_files", int<-report.full_test_files)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "selection")
    output.push_byte(123)
    var sel_first = true
    inspect_json.key_string(
        ref_of(output), ref_of(sel_first), "mode",
        if report.fallback_required: "full" else: "selective",
    )
    inspect_json.key_bool(ref_of(output), ref_of(sel_first), "fallback_required", report.fallback_required)
    inspect_json.key(ref_of(output), ref_of(sel_first), "reason_codes")
    write_reason_codes(ref_of(output), report.fallback_reasons)
    inspect_json.key(ref_of(output), ref_of(sel_first), "reasons")
    write_string_array(ref_of(output), report.fallback_reasons)
    output.push_byte(125)
    inspect_json.key_string(ref_of(output), ref_of(first), "scope_note", report.scope_note.as_str())
    output_mod.close_document_empty(ref_of(output))
    return output


public function render_impact_human(report: ref[ImpactReport]) -> string.String:
    var doc_out = string.String.create()
    doc_out.append("impact ")
    doc_out.append(report.mode)
    if report.mode == "revision":
        doc_out.append(" since ")
        doc_out.append(report.base_revision.as_str())
        doc_out.push_byte(32)
        doc_out.append(report.base_commit.as_str())
    doc_out.push_byte(10)
    doc_out.append("  changed symbols: ")
    fmt.append_ptr_uint(ref_of(doc_out), report.changes.len())
    doc_out.append("  files: ")
    fmt.append_ptr_uint(ref_of(doc_out), report.affected_files.len())
    doc_out.append("  affected symbols: ")
    fmt.append_ptr_uint(ref_of(doc_out), report.affected_symbols.len())
    doc_out.append("  tests: ")
    fmt.append_ptr_uint(ref_of(doc_out), report.tests.len())
    doc_out.append("\n  selection: ")
    doc_out.append(if report.fallback_required: "full fallback" else: "selective")
    doc_out.append("  abi: ")
    doc_out.append(report.abi_impact)
    doc_out.push_byte(10)
    var ci: ptr_uint = 0
    while ci < report.changes.len():
        let change = unsafe: read(change_at(ref_of(report.changes), ci))
        doc_out.append("  change ")
        doc_out.append(change.qualified_name.as_str())
        doc_out.append(": ")
        var cati: ptr_uint = 0
        while cati < change.categories.len():
            if cati > 0:
                doc_out.append(", ")
            doc_out.append(unsafe: read(owned_string_at(ref_of(change.categories), cati)).as_str())
            cati += 1
        doc_out.push_byte(10)
        ci += 1
    if report.affected_files.len() > 0:
        doc_out.append("  affected files:\n")
        var fi: ptr_uint = 0
        while fi < report.affected_files.len():
            doc_out.append("    ")
            doc_out.append(unsafe: read(owned_string_at(ref_of(report.affected_files), fi)).as_str())
            doc_out.push_byte(10)
            fi += 1
    if report.tests.len() > 0:
        doc_out.append("  tests:\n")
        var ti: ptr_uint = 0
        while ti < report.tests.len():
            let test_rec = unsafe: read(test_record_at(ref_of(report.tests), ti))
            doc_out.append("    ")
            doc_out.append(test_rec.qualified_name.as_str())
            doc_out.append("  ")
            doc_out.append(test_rec.runner.as_str())
            doc_out.push_byte(10)
            ti += 1
    if report.fallback_reasons.len() > 0:
        doc_out.append("  fallback reasons:\n")
        var ri: ptr_uint = 0
        while ri < report.fallback_reasons.len():
            doc_out.append("    ")
            doc_out.append(unsafe: read(owned_string_at(ref_of(report.fallback_reasons), ri)).as_str())
            doc_out.push_byte(10)
            ri += 1
    return doc_out
