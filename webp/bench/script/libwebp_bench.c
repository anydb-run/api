#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "webp/decode.h"
#include "webp/demux.h"
#include "webp/encode.h"
#include "webp/mux.h"

static double now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint8_t* gen_photo_rgb(int w, int h) {
  uint8_t* out = (uint8_t*)malloc((size_t)w * h * 3);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      int o = (y * w + x) * 3;
      int nx = x * 255 / (w - 1);
      int ny = y * 255 / (h - 1);
      int rip = ((x * 5 + y * 3) & 63) - 32;
      int wave = ((x ^ (y * 2)) & 31) - 16;
      int r = nx + (rip >> 2);
      int g = (nx + ny) / 2 + (wave >> 2);
      int b = ny - (rip >> 2) + 40;
      if (r < 0) r = 0; else if (r > 255) r = 255;
      if (g < 0) g = 0; else if (g > 255) g = 255;
      if (b < 0) b = 0; else if (b > 255) b = 255;
      out[o] = (uint8_t)r;
      out[o + 1] = (uint8_t)g;
      out[o + 2] = (uint8_t)b;
    }
  }
  return out;
}

static uint8_t* gen_ui_rgba(int w, int h) {
  uint8_t* out = (uint8_t*)malloc((size_t)w * h * 4);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      int o = (y * w + x) * 4;
      int card = x >= 40 && x < w - 40 && y >= 32 && y < h - 32;
      int badge = x >= 80 && x < 220 && y >= 80 && y < 160;
      int shadow = x >= 48 && x < w - 32 && y >= 40 && y < h - 24 && !card;
      if (badge) {
        out[o] = (uint8_t)((30 + (x - 80)) & 255);
        out[o + 1] = (uint8_t)((140 + (y - 80)) & 255);
        out[o + 2] = 0xe8;
        out[o + 3] = 0xff;
      } else if (card) {
        if (y < 88) {
          out[o] = (uint8_t)(24 + x * 40 / w);
          out[o + 1] = 0x3c;
          out[o + 2] = 0x68;
          out[o + 3] = 0xff;
        } else {
          out[o] = 0xf4;
          out[o + 1] = 0xf6;
          out[o + 2] = 0xfa;
          out[o + 3] = 0xff;
        }
      } else if (shadow) {
        out[o] = 0x10;
        out[o + 1] = 0x14;
        out[o + 2] = 0x20;
        out[o + 3] = 0x80;
      } else {
        out[o] = 0;
        out[o + 1] = 0;
        out[o + 2] = 0;
        out[o + 3] = 0;
      }
    }
  }
  return out;
}

static uint8_t** gen_anim_lossy_frames(int w, int h, int count) {
  uint8_t** frames = (uint8_t**)malloc((size_t)count * sizeof(uint8_t*));
  for (int f = 0; f < count; f++) {
    uint8_t* buf = (uint8_t*)malloc((size_t)w * h * 3);
    int cx = 60 + f * 18;
    int cy = 70 + ((f * 13) % 140);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        int o = (y * w + x) * 3;
        int r = 10 + y * 45 / h;
        int g = 18 + x * 40 / w;
        int b = 40 + (x + y) * 50 / (w + h);
        int dx = x - cx;
        int dy = y - cy;
        int d2 = dx * dx + dy * dy;
        if (d2 < 900) {
          int glow = (900 - d2) * 180 / 900;
          r += glow;
          g += glow >> 1;
          b += glow >> 2;
        }
        if (r > 255) r = 255;
        if (g > 255) g = 255;
        if (b > 255) b = 255;
        buf[o] = (uint8_t)r;
        buf[o + 1] = (uint8_t)g;
        buf[o + 2] = (uint8_t)b;
      }
    }
    frames[f] = buf;
  }
  return frames;
}

static uint8_t** gen_anim_lossless_frames(int w, int h, int count) {
  uint8_t** frames = (uint8_t**)malloc((size_t)count * sizeof(uint8_t*));
  for (int f = 0; f < count; f++) {
    uint8_t* buf = (uint8_t*)malloc((size_t)w * h * 4);
    int sx = 20 + f * 10;
    int sy = 24 + f * 6;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        int o = (y * w + x) * 4;
        int in_sprite = x >= sx && x < sx + 32 && y >= sy && y < sy + 28;
        if (in_sprite) {
          buf[o] = 0xff;
          buf[o + 1] = (uint8_t)((60 + f * 20) & 255);
          buf[o + 2] = 0x40;
          buf[o + 3] = 0xff;
        } else {
          int checker = (((x >> 4) ^ (y >> 4)) & 1) == 0;
          buf[o] = checker ? 0x20 : 0x2a;
          buf[o + 1] = checker ? 0x30 : 0x3c;
          buf[o + 2] = checker ? 0x50 : 0x62;
          buf[o + 3] = 0xff;
        }
      }
    }
    frames[f] = buf;
  }
  return frames;
}

static double psnr_buf(const uint8_t* a, const uint8_t* b, int n, int bpp) {
  double sse = 0.0;
  int cnt = 0;
  for (int i = 0; i < n; i++) {
    if (bpp == 4 && (i & 3) == 3) continue;
    int d = (int)a[i] - (int)b[i];
    sse += (double)(d * d);
    cnt++;
  }
  if (sse == 0.0) return 99.0;
  return 10.0 * log10(255.0 * 255.0 / (sse / (double)cnt));
}

static int cmp_double(const void* a, const void* b) {
  double da = *(const double*)a;
  double db = *(const double*)b;
  return (da > db) - (da < db);
}

static size_t encode_static(const uint8_t* pix, int w, int h, int is_rgba,
                            int lossless, float quality, int method,
                            uint8_t** out_buf) {
  WebPConfig cfg;
  WebPPicture pic;
  WebPMemoryWriter wrt;
  WebPConfigInit(&cfg);
  cfg.lossless = lossless;
  cfg.exact = lossless ? 1 : 0;
  cfg.quality = quality;
  cfg.method = method;
  cfg.thread_level = 0;
  WebPPictureInit(&pic);
  pic.use_argb = 1;
  pic.width = w;
  pic.height = h;
  if (is_rgba) {
    WebPPictureImportRGBA(&pic, pix, w * 4);
  } else {
    WebPPictureImportRGB(&pic, pix, w * 3);
  }
  WebPMemoryWriterInit(&wrt);
  pic.writer = WebPMemoryWrite;
  pic.custom_ptr = &wrt;
  if (!WebPEncode(&cfg, &pic)) {
    fprintf(stderr, "WebPEncode failed: %d\n", pic.error_code);
    exit(1);
  }
  WebPPictureFree(&pic);
  *out_buf = wrt.mem;
  return wrt.size;
}

static size_t encode_anim(uint8_t* const* frames, int count, int w, int h,
                          int is_rgba, int lossless, float quality, int method,
                          int dur_ms, int minimize_size, uint8_t** out_buf) {
  WebPAnimEncoderOptions opts;
  WebPAnimEncoderOptionsInit(&opts);
  opts.minimize_size = minimize_size;
  opts.allow_mixed = 0;
  WebPAnimEncoder* enc = WebPAnimEncoderNew(w, h, &opts);
  WebPConfig cfg;
  WebPConfigInit(&cfg);
  cfg.lossless = lossless;
  cfg.exact = lossless ? 1 : 0;
  cfg.quality = quality;
  cfg.method = method;
  int ts = 0;
  for (int i = 0; i < count; i++) {
    WebPPicture pic;
    WebPPictureInit(&pic);
    pic.use_argb = 1;
    pic.width = w;
    pic.height = h;
    if (is_rgba) {
      WebPPictureImportRGBA(&pic, frames[i], w * 4);
    } else {
      WebPPictureImportRGB(&pic, frames[i], w * 3);
    }
    WebPAnimEncoderAdd(enc, &pic, ts, &cfg);
    WebPPictureFree(&pic);
    ts += dur_ms;
  }
  WebPAnimEncoderAdd(enc, NULL, ts, NULL);
  WebPData data;
  WebPDataInit(&data);
  WebPAnimEncoderAssemble(enc, &data);
  WebPAnimEncoderDelete(enc);
  *out_buf = (uint8_t*)data.bytes;
  return data.size;
}

static double psnr_rgb_vs_rgba(const uint8_t* rgb, const uint8_t* rgba, int px_cnt) {
  double sse = 0.0;
  for (int i = 0; i < px_cnt; i++) {
    int dr = (int)rgb[i * 3] - (int)rgba[i * 4];
    int dg = (int)rgb[i * 3 + 1] - (int)rgba[i * 4 + 1];
    int db = (int)rgb[i * 3 + 2] - (int)rgba[i * 4 + 2];
    sse += (double)(dr * dr + dg * dg + db * db);
  }
  if (sse == 0.0) return 99.0;
  return 10.0 * log10(255.0 * 255.0 / (sse / (double)(px_cnt * 3)));
}

static int decode_anim_all(const uint8_t* data, size_t size, int is_rgba) {
  (void)is_rgba;
  WebPData wdata = {data, size};
  WebPAnimDecoderOptions dec_opts;
  WebPAnimDecoderOptionsInit(&dec_opts);
  dec_opts.color_mode = MODE_RGBA;
  WebPAnimDecoder* dec = WebPAnimDecoderNew(&wdata, &dec_opts);
  if (!dec) return -1;
  WebPAnimInfo info;
  WebPAnimDecoderGetInfo(dec, &info);
  int sum = 0;
  int bpp = is_rgba ? 4 : 3;
  uint8_t* buf = NULL;
  int ts = 0;
  while (WebPAnimDecoderGetNext(dec, &buf, &ts)) {
    sum += (int)(info.canvas_width * info.canvas_height) * bpp;
  }
  WebPAnimDecoderDelete(dec);
  return sum;
}

typedef struct {
  double enc_us;
  double dec_us;
  size_t size;
  double psnr;
} Metric;

static Metric bench_static(const char* id, const uint8_t* pix, int w, int h,
                           int is_rgba, int lossless, float quality,
                           int method) {
  (void)id;
  uint8_t* tmp = NULL;
  size_t sz = encode_static(pix, w, h, is_rgba, lossless, quality, method, &tmp);

  int bpp = is_rgba ? 4 : 3;
  int out_w = 0, out_h = 0;
  uint8_t* dec_px = is_rgba ? WebPDecodeRGBA(tmp, sz, &out_w, &out_h)
                            : WebPDecodeRGB(tmp, sz, &out_w, &out_h);
  double psnr = psnr_buf(pix, dec_px, w * h * bpp, bpp);
  WebPFree(dec_px);

  double enc_samples[9];
  for (int s = 0; s < 9; s++) {
    int iters = 3;
    double t0 = now_us();
    for (int k = 0; k < iters; k++) {
      uint8_t* b = NULL;
      encode_static(pix, w, h, is_rgba, lossless, quality, method, &b);
      WebPFree(b);
    }
    enc_samples[s] = (now_us() - t0) / iters;
  }
  qsort(enc_samples, 9, sizeof(double), cmp_double);

  double dec_samples[9];
  for (int s = 0; s < 9; s++) {
    int iters = 5;
    double t0 = now_us();
    for (int k = 0; k < iters; k++) {
      int dw = 0, dh = 0;
      uint8_t* d = is_rgba ? WebPDecodeRGBA(tmp, sz, &dw, &dh)
                           : WebPDecodeRGB(tmp, sz, &dw, &dh);
      WebPFree(d);
    }
    dec_samples[s] = (now_us() - t0) / iters;
  }
  qsort(dec_samples, 9, sizeof(double), cmp_double);
  WebPFree(tmp);
  Metric m = {enc_samples[4], dec_samples[4], sz, psnr};
  return m;
}

static Metric bench_anim(uint8_t* const* frames, int count, int w, int h,
                         int is_rgba, int lossless, float quality, int method,
                         int dur_ms, int minimize_size) {
  uint8_t* tmp = NULL;
  size_t sz = encode_anim(frames, count, w, h, is_rgba, lossless, quality,
                          method, dur_ms, minimize_size, &tmp);

  WebPData wdata = {tmp, sz};
  WebPAnimDecoderOptions dec_opts;
  WebPAnimDecoderOptionsInit(&dec_opts);
  dec_opts.color_mode = MODE_RGBA;
  WebPAnimDecoder* dec = WebPAnimDecoderNew(&wdata, &dec_opts);
  uint8_t* buf = NULL;
  int ts = 0;
  WebPAnimDecoderGetNext(dec, &buf, &ts);
  int bpp = is_rgba ? 4 : 3;
  double psnr = (bpp == 4) ? psnr_buf(frames[0], buf, w * h * 4, 4)
                           : psnr_rgb_vs_rgba(frames[0], buf, w * h);
  WebPAnimDecoderDelete(dec);

  double enc_samples[9];
  for (int s = 0; s < 9; s++) {
    double t0 = now_us();
    uint8_t* b = NULL;
    encode_anim(frames, count, w, h, is_rgba, lossless, quality, method, dur_ms,
                minimize_size, &b);
    enc_samples[s] = now_us() - t0;
    WebPFree(b);
  }
  qsort(enc_samples, 9, sizeof(double), cmp_double);

  double dec_samples[9];
  for (int s = 0; s < 9; s++) {
    int iters = 3;
    double t0 = now_us();
    for (int k = 0; k < iters; k++) {
      decode_anim_all(tmp, sz, is_rgba);
    }
    dec_samples[s] = (now_us() - t0) / iters;
  }
  qsort(dec_samples, 9, sizeof(double), cmp_double);
  WebPFree(tmp);
  Metric m = {enc_samples[4], dec_samples[4], sz, psnr};
  return m;
}

static void print_hex_line(const char* name, const uint8_t* data, size_t n) {
  printf("%s ", name);
  for (size_t i = 0; i < n; i++) printf("%02x", data[i]);
  printf("\n");
}

static uint8_t* hex_decode(const char* hex, size_t* out_len) {
  size_t len = strlen(hex) / 2;
  uint8_t* buf = (uint8_t*)malloc(len);
  for (size_t i = 0; i < len; i++) {
    unsigned int v = 0;
    sscanf(hex + i * 2, "%2x", &v);
    buf[i] = (uint8_t)v;
  }
  *out_len = len;
  return buf;
}

static uint8_t* read_file_bytes(const char* path, size_t* out_len) {
  FILE* f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  long len = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t* buf = (uint8_t*)malloc((size_t)len);
  size_t got = fread(buf, 1, (size_t)len, f);
  fclose(f);
  *out_len = got;
  return buf;
}

int main(int argc, char** argv) {
  int w = 512, h = 384;
  if (argc >= 2 && strcmp(argv[1], "--dump") == 0) {
    uint8_t* photo = gen_photo_rgb(w, h);
    uint8_t* photo_sm = gen_photo_rgb(256, 192);
    uint8_t* ui = gen_ui_rgba(w, h);
    uint8_t** anim_l = gen_anim_lossy_frames(318, 318, 12);
    uint8_t** anim_ll = gen_anim_lossless_frames(128, 128, 8);
    uint8_t* b = NULL;
    size_t sz = 0;
    sz = encode_static(photo, w, h, 0, 0, 75.0f, 1, &b);
    print_hex_line("photo_512x384_lossy", b, sz); WebPFree(b);
    sz = encode_static(photo_sm, 256, 192, 0, 1, 100.0f, 1, &b);
    print_hex_line("photo_256x192_lossless", b, sz); WebPFree(b);
    sz = encode_static(ui, w, h, 1, 0, 80.0f, 1, &b);
    print_hex_line("ui_512x384_rgba_lossy", b, sz); WebPFree(b);
    sz = encode_static(ui, w, h, 1, 1, 100.0f, 1, &b);
    print_hex_line("ui_512x384_rgba_lossless", b, sz); WebPFree(b);
    sz = encode_anim(anim_l, 12, 318, 318, 0, 0, 35.0f, 1, 80, 0, &b);
    print_hex_line("anim_318x318x12_lossy", b, sz); WebPFree(b);
    sz = encode_anim(anim_ll, 8, 128, 128, 1, 1, 100.0f, 1, 60, 1, &b);
    print_hex_line("anim_128x128x8_lossless", b, sz); WebPFree(b);
    return 0;
  }
  if (argc >= 4 &&
      (strcmp(argv[1], "--verify") == 0 || strcmp(argv[1], "--verify-file") == 0)) {
    const char* id = argv[2];
    size_t sz = 0;
    uint8_t* raw = strcmp(argv[1], "--verify-file") == 0
                       ? read_file_bytes(argv[3], &sz)
                       : hex_decode(argv[3], &sz);
    if (!raw) return 2;
    if (strcmp(id, "photo_512x384_lossy") == 0) {
      int dw = 0, dh = 0;
      uint8_t* px = WebPDecodeRGB(raw, sz, &dw, &dh);
      if (!px || dw != 512 || dh != 384) return 2;
      uint8_t* ref = gen_photo_rgb(512, 384);
      double p = psnr_buf(ref, px, 512 * 384 * 3, 3);
      printf("OK %s psnr=%.2f\n", id, p);
      if (p < 30.0) return 3;
    } else if (strcmp(id, "photo_512x384_lossless") == 0) {
      int dw = 0, dh = 0;
      uint8_t* px = WebPDecodeRGB(raw, sz, &dw, &dh);
      if (!px || dw != 512 || dh != 384) return 2;
      uint8_t* ref = gen_photo_rgb(512, 384);
      if (memcmp(ref, px, 512 * 384 * 3) != 0) return 3;
      printf("OK %s exact=1\n", id);
    } else if (strcmp(id, "ui_512x384_rgba_lossy") == 0) {
      int dw = 0, dh = 0;
      uint8_t* px = WebPDecodeRGBA(raw, sz, &dw, &dh);
      if (!px || dw != 512 || dh != 384) return 2;
      uint8_t* ref = gen_ui_rgba(512, 384);
      for (int i = 0; i < 512 * 384; i++) {
        if (px[i * 4 + 3] != ref[i * 4 + 3]) return 4;
      }
      double p = psnr_buf(ref, px, 512 * 384 * 4, 4);
      printf("OK %s psnr=%.2f alpha_exact=1\n", id, p);
      if (p < 26.0) return 3;
    } else if (strcmp(id, "ui_512x384_rgba_lossless") == 0) {
      int dw = 0, dh = 0;
      uint8_t* px = WebPDecodeRGBA(raw, sz, &dw, &dh);
      if (!px || dw != 512 || dh != 384) return 2;
      uint8_t* ref = gen_ui_rgba(512, 384);
      if (memcmp(ref, px, 512 * 384 * 4) != 0) return 3;
      printf("OK %s exact=1\n", id);
    } else if (strcmp(id, "anim_318x318x12_lossy") == 0 ||
               strcmp(id, "captcha_318x318x12") == 0) {
      WebPData wd = {raw, sz};
      WebPAnimDecoderOptions opt;
      WebPAnimDecoderOptionsInit(&opt);
      opt.color_mode = MODE_RGBA;
      WebPAnimDecoder* dec = WebPAnimDecoderNew(&wd, &opt);
      if (!dec) return 2;
      WebPAnimInfo info;
      WebPAnimDecoderGetInfo(dec, &info);
      if (info.canvas_width != 318 || info.canvas_height != 318 ||
          info.frame_count != 12) return 3;
      int cnt = 0, ts = 0;
      uint8_t* buf = NULL;
      while (WebPAnimDecoderGetNext(dec, &buf, &ts)) cnt++;
      if (cnt != 12) return 4;
      printf("OK %s frames=%d ts=%d\n", id, cnt, ts);
      WebPAnimDecoderDelete(dec);
    } else if (strcmp(id, "anim_128x128x8_lossless") == 0) {
      WebPData wd = {raw, sz};
      WebPAnimDecoderOptions opt;
      WebPAnimDecoderOptionsInit(&opt);
      opt.color_mode = MODE_RGBA;
      WebPAnimDecoder* dec = WebPAnimDecoderNew(&wd, &opt);
      if (!dec) return 2;
      uint8_t** refs = gen_anim_lossless_frames(128, 128, 8);
      int cnt = 0, ts = 0;
      uint8_t* buf = NULL;
      while (WebPAnimDecoderGetNext(dec, &buf, &ts)) {
        if (memcmp(refs[cnt], buf, 128 * 128 * 4) != 0) return 5;
        cnt++;
      }
      if (cnt != 8) return 4;
      printf("OK %s frames=8 exact=1\n", id);
      WebPAnimDecoderDelete(dec);
    } else {
      return 6;
    }
    return 0;
  }

  uint8_t* photo = gen_photo_rgb(w, h);
  uint8_t* ui = gen_ui_rgba(w, h);
  uint8_t** anim_l = gen_anim_lossy_frames(318, 318, 12);
  uint8_t** anim_ll = gen_anim_lossless_frames(128, 128, 8);

  Metric m1 = bench_static("photo_512x384_lossy", photo, w, h, 0, 0, 75.0f, 1);
  Metric m2 = bench_static("photo_512x384_lossless", photo, w, h, 0, 1, 100.0f, 1);
  Metric m3 = bench_static("ui_512x384_rgba_lossy", ui, w, h, 1, 0, 80.0f, 1);
  Metric m4 = bench_static("ui_512x384_rgba_lossless", ui, w, h, 1, 1, 100.0f, 1);
  Metric m5 = bench_anim(anim_l, 12, 318, 318, 0, 0, 35.0f, 1, 80, 0);
  Metric m6 = bench_anim(anim_ll, 8, 128, 128, 1, 1, 100.0f, 1, 60, 1);

  printf("{\"benchmarks\":[\n");
  printf("  {\"id\":\"photo_512x384_lossy\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f},\n", m1.enc_us, m1.dec_us, m1.size, m1.psnr);
  printf("  {\"id\":\"photo_512x384_lossless\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f},\n", m2.enc_us, m2.dec_us, m2.size, m2.psnr);
  printf("  {\"id\":\"ui_512x384_rgba_lossy\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f},\n", m3.enc_us, m3.dec_us, m3.size, m3.psnr);
  printf("  {\"id\":\"ui_512x384_rgba_lossless\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f},\n", m4.enc_us, m4.dec_us, m4.size, m4.psnr);
  printf("  {\"id\":\"anim_318x318x12_lossy\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f},\n", m5.enc_us, m5.dec_us, m5.size, m5.psnr);
  printf("  {\"id\":\"anim_128x128x8_lossless\",\"enc_us\":%.2f,\"dec_us\":%.2f,\"size\":%zu,\"psnr\":%.2f}\n", m6.enc_us, m6.dec_us, m6.size, m6.psnr);
  printf("]}\n");
  return 0;
}
