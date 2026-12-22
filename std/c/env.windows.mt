external

include "env_windows_support.h"


external function mt_win_getenv(name: cstr) -> cstr?
external function mt_win_setenv(name: cstr, value: cstr, overwrite: int) -> int
external function mt_win_unsetenv(name: cstr) -> int
