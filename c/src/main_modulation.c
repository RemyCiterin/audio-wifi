#include <fft.h>
#include <stdlib.h>

#include <wifi_constants.h>
#include <convolutional_code.h>

volatile int *cycle = (volatile int*)0x10000004;
volatile int *instret = (volatile int*)0x10000008;
volatile int *samples = (volatile int*)0x1000000C;

volatile int *clear_graph_ptr = (volatile int*)0x10000010;
volatile int *render_graph_ptr = (volatile int*)0x10000014;
volatile int *color_graph_ptr = (volatile int*)0x10000018;
volatile int *draw_graph_ptr = (volatile int*)0x1000001C;

volatile int *viterbi_ctrl_ptr = (volatile int*)0x10000020;

// Call the hardware VITERBI accelerator
uint32_t viterbi_ctrl(rate_t rate, uint32_t a, uint32_t b) {
  uint32_t msb=0;
  uint32_t lsb=0;

  for (int i=0; i < 16; i++) {
    lsb |= ((a>>i)&1) << (2*i);
    lsb |= ((b>>i)&1) << (2*i+1);
  }

  for (int i=0; i < 8; i++) {
    msb |= ((a>>(16+i))&1) << (2*i);
    msb |= ((b>>(16+i))&1) << (2*i+1);
  }

  *viterbi_ctrl_ptr = rate;
  *viterbi_ctrl_ptr = lsb;
  *viterbi_ctrl_ptr = msb;

  uint32_t ret = -1;
  while (ret == -1) ret = *viterbi_ctrl_ptr;
  return ret;
}

void clear_graph() {
  *clear_graph_ptr = 0;
}

void render_graph() {
  *render_graph_ptr = 0;
}

void color_graph(uint8_t r, uint8_t g, uint8_t b) {
  uint32_t x = ((uint32_t)r << 16) | ((uint32_t)g << 8) | (uint32_t)b;
  *color_graph_ptr = x;
}

void draw_graph(fixed x, fixed y, fixed scale_x, fixed scale_y) {
  *draw_graph_ptr = x;
  *draw_graph_ptr = y;
  *draw_graph_ptr = scale_x;
  *draw_graph_ptr = scale_y;
}

// Down sampling factor
int down_sampling_factor = 200;

// Number of samples per second
int sample_rate = 44100;

// Frequency of the carrier in Hz
int carrier_freq = 2000;

fixed fft_rel[64];
fixed fft_img[64];

struct sample {
  int16_t img;
  int16_t rel;
};

struct sample fetch_sample() {
    int32_t sample = *samples;
    return *(struct sample*)(&sample);
}

void fetch_symbol(fixed *rel, fixed *img) {
  for (int i=0; i < 64; i++) {
    struct sample sample = fetch_sample();
    rel[i] = sample.rel;
    img[i] = sample.img;
  }
}

int8_t long_seq[64] = {
  0,1,-1,-1,1,1,-1,1,-1,1,-1,-1,-1,-1,-1,1,
  1,-1,-1,1,-1,1,-1,1,1,1,1,0,0,0,0,0,
  0,0,0,0,0,0,1,1,-1,-1,1,1,-1,1,-1,1,
  1,1,1,1,1,-1,-1,1,1,-1,1,-1,1,1,1,1,
};

fixed correction_factor_rel[64];
fixed correction_factor_img[64];

void set_correction_factor(fixed *rel, fixed *img) {
  for (int i=0; i < 64; i++) {
    fixed norm2 = fixed_mul(rel[i],rel[i]) + fixed_mul(img[i],img[i]);
    correction_factor_rel[i] = fixed_div(long_seq[i] * rel[i], norm2);
    correction_factor_img[i] = fixed_div(-long_seq[i] * img[i], norm2);
  }
}

void apply_correction_factor(fixed *rel, fixed *img) {
  for (int i=0; i < 64; i++) {
    fixed tmp =
      fixed_mul(rel[i], correction_factor_rel[i]) - fixed_mul(img[i], correction_factor_img[i]);
    img[i] =
      fixed_mul(rel[i], correction_factor_img[i]) + fixed_mul(img[i], correction_factor_rel[i]);
    rel[i] = tmp;
  }
}

uint8_t demapping_positions[48] = {
  38,39,40,41,42,44,45,46,47,48,49,50,51,52,53,54,55,56,58,59,60,61,62,63,
  1,2,3,4,5,6,8,9,10,11,12,13,14,15,16,17,18,19,20,22,23,24,25,26,
};


void demapping(mapping_type_t type, fixed *rel, fixed* img, uint8_t* out) {
  for (int i=0; i < 48; i++) {
    fixed r = rel[demapping_positions[i]];
    fixed j = img[demapping_positions[i]];
    out[i] = 0;

    switch (type) {
      case BPSK:
        out[i] = r > 0 ? 1 : 0;
        break;
      case QPSK:
        if (r > 0) out[i] |= 1;
        if (j > 0) out[i] |= 2;
        break;
      case QAM16:
        printf("TODO: QAM16\n");
        break;
      case QAM64:
        printf("TODO: QAM64\n");
        break;
    }
  }
}

uint8_t demapped_buf[48];
uint8_t deinterleaved_buf[48];

uint8_t get_bit(uint8_t x, int i) {
  return (x >> i) & 1;
}

uint8_t set_bit(uint8_t x, int i, uint8_t b) {
  return (x & ~(1 << i)) | (b << i);
}

void deinterleave_internal(rate_t rate, uint8_t* in, uint8_t* out) {
  int Nbpsc = coded_bits_per_subcarier(rate);
  int Ncbps = coded_bits_per_ofdm(rate);

  for (int k=0; k < Ncbps; k++) {
    int s = Nbpsc / 2 > 1 ? 1 : Nbpsc/2;
    int i = (Ncbps / 16) * (k%16) + (k/16);
    int j = s * (i/s) + ((i+Ncbps - ((16*i)/Ncbps)) % s);
    out[k / Nbpsc] = set_bit(out[k/Nbpsc], k%Nbpsc, get_bit(in[j/Nbpsc],j%Nbpsc));
  }
}

void deinterleave(rate_t rate, uint8_t* in, uint8_t* out) {
  if (rate == RATE_6MBPS) deinterleave_internal(RATE_6MBPS, in, out);
  if (rate == RATE_9MBPS) deinterleave_internal(RATE_9MBPS, in, out);
  if (rate == RATE_12MBPS) deinterleave_internal(RATE_12MBPS, in, out);
  if (rate == RATE_18MBPS) deinterleave_internal(RATE_18MBPS, in, out);
  if (rate == RATE_24MBPS) deinterleave_internal(RATE_24MBPS, in, out);
  if (rate == RATE_36MBPS) deinterleave_internal(RATE_36MBPS, in, out);
  if (rate == RATE_48MBPS) deinterleave_internal(RATE_48MBPS, in, out);
  if (rate == RATE_54MBPS) deinterleave_internal(RATE_54MBPS, in, out);
}

codec_t codec;

int main() {
  printf("Initialize fft\n");
  init_fft();
  printf("Initialize codec\n");
  init_codec(&codec);
  clear_graph();


  int cycle0 = *cycle;
  int instret0 = *instret;

  fixed rel=0, img=0;

  int fetch_cycles = 0;

  for (int symbol_count=0; symbol_count < 20; symbol_count++) {
    fetch_cycles -= *cycle;
    fetch_symbol(fft_rel, fft_img);
    fetch_cycles += *cycle;

    fft(fft_rel, fft_img, 64);
    if (symbol_count == 0) set_correction_factor(fft_rel, fft_img);
    else apply_correction_factor(fft_rel, fft_img);

    if (symbol_count == 0) continue;

    color_graph(0x10, 0, 0);
    printf("========== Symbol %d ==========\n", symbol_count);
    for (int i=0; i < 64; i++) {
      //printf("[%d] rel: %d\timg: %d\n", i, fft_rel[i], fft_img[i]);
      draw_graph(fft_rel[i], fft_img[i], FIXED_SCALE*2, FIXED_SCALE*2);
    }

    //render_graph();

    demapping(BPSK, fft_rel, fft_img, demapped_buf);

    deinterleave(RATE_6MBPS, demapped_buf, deinterleaved_buf);

    uint32_t a=0, b=0;
    for (int i=0; i < 24; i++) {
      a |= (uint32_t)(deinterleaved_buf[2*i+0]&1) << i;
      b |= (uint32_t)(deinterleaved_buf[2*i+1]&1) << i;
    }

    int c = *cycle;
    int i = *instret;
    uint32_t a_mask = -1;
    uint32_t b_mask = -1;
    //uint32_t out = run_codec(&codec, RATE_6MBPS, a, b, a_mask, b_mask);
    uint32_t out = viterbi_ctrl(RATE_6MBPS, a, b);
    int delay = *cycle - c;
    int instr = *instret - i;

    printf("cycles: %d  instret: %d\n", delay, instr);

    for(int i=0; i < 24; i++) {
      printf("%d", out>>i & 1);
    }
    printf("\n");

    int samples_per_second =
      ((int64_t)(down_sampling_factor * 64 * symbol_count) * 25000000) / (*cycle-cycle0-fetch_cycles);

    int symbol_duration = (*cycle - cycle0 - fetch_cycles) / symbol_count;
    printf("symbol duration: %d\n", symbol_duration);


    printf("speed: %dK/s   symbol: %d:  rel: %d   img: %d\n",
        samples_per_second/1000, symbol_count, rel, img);
  }
}
