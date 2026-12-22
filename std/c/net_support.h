#ifndef MT_NET_SUPPORT_H
#define MT_NET_SUPPORT_H

#include <stdint.h>
#include <uv.h>

#if defined(_WIN32)
#include <winsock2.h>
#endif

/* Return the native socket handle for a libuv TCP handle as a signed
 * pointer-sized value.  On Windows uv_os_fd_t/uv_os_sock_t are 64-bit
 * SOCKET/HANDLE values; on Unix they are int descriptors. */
static inline int mt_net_tcp_socket_fd(uv_tcp_t* handle, intptr_t* out_fd) {
  if (handle == NULL || out_fd == NULL) {
    return UV_EINVAL;
  }
  uv_os_fd_t fd = 0;
  int status = uv_fileno((const uv_handle_t*) handle, &fd);
  if (status != 0) {
    return status;
  }
  *out_fd = (intptr_t) (uintptr_t) fd;
  return 0;
}

/* Initialize a poll handle for a socket descriptor.  uv_poll_init takes a
 * CRT fd while uv_poll_init_socket takes the native socket type, which is
 * the required entry point on Windows. */
static inline int mt_net_poll_init_socket(uv_loop_t* loop, uv_poll_t* handle, intptr_t fd) {
  if (loop == NULL || handle == NULL) {
    return UV_EINVAL;
  }
  return uv_poll_init_socket(loop, handle, (uv_os_sock_t) (uintptr_t) fd);
}

#endif
