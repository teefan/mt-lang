# POSIX process-identity primitives for the native split_build harness.
external

include "signal.h"
include "unistd.h"


external function getpid() -> int
