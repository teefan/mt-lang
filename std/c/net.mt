external

link "uv"
include "net_support.h"


external function mt_net_tcp_socket_fd(handle: ptr[void], out out_fd: ptr_int) -> int
external function mt_net_poll_init_socket(loop: ptr[void], handle: ptr[void], fd: ptr_int) -> int
