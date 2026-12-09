## Program-level specialization re-check.
##
## A generic body is checked once per declaration against type variables; the
## language manual (§6.4) promises the other half — checking at instantiation.
## Call sites record concrete instantiations while their module is analyzed
## (`analyzer.record_specialization`); this driver groups them by owner module,
## rebuilds that module's declaration environment, and re-checks each body with
## its arguments bound.  The result is a `check` diagnostic instead of a raw C
## failure, for functions, methods, and compiler-synthesized instantiations
## (iterator protocol, `std.async.wait`).

import std.fmt as fmt
import std.map as map_mod
import std.mem.heap as heap
import std.str
import std.string as string
import std.vec as vec

import mtc.semantic.analyzer as analyzer


## One re-check diagnostic: the body's source path plus the ordinary semantic
## fields.  `severity` and `code` are static literals from `analyzer.report`;
## `path` and `message` live in the run's region and are copied by the consumer
## before `release_run`.
public struct SpecializationDiagnostic:
    path: string.String
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    message: string.String
    severity: str
    code: str


## A completed pass.  Every allocation the re-check made — rebuilt checker
## contexts, flow state, type nodes, diagnostic strings, worklist keys — lives
## in `region`; the consumer copies the diagnostics out and calls `release_run`.
public struct SpecializationRun:
    region: heap.Region
    diagnostics: vec.Vec[SpecializationDiagnostic]


## Append a request to its owner module's queue, registering the owner in
## discovery order so diagnostics are deterministic.
function enqueue(
    queues: ref[map_mod.Map[str, vec.Vec[analyzer.SpecializationRequest]]],
    order: ref[vec.Vec[str]],
    req: analyzer.SpecializationRequest
) -> void:
    if req.owner_module.len == 0:
        return
    let queue_ptr = queues.get(req.owner_module)
    if queue_ptr != null:
        unsafe:
            read(queue_ptr).push(req)
        return
    var queue = vec.Vec[analyzer.SpecializationRequest].create()
    queue.push(req)
    queues.set(req.owner_module, queue)
    order.push(req.owner_module)


## Check every recorded instantiation against the module that declares its
## body.  Nested requests discovered inside a re-checked body are processed in
## later rounds; each distinct instantiation is checked once (the same-key
## recursion guard that makes a recursive generic terminate).
public function check(analyses: span[analyzer.Analysis]) -> SpecializationRun:
    var region = heap.create_region()
    let previous_region = heap.begin_region(ptr_of(region))
    var by_module = map_mod.Map[str, ptr_uint].create()
    var owner_queues = map_mod.Map[str, vec.Vec[analyzer.SpecializationRequest]].create()
    var owner_order = vec.Vec[str].create()

    var ai: ptr_uint = 0
    while ai < analyses.len:
        var analysis = unsafe: read(analyses.data + ai)
        by_module.set(analysis.module_name, ai)
        var ri: ptr_uint = 0
        while ri < analysis.specialization_requests.len():
            let req_ptr = analysis.specialization_requests.get(ri) else:
                break
            enqueue(ref_of(owner_queues), ref_of(owner_order), unsafe: read(req_ptr))
            ri += 1
        ai += 1

    var done = map_mod.Map[str, bool].create()
    var diagnostic_keys = map_mod.Map[str, bool].create()
    var result = vec.Vec[SpecializationDiagnostic].create()

    var oi: ptr_uint = 0
    while oi < owner_order.len():
        let owner_ptr = owner_order.get(oi) else:
            break
        let owner = unsafe: read(owner_ptr)
        oi += 1
        let module_index_ptr = by_module.get(owner) else:
            continue
        let module_index = unsafe: read(module_index_ptr)
        var analysis = unsafe: read(analyses.data + module_index)
        let queue_ptr = owner_queues.get(owner) else:
            continue

        # Drain every not-yet-checked request into this round's batch.
        var batch = vec.Vec[analyzer.SpecializationRequest].create()
        var qi: ptr_uint = 0
        while qi < unsafe: read(queue_ptr).len():
            let req_ptr = unsafe: read(queue_ptr).get(qi) else:
                break
            let req = unsafe: read(req_ptr)
            let key = analyzer.specialization_request_key(
                req.owner_module,
                req.name,
                req.is_method,
                req.receiver,
                req.type_args.as_span()
            )
            if not done.contains(key):
                done.set(key, true)
                batch.push(req)
            qi += 1
        if batch.len() == 0:
            batch.release()
            continue

        let (diagnostics, nested) = analyzer.check_specialized_bodies(analysis, batch.as_span())

        # Copy the diagnostics out with their owner path, deduplicating the
        # same body position reached through two distinct instantiations.
        var di: ptr_uint = 0
        while di < diagnostics.len():
            let diagnostic_ptr = diagnostics.get(di) else:
                break
            let diagnostic = unsafe: read(diagnostic_ptr)
            var key_buf = string.String.create()
            key_buf.append(analysis.source_path)
            key_buf.push_byte(':')
            fmt.append_long(ref_of(key_buf), long<-diagnostic.line)
            key_buf.push_byte(':')
            fmt.append_long(ref_of(key_buf), long<-diagnostic.column)
            key_buf.push_byte(':')
            key_buf.append(diagnostic.message)
            let diagnostic_key = key_buf.as_str()
            if not diagnostic_keys.contains(diagnostic_key):
                diagnostic_keys.set(diagnostic_key, true)
                result.push(SpecializationDiagnostic(
                    path = string.String.from_str(analysis.source_path),
                    line = diagnostic.line,
                    column = diagnostic.column,
                    length = diagnostic.length,
                    message = string.String.from_str(diagnostic.message),
                    severity = diagnostic.severity,
                    code = diagnostic.code,
                ))
            di += 1

        # A nested instantiation of the same owner needs another round; another
        # owner is registered by `enqueue` itself.
        var reprocess = false
        var ni: ptr_uint = 0
        while ni < nested.len():
            let req_ptr = nested.get(ni) else:
                break
            let req = unsafe: read(req_ptr)
            if req.owner_module == owner:
                reprocess = true
            enqueue(ref_of(owner_queues), ref_of(owner_order), req)
            ni += 1
        if reprocess:
            owner_order.push(owner)

        batch.release()
        diagnostics.release()
        nested.release()
    heap.end_region(previous_region)
    return SpecializationRun(region = region, diagnostics = result)


## Copy the diagnostics out, then free everything the pass allocated.
public function release_run(run: ref[SpecializationRun]) -> void:
    read(run).region.release_all()
