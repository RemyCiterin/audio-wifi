#include <fft.h>
#include <stdlib.h>
#include <stddef.h>

#include <wifi_constants.h>
#include <convolutional_code.h>
#include <scrambler.h>

#include <interleaving.h>

volatile int *cycle = (volatile int*)0x10000004;
volatile int *instret = (volatile int*)0x10000008;

volatile int *clear_graph_ptr = (volatile int*)0x10000010;
volatile int *render_graph_ptr = (volatile int*)0x10000014;
volatile int *color_graph_ptr = (volatile int*)0x10000018;
volatile int *draw_graph_ptr = (volatile int*)0x1000001C;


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

///////////////////////////////////////////////////////////////////////////////////////////////////
/// Call the Synchronizer hardware accelerator:
///
/// The accelerator give a sequence of 32-bits complex numbers (1-bits of real part and 16 of
/// imaginary part).
///
/// The accelerator implement a state machine using one MMIO register:
/// - When it detect a packet the synchronizer leave it's IDLE state and start sending samples,
///   samples can received by chunk of 64 samples per symbol by the CPU by reading the MMIO address.
/// - When the CPU detect the end of a packet it can write any value to the MMIO address to stop the
///   synchronizer and put it back to it's IDLE state. The synchronizer can the detect new packets.
///////////////////////////////////////////////////////////////////////////////////////////////////
volatile int *samples = (volatile int*)0x1000000C;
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

void back_to_idle() {
  *samples = 0;
}

///////////////////////////////////////////////////////////////////////////////////////////////////
// Call the hardware VITERBI accelerator:
//
// The Accelerator take as input the sample rate given by the 802.11a specification and a buffer of
// 32 to 48 bits (depending on the rate) encoded using two 32-bits integers.
//
// The accelerator implement a state machine to setup it's arguments in one MMIO register:
// - State 0 =>
//    The CPU can reset the accelerator by writing the new rate in the MMIO address, or it can write
//    0 to continue without reseting the accelerator.
//    After writing the accelerator go to state 1.
// - State 1 =>
//    The CPU write the 32 least significant bits of the sample into the MMIO address.
//    After writing the accelerator go to state 2.
// - State 2 =>
//    The CPU write the 0 to 16 most significant bits of the sample into the MMIO address.
//    After writing the accelerator go to state 3.
// - State 3 =>
//    The CPU read the 24-bits result in the same MMIO address.
//    After reading the accelerator go back to state 0.
///////////////////////////////////////////////////////////////////////////////////////////////////
volatile uint32_t *viterbi_ctrl_ptr = (volatile uint32_t*)0x10000020;
uint32_t viterbi_ctrl(rate_t rate, uint64_t lsb, uint32_t msb) {
  *viterbi_ctrl_ptr = rate;
  *viterbi_ctrl_ptr = lsb;
  *viterbi_ctrl_ptr = msb;
  return *viterbi_ctrl_ptr;
}

int8_t long_seq[64] = {
  0,1,-1,-1,1,1,-1,1,-1,1,-1,-1,-1,-1,-1,1,
  1,-1,-1,1,-1,1,-1,1,1,1,1,0,0,0,0,0,
  0,0,0,0,0,0,1,1,-1,-1,1,1,-1,1,-1,1,
  1,1,1,1,1,-1,-1,1,1,-1,1,-1,1,1,1,1,
};

fixed correction_factor_rel[64];
fixed correction_factor_img[64];
uint8_t pilots_state = 0b1111111;

// TODO: phase shift correction
void set_correction_factor(fixed *rel, fixed *img) {
  for (int i=0; i < 64; i++) {
    fixed norm2 = fixed_mul(rel[i],rel[i]) + fixed_mul(img[i],img[i]);
    correction_factor_rel[i] = fixed_div(long_seq[i] * rel[i], norm2);
    correction_factor_img[i] = fixed_div(-long_seq[i] * img[i], norm2);
  }

  pilots_state = 0b1111111;
}

// Only work for small values (less than 16 here, it's fine because the values are equalised first)
fixed fixed_sqrt(fixed x) {
  if (x < 0) return 0;
  fixed a = FIXED_SCALE * 16;
  fixed ret = 0;

  while (a) {
    fixed to_test = ret | a;
    if (fixed_mul(to_test, to_test) < x) ret = to_test;
    a >>= 1;
  }

  return ret;
}

void apply_correction_factor(fixed *rel, fixed *img) {
  for (int i=0; i < 64; i++) {
    fixed tmp =
      fixed_mul(rel[i], correction_factor_rel[i]) - fixed_mul(img[i], correction_factor_img[i]);
    img[i] =
      fixed_mul(rel[i], correction_factor_img[i]) + fixed_mul(img[i], correction_factor_rel[i]);
    rel[i] = tmp;
  }

  int pilot = scrambler_next(&pilots_state);
  fixed sum_rel = (rel[64-21] + rel[64-7] + rel[7] - rel[21]);
  fixed sum_img = (img[64-21] + img[64-7] + img[7] - img[21]);
  if (pilot) sum_rel *= -1;
  if (pilot) sum_img *= -1;

  fixed norm2 = fixed_mul(sum_rel, sum_rel) + fixed_mul(sum_img, sum_img);
  fixed inv_norm = fixed_div(FIXED_SCALE, fixed_sqrt(norm2));

  sum_rel = fixed_mul(sum_rel, inv_norm);
  sum_img = fixed_mul(sum_img, -inv_norm);

  for (int i=0; i < 64; i++) {
    fixed r = rel[i];
    fixed j = img[i];
    rel[i] = fixed_mul(sum_rel, r) - fixed_mul(sum_img, j);
    img[i] = fixed_mul(sum_img, r) + fixed_mul(sum_rel, j);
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

int decode_packet(char* output_buffer, int max_length) {
  bool scrambler_initialized = false;
  bool header_initialized = false;

  fixed rel[64];
  fixed img[64];

  int byte = 0;
  uint8_t demapped_buf[48];
  uint8_t deinterleaved_buf[48];

  uint8_t scrambler_state;

  rate_t rate = RATE_6MBPS;
  int length;

  for (int symbol_count=0; ; symbol_count++) {
    // Fetch symbol from the designated MMIO registers
    fetch_symbol(rel, img);

    // Run a Fast Fourier Transform of the OFDM symbol
    fft(rel, img, 64);

    // The first symbol generated by the synchronizer is the second Long Training Symbol:
    // - the first symbol is used to train the correction factor of the equalization algorithm
    // - the other ones are modified using this correction
    if (symbol_count == 0) set_correction_factor(rel, img);
    else apply_correction_factor(rel, img);

    // Long Training Symbol doesn't contains any data
    if (symbol_count == 0) continue;

    demapping(modulation_from_rate(rate), rel, img, demapped_buf);
    deinterleave(rate, demapped_buf, deinterleaved_buf);

    int data_bits = data_bits_per_ofdm(rate);
    int subcarier_bits = coded_bits_per_subcarier(rate);
    int coded_bits = coded_bits_per_ofdm(rate);

    int bit = 0;
    for (int chunk=0; chunk < data_bits/24; chunk++) {
      uint32_t msb=0, lsb=0;

      int bits;
      switch (puncturing_from_rate(rate)) {
        case PUNCTURING_1_2: bits=48; break;
        case PUNCTURING_2_3: bits=36; break;
        case PUNCTURING_3_4: bits=32; break;
      }

      for (int i=0; i < bits; i++) {
        uint32_t x = deinterleaved_buf[bit/subcarier_bits] >> (bit % subcarier_bits) & 1;
        if (i >= 32) msb |= x << (i-32);
        else lsb |= x << i;
        bit++;
      }

      uint32_t out =
        viterbi_ctrl(!scrambler_initialized || !header_initialized ? rate : 0, lsb, msb);

      if (!header_initialized) {
        int error = decode_header(out, &rate, &length);
        printf("Message length: %d bytes rate: 0x%x error code: %d\n", length, rate, error);
        header_initialized = true;

        if (error || length > max_length) {
          back_to_idle();
          return -1;
        }

        continue;
      }

      if (!scrambler_initialized) {
        scrambler_reset(&scrambler_state, out&0b1111111);
        printf("reset scrambler\n");
        scrambler_initialized = true;
      }

      for (int i=0; i < 24; i++) out ^= scrambler_next(&scrambler_state) << i;

      if (output_buffer && byte+0 < length) output_buffer[byte+0] = out & 0xff;
      if (output_buffer && byte+1 < length) output_buffer[byte+1] = out>>8 & 0xff;
      if (output_buffer && byte+2 < length) output_buffer[byte+2] = out>>16 & 0xff;
      byte += 3;

      if (byte >= length) {
        back_to_idle();
        return length;
      }
    }

  }
}

char buffer[1024];
int main() {
  printf("Initialize fft\n");
  init_fft();
  clear_graph();

  fixed rel=0, img=0;

  int fetch_cycles = 0;

  printf("+---------------------------------------------------------------+\n");
  printf("|                        Enter main loop                        |\n");
  printf("+---------------------------------------------------------------+\n");

  while (1) {
    int cycle0 = *cycle;
    int instret0 = *instret;
    int length = decode_packet(buffer, sizeof(buffer)/sizeof(char));
    printf("cycle: %d instret: %d\n", *cycle-cycle0, *instret-instret0);

    for (int i=0; i < length; i++) printf("%c", buffer[i]);
    printf("\n");
  }
}
