#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <moonbit.h>

#ifdef _WIN32
#include <process.h>
#else
#include <unistd.h>
#endif

static int copy_path(const uint8_t *p, int32_t len, char *out, size_t cap) {
  if (!p || len <= 0 || (size_t)len >= cap) return -1;
  memcpy(out, p, (size_t)len);
  out[len] = '\0';
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_bench_getpid(void) {
#ifdef _WIN32
  return (int32_t)_getpid();
#else
  return (int32_t)getpid();
#endif
}

MOONBIT_FFI_EXPORT
int32_t hio_bench_file_exists(const uint8_t *path, int32_t path_len) {
  char buf[4096];
  if (copy_path(path, path_len, buf, sizeof(buf)) != 0) return 0;
  FILE *f = fopen(buf, "rb");
  if (!f) return 0;
  fclose(f);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t hio_bench_write_file(const uint8_t *path, int32_t path_len,
                             const uint8_t *data, int32_t data_len) {
  char buf[4096];
  char tmp[4104];
  if (copy_path(path, path_len, buf, sizeof(buf)) != 0) return -1;
  snprintf(tmp, sizeof(tmp), "%s.tmp", buf);
  FILE *f = fopen(tmp, "wb");
  if (!f) {
    f = fopen(buf, "wb");
    if (!f) return -1;
    if (data && data_len > 0) {
      if (fwrite(data, 1, (size_t)data_len, f) != (size_t)data_len) {
        fclose(f);
        return -1;
      }
    }
    fclose(f);
    return 0;
  }
  if (data && data_len > 0) {
    if (fwrite(data, 1, (size_t)data_len, f) != (size_t)data_len) {
      fclose(f);
      remove(tmp);
      return -1;
    }
  }
  fclose(f);
  if (rename(tmp, buf) != 0) {
    remove(buf);
    if (rename(tmp, buf) != 0) {
      remove(tmp);
      return -1;
    }
  }
  return 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_bench_read_file(const uint8_t *path, int32_t path_len) {
  char buf[4096];
  if (copy_path(path, path_len, buf, sizeof(buf)) != 0) {
    return moonbit_make_bytes(0, 0);
  }
  FILE *f = fopen(buf, "rb");
  if (!f) return moonbit_make_bytes(0, 0);
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    return moonbit_make_bytes(0, 0);
  }
  long sz = ftell(f);
  if (sz <= 0 || sz > 16 * 1024 * 1024) {
    fclose(f);
    return moonbit_make_bytes(0, 0);
  }
  rewind(f);
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)sz, 0);
  size_t got = fread(out, 1, (size_t)sz, f);
  fclose(f);
  if (got != (size_t)sz) {
    return moonbit_make_bytes(0, 0);
  }
  return out;
}

MOONBIT_FFI_EXPORT
int32_t hio_bench_remove_file(const uint8_t *path, int32_t path_len) {
  char buf[4096];
  if (copy_path(path, path_len, buf, sizeof(buf)) != 0) return -1;
  return remove(buf) == 0 ? 0 : -1;
}

MOONBIT_FFI_EXPORT
void hio_bench_eprintln(const uint8_t *msg, int32_t msg_len) {
  if (msg && msg_len > 0) {
    fwrite(msg, 1, (size_t)msg_len, stderr);
  }
  fputc('\n', stderr);
  fflush(stderr);
}
