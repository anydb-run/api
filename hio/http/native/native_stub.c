#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <moonbit.h>

#ifdef _WIN32
#include <windows.h>
#endif

MOONBIT_FFI_EXPORT int32_t hio_http_native_write_ready_file(
    moonbit_bytes_t path,
    int32_t path_len,
    int32_t port) {
  if (!path || path_len <= 0 || path_len >= 4096) {
    return -1;
  }
  char pbuf[4096];
  char tbuf[4104];
  memcpy(pbuf, path, (size_t)path_len);
  pbuf[path_len] = '\0';
  snprintf(tbuf, sizeof(tbuf), "%s.tmp", pbuf);

  FILE *f = fopen(tbuf, "wb");
  if (!f) {
    f = fopen(pbuf, "wb");
    if (!f) return -1;
    fprintf(f, "%d\n", (int)port);
    fclose(f);
    return 0;
  }
  fprintf(f, "%d\n", (int)port);
  fclose(f);

#ifdef _WIN32
  if (!MoveFileExA(tbuf, pbuf, MOVEFILE_REPLACE_EXISTING)) {
    remove(tbuf);
    FILE *f2 = fopen(pbuf, "wb");
    if (!f2) return -1;
    fprintf(f2, "%d\n", (int)port);
    fclose(f2);
  }
#else
  if (rename(tbuf, pbuf) != 0) {
    remove(tbuf);
    FILE *f2 = fopen(pbuf, "wb");
    if (!f2) return -1;
    fprintf(f2, "%d\n", (int)port);
    fclose(f2);
  }
#endif
  return 0;
}
