# POSIX process-group primitives for the native watch_smoke harness.
external

include "signal.h"
include "unistd.h"


external function kill(pid: int, signal_num: int) -> int
external function getpid() -> int
