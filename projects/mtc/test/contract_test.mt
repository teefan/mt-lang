## In-language tests for M7 behavioral contracts (`@[no_heap]`).
## Run with: mtc test projects/mtc -I .

import std.fs as fs
import std.map as map_mod
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.ir as ir
import mtc.inspect as inspect_mod
import mtc.loader.interface_store as interface_store
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.lowering.contracts as contracts_mod
import mtc.lowering.driver as driver_mod
import mtc.lowering.lowering as lowering_mod
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.query.explain as explain_mod
import mtc.query.facts as facts_mod
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod
import mtc.semantic.analyzer as analyzer


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function cleanup_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_text(path.as_str(), content).expect("write fixture")


function repo_root() -> string.String:
    match fs.current_directory():
        Result.success as cwd:
            match fs.find_ancestor_containing(cwd.value.as_str(), "std"):
                Option.some as found:
                    cwd.value.release()
                    return found.value
                Option.none:
                    cwd.value.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
    return string.String.from_str(".")


function parse_diag_count(source: str) -> ptr_uint:
    var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: parse_diags.release()
    let _ = parser.parse_source(source, ref_of(parse_diags))
    return parse_diags.len()


function semantic_diag_count(source: str, code: str, needle: str) -> ptr_uint:
    var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: parse_diags.release()
    let file = parser.parse_source(source, ref_of(parse_diags))
    if parse_diags.len() > 0:
        return 0
    var analysis = analyzer.check_source_file(file)
    defer: analysis.diagnostics.release()
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < analysis.diagnostics.len():
        let item_ptr = analysis.diagnostics.get(index) else:
            break
        let item = unsafe: read(item_ptr)
        index += 1
        if item.code == code and item.message.contains_substring(needle):
            count += 1
    return count


function outcome_diag_count(outcome: lowering_mod.LoweringOutcome) -> ptr_uint:
    return lowering_mod.outcome_diagnostic_count(outcome)


function outcome_has_diag(
    outcome: lowering_mod.LoweringOutcome, code: str, needle: str,
) -> bool:
    let count = lowering_mod.outcome_diagnostic_count(outcome)
    var index: ptr_uint = 0
    while index < count:
        if (
            lowering_mod.outcome_diagnostic_code(outcome, index) == code
            and lowering_mod.outcome_diagnostic_message(outcome, index).contains_substring(needle)
        ):
            return true
        index += 1
    return false


function outcome_diags_have_locations(outcome: lowering_mod.LoweringOutcome, root: str) -> bool:
    let count = lowering_mod.outcome_diagnostic_count(outcome)
    var index: ptr_uint = 0
    while index < count:
        if lowering_mod.outcome_diagnostic_line(outcome, index) == 0:
            return false
        if lowering_mod.outcome_diagnostic_path(outcome, index).len == 0:
            return false
        if lowering_mod.outcome_diagnostic_message(outcome, index).contains_substring(root):
            return false
        index += 1
    return true


function find_proof_verdict(
    proof: contracts_mod.ProgramProof, qualified: str,
) -> Option[contracts_mod.ContractVerdict]:
    var index: ptr_uint = 0
    while index < proof.verdicts.len():
        let verdict_ptr = proof.verdicts.get(index) else:
            break
        let verdict = unsafe: read(verdict_ptr)
        index += 1
        if verdict.qualified_name == qualified:
            return Option[contracts_mod.ContractVerdict].some(value = verdict)
    return Option[contracts_mod.ContractVerdict].none


function fact_proof_verdict(
    proof_opt: Option[contracts_mod.ProgramProof], qualified: str,
) -> Option[contracts_mod.ContractVerdict]:
    match proof_opt:
        Option.some as proof:
            return find_proof_verdict(proof.value, qualified)
        Option.none:
            return Option[contracts_mod.ContractVerdict].none


function verdict_has_unknown_reason(verdict: contracts_mod.ContractVerdict, needle: str) -> bool:
    var index: ptr_uint = 0
    while index < verdict.unknown_reasons.len():
        let reason_ptr = verdict.unknown_reasons.get(index) else:
            break
        index += 1
        if unsafe: read(reason_ptr).contains_substring(needle):
            return true
    return false


function remove_interface_file(module_name: str, module_path: str) -> void:
    var path = interface_store.interface_path(module_name, module_path)
    defer: path.release()
    match fs.remove(path.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()


@[test]
function test_contract_attribute_validation() -> void:
    expect_eq(
        int<-semantic_diag_count(
            "attribute[callable] no_heap(level: int)\n", "contract/reserved-name", "reserved",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap(1)]\nfunction f() -> int:\n    return 0\n",
            "contract/arguments", "takes no arguments",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\n@[no_heap]\nfunction f() -> int:\n    return 0\n",
            "contract/duplicate", "more than once",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nstruct S:\n    x: int\n", "contract/target", "struct",
        ), 1,
    )
    expect(
        parse_diag_count("interface I:\n    @[no_heap]\n    function f() -> int\n") > 0,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nexternal function ext() -> int\n",
            "contract/target", "external function",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nfunction f[T](x: T) -> T:\n    return x\n",
            "contract/unsupported-generic", "generic",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "external function raw_ext(x: int) -> int\n"
            "@[no_heap]\n"
            "foreign function projected(x: int) -> int = raw_ext\n",
            "contract/target", "external function",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "struct Box:\n"
            "    x: int\n"
            "\n"
            "extending Box:\n"
            "    @[no_heap]\n"
            "    public function m[T](value: T) -> T:\n"
            "        return value\n",
            "contract/unsupported-generic", "generic",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "struct Box[T]:\n"
            "    value: T\n"
            "\n"
            "extending Box[T]:\n"
            "    @[no_heap]\n"
            "    public function get() -> int:\n"
            "        return 1\n",
            "contract/unsupported-generic", "generic",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "struct S:\n"
            "    @[no_heap]\n"
            "    x: int\n",
            "contract/target", "field",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nconst X: int = 1\n", "contract/target", "const",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nenum E:\n    a\n", "contract/target", "enum",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nunion U:\n    x: int\n", "contract/target", "union",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nvariant V:\n    A(x: int)\n", "contract/target", "variant",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_heap]\nevent E[4]\n", "contract/target", "event",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "enum Platform:\n"
            "    linux\n"
            "const THERE: Platform = Platform.linux\n"
            "when THERE:\n"
            "    Platform.linux:\n"
            "        @[no_heap]\n"
            "        struct Bad:\n"
            "            x: int\n",
            "contract/target", "struct",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[packed]\nfunction f() -> int:\n    return 0\n",
            "sema/error", "attribute @[packed] is not valid on function declarations",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[pure]\nfunction f() -> int:\n    return 0\n",
            "contract/target", "not implemented or approved",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[no_escape]\nfunction f() -> int:\n    return 0\n",
            "contract/target", "not implemented or approved",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "@[bogus]\nfunction f() -> int:\n    return 0\n",
            "sema/error", "unknown attribute 'bogus'",
        ), 1,
    )
    expect_eq(
        int<-semantic_diag_count(
            "attribute[callable] traced(tag: str)\n@[traced(tag = \"ok\")]\nfunction f() -> int:\n    return 0\n",
            "sema/error", "",
        ), 0,
    )


@[test]
function test_no_heap_clean_methods_and_generic_instances() -> void:
    var root = make_temp("mtc-contract-clean-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "public struct Point:\n"
        "    x: int\n"
        "    y: int\n"
        "\n"
        "extending Point:\n"
        "    @[no_heap]\n"
        "    public function sum() -> int:\n"
        "        return this.x + this.y\n"
        "\n"
        "extending str:\n"
        "    @[no_heap]\n"
        "    public function len_clean() -> ptr_uint:\n"
        "        return this.len\n"
        "\n"
        "function id_value[T](value: T) -> T:\n"
        "    return value\n"
        "\n"
        "@[no_heap]\n"
        "public function uses_generic(value: int) -> int:\n"
        "    return id_value[int](value)\n"
        "\n"
        "@[no_heap]\n"
        "public function rec_clean(n: int) -> int:\n"
        "    if n <= 0:\n"
        "        return 0\n"
        "    return rec_clean(n - 1) + 1\n"
        "\n"
        "@[no_heap]\n"
        "public function ping(n: int) -> int:\n"
        "    if n <= 0:\n"
        "        return 0\n"
        "    return pong(n - 1)\n"
        "\n"
        "@[no_heap]\n"
        "public function pong(n: int) -> int:\n"
        "    if n <= 0:\n"
        "        return 0\n"
        "    return ping(n - 1)\n"
        "\n"
        "@[no_heap]\n"
        "public function add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "\n"
        "const HAS_CONTRACT: bool = has_attribute(add, no_heap)\n"
        "static_assert(HAS_CONTRACT, \"@[no_heap] must be visible to reflection\")\n"
        "\n"
        "public function contract_attribute_count() -> int:\n"
        "    var count: int = 0\n"
        "    inline for attr in attributes_of (add, no_heap):\n"
        "        count += 1\n"
        "    return count\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(not outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 0)
    expect(lowering_mod.outcome_contract_proof(outcome).is_some())


@[test]
function test_no_heap_definite_allocation_classes_and_recursion() -> void:
    var root = make_temp("mtc-contract-alloc-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "import std.mem.heap as heap\n"
        "\n"
        "public function helper_alloc() -> int:\n"
        "    let p = heap.must_alloc[int](1)\n"
        "    defer: heap.release(p)\n"
        "    read(p) = 1\n"
        "    return read(p)\n"
        "\n"
        "@[no_heap]\n"
        "public function calls_alloc() -> int:\n"
        "    return helper_alloc()\n"
        "\n"
        "@[no_heap]\n"
        "public function bad_format(x: int) -> ptr_uint:\n"
        "    let s = f\"value #{x}\"\n"
        "    return s.len\n"
        "\n"
        "function sink(s: str) -> ptr_uint:\n"
        "    return s.len\n"
        "\n"
        "@[no_heap]\n"
        "public function inline_fmt(x: int) -> ptr_uint:\n"
        "    return sink(f\"v=#{x}\")\n"
        "\n"
        "@[no_heap]\n"
        "public function bad_scratch(a: str, b: str) -> ptr_uint:\n"
        "    let s = a + b\n"
        "    return s.len\n"
        "\n"
        "public function rec_alloc(n: int) -> int:\n"
        "    if n <= 0:\n"
        "        return 0\n"
        "    let p = heap.must_alloc[int](1)\n"
        "    defer: heap.release(p)\n"
        "    return rec_alloc(n - 1)\n"
        "\n"
        "@[no_heap]\n"
        "public function rec_heap(n: int) -> int:\n"
        "    return rec_alloc(n)\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 5)
    expect(outcome_has_diag(outcome, "contract/no-heap", "main.calls_alloc"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "heap allocation via mt_heap_alloc"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "main.bad_format"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "heap allocation via mt_format_str_make"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "main.inline_fmt"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "compiler-temp allocation"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "scratch allocation via mt_str_concat"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "main.rec_heap"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "main.rec_heap -> main.rec_alloc"))


@[test]
function test_no_heap_fail_closed_effects() -> void:
    var root = make_temp("mtc-contract-closed-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "interface Greeter:\n"
        "    function speak() -> int\n"
        "\n"
        "struct Op:\n"
        "    apply: fn(x: int) -> int\n"
        "\n"
        "function twice(x: int) -> int:\n"
        "    return x * 2\n"
        "\n"
        "external function raw_ext(x: int) -> int\n"
        "\n"
        "foreign function projected_ext(x: int) -> int = raw_ext\n"
        "\n"
        "@[no_heap]\n"
        "public function raw_call(x: int) -> int:\n"
        "    return raw_ext(x)\n"
        "\n"
        "@[no_heap]\n"
        "public function projected_call(x: int) -> int:\n"
        "    return projected_ext(x)\n"
        "\n"
        "@[no_heap]\n"
        "public function proc_call(cb: proc(x: int) -> int, x: int) -> int:\n"
        "    return cb(x)\n"
        "\n"
        "@[no_heap]\n"
        "public function callable_field() -> int:\n"
        "    let op = Op(apply = twice)\n"
        "    return op.apply(3)\n"
        "\n"
        "@[no_heap]\n"
        "public function dyn_call(g: dyn[Greeter]) -> int:\n"
        "    return g.speak()\n"
        "\n"
        "@[no_heap]\n"
        "public function loop_update(cb: proc(x: int) -> int, n: int) -> int:\n"
        "    var total = n\n"
        "    var i = 0\n"
        "    while i < 4:\n"
        "        total += cb(total)\n"
        "        i += 1\n"
        "    return total\n"
        "\n"
        "@[no_heap]\n"
        "public function proc_capture(x: int) -> int:\n"
        "    let cb = proc(y: int) -> int: y + x\n"
        "    return cb(1)\n"
        "\n"
        "@[no_heap]\n"
        "public async function async_bad(x: int) -> int:\n"
        "    return x + 1\n"
        "\n"
        "function detach_target() -> int:\n"
        "    return raw_ext(1)\n"
        "\n"
        "@[no_heap]\n"
        "public function start_detach() -> int:\n"
        "    let h = detach detach_target()\n"
        "    gather h\n"
        "    return 0\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect(outcome_diags_have_locations(outcome, root.as_str()))
    expect_eq(int<-outcome_diag_count(outcome), 9)
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "raw_call"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "projected_call"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "proc_call"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "callable_field"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "dyn_call"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "loop_update"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "proc_capture"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_async_alloc"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "async_bad"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_detach_run"))
    match lowering_mod.outcome_contract_proof(outcome):
        Option.some as proof:
            match find_proof_verdict(proof.value, "main.start_detach"):
                Option.some as verdict:
                    expect(verdict.value.primary_line > 0)
                    expect(verdict_has_unknown_reason(verdict.value, "raw_ext"))
                Option.none:
                    expect(false, "start_detach verdict")
        Option.none:
            expect(false, "contract proof")


@[test]
function test_no_heap_external_c_policy_shared_with_explain() -> void:
    var root = make_temp("mtc-contract-external-policy-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "external function GuiSetStyle(a: int, b: int, c: int) -> void\n"
        "external function GuiLoadStyle() -> int\n"
        "external function cJSON_Parse() -> int\n"
        "external function time() -> int\n"
        "external function strftime() -> int\n"
        "external function localtime() -> int\n"
        "\n"
        "foreign function style_call(a: int, b: int, c: int) -> void = GuiSetStyle(a, b, c)\n"
        "\n"
        "@[no_heap]\n"
        "public function external_safe(a: int) -> int:\n"
        "    style_call(1, 2, a)\n"
        "    return time() + strftime() + a\n"
        "\n"
        "@[no_heap]\n"
        "public function localtime_bad(a: int) -> int:\n"
        "    return localtime() + a\n"
        "\n"
        "@[no_heap]\n"
        "public function gui_load_bad() -> int:\n"
        "    return GuiLoadStyle()\n"
        "\n"
        "@[no_heap]\n"
        "public function cjson_bad() -> int:\n"
        "    return cJSON_Parse()\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 3)
    expect(outcome_has_diag(outcome, "contract/no-heap", "localtime_bad"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "localtime"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "gui_load_bad"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "GuiLoadStyle"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "cjson_bad"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "cJSON_Parse"))
    match lowering_mod.outcome_contract_proof(outcome):
        Option.some as proof:
            match find_proof_verdict(proof.value, "main.external_safe"):
                Option.some as verdict:
                    expect_eq(verdict.value.status, "proven")
                Option.none:
                    expect(false, "external_safe verdict")
        Option.none:
            expect(false, "contract proof")


@[test]
function test_no_heap_unclassified_runtime_and_atomic_helper() -> void:
    var root = make_temp("mtc-contract-runtime-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "import std.sync as sync\n"
        "\n"
        "external function mt_unclassified_probe() -> int\n"
        "\n"
        "@[no_heap]\n"
        "public function calls_unknown_mt() -> int:\n"
        "    return mt_unclassified_probe()\n"
        "\n"
        "@[no_heap]\n"
        "public function make_atomic() -> uint:\n"
        "    var a = sync.create_atomic_uint(1)\n"
        "    let v = a.load()\n"
        "    a.release()\n"
        "    return v\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 2)
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "unclassified runtime helper"))
    expect(outcome_has_diag(outcome, "contract/unknown-effect", "mt_unclassified_probe"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "make_atomic"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "heap allocation via mt_atomic_uint_create"))


@[test]
function test_no_heap_contract_inside_module_when() -> void:
    var root = make_temp("mtc-contract-when-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "external function malloc(size: ptr_uint) -> ptr[void]?\n"
        "\n"
        "enum Platform:\n"
        "    linux\n"
        "    windows\n"
        "\n"
        "const THERE: Platform = Platform.linux\n"
        "\n"
        "when THERE:\n"
        "    Platform.linux:\n"
        "        @[no_heap]\n"
        "        public function when_bad() -> int:\n"
        "            let p = malloc(8)\n"
        "            return 0\n"
        "    Platform.windows:\n"
        "        @[no_heap]\n"
        "        public function when_inactive() -> int:\n"
        "            let p = malloc(8)\n"
        "            return 0\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 1)
    expect(outcome_diags_have_locations(outcome, root.as_str()))
    expect(outcome_has_diag(outcome, "contract/no-heap", "when_bad"))
    expect(not outcome_has_diag(outcome, "contract/no-heap", "when_inactive"))


@[test]
function test_no_heap_runtime_support_audit() -> void:
    var root = make_temp("mtc-contract-support-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "external function mt_fs_write_text() -> int\n"
        "external function mt_process_read_fd() -> int\n"
        "external function mt_terminal_get_size() -> int\n"
        "external function mt_durable_write_all() -> int\n"
        "external function mt_tls_client_handshake() -> int\n"
        "external function mt_sha256() -> int\n"
        "external function mt_clay_create() -> int\n"
        "external function mt_fs_path_kind() -> int\n"
        "external function mt_process_cpu_count() -> int\n"
        "external function mt_terminal_stdin_is_tty() -> int\n"
        "external function mt_sha256_update() -> int\n"
        "external function mt_sha256_final() -> int\n"
        "external function mt_thread_error_text() -> int\n"
        "\n"
        "@[no_heap]\n"
        "public function fs_bad() -> int:\n"
        "    return mt_fs_write_text()\n"
        "\n"
        "@[no_heap]\n"
        "public function process_bad() -> int:\n"
        "    return mt_process_read_fd()\n"
        "\n"
        "@[no_heap]\n"
        "public function terminal_bad() -> int:\n"
        "    return mt_terminal_get_size()\n"
        "\n"
        "@[no_heap]\n"
        "public function durable_bad() -> int:\n"
        "    return mt_durable_write_all()\n"
        "\n"
        "@[no_heap]\n"
        "public function tls_bad() -> int:\n"
        "    return mt_tls_client_handshake()\n"
        "\n"
        "@[no_heap]\n"
        "public function crypto_bad() -> int:\n"
        "    return mt_sha256()\n"
        "\n"
        "@[no_heap]\n"
        "public function clay_bad() -> int:\n"
        "    return mt_clay_create()\n"
        "\n"
        "@[no_heap]\n"
        "public function safe_all() -> int:\n"
        "    return mt_fs_path_kind() + mt_process_cpu_count() + mt_terminal_stdin_is_tty() + mt_sha256_update() + mt_sha256_final() + mt_thread_error_text()\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let outcome = driver_mod.lower_checked_for_platform(program, resolver.Platform.linux)
    expect(outcome.failed)
    expect_eq(int<-outcome_diag_count(outcome), 7)
    expect(outcome_diags_have_locations(outcome, root.as_str()))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_fs_write_text"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_process_read_fd"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_terminal_get_size"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_durable_write_all"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_tls_client_handshake"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_sha256"))
    expect(outcome_has_diag(outcome, "contract/no-heap", "mt_clay_create"))
    match lowering_mod.outcome_contract_proof(outcome):
        Option.some as proof:
            match find_proof_verdict(proof.value, "main.safe_all"):
                Option.some as verdict:
                    expect_eq(verdict.value.status, "proven")
                Option.none:
                    expect(false, "safe_all verdict")
        Option.none:
            expect(false, "contract proof")


@[test]
function test_no_heap_missing_lowered_instance_coverage() -> void:
    var root = make_temp("mtc-contract-missing-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "main.mt",
        "@[no_heap]\npublic function clean() -> int:\n    return 1\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let empty_ir = ir.empty_program("main", "")
    var interface_only = map_mod.Map[str, bool].create()
    defer: interface_only.release()
    let proof = contracts_mod.prove_program(program, empty_ir, ref_of(interface_only))
    expect_eq(int<-proof.verdicts.len(), 1)
    let verdict_ptr = proof.verdicts.get(0) else:
        expect(false, "missing verdict")
        return
    let verdict = unsafe: read(verdict_ptr)
    expect_eq(verdict.status, "unknown")
    expect_eq(verdict.primary_code, "contract/coverage")
    expect(verdict.primary_message.contains_substring("no lowered instance"))
    expect_eq(int<-proof.diagnostics.len(), 1)
    let diag_ptr = proof.diagnostics.get(0) else:
        expect(false, "missing diagnostic")
        return
    let diag = unsafe: read(diag_ptr)
    expect(diag.line > 0)
    expect_eq(diag.code, "contract/coverage")


@[test]
function test_no_heap_interface_cache_provenance_refusal() -> void:
    var root = make_temp("mtc-contract-iface-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "contract_iface_lib.mt",
        "@[no_heap]\npublic function clean() -> int:\n    return 1\n",
    )
    write_in(
        root.as_str(), "contract_iface_main.mt",
        "import contract_iface_lib\n"
        "@[no_heap]\n"
        "public function uses_lib() -> int:\n"
        "    return contract_iface_lib.clean()\n",
    )
    var lib_path = path_ops.join(root.as_str(), "contract_iface_lib.mt")
    defer: lib_path.release()
    var main_path = path_ops.join(root.as_str(), "contract_iface_main.mt")
    defer: main_path.release()
    defer: remove_interface_file("contract_iface_lib", lib_path.as_str())
    defer: remove_interface_file("contract_iface_main", main_path.as_str())
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(root.as_str())
    roots.push(repo.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_error_count(), 0)
    let full = driver_mod.lower_checked_with_interfaces(program, resolver.Platform.linux)
    expect(not full.failed)
    let persisted = driver_mod.lower_checked_with_interfaces_persist(program, resolver.Platform.linux)
    expect(not persisted.failed)
    var cache = loader.create_module_cache()
    defer: loader.release_module_cache(ref_of(cache))
    var cached = loader.check_program_with_interface_cache(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux, ptr_of(cache),
    )
    defer: cached.release()
    expect(cached.module_is_interface_only("contract_iface_lib"))
    let cached_outcome = driver_mod.lower_checked_for_platform(cached, resolver.Platform.linux)
    expect(cached_outcome.failed)
    expect(outcome_has_diag(cached_outcome, "contract/coverage", "unverified interface-only"))
    match lowering_mod.outcome_contract_proof(cached_outcome):
        Option.some as proof:
            match find_proof_verdict(proof.value, "contract_iface_lib.clean"):
                Option.some as verdict:
                    expect_eq(verdict.value.status, "unknown")
                    expect_eq(verdict.value.primary_code, "contract/coverage")
                    expect(
                        verdict.value.primary_message.contains_substring(
                            "interface-only declaration module"
                        ),
                    )
                Option.none:
                    expect(false, "cached target verdict")
        Option.none:
            expect(false, "cached contract proof")
    var skip = vec.Vec[string.String].create()
    defer: skip.release()
    skip.push(string.String.from_str("contract_iface_lib"))
    let skipped = driver_mod.lower_checked_with_interfaces_persist_skip(
        program, skip.as_span(), resolver.Platform.linux,
    )
    expect(skipped.failed)
    expect(outcome_has_diag(skipped, "contract/coverage", "unverified interface-only"))


@[test]
function test_explain_contracts_and_report_bounds() -> void:
    var root = make_temp("mtc-contract-explain-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"contract_explain\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/main.mt",
        "import std.sync as sync\n"
        "\n"
        "external function malloc(size: ptr_uint) -> ptr[void]?\n"
        "external function raw_ext(x: int) -> int\n"
        "\n"
        "function h0() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h1() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h2() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h3() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h4() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h5() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h6() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h7() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "function h8() -> ptr[void]?:\n"
        "    return malloc(1)\n"
        "\n"
        "@[no_heap]\n"
        "public function many() -> ptr[void]?:\n"
        "    let p0 = h0()\n"
        "    let p1 = h1()\n"
        "    let p2 = h2()\n"
        "    let p3 = h3()\n"
        "    let p4 = h4()\n"
        "    let p5 = h5()\n"
        "    let p6 = h6()\n"
        "    let p7 = h7()\n"
        "    let p8 = h8()\n"
        "    return p8\n"
        "\n"
        "@[no_heap]\n"
        "public function many_unknown() -> int:\n"
        "    let a0 = raw_ext(1)\n"
        "    let a1 = raw_ext(1)\n"
        "    let a2 = raw_ext(1)\n"
        "    let a3 = raw_ext(1)\n"
        "    let a4 = raw_ext(1)\n"
        "    let a5 = raw_ext(1)\n"
        "    let a6 = raw_ext(1)\n"
        "    let a7 = raw_ext(1)\n"
        "    let a8 = raw_ext(1)\n"
        "    return a8\n"
        "\n"
        "@[no_heap]\n"
        "public function clean() -> int:\n"
        "    return 1\n"
        "\n"
        "@[no_heap]\n"
        "public async function async_bad(x: int) -> int:\n"
        "    return x + 1\n"
        "\n"
        "public struct Point:\n"
        "    x: int\n"
        "\n"
        "extending Point:\n"
        "    @[no_heap]\n"
        "    public function get() -> int:\n"
        "        return this.x\n"
        "\n"
        "@[no_heap]\n"
        "public function make_atomic() -> uint:\n"
        "    var a = sync.create_atomic_uint(1)\n"
        "    let v = a.load()\n"
        "    a.release()\n"
        "    return v\n",
    )
    var repo = repo_root()
    defer: repo.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(repo.as_str())
    var target_result = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), roots.as_span(),
        resolver.Platform.linux, true, false, false,
    ) else as failure:
        defer: failure.release()
        expect(false, failure.as_str())
        return
    var target = target_result
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    expect(not snapshot.has_errors(), "fixture must check cleanly")
    defer: snapshot.release()
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let outcome = driver_mod.lower_checked_for_platform(
        snapshot.program, snapshot.platform,
    )
    expect(outcome.failed)
    let many_idx = facts.find_qname("main.many") else:
        expect(false, "many symbol")
        return
    let unknown_idx = facts.find_qname("main.many_unknown") else:
        expect(false, "many_unknown symbol")
        return
    let clean_idx = facts.find_qname("main.clean") else:
        expect(false, "clean symbol")
        return
    let async_idx = facts.find_qname("main.async_bad") else:
        expect(false, "async_bad symbol")
        return
    let method_idx = facts.find_qname("main.Point.get") else:
        expect(false, "method symbol")
        return
    let atomic_idx = facts.find_qname("main.make_atomic") else:
        expect(false, "make_atomic symbol")
        return
    let proof_opt = lowering_mod.outcome_contract_proof(outcome)
    let ir_opt = Option[ir.Program].some(value = outcome.program)
    var many_render = explain_mod.render_explain_with_proof(
        "contracts", "many", many_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, proof_opt, true,
    )
    expect(many_render.ok)
    expect(not many_render.complete)
    expect(many_render.text.as_str().contains_substring("\"status\":\"violated\""))
    expect(many_render.text.as_str().contains_substring("\"evidence_truncated\":true"))
    expect(many_render.text.as_str().contains_substring("\"total_allocations\":9"))
    expect(many_render.text.as_str().contains_substring("\"code\":\"explain/contract-limit\""))
    expect(many_render.text.as_str().contains_substring("main.many -> main.h0 -> malloc"))
    expect(not many_render.text.as_str().contains_substring("main.many -> main.h8 -> malloc"))
    many_render.release()
    var unknown_render = explain_mod.render_explain_with_proof(
        "contracts", "many_unknown", unknown_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, proof_opt, true,
    )
    expect(unknown_render.ok)
    expect(not unknown_render.complete)
    expect(unknown_render.text.as_str().contains_substring("\"status\":\"unknown\""))
    expect(unknown_render.text.as_str().contains_substring("\"evidence_truncated\":true"))
    expect(unknown_render.text.as_str().contains_substring("\"total_unknowns\":9"))
    expect(unknown_render.text.as_str().contains_substring("\"code\":\"explain/contract-limit\""))
    unknown_render.release()
    var clean_render = explain_mod.render_explain_with_proof(
        "contracts", "clean", clean_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, proof_opt, true,
    )
    expect(clean_render.ok and clean_render.complete)
    expect(clean_render.text.as_str().contains_substring("\"status\":\"proven\""))
    clean_render.release()
    var async_render = explain_mod.render_explain_with_proof(
        "contracts", "async_bad", async_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, proof_opt, true,
    )
    expect(async_render.ok)
    expect(async_render.text.as_str().contains_substring("\"status\":\"violated\""))
    expect(async_render.text.as_str().contains_substring("\"operation\":\"mt_async_alloc\""))
    match fact_proof_verdict(proof_opt, "main.async_bad"):
        Option.some as verdict:
            expect(verdict.value.primary_line > 0)
            expect(verdict.value.witnesses.len() > 0)
            let witness_ptr = verdict.value.witnesses.get(0) else:
                expect(false, "async witness")
                async_render.release()
                return
            expect(unsafe: read(witness_ptr).line > 0)
        Option.none:
            expect(false, "async verdict")
    async_render.release()
    var method_render = explain_mod.render_explain_with_proof(
        "contracts", "main.Point.get", method_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, proof_opt, true,
    )
    expect(method_render.ok and method_render.complete)
    expect(method_render.text.as_str().contains_substring("\"status\":\"proven\""))
    expect(method_render.text.as_str().contains_substring("\"name\":\"no_heap\""))
    method_render.release()
    var alloc_render = explain_mod.render_explain(
        "allocations", "make_atomic", atomic_idx, ref_of(facts), ref_of(snapshot),
        ir_opt, true,
    )
    expect(alloc_render.ok and alloc_render.complete)
    expect(alloc_render.text.as_str().contains_substring("\"may_allocate\":true"))
    expect(alloc_render.text.as_str().contains_substring("mt_atomic_uint_create"))
    alloc_render.release()


@[test]
function test_inspect_contract_metadata_and_reserved_rejection() -> void:
    var root = make_temp("mtc-contract-inspect-")
    defer: cleanup_temp(ref_of(root))
    write_in(
        root.as_str(), "clean.mt",
        "@[no_heap]\npublic function add(a: int, b: int) -> int:\n    return a + b\n",
    )
    write_in(
        root.as_str(), "reserved.mt",
        "public attribute[callable] no_heap(level: int)\n",
    )
    var clean_path = path_ops.join(root.as_str(), "clean.mt")
    defer: clean_path.release()
    var roots = span[str]()
    var clean_outcome = inspect_mod.inspect_path_with_abi(
        clean_path.as_str(), roots, resolver.Platform.linux, "",
    )
    expect(clean_outcome.ok)
    expect(clean_outcome.json.as_str().contains_substring("\"name\":\"no_heap\""))
    expect(clean_outcome.json.as_str().contains_substring("\"builtin\":true"))
    expect(clean_outcome.json.as_str().contains_substring("\"arguments\":[]"))
    clean_outcome.release()
    write_in(
        root.as_str(), "generic.mt",
        "@[no_heap]\npublic function generic_bad[T](x: T) -> T:\n    return x\n",
    )
    var generic_path = path_ops.join(root.as_str(), "generic.mt")
    defer: generic_path.release()
    var generic_outcome = inspect_mod.inspect_path_with_abi(
        generic_path.as_str(), roots, resolver.Platform.linux, "",
    )
    expect(not generic_outcome.ok)
    expect(generic_outcome.diagnostics.len() > 0)
    generic_outcome.release()
    write_in(
        root.as_str(), "pending.mt",
        "@[pure]\npublic function f() -> int:\n    return 1\n",
    )
    var pending_path = path_ops.join(root.as_str(), "pending.mt")
    defer: pending_path.release()
    var pending_outcome = inspect_mod.inspect_path_with_abi(
        pending_path.as_str(), roots, resolver.Platform.linux, "",
    )
    expect(not pending_outcome.ok)
    expect(pending_outcome.diagnostics.len() > 0)
    pending_outcome.release()
    var reserved_path = path_ops.join(root.as_str(), "reserved.mt")
    defer: reserved_path.release()
    var reserved_outcome = inspect_mod.inspect_path_with_abi(
        reserved_path.as_str(), roots, resolver.Platform.linux, "",
    )
    expect(not reserved_outcome.ok)
    expect(reserved_outcome.diagnostics.len() > 0)
    reserved_outcome.release()
