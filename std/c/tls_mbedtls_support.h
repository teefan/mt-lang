#ifndef MT_TLS_MBEDTLS_SUPPORT_H
#define MT_TLS_MBEDTLS_SUPPORT_H

/* mbedTLS TLS backend for Android and Windows over the vendored static
 * libraries.  It implements the same raw ABI as tls_support.h (OpenSSL on
 * desktop hosts), preserving std.tls's nonblocking status codes: 0 ready,
 * 1 want-read, 2 want-write, 3 EOF, negative failure. */

#include <errno.h>
#include <limits.h>
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/entropy.h>
#include <mbedtls/error.h>
#include <mbedtls/net_sockets.h>
#include <mbedtls/ssl.h>
#include <mbedtls/x509_crt.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <wincrypt.h>
#else
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#endif

typedef struct mt_tls_bytes {
  uint8_t* data;
  uintptr_t len;
} mt_tls_bytes;

typedef struct mt_tls_error {
  int code;
  char* message_data;
  uintptr_t message_len;
} mt_tls_error;

typedef struct mt_tls_client {
  mbedtls_ssl_context ssl;
  mbedtls_ssl_config conf;
  mbedtls_x509_crt ca_chain;
  mbedtls_ctr_drbg_context ctr_drbg;
  mbedtls_entropy_context entropy;
  intptr_t fd;
} mt_tls_client;

static inline void mt_tls_reset_bytes(mt_tls_bytes* value) {
  if (value == NULL) {
    return;
  }
  value->data = NULL;
  value->len = 0;
}

static inline void mt_tls_reset_error(mt_tls_error* error) {
  if (error == NULL) {
    return;
  }
  error->code = 0;
  error->message_data = NULL;
  error->message_len = 0;
}

static inline int mt_tls_set_message(mt_tls_error* error, int code, const char* prefix, const char* detail) {
  if (error == NULL) {
    return code == 0 ? -1 : code;
  }
  size_t prefix_len = prefix == NULL ? 0 : strlen(prefix);
  size_t detail_len = detail == NULL ? 0 : strlen(detail);
  size_t separator_len = prefix_len != 0 && detail_len != 0 ? 2 : 0;
  size_t total_len = prefix_len + separator_len + detail_len;
  char* message = NULL;
  if (total_len != 0) {
    message = (char*) malloc(total_len);
    if (message != NULL) {
      size_t offset = 0;
      if (prefix_len != 0) {
        memcpy(message + offset, prefix, prefix_len);
        offset += prefix_len;
      }
      if (separator_len != 0) {
        memcpy(message + offset, ": ", separator_len);
        offset += separator_len;
      }
      if (detail_len != 0) {
        memcpy(message + offset, detail, detail_len);
      }
    }
  }
  error->code = code;
  error->message_data = message;
  error->message_len = (uintptr_t) total_len;
  return code == 0 ? -1 : code;
}

static inline int mt_tls_set_mbed_error(mt_tls_error* error, int code, const char* prefix, int status) {
  char detail[256];
  mbedtls_strerror(status, detail, sizeof(detail));
  if (detail[0] == '\0') {
    snprintf(detail, sizeof(detail), "mbedTLS error %d", status);
  }
  return mt_tls_set_message(error, code == 0 ? -1 : code, prefix, detail);
}

static inline int mt_tls_set_errno_error(mt_tls_error* error, int code, const char* prefix) {
#if defined(_WIN32)
  if (code == 0) {
    code = WSAGetLastError();
  }
  char detail[64];
  snprintf(detail, sizeof(detail), "winsock error %d", code);
  return mt_tls_set_message(error, code == 0 ? -1 : code, prefix, detail);
#else
  return mt_tls_set_message(error, code == 0 ? -1 : code, prefix, strerror(code == 0 ? errno : code));
#endif
}

static inline const char* mt_tls_env_or_null(const char* name) {
  const char* value = getenv(name);
  if (value == NULL || value[0] == '\0') {
    return NULL;
  }
  return value;
}

static inline int mt_tls_mbed_send(void* context, const unsigned char* buffer, size_t length) {
#if defined(_WIN32)
  SOCKET fd = (SOCKET) (uintptr_t) context;
  int sent = send(fd, (const char*) buffer, (int) length, 0);
  if (sent >= 0) {
    return sent;
  }
  int error = WSAGetLastError();
  if (error == WSAEWOULDBLOCK || error == WSAEINTR || error == WSAEINPROGRESS) {
    return MBEDTLS_ERR_SSL_WANT_WRITE;
  }
  return MBEDTLS_ERR_NET_SEND_FAILED;
#else
  int fd = (int) (intptr_t) context;
  ssize_t sent = send(fd, buffer, length, MSG_NOSIGNAL);
  if (sent >= 0) {
    return (int) sent;
  }
  if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
    return MBEDTLS_ERR_SSL_WANT_WRITE;
  }
  return MBEDTLS_ERR_NET_SEND_FAILED;
#endif
}

static inline int mt_tls_mbed_recv(void* context, unsigned char* buffer, size_t length) {
#if defined(_WIN32)
  SOCKET fd = (SOCKET) (uintptr_t) context;
  int received = recv(fd, (char*) buffer, (int) length, 0);
  if (received >= 0) {
    return received;
  }
  int error = WSAGetLastError();
  if (error == WSAEWOULDBLOCK || error == WSAEINTR || error == WSAEINPROGRESS) {
    return MBEDTLS_ERR_SSL_WANT_READ;
  }
  return MBEDTLS_ERR_NET_RECV_FAILED;
#else
  int fd = (int) (intptr_t) context;
  ssize_t received = recv(fd, buffer, length, 0);
  if (received >= 0) {
    return (int) received;
  }
  if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
    return MBEDTLS_ERR_SSL_WANT_READ;
  }
  return MBEDTLS_ERR_NET_RECV_FAILED;
#endif
}

static inline int mt_tls_mbed_has_certs(const mbedtls_x509_crt* chain) {
  return chain != NULL && chain->version != 0;
}

static inline int mt_tls_load_verify_paths(mbedtls_x509_crt* chain, mt_tls_error* out_error) {
  const char* cert_file = mt_tls_env_or_null("SSL_CERT_FILE");
  const char* cert_dir = mt_tls_env_or_null("SSL_CERT_DIR");
  if (cert_file != NULL || cert_dir != NULL) {
    if (cert_file != NULL) {
      int status = mbedtls_x509_crt_parse_file(chain, cert_file);
      if (status < 0) {
        return mt_tls_set_mbed_error(out_error, status, "tls connect failed", status);
      }
    }
    if (cert_dir != NULL) {
      int status = mbedtls_x509_crt_parse_path(chain, cert_dir);
      if (status < 0) {
        return mt_tls_set_mbed_error(out_error, status, "tls connect failed", status);
      }
    }
    if (!mt_tls_mbed_has_certs(chain)) {
      return mt_tls_set_message(out_error, -1, "tls connect failed", "no CA certificates loaded from SSL_CERT_FILE or SSL_CERT_DIR");
    }
    return 0;
  }

#if defined(_WIN32)
  HCERTSTORE store = CertOpenSystemStoreA(0, "ROOT");
  if (store != NULL) {
    PCCERT_CONTEXT certificate = NULL;
    while ((certificate = CertEnumCertificatesInStore(store, certificate)) != NULL) {
      if (certificate->pbCertEncoded != NULL && certificate->cbCertEncoded > 0) {
        (void) mbedtls_x509_crt_parse_der(
            chain, certificate->pbCertEncoded, certificate->cbCertEncoded);
      }
    }
    CertCloseStore(store, 0);
    if (mt_tls_mbed_has_certs(chain)) {
      return 0;
    }
  }
  return mt_tls_set_message(
      out_error,
      -1,
      "tls connect failed",
      "no CA certificates found in the Windows ROOT store (set SSL_CERT_FILE or SSL_CERT_DIR)");
#else
  static const char* const default_dirs[] = {
      "/apex/com.android.conscrypt/cacerts",
      "/system/etc/security/cacerts",
      "/etc/security/cacerts",
      "/etc/ssl/certs",
  };
  for (size_t index = 0; index < sizeof(default_dirs) / sizeof(default_dirs[0]); index++) {
    if (access(default_dirs[index], R_OK) != 0) {
      continue;
    }
    (void) mbedtls_x509_crt_parse_path(chain, default_dirs[index]);
    if (mt_tls_mbed_has_certs(chain)) {
      return 0;
    }
  }
  return mt_tls_set_message(
      out_error,
      -1,
      "tls connect failed",
      "no CA certificates found (set SSL_CERT_FILE or SSL_CERT_DIR)");
#endif
}

static inline void mt_tls_client_cleanup(mt_tls_client* client) {
  if (client == NULL) {
    return;
  }
  mbedtls_ssl_free(&client->ssl);
  mbedtls_ssl_config_free(&client->conf);
  mbedtls_x509_crt_free(&client->ca_chain);
  mbedtls_ctr_drbg_free(&client->ctr_drbg);
  mbedtls_entropy_free(&client->entropy);
  memset(client, 0, sizeof(*client));
  free(client);
}

static inline int mt_tls_client_create(const char* host, intptr_t fd, mt_tls_client** out_client, mt_tls_error* out_error) {
  if (out_client != NULL) {
    *out_client = NULL;
  }
  mt_tls_reset_error(out_error);
  if (host == NULL || host[0] == '\0') {
    return mt_tls_set_message(out_error, -1, "tls connect failed", "host is required");
  }
#if defined(_WIN32)
  if (fd == (intptr_t) INVALID_SOCKET) {
#else
  if (fd < 0) {
#endif
    return mt_tls_set_message(out_error, -1, "tls connect failed", "socket fd must be non-negative");
  }

  mt_tls_client* client = (mt_tls_client*) calloc(1, sizeof(mt_tls_client));
  if (client == NULL) {
    return mt_tls_set_message(out_error, -1, "tls connect failed", "out of memory");
  }
  client->fd = fd;
  mbedtls_ssl_init(&client->ssl);
  mbedtls_ssl_config_init(&client->conf);
  mbedtls_x509_crt_init(&client->ca_chain);
  mbedtls_ctr_drbg_init(&client->ctr_drbg);
  mbedtls_entropy_init(&client->entropy);

  static const unsigned char personalization[] = "milk-tea-std-tls";
  int status = mbedtls_ctr_drbg_seed(
      &client->ctr_drbg,
      mbedtls_entropy_func,
      &client->entropy,
      personalization,
      sizeof(personalization) - 1);
  if (status != 0) {
    mt_tls_set_mbed_error(out_error, -1, "tls connect failed", status);
    mt_tls_client_cleanup(client);
    return -1;
  }

  status = mbedtls_ssl_config_defaults(
      &client->conf,
      MBEDTLS_SSL_IS_CLIENT,
      MBEDTLS_SSL_TRANSPORT_STREAM,
      MBEDTLS_SSL_PRESET_DEFAULT);
  if (status != 0) {
    mt_tls_set_mbed_error(out_error, -1, "tls connect failed", status);
    mt_tls_client_cleanup(client);
    return -1;
  }
  mbedtls_ssl_conf_authmode(&client->conf, MBEDTLS_SSL_VERIFY_REQUIRED);
  mbedtls_ssl_conf_min_tls_version(&client->conf, MBEDTLS_SSL_VERSION_TLS1_2);
  mbedtls_ssl_conf_rng(&client->conf, mbedtls_ctr_drbg_random, &client->ctr_drbg);

  status = mt_tls_load_verify_paths(&client->ca_chain, out_error);
  if (status != 0) {
    mt_tls_client_cleanup(client);
    return -1;
  }
  mbedtls_ssl_conf_ca_chain(&client->conf, &client->ca_chain, NULL);

  status = mbedtls_ssl_setup(&client->ssl, &client->conf);
  if (status != 0) {
    mt_tls_set_mbed_error(out_error, -1, "tls connect failed", status);
    mt_tls_client_cleanup(client);
    return -1;
  }
  status = mbedtls_ssl_set_hostname(&client->ssl, host);
  if (status != 0) {
    mt_tls_set_mbed_error(out_error, -1, "tls connect failed", status);
    mt_tls_client_cleanup(client);
    return -1;
  }
  mbedtls_ssl_set_bio(
      &client->ssl,
      (void*) (intptr_t) fd,
      mt_tls_mbed_send,
      mt_tls_mbed_recv,
      NULL);

  if (out_client != NULL) {
    *out_client = client;
  } else {
    mt_tls_client_cleanup(client);
    return mt_tls_set_message(out_error, -1, "tls connect failed", "missing output client");
  }
  return 0;
}

static inline int mt_tls_map_nonblocking_status(int status, const char* prefix, mt_tls_error* out_error) {
  if (status == 0) {
    return 0;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_READ) {
    return 1;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_WRITE) {
    return 2;
  }
  mt_tls_set_mbed_error(out_error, status, prefix, status);
  return -1;
}

static inline int mt_tls_client_handshake(mt_tls_client* client, mt_tls_error* out_error) {
  mt_tls_reset_error(out_error);
  if (client == NULL) {
    return mt_tls_set_message(out_error, -1, "tls connect failed", "tls client is released");
  }
  int status = mbedtls_ssl_handshake(&client->ssl);
  if (status == 0) {
    return 0;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_READ || status == MBEDTLS_ERR_SSL_WANT_WRITE) {
    return mt_tls_map_nonblocking_status(status, "tls connect failed", out_error);
  }
  if (status == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED) {
    uint32_t flags = mbedtls_ssl_get_verify_result(&client->ssl);
    char info[256];
    if (mbedtls_x509_crt_verify_info(info, sizeof(info), "", flags) > 0) {
      size_t length = strlen(info);
      while (length > 0 && (info[length - 1] == '\n' || info[length - 1] == '\r')) {
        info[--length] = '\0';
      }
      return mt_tls_set_message(out_error, status, "tls connect failed", info);
    }
  }
  return mt_tls_set_mbed_error(out_error, status, "tls connect failed", status);
}

static inline int mt_tls_client_write(mt_tls_client* client, const uint8_t* data, uintptr_t len, uintptr_t* out_written, mt_tls_error* out_error) {
  if (out_written != NULL) {
    *out_written = 0;
  }
  mt_tls_reset_error(out_error);
  if (client == NULL) {
    return mt_tls_set_message(out_error, -1, "tls write failed", "tls client is released");
  }
  if (len != 0 && data == NULL) {
    return mt_tls_set_message(out_error, -1, "tls write failed", "missing write buffer");
  }
  if (len == 0) {
    return 0;
  }
  int status = mbedtls_ssl_write(&client->ssl, data, (size_t) len);
  if (status > 0) {
    if (out_written != NULL) {
      *out_written = (uintptr_t) status;
    }
    return 0;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_READ) {
    return 1;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_WRITE) {
    return 2;
  }
  if (status == 0) {
    return 3;
  }
  return mt_tls_set_mbed_error(out_error, status, "tls write failed", status);
}

static inline int mt_tls_client_read(mt_tls_client* client, uint8_t* buffer, uintptr_t capacity, uintptr_t* out_read, mt_tls_error* out_error) {
  if (out_read != NULL) {
    *out_read = 0;
  }
  mt_tls_reset_error(out_error);
  if (client == NULL) {
    return mt_tls_set_message(out_error, -1, "tls read failed", "tls client is released");
  }
  if (capacity == 0) {
    return mt_tls_set_message(out_error, -1, "tls read failed", "read capacity must be greater than zero");
  }
  if (buffer == NULL) {
    return mt_tls_set_message(out_error, -1, "tls read failed", "missing read buffer");
  }
  int status = mbedtls_ssl_read(&client->ssl, buffer, (size_t) capacity);
  if (status > 0) {
    if (out_read != NULL) {
      *out_read = (uintptr_t) status;
    }
    return 0;
  }
  if (status == 0 || status == MBEDTLS_ERR_SSL_CONN_EOF || status == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) {
    return 3;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_READ) {
    return 1;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_WRITE) {
    return 2;
  }
  return mt_tls_set_mbed_error(out_error, status, "tls read failed", status);
}

static inline int mt_tls_client_shutdown(mt_tls_client* client, mt_tls_error* out_error) {
  mt_tls_reset_error(out_error);
  if (client == NULL) {
    return mt_tls_set_message(out_error, -1, "tls shutdown failed", "tls client is released");
  }
  int status = mbedtls_ssl_close_notify(&client->ssl);
  if (status == 0) {
    return 0;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_READ) {
    return 1;
  }
  if (status == MBEDTLS_ERR_SSL_WANT_WRITE) {
    return 2;
  }
  return mt_tls_set_mbed_error(out_error, status, "tls shutdown failed", status);
}

static inline void mt_tls_client_release(mt_tls_client* client) {
  mt_tls_client_cleanup(client);
}

static inline int mt_tls_grow_buffer(uint8_t** data, size_t* capacity, size_t minimum_capacity, mt_tls_error* out_error) {
  size_t next_capacity = *capacity == 0 ? 4096 : *capacity;
  while (next_capacity < minimum_capacity) {
    if (next_capacity > SIZE_MAX / 2) {
      if (next_capacity >= minimum_capacity) {
        break;
      }
      return mt_tls_set_message(out_error, -1, "tls read failed", "response exceeds addressable memory");
    }
    next_capacity *= 2;
  }
  uint8_t* resized = (uint8_t*) realloc(*data, next_capacity);
  if (resized == NULL) {
    return mt_tls_set_message(out_error, -1, "tls read failed", "out of memory");
  }
  *data = resized;
  *capacity = next_capacity;
  return 0;
}

static inline int mt_tls_exchange_impl(const char* host, int port, const uint8_t* request_data, uintptr_t request_len, mt_tls_bytes* out_response, mt_tls_error* out_error) {
  mt_tls_reset_bytes(out_response);
  mt_tls_reset_error(out_error);
  if (host == NULL || host[0] == '\0') {
    return mt_tls_set_message(out_error, -1, "tls connect failed", "host is required");
  }
  if (port <= 0 || port > 65535) {
    return mt_tls_set_message(out_error, -1, "tls connect failed", "port must be between 1 and 65535");
  }
  if (request_len != 0 && request_data == NULL) {
    return mt_tls_set_message(out_error, -1, "tls write failed", "missing request data");
  }

  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  struct addrinfo* addresses = NULL;
  char service[16];
  snprintf(service, sizeof(service), "%d", port);
  int status = getaddrinfo(host, service, &hints, &addresses);
  if (status != 0) {
    return mt_tls_set_message(out_error, status, "tls connect failed", gai_strerror(status));
  }

#if defined(_WIN32)
  SOCKET fd = INVALID_SOCKET;
#else
  int fd = -1;
#endif
  int last_errno = 0;
  for (struct addrinfo* current = addresses; current != NULL; current = current->ai_next) {
    fd = socket(current->ai_family, current->ai_socktype, current->ai_protocol);
#if defined(_WIN32)
    if (fd == INVALID_SOCKET) {
      last_errno = WSAGetLastError();
      continue;
    }
    if (connect(fd, current->ai_addr, (int) current->ai_addrlen) == 0) {
      break;
    }
    last_errno = WSAGetLastError();
    closesocket(fd);
    fd = INVALID_SOCKET;
#else
    if (fd < 0) {
      last_errno = errno;
      continue;
    }
    if (connect(fd, current->ai_addr, current->ai_addrlen) == 0) {
      break;
    }
    last_errno = errno;
    close(fd);
    fd = -1;
#endif
  }
  freeaddrinfo(addresses);
#if defined(_WIN32)
  if (fd == INVALID_SOCKET) {
#else
  if (fd < 0) {
#endif
    return mt_tls_set_errno_error(out_error, last_errno, "tls connect failed");
  }

  mt_tls_client* client = NULL;
  if (mt_tls_client_create(host, (intptr_t) fd, &client, out_error) != 0) {
#if defined(_WIN32)
    closesocket(fd);
#else
    close(fd);
#endif
    return out_error == NULL ? -1 : out_error->code;
  }

  int connect_status = mt_tls_client_handshake(client, out_error);
  if (connect_status != 0) {
    mt_tls_client_release(client);
#if defined(_WIN32)
    closesocket(fd);
#else
    close(fd);
#endif
    return out_error == NULL ? -1 : out_error->code;
  }

  uintptr_t offset = 0;
  while (offset < request_len) {
    uintptr_t written = 0;
    int write_status = mt_tls_client_write(
        client,
        request_data + offset,
        request_len - offset,
        &written,
        out_error);
    if (write_status == 0 && written > 0) {
      offset += written;
      continue;
    }
    mt_tls_client_release(client);
#if defined(_WIN32)
    closesocket(fd);
#else
    close(fd);
#endif
    return out_error == NULL ? -1 : out_error->code;
  }

  uint8_t* response_data = NULL;
  size_t response_len = 0;
  size_t response_capacity = 0;
  for (;;) {
    if (response_capacity - response_len < 2048) {
      if (mt_tls_grow_buffer(&response_data, &response_capacity, response_len + 4096, out_error) != 0) {
        free(response_data);
        mt_tls_client_release(client);
#if defined(_WIN32)
        closesocket(fd);
#else
        close(fd);
#endif
        return out_error == NULL ? -1 : out_error->code;
      }
    }
    size_t available = response_capacity - response_len;
    size_t chunk = available > 16384 ? 16384 : available;
    uintptr_t read_count = 0;
    int read_status = mt_tls_client_read(client, response_data + response_len, chunk, &read_count, out_error);
    if (read_status == 0) {
      response_len += (size_t) read_count;
      continue;
    }
    if (read_status == 3) {
      break;
    }
    free(response_data);
    mt_tls_client_release(client);
#if defined(_WIN32)
    closesocket(fd);
#else
    close(fd);
#endif
    return out_error == NULL ? -1 : out_error->code;
  }

  mt_tls_client_release(client);
#if defined(_WIN32)
  closesocket(fd);
#else
  close(fd);
#endif
  if (response_len == 0) {
    free(response_data);
    response_data = NULL;
  }
  out_response->data = response_data;
  out_response->len = (uintptr_t) response_len;
  return 0;
}

static inline int mt_tls_exchange(const char* host, int port, const uint8_t* request_data, uintptr_t request_len, mt_tls_bytes* out_response, mt_tls_error* out_error) {
#if defined(_WIN32)
  WSADATA wsa_data;
  int startup_status = WSAStartup(MAKEWORD(2, 2), &wsa_data);
  if (startup_status != 0) {
    mt_tls_reset_bytes(out_response);
    mt_tls_reset_error(out_error);
    char detail[64];
    snprintf(detail, sizeof(detail), "WSAStartup failed with error %d", startup_status);
    return mt_tls_set_message(out_error, startup_status, "tls connect failed", detail);
  }
  int result = mt_tls_exchange_impl(host, port, request_data, request_len, out_response, out_error);
  WSACleanup();
  return result;
#else
  return mt_tls_exchange_impl(host, port, request_data, request_len, out_response, out_error);
#endif
}

#endif
