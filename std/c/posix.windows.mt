# POSIX process primitives used by the watch loop are unavailable on Windows.
# Keep the declarations for shared std.libc wrappers; calling them returns an
# error through the support header instead of failing to compile or link.


external

include "posix_windows_support.h"


external function fork() -> int
external function waitpid(__pid: int, __stat_loc: ptr[int], __options: int) -> int
