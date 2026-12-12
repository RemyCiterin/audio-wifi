#include "fft.h"
#include <stdlib.h>
#include <stdbool.h>

#define TABLE_SIZE 64
static fixed table_rel[TABLE_SIZE];
static fixed table_img[TABLE_SIZE];

void init_fft() {
  for (int i=0; i < TABLE_SIZE; i++) {
    fixed phi = (2 * i * 3.141592653589793f * FIXED_SCALE) / TABLE_SIZE;
    table_rel[i] = fixed_cos(phi);
    table_img[i] = -fixed_sin(phi);

    //printf("phi = %d     table_rel[%d] = %d     table_img[%d] = %d\n",
    //    phi, i, table_rel[i], i, table_img[i]);
  }
}

static inline int log2int(int n) {
  int log = 0;

  while (n != 1) {
    n = n >> 1;
    log++;
  }

  return log;
}

static inline int bit_reverse(int x, int log2n) {
  int r = 0;

  for (int i=0; i < log2n; i++) {
    r = (r << 1) | (x & 1);
    x = x >> 1;
  }

  return r;
}

static inline void twiddle_factor(int k, int n, fixed* rel, fixed* img) {
  if ((n & (n-1)) == 0 && n <= TABLE_SIZE) {
    int index = k * (TABLE_SIZE / n);
    *rel = table_rel[index % TABLE_SIZE];
    *img = table_img[index % TABLE_SIZE];
    return;
  }

  fixed phi = (fixed)(2 * k * 3.141592653589793f * FIXED_SCALE) / n;
  *rel = fixed_cos(phi);
  *img = -fixed_sin(phi);
}

static void fft_core(fixed* rel_buf, fixed* img_buf, unsigned size, bool inverse) {
  int log2size = log2int(size);

  for (int i=0; i < size; i++) {
    int j = bit_reverse(i, log2size);

    if (i < j) {
      fixed tmp_rel = rel_buf[i];
      rel_buf[i] = rel_buf[j];
      rel_buf[j] = tmp_rel;

      fixed tmp_img = img_buf[i];
      img_buf[i] = img_buf[j];
      img_buf[j] = tmp_img;
    }
  }

  for (int stage=1; stage < log2size+1; stage++) {
    int m = 1 << stage;
    int half_m = m >> 1;

    for (int K=0; K < size / m; K++) {
      int k = K * m;

      for (int j=0; j<half_m; j++) {
        int t = k + j;
        int u = t + half_m;
        fixed w_rel, w_img;
        twiddle_factor(j, m, &w_rel, &w_img);
        if (inverse) w_img *= -1;

        fixed tmp_rel = fixed_mul(rel_buf[u], w_rel) - fixed_mul(img_buf[u], w_img);
        fixed tmp_img = fixed_mul(rel_buf[u], w_img) + fixed_mul(img_buf[u], w_rel);
        rel_buf[u] = rel_buf[t] - tmp_rel;
        img_buf[u] = img_buf[t] - tmp_img;
        rel_buf[t] = rel_buf[t] + tmp_rel;
        img_buf[t] = img_buf[t] + tmp_img;
      }
    }
  }
}


void fft(fixed* rel_buf, fixed* img_buf, unsigned size) {
  return fft_core(rel_buf, img_buf, size, false);
}

void ifft(fixed* rel_buf, fixed* img_buf, unsigned size) {
  return fft_core(rel_buf, img_buf, size, true);
}
