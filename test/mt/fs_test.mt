# In-language tests for std.fs ownership helpers.

import std.fs as fs
import std.path as path_ops
import std.vec as vec

@[test]
function test_fs_entries_clone_is_independent() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_fsclone_") else:
        expect(false, "temporary directory")
    defer: fs.remove_tree(root.as_str())
    defer: root.release()
    var file_path = path_ops.join(root.as_str(), "entry.txt")
    defer: file_path.release()
    match fs.write_text(file_path.as_str(), "data"):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "write entry failed")
        Result.success as payload:
            expect(payload.value)

    match fs.list_entries(root.as_str()):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "list entries failed")
        Result.success as payload:
            var entries = payload.value
            var cloned = entries.clone()
            entries.release()
            expect(cloned.contains("entry.txt"))
            cloned.release()

@[test]
function test_fs_entries_drop_through_vector() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_fsdrop_") else:
        expect(false, "temporary directory")
    defer: fs.remove_tree(root.as_str())
    defer: root.release()
    var file_path = path_ops.join(root.as_str(), "drop.txt")
    defer: file_path.release()
    match fs.write_text(file_path.as_str(), "data"):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "write entry failed")
        Result.success:
            pass

    var holders = vec.Vec[fs.Entries].create()
    match fs.list_entries(root.as_str()):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "list entries failed")
        Result.success as payload:
            holders.push(payload.value)
    holders.release()
