## Target-identity and open-buffer overlay normalization for semantic rename.
##
## Keeps the authoritative requested target source, rejects conflicting unsaved
## aliases for the same physical target, and builds the workspace settings used
## by original/candidate analyses.
import std.fs as fs
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.lsp.rename as rename_mod
import mtc.lsp.workspace as workspace
import mtc.query.rename_snapshot as dep_snapshot

public struct RenameSettings:
    root: str
    platform: resolver.Platform
    mode: str
    roots: span[str]
    overrides: span[rename_mod.RenameSourceOverride]


public function canonical_or_self(path: str) -> string.String:
    return dep_snapshot.canonical_path_or_same(path)


public function same_target_identity(path: str, target_path: str, target_canonical: str) -> bool:
    if path.equal(target_path):
        return true
    if target_canonical.len == 0:
        return false
    var path_canon = canonical_or_self(path)
    defer: path_canon.release()
    return path_canon.as_str().equal(target_canonical)


public function target_override_conflict(
    path_abs: str,
    source: str,
    overrides: span[rename_mod.RenameSourceOverride],
    message: ref[string.String],
) -> bool:
    var target_canon = canonical_or_self(path_abs)
    defer: target_canon.release()
    var i: ptr_uint = 0
    while i < overrides.len:
        let ov = unsafe: read(overrides.data + i)
        i += 1
        if not same_target_identity(ov.path, path_abs, target_canon.as_str()):
            continue
        if not ov.source.equal(source):
            message.append("conflicting open buffers for target ")
            message.append(path_abs)
            message.append(": requested buffer differs from ")
            message.append(ov.path)
            return true
    return false


public function normalized_target_overrides(
    path_abs: str,
    source: str,
    overrides: span[rename_mod.RenameSourceOverride],
) -> vec.Vec[rename_mod.RenameSourceOverride]:
    var target_canon = canonical_or_self(path_abs)
    defer: target_canon.release()
    var result = vec.Vec[rename_mod.RenameSourceOverride].create()
    var saw_target = false
    var i: ptr_uint = 0
    while i < overrides.len:
        let ov = unsafe: read(overrides.data + i)
        i += 1
        if same_target_identity(ov.path, path_abs, target_canon.as_str()):
            result.push(rename_mod.RenameSourceOverride(path = ov.path, source = source))
            if ov.path.equal(path_abs):
                saw_target = true
            continue
        result.push(ov)
    if not saw_target:
        result.push(rename_mod.RenameSourceOverride(path = path_abs, source = source))
    return result


public function rename_workspace(settings: RenameSettings) -> workspace.Workspace:
    var ws = workspace.Workspace.create(settings.root)
    ws.platform = settings.platform
    if settings.mode.len > 0 and not settings.mode.equal("auto"):
        ws.set_dependency_resolution_mode(settings.mode)
    if settings.roots.len > 0:
        ws.set_roots(settings.roots)
    var i: ptr_uint = 0
    while i < settings.overrides.len:
        let ov = unsafe: read(settings.overrides.data + i)
        ws.open_path(ov.path, ov.source)
        i += 1
    return ws
