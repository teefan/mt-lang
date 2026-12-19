# Minimal POSIX signal helper: ignore SIGPIPE so a server that exits while the
# driver is writing a frame reports a write error instead of terminating the
# tool with signal 13.
external

include "signal.h"


external function sigignore(__sig: int) -> int
