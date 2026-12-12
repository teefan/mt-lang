## Manual dynamic-library loading built on libuv's portable dlopen shim.
##
## The caller owns the library and calls release(); symbols stay valid until
## then. This is the low-level surface for hot-reload and plugin hosts.

import std.libuv as uv
import std.str as text
import std.string as string

public struct Library:
    handle: uv.uv_lib_t
    opened: bool


extending Library:
    public static function open(path: str) -> Result[Library, string.String]:
        var handle = zero[uv.uv_lib_t]
        let status = uv.dlopen(path, ptr_of(handle))
        if status != 0:
            var message = string.String.create()
            let raw = uv.dlerror(unsafe: const_ptr[uv.uv_lib_t]<-ptr_of(handle))
            if raw != null:
                message.append(text.cstr_as_str(raw))
            else:
                message.append("dynamic library open failed")
            return Result[Library, string.String].failure(error = message)

        return Result[Library, string.String].success(value = Library(
            handle = handle,
            opened = true,
        ))

    public editable function symbol(name: str) -> Result[ptr[void], string.String]:
        if not this.opened:
            return Result[ptr[void], string.String].failure(
                error = string.String.from_str("dynamic library is closed")
            )
        var value: ptr[void]?= null
        let status = uv.dlsym(ptr_of(this.handle), name, value)
        if status != 0:
            var message = string.String.create()
            let raw = uv.dlerror(unsafe: const_ptr[uv.uv_lib_t]<-ptr_of(this.handle))
            if raw != null:
                message.append(text.cstr_as_str(raw))
            else:
                message.append("dynamic symbol lookup failed")
            return Result[ptr[void], string.String].failure(error = message)

        let resolved = value else:
            return Result[ptr[void], string.String].failure(
                error = string.String.from_str("dynamic symbol is null")
            )
        return Result[ptr[void], string.String].success(value = resolved)

    public editable function release() -> void:
        if this.opened:
            uv.dlclose(ptr_of(this.handle))
        this.opened = false
        this.handle = zero[uv.uv_lib_t]
