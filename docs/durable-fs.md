# `std.fs.durable` — durable filesystem primitives and advisory locks

`std.fs.durable` centralizes the replacement/durability/locking primitives that
previously lived only in Boba's development I/O layer (`io_util.mt`) and in the
compiler package-lock writer (`projects/mtc/src/mtc/packages/lock.mt`).

## Platform support

| Target | Status |
|---|---|
| Linux x86_64 (POSIX/libc) | Implemented by `std/fs/durable.linux.mt` + `std/c/durable.mt` / `durable_support.h`; verified locally |
| Android (bionic/POSIX) | Reuses `std/fs/durable.linux.mt` through the platform loader's Linux fallback; verified on an Android 14 x86_64 emulator |
| Windows | `std/fs/durable.mt` fallback: every operation returns `ErrorKind.unsupported`; no silent non-durable downgrade |
| WASM | Same explicit `ErrorKind.unsupported` fallback |

Linux and Android guarantees are for a local POSIX filesystem.  `flock(2)` is advisory
(processes that do not use the lock can still read/write), locks are per open
file description (not reentrant across independent opens in the same process),
and no ceiling is claimed for NFS/SMB/other network filesystems' `flock`/`fsync`
semantics.  A single-file replacement or lock is not a whole-transaction
guarantee; transaction grouping, WAL decisions, recovery and undo remain
callers' policy (for example Boba's journal/recovery code).

## Guarantees and statuses

`write_bytes_atomic` / `write_text_atomic` (and `_with` for options/hooks):

1. Ensure parent directories durably when `WriteOptions.create_parents` is
   true (or let temporary creation fail naturally).
2. Create an exclusive sibling temporary file (`O_CREAT|O_EXCL|O_CLOEXEC`,
   unique name derived from the target stem, pid and sequence) in the target
   directory.
3. Write all bytes in a loop handling partial writes/EINTR.
4. `fsync` the temporary descriptor, then check `close`.
5. Atomically `rename` the sibling over the target.
6. `fsync` the parent directory and check its close.

The result distinguishes three outcomes:

- **Failure before publication** — `Result.failure(Error)` from the temp
  create/write/sync/close/rename stages (or an injected pre-rename hook
  abort).  The target still has its old bytes; the temporary sibling is removed
  on a best-effort basis.  The error carries `kind`, `code` and an owned
  `message` (`Error.release()`).
- **Replaced, durability uncertain** — `Result.success(WriteOutcome)` with
  `state == PublishState.replaced_uncertain`, `is_uncertain()` true and a
  non-empty `detail`.  The rename succeeded, so the target contains the
  complete new bytes, but parent-directory sync failed or a hook aborted after
  rename; crash durability is unconfirmed.  `WriteOutcome.release()` releases
  `detail`.
- **Confirmed durable publication** — `Result.success(WriteOutcome)` with
  `state == PublishState.durable`, `is_durable()` true and empty `detail`.
  All steps including parent directory `fsync` succeeded.

`write_bytes_durable` / `write_text_durable` (mode 0644 default; `_mode`
variant) open the target with truncate, write/fsync/check close.  This is a
durable file write but **not** atomic replacement: failures can leave partial
or truncated target bytes, and the parent directory is not synced.

`sync_directory(path)` opens with `O_RDONLY|O_DIRECTORY`, fsyncs and checks
close; errors use `ErrorKind.directory_sync_failed`.

`create_directories_durable(path)` creates missing components, fsyncs the
shallowest existing parent, then fsyncs each created directory from shallowest
to deepest.  An existing directory succeeds; an existing non-directory fails
with `directory_create_failed`.

`ErrorKind`: `unsupported`, `invalid_argument`, `open_failed`, `write_failed`,
`sync_failed`, `close_failed`, `temp_create_failed`, `rename_failed`,
`directory_create_failed`, `directory_sync_failed`, `lock_open_failed`,
`lock_failed`, `unlock_failed`, `aborted_by_hook`.

## Generic stage hook (for callers' fault injection)

`WriteOptions { create_parents, mode, hook_context }` and
`StageHook = proc(stage: Stage, path: str, context: str) -> bool` let a caller
observe/fail stages without embedding environment-variable policy in the
shared module.  Returning false at `before_temp_create`, `temp_created`,
`after_write`, `after_file_sync`, or `before_rename` returns a pre-publication
`aborted_by_hook` failure after cleanup; returning false at `after_rename` or
`before_parent_sync` returns `replaced_uncertain` with the target already
replaced.  `_with` functions return the outcome; simple wrappers use an always
true hook.  `hook_context` is a borrowed `str` forwarded verbatim (Boba passes
its sync-point name and keeps all `BOBA_TEST_IO_FAIL_POINT` handling in Boba).

## Advisory locks

`acquire_shared`/`acquire_exclusive` block until acquired (retrying EINTR);
`try_acquire_shared`/`try_acquire_exclusive` return
`Result[Option[FileLock], Error]` where `Option.none` means contention
(`EWOULDBLOCK`/`EAGAIN`), not an error.  Lock acquisition creates parent
directories durably and opens the lock file `O_RDWR|O_CREAT|O_CLOEXEC` (0644).
`FileLock { descriptor, kind, held }` has `is_held()` and explicit
`release() -> Result[bool, Error]` (unlock then checked close; idempotent once
released).  Process exit closes descriptors and releases `flock` locks; there is
no automatic destructor on a dropped handle.

## Compiler consumer and tests

- `projects/mtc/src/mtc/packages/lock.mt` now writes `package.lock` through
  `write_text_atomic`; failures propagate the error, and the uncertain outcome
  is reported as an explicit failure rather than silently claiming success.
- `test/mt/fs_durable_test.mt` covers atomic text/byte replacement, nested
  durable directory creation, durable direct writes/truncation, directory sync,
  hooks failing before and after rename with target/cleanup checks, and
  same-process exclusive/shared contention/explicit release.
- `tools/fs_durable_smoke.sh` compiles a temporary probe and verifies
  nonblocking contention, blocking acquisition ordering, lock release on
  process exit, and concurrent readers/writers observing only complete
  old-or-new files (it can be run with `build/stage2/mtc`).
- Boba's staged candidate migration (`BobaEngine/packages/dev/candidate/...`,
  `BobaEngine/tools/durable_shared_migration_test.py`) preserves Boba's fault
  injection, journal/recovery/crash matrix and reader isolation while delegating
  primitives to this module.

Commands:

```sh
build/stage2/mtc test test/mt/fs_durable_test.mt -I . --timeout 120
build/stage2/mtc test test/mt/fs_durable_test.mt -I . --timeout 120 --sanitize
tools/fs_durable_smoke.sh build/stage2/mtc
```
