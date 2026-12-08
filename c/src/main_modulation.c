#include <fft.h>
#include <stdlib.h>

volatile int *cycle = (volatile int*)0x10000004;
volatile int *instret = (volatile int*)0x10000008;
volatile int *samples = (volatile int*)0x1000000C;

void carrier_generation(fixed *rel, fixed *img);

// Down sampling factor
int down_sampling_factor = 200;

// Number of samples per second
int sample_rate = 44100;

// Frequency of the carrier in Hz
int carrier_freq = 2000;

fixed fft_rel[64];
fixed fft_img[64];

/// Read `down_sampling_factor` samples and return their mean

struct sample_t {
  int16_t rel;
  int16_t img;
};

struct sample_t next_sample() {
    int32_t sample = *samples;
    return *(struct sample_t*)(&sample);
}

void read_sample(fixed *rel, fixed *img) {
  *rel = 0;
  *img = 0;

  for (int i=0; i < down_sampling_factor; i++) {
    struct sample_t sample = next_sample();
    //printf("samples: %d %d\n", (int)sample.rel, (int)sample.img);
    //int carrier_cos, carrier_sin;
    //carrier_generation(&carrier_cos, &carrier_sin);
    //*rel += carrier_cos * sample;
    //*img += carrier_sin * sample;
  }
}

int main() {
  init_fft();
  int cycle0 = *cycle;
  int instret0 = *instret;

  int sample_count = 0;
  fixed rel=0, img=0;

  while (1) {
    read_sample(&rel, &img);
    sample_count += down_sampling_factor;

    int samples_per_second =
      (down_sampling_factor * (int64_t)(25000000) * sample_count) / (*cycle-cycle0);

    printf("speed: %dK/s   sample: %d:  rel: %d   img: %d\n",
        samples_per_second/1000, sample_count, rel, img);

    if (sample_count*down_sampling_factor >= 941000) break;
  }

  //for (int i=0; i < 64; i++) {
  //  fft_rel[i] = fixed_cos((fixed)(2*3.14159*i*FIXED_SCALE)/64);
  //  fft_img[i] = 0;
  //}

  //int cycle0 = *cycle;
  //int instret0 = *instret;
  //fft(fft_rel, fft_img, 64);
  //printf("cycles: %d  instret: %d\n", *cycle-cycle0, *instret-instret0);

  //for (int i=0; i < 64; i++) printf("%d: %d %d\n", i, fft_rel[i], fft_img[i]);
}



///////////////////////////////////////////////////////////////////////////////////////////////////
/// Carrier generation: generate a square signal at a frequency given by carrier_freq and
/// sample_rate
///////////////////////////////////////////////////////////////////////////////////////////////////
static int carrier_generation_counter = 0;
void carrier_generation(int *rel, int *img) {
  if (carrier_generation_counter >= sample_rate) {
    carrier_generation_counter = 0;
  }

  if (3 * carrier_generation_counter >= 4 * sample_rate) {
    *rel = 1;
    *img = -1;
  } else if (2 * carrier_generation_counter >= 4 * sample_rate) {
    *rel = -1;
    *img = -1;
  } else if (1 * carrier_generation_counter >= 4 * sample_rate) {
    *rel = -1;
    *img = 1;
  } else {
    *rel = 1;
    *img = 1;
  }

  carrier_generation_counter += carrier_freq;
}
