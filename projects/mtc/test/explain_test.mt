import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.ir as ir
import mtc.loader.path_resolver as resolver
import mtc.lowering.driver as driver_mod
import mtc.query.explain as explain_mod
import mtc.query.facts as facts_mod
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_text(path.as_str(), content).expect("write fixture")


function count_substring(text: str, needle: str) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index + needle.len <= text.len:
        if text.starts_with_at(index, needle):
            count += 1
            index += needle.len
            continue
        index += 1
    return count


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function make_explain_fixture(prefix: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"explainme\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/explainme.mt",
        "import std.math as math\nimport std.mem.heap as heap\nimport std.str as str_ext\nimport std.string as string\nimport std.vec as vec\n\npublic function bump(target: ref[int]) -> void:\n    read(target) = read(target) + 1\n\npublic function angle(y: double, x: double) -> double:\n    return math.atan2(y, x)\n\npublic function allocate_vec(n: int) -> int:\n    var storage = vec.Vec[int].create()\n    defer: storage.release()\n    storage.push(n)\n    return n\n\npublic function join_len(left: str, right: str) -> ptr_uint:\n    let joined = left + right\n    return joined.len\n\npublic function make_owned(value: int) -> own[int]:\n    let owned = heap.must_alloc[int](1)\n    read(owned) = value\n    return owned\n\npublic function borrow_local(value: int) -> int:\n    let local = value\n    bump(local)\n    return local\n\npublic function return_view(text: str) -> str:\n    return text\n\npublic function strings_match(left: str, right: str) -> bool:\n    return left.equal(right)\n\npublic function format_condition(n: int) -> int:\n    if f\"value #{n}\".len > 0:\n        return 1\n    return 0\n\npublic async function fetch_async(n: int) -> ptr_uint:\n    let s = f\"value #{n}\"\n    return s.len\n",
    )
    return root


@[test]
function test_explain_allocations_ownership_dispatch_lowering() -> void:
    var root = make_explain_fixture("mt-explain-topics-")
    defer: remove_temp(ref_of(root))
    var cwd = string.String.from_str(".")
    match fs.current_directory():
        Result.success as payload:
            cwd.release()
            cwd = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
    defer: cwd.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(cwd.as_str())
    var target_opt = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), roots.as_span(),
        resolver.Platform.linux, true, false, false,
    ) else as error:
        defer: error.release()
        expect(false, error.as_str())
        return
    var target = target_opt
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    expect(not snapshot.has_errors(), "fixture must check cleanly")
    defer: snapshot.release()
    var facts = facts_mod.build_facts_with_external_sources(ref_of(snapshot))
    defer: facts.release()
    let outcome = driver_mod.lower_checked_for_platform(
        snapshot.program, snapshot.platform,
    )
    expect(not outcome.failed, "fixture must lower cleanly")
    var ir_program = Option[ir.Program].some(value = outcome.program)

    let alloc_idx = facts.find_qname("explainme.allocate_vec") else:
        expect(false, "allocate_vec symbol")
        return
    var alloc_json = explain_mod.render_explain(
        "allocations", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(alloc_json.ok and alloc_json.complete, "allocations must be complete")
    expect(alloc_json.text.contains_substring("\"schema\":\"mtc.explain.v1\""), alloc_json.text.as_str())
    expect(alloc_json.text.contains_substring("\"topic\":\"allocations\""), alloc_json.text.as_str())
    expect(alloc_json.text.contains_substring("\"kind\":\"heap\""), alloc_json.text.as_str())
    expect(alloc_json.text.contains_substring("\"path\":\"std/mem/heap.mt\""), alloc_json.text.as_str())
    expect(alloc_json.text.contains_substring("std.vec.Vec.push"), alloc_json.text.as_str())
    alloc_json.release()

    let concat_idx = facts.find_qname("explainme.join_len") else:
        expect(false, "join_len symbol")
        return
    var concat_json = explain_mod.render_explain(
        "allocations", "join_len", concat_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(concat_json.ok and concat_json.complete, "concat allocations")
    expect(concat_json.text.contains_substring("\"operation\":\"mt_str_concat\""), concat_json.text.as_str())
    expect(concat_json.text.contains_substring("\"kind\":\"scratch\""), concat_json.text.as_str())
    concat_json.release()

    let owned_idx = facts.find_qname("explainme.make_owned") else:
        expect(false, "make_owned symbol")
        return
    var owned_json = explain_mod.render_explain(
        "ownership", "make_owned", owned_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, true,
    )
    expect(owned_json.ok and owned_json.complete, "ownership must be complete")
    expect(owned_json.text.contains_substring("\"topic\":\"ownership\""), owned_json.text.as_str())
    expect(owned_json.text.contains_substring("\"role\":\"owned\""), owned_json.text.as_str())
    expect(owned_json.text.contains_substring("\"state\":\"moved\""), owned_json.text.as_str())
    expect(
        owned_json.text.contains_substring("\"disposition\":\"ownership-transferred-to-caller\""),
        owned_json.text.as_str(),
    )
    expect(owned_json.text.contains_substring("\"can_reference_outlive_owner\":false"), owned_json.text.as_str())
    owned_json.release()

    let borrow_idx = facts.find_qname("explainme.borrow_local") else:
        expect(false, "borrow_local symbol")
        return
    var borrow_json = explain_mod.render_explain(
        "ownership", "borrow_local", borrow_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, true,
    )
    expect(borrow_json.ok and borrow_json.complete, "borrow ownership")
    expect(borrow_json.text.contains_substring("\"implicit_borrows\":[{"), borrow_json.text.as_str())
    expect(borrow_json.text.contains_substring("\"name\":\"local\""), borrow_json.text.as_str())
    borrow_json.release()

    let view_idx = facts.find_qname("explainme.return_view") else:
        expect(false, "return_view symbol")
        return
    var view_json = explain_mod.render_explain(
        "ownership", "return_view", view_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, true,
    )
    expect(view_json.ok and view_json.complete, "return view ownership")
    expect(view_json.text.contains_substring("\"returned_views\":[{"), view_json.text.as_str())
    expect(view_json.text.contains_substring("\"role\":\"borrowed-text-view\""), view_json.text.as_str())
    view_json.release()

    var dispatch_json = explain_mod.render_explain(
        "dispatch", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, true,
    )
    expect(dispatch_json.ok and dispatch_json.complete, "dispatch must be complete")
    expect(dispatch_json.text.contains_substring("\"topic\":\"dispatch\""), dispatch_json.text.as_str())
    expect(dispatch_json.text.contains_substring("\"mechanism\":\"instance-method\""), dispatch_json.text.as_str())
    expect(dispatch_json.text.contains_substring("\"callee\":\"std.vec.Vec.push\""), dispatch_json.text.as_str())
    dispatch_json.release()

    var lowering_json = explain_mod.render_explain(
        "lowering", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(lowering_json.ok and lowering_json.complete, "lowering must be complete")
    expect(lowering_json.text.contains_substring("\"topic\":\"lowering\""), lowering_json.text.as_str())
    expect(lowering_json.text.contains_substring("\"lowered_ir\":\"fn allocate_vec as "), lowering_json.text.as_str())
    expect(lowering_json.text.contains_substring("\"omitted_instances\":0"), lowering_json.text.as_str())
    lowering_json.release()

    let async_idx = facts.find_qname("explainme.fetch_async") else:
        expect(false, "fetch_async symbol")
        return
    var async_json = explain_mod.render_explain(
        "allocations", "fetch_async", async_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(async_json.ok and async_json.complete, "async allocations")
    expect(async_json.text.contains_substring("explainme_fetch_async__resume"), async_json.text.as_str())
    expect(async_json.text.contains_substring("mt_format_str_make"), async_json.text.as_str())
    expect(async_json.text.contains_substring("\"path\":\"src/explainme.mt\""), async_json.text.as_str())
    async_json.release()

    let match_idx = facts.find_qname("explainme.strings_match") else:
        expect(false, "strings_match symbol")
        return
    var match_json = explain_mod.render_explain(
        "allocations", "strings_match", match_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(match_json.ok and match_json.complete, "extension method allocations complete")
    expect(match_json.text.contains_substring("\"may_allocate\":false"), match_json.text.as_str())
    match_json.release()

    let format_idx = facts.find_qname("explainme.format_condition") else:
        expect(false, "format_condition symbol")
        return
    var format_json = explain_mod.render_explain(
        "allocations", "format_condition", format_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(format_json.ok, "format allocations ok")
    expect(format_json.text.contains_substring("\"direct_allocation\":true"), format_json.text.as_str())
    expect(not format_json.text.contains_substring("\"line\":0"), format_json.text.as_str())
    format_json.release()

    let angle_idx = facts.find_qname("explainme.angle") else:
        expect(false, "angle symbol")
        return
    var angle_json = explain_mod.render_explain(
        "allocations", "angle", angle_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(angle_json.ok and angle_json.complete, "foreign math allocations complete")
    expect(
        angle_json.text.contains_substring("\"may_allocate\":false"),
        angle_json.text.as_str(),
    )
    expect(
        not angle_json.text.contains_substring("std.math.atan2"),
        angle_json.text.as_str(),
    )
    angle_json.release()

    var bogus = explain_mod.render_explain(
        "bogus", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(not bogus.ok, "unknown topic must fail")
    expect(bogus.text.contains_substring("explain/unknown-topic"), bogus.text.as_str())
    bogus.release()

    let external_idx = facts.find_qname("std.vec.Vec.push") else:
        expect(false, "external symbol")
        return
    var external_rendered = explain_mod.render_explain(
        "allocations", "std.vec.Vec.push", external_idx, ref_of(facts),
        ref_of(snapshot), ir_program, true,
    )
    expect(not external_rendered.ok, "external target must fail")
    expect(external_rendered.text.contains_substring("explain/unsupported-target"), external_rendered.text.as_str())
    external_rendered.release()

    var human_alloc = explain_mod.render_explain(
        "allocations", "join_len", concat_idx, ref_of(facts),
        ref_of(snapshot), ir_program, false,
    )
    expect(human_alloc.ok, "human allocations")
    expect(human_alloc.text.as_str().contains_substring("Allocation analysis"), human_alloc.text.as_str())
    expect(human_alloc.text.as_str().contains_substring("Scratch allocation"), human_alloc.text.as_str())
    human_alloc.release()

    var human_owned = explain_mod.render_explain(
        "ownership", "make_owned", owned_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, false,
    )
    expect(human_owned.ok, "human ownership")
    expect(human_owned.text.as_str().contains_substring("Ownership analysis"), human_owned.text.as_str())
    human_owned.release()

    var human_dispatch = explain_mod.render_explain(
        "dispatch", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), Option[ir.Program].none, false,
    )
    expect(human_dispatch.ok, "human dispatch")
    expect(human_dispatch.text.as_str().contains_substring("Dispatch analysis"), human_dispatch.text.as_str())
    human_dispatch.release()

    var human_lowering = explain_mod.render_explain(
        "lowering", "allocate_vec", alloc_idx, ref_of(facts),
        ref_of(snapshot), ir_program, false,
    )
    expect(human_lowering.ok, "human lowering")
    expect(human_lowering.text.as_str().contains_substring("Lowered IR"), human_lowering.text.as_str())
    human_lowering.release()


function make_explain_policy_fixture(prefix: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"explainpolicy\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/explainpolicy.mt",
        "import std.vec as vec\n\n"
        "external function GuiSetStyle(a: int, b: int, c: int) -> void\n"
        "external function GuiLoadStyle() -> int\n"
        "external function cJSON_Parse() -> int\n"
        "external function time() -> int\n"
        "external function strftime() -> int\n"
        "external function localtime() -> int\n\n"
        "foreign function style_call(a: int, b: int, c: int) -> void = GuiSetStyle(a, b, c)\n\n"
        "public function gui_only(a: int) -> int:\n"
        "    style_call(1, 2, a)\n"
        "    return a\n\n"
        "public function libc_safe(a: int) -> int:\n"
        "    return time() + strftime() + a\n\n"
        "public function libc_localtime(a: int) -> int:\n"
        "    return localtime() + a\n\n"
        "public function cjson_alloc() -> int:\n"
        "    return cJSON_Parse()\n\n"
        "public function gui_load_alloc() -> int:\n"
        "    return GuiLoadStyle()\n\n"
        "function twice(x: int) -> int:\n"
        "    return x * 2\n\n"
        "struct CallbackBox:\n"
        "    apply: fn(x: int) -> int\n\n"
        "public function invoke_box(x: int) -> int:\n"
        "    let box = CallbackBox(apply = twice)\n"
        "    return box.apply(x)\n\n"
        "public function invoke_param(cb: fn(x: int) -> int, x: int) -> int:\n"
        "    var total = x\n"
        "    var i = 0\n"
        "    while i < 4:\n"
        "        total += cb(total)\n"
        "        i += 1\n"
        "    return total\n\n"
        "public function pass_callback(x: int) -> int:\n"
        "    return invoke_param(twice, x)\n\n"
        "function alloc_leaf(n: int) -> int:\n"
        "    let text = f\"leaf #{n}\"\n"
        "    return int<-text.len\n\n"
        "function route_left(n: int) -> int:\n"
        "    return alloc_leaf(n)\n\n"
        "function route_right(n: int) -> int:\n"
        "    return alloc_leaf(n)\n\n"
        "public function route_both(n: int) -> int:\n"
        "    return route_left(n) + route_right(n)\n\n"
        "function compare_ints(left: ptr[int], right: ptr[int]) -> int:\n"
        "    let a = unsafe: read(left)\n"
        "    let b = unsafe: read(right)\n"
        "    return a - b\n\n"
        "public function sort_values(values: ref[vec.Vec[int]]) -> int:\n"
        "    values.sort_by(compare_ints)\n"
        "    let label = f\"count={values.len()}\"\n"
        "    return int<-label.len\n",
    )
    return root


@[test]
function test_explain_allocations_policy_callbacks_and_paths() -> void:
    var root = make_explain_policy_fixture("mt-explain-policy-")
    defer: remove_temp(ref_of(root))
    var cwd = string.String.from_str(".")
    match fs.current_directory():
        Result.success as payload:
            cwd.release()
            cwd = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
    defer: cwd.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(cwd.as_str())
    var target = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), roots.as_span(),
        resolver.Platform.linux, true, false, false,
    ).expect("policy fixture target")
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "policy fixture checks cleanly")
    var facts = facts_mod.build_facts_with_external_sources(ref_of(snapshot))
    defer: facts.release()
    let outcome = driver_mod.lower_checked_for_platform(
        snapshot.program, snapshot.platform,
    )
    expect(not outcome.failed, "policy fixture lowers cleanly")
    var ir_program = Option[ir.Program].some(value = outcome.program)

    let gui_idx = facts.find_qname("explainpolicy.gui_only") else:
        expect(false, "gui_only symbol")
        return
    var gui = explain_mod.render_explain(
        "allocations", "gui_only", gui_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(gui.ok and gui.complete, gui.text.as_str())
    expect(gui.text.contains_substring("\"may_allocate\":false"), gui.text.as_str())
    gui.release()

    let safe_idx = facts.find_qname("explainpolicy.libc_safe") else:
        expect(false, "libc_safe symbol")
        return
    var safe = explain_mod.render_explain(
        "allocations", "libc_safe", safe_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(safe.ok and safe.complete, safe.text.as_str())
    expect(safe.text.contains_substring("\"may_allocate\":false"), safe.text.as_str())
    safe.release()

    let lt_idx = facts.find_qname("explainpolicy.libc_localtime") else:
        expect(false, "libc_localtime symbol")
        return
    var lt = explain_mod.render_explain(
        "allocations", "libc_localtime", lt_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(lt.ok and lt.complete, lt.text.as_str())
    expect(lt.text.contains_substring("\"may_allocate\":true"), lt.text.as_str())
    expect(lt.text.contains_substring("\"operation\":\"localtime\""), lt.text.as_str())
    lt.release()

    let cjson_idx = facts.find_qname("explainpolicy.cjson_alloc") else:
        expect(false, "cjson_alloc symbol")
        return
    var cjson = explain_mod.render_explain(
        "allocations", "cjson_alloc", cjson_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(cjson.ok and cjson.complete, cjson.text.as_str())
    expect(cjson.text.contains_substring("\"operation\":\"cJSON_Parse\""), cjson.text.as_str())
    cjson.release()

    let guiload_idx = facts.find_qname("explainpolicy.gui_load_alloc") else:
        expect(false, "gui_load_alloc symbol")
        return
    var guiload = explain_mod.render_explain(
        "allocations", "gui_load_alloc", guiload_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(guiload.ok and guiload.complete, guiload.text.as_str())
    expect(guiload.text.contains_substring("\"operation\":\"GuiLoadStyle\""), guiload.text.as_str())
    guiload.release()

    let box_idx = facts.find_qname("explainpolicy.invoke_box") else:
        expect(false, "invoke_box symbol")
        return
    var box = explain_mod.render_explain(
        "allocations", "invoke_box", box_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(box.ok and box.complete, box.text.as_str())
    expect(not box.text.contains_substring("explain/allocation-unknown"), box.text.as_str())
    box.release()

    let pass_idx = facts.find_qname("explainpolicy.pass_callback") else:
        expect(false, "pass_callback symbol")
        return
    var passing = explain_mod.render_explain(
        "allocations", "pass_callback", pass_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(passing.ok and passing.complete, passing.text.as_str())
    expect(not passing.text.contains_substring("explain/allocation-unknown"), passing.text.as_str())
    expect(passing.text.contains_substring("\"may_allocate\":false"), passing.text.as_str())
    passing.release()

    let sort_idx = facts.find_qname("explainpolicy.sort_values") else:
        expect(false, "sort_values symbol")
        return
    var sorted = explain_mod.render_explain(
        "allocations", "sort_values", sort_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(sorted.ok and sorted.complete, sorted.text.as_str())
    expect(not sorted.text.contains_substring("explain/allocation-unknown"), sorted.text.as_str())
    sorted.release()

    let route_idx = facts.find_qname("explainpolicy.route_both") else:
        expect(false, "route_both symbol")
        return
    var route = explain_mod.render_explain(
        "allocations", "route_both", route_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect(route.ok and route.complete, route.text.as_str())
    expect_eq(count_substring(route.text.as_str(), "\"confidence\":\"proven\""), 1)
    var route_again = explain_mod.render_explain(
        "allocations", "route_both", route_idx, ref_of(facts), ref_of(snapshot),
        ir_program, true,
    )
    expect_eq(route_again.text.as_str(), route.text.as_str())
    route_again.release()
    route.release()
