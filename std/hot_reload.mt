## Small plugin holder for hot reload and shared-library game modules.
##
## The caller controls reload timing.  A plugin reload opens the replacement
## before closing the old handle, so a failed load leaves the current plugin
## usable.

import std.dynlib as dynlib
import std.string as string

public struct Plugin:
    path: string.String
    library: dynlib.Library


extending Plugin:
    public static function open(path: str) -> Result[Plugin, string.String]:
        let library = dynlib.Library.open(path) else as error:
            return Result[Plugin, string.String].failure(error = error)
        return Result[Plugin, string.String].success(value = Plugin(
            path = string.String.from_str(path),
            library = library,
        ))

    public editable function symbol(name: str) -> Result[ptr[void], string.String]:
        return this.library.symbol(name)

    public editable function reload() -> Result[bool, string.String]:
        let replacement = dynlib.Library.open(this.path.as_str()) else as error:
            return Result[bool, string.String].failure(error = error)
        this.library.release()
        this.library = replacement
        return Result[bool, string.String].success(value = true)

    public editable function release() -> void:
        this.library.release()
        this.path.release()
