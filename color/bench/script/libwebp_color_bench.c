#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <webp/encode.h>

static double now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

typedef int (*bench_fn)(void *ctx);

static int cmp_double(const void *a, const void *b) {
  double da = *(const double *)a, db = *(const double *)b;
  return (da > db) - (da < db);
}

static double run_median_us(bench_fn fn, void *ctx, int *sink_out) {
  int sink = fn(ctx);
  int iters = 1;
  double cal = now_us();
  while (now_us() - cal < 20000.0 && iters < 2048) {
    sink ^= fn(ctx);
    iters++;
  }
  double samples[7];
  for (int s = 0; s < 7; s++) {
    double t0 = now_us();
    for (int i = 0; i < iters; i++) {
      sink ^= fn(ctx);
    }
    samples[s] = (now_us() - t0) / (double)iters;
  }
  qsort(samples, 7, sizeof(double), cmp_double);
  *sink_out ^= sink;
  return samples[3];
}

typedef struct {
  WebPPicture pic;
  const uint8_t *src;
  uint8_t *dst;
  int w, h, stride;
} Ctx;

static int run_import_rgb(void *p) {
  Ctx *c = (Ctx *)p;
  c->pic.use_argb = 0;
  WebPPictureImportRGB(&c->pic, c->src, c->stride);
  return (int)c->pic.y[0] + (int)c->pic.u[0];
}

static int run_import_rgba(void *p) {
  Ctx *c = (Ctx *)p;
  c->pic.use_argb = 0;
  WebPPictureImportRGBA(&c->pic, c->src, c->stride);
  return (int)c->pic.y[0] + (int)c->pic.u[0];
}

static int run_yuv_rgb(void *p) {
  Ctx *c = (Ctx *)p;
  c->pic.use_argb = 0;
  WebPPictureYUVAToARGB(&c->pic);
  const uint32_t *argb = c->pic.argb;
  uint8_t *dst = c->dst;
  int n = c->w * c->h;
  for (int i = 0; i < n; i++) {
    uint32_t v = argb[i];
    dst[i * 3 + 0] = (uint8_t)(v >> 16);
    dst[i * 3 + 1] = (uint8_t)(v >> 8);
    dst[i * 3 + 2] = (uint8_t)v;
  }
  return (int)dst[0] + (int)dst[c->stride - 1];
}

static int run_yuv_rgba(void *p) {
  Ctx *c = (Ctx *)p;
  c->pic.use_argb = 0;
  WebPPictureYUVAToARGB(&c->pic);
  const uint32_t *argb = c->pic.argb;
  uint8_t *dst = c->dst;
  int n = c->w * c->h;
  for (int i = 0; i < n; i++) {
    uint32_t v = argb[i];
    uint32_t rgba = ((v >> 16) & 0xffu) | (v & 0xff00u) | ((v & 0xffu) << 16) | (v & 0xff000000u);
    memcpy(dst + i * 4, &rgba, 4);
  }
  return (int)dst[0] + (int)dst[c->stride - 2];
}

static uint8_t *make_src(int w, int h, int bpp) {
  int n = w * h * bpp;
  uint8_t *buf = (uint8_t *)malloc((size_t)n);
  for (int i = 0; i < n; i++) buf[i] = (uint8_t)((i * 73 + 19) & 255);
  return buf;
}

int main(void) {
  Ctx c512 = {0}, c1080 = {0};
  WebPPictureInit(&c512.pic);
  c512.pic.width = c512.w = 512;
  c512.pic.height = c512.h = 384;
  c512.stride = 512 * 3;
  c512.src = make_src(512, 384, 3);
  c512.dst = (uint8_t *)malloc((size_t)(512 * 384 * 3));
  WebPPictureAlloc(&c512.pic);

  WebPPictureInit(&c1080.pic);
  c1080.pic.width = c1080.w = 1920;
  c1080.pic.height = c1080.h = 1080;
  c1080.stride = 1920 * 4;
  c1080.src = make_src(1920, 1080, 4);
  c1080.dst = (uint8_t *)malloc((size_t)(1920 * 1080 * 4));
  WebPPictureAlloc(&c1080.pic);

  int sink = 0;
  double enc512 = run_median_us(run_import_rgb, &c512, &sink);
  double enc1080 = run_median_us(run_import_rgba, &c1080, &sink);
  double dec512 = run_median_us(run_yuv_rgb, &c512, &sink);
  double dec1080 = run_median_us(run_yuv_rgba, &c1080, &sink);

  printf("{\"sink\":%d,\"benchmarks\":[", sink);
  printf("{\"id\":\"rgb_to_yuv_512\",\"us\":%.4f,\"bytes\":%d},", enc512, 512 * 384 * 3);
  printf("{\"id\":\"rgba_to_yuv_1080p\",\"us\":%.4f,\"bytes\":%d},", enc1080, 1920 * 1080 * 4);
  printf("{\"id\":\"yuv_to_rgb_512\",\"us\":%.4f,\"bytes\":%d},", dec512, 512 * 384 * 3);
  printf("{\"id\":\"yuv_to_rgba_1080p\",\"us\":%.4f,\"bytes\":%d}", dec1080, 1920 * 1080 * 4);
  printf("]}\n");

  WebPPictureFree(&c512.pic);
  WebPPictureFree(&c1080.pic);
  free((void *)c512.src); free(c512.dst);
  free((void *)c1080.src); free(c1080.dst);
  return 0;
}
