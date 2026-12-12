#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>

#include <convolutional_code.h>
#include <wifi_constants.h>

static uint32_t polynomes[2] = {0b1101101, 0b1001111};

void init_codec(codec_t* codec) {
  for (int i=0; i < NUM_POLYNOME; i++) {
    for (int j=0; j < 1 << POLYNOME_LEN; j++) {
      bool out = false;

      for (int k=0; k < POLYNOME_LEN; k++) {
        bool p = (polynomes[i] >> k) & 1;
        bool b = (j >> k) & 1;
        out ^= (p & b);
      }

      codec->outputs[i][j] = out;
    }
  }

  codec->state = 0;
  codec->old_costs = &codec->costs_buffer[0];
  codec->new_costs = &codec->costs_buffer[64];
}

static uint8_t compute_step(codec_t* codec, uint8_t x) {
  uint8_t out = codec->outputs[0][x] | (codec->outputs[1][x] << 1);
  return codec->outputs[0][x] | (codec->outputs[1][x] << 1);
}

static uint8_t compute_transition_output(codec_t* codec, uint8_t prev_state, uint8_t next_state) {
  uint8_t x = next_state | ((prev_state & 32) << 1);
  return compute_step(codec, x);
}

static uint8_t compute_prev_state(uint8_t state, uint8_t b) {
  return (state >> 1) | (b << 5);
}

uint32_t run_codec
  (codec_t* codec, rate_t rate, uint32_t a, uint32_t b, uint32_t a_mask, uint32_t b_mask) {
  if (rate != -1) {
    for (int i=0; i < 64; i++) codec->old_costs[i] = i == 0 ? 0 : 65536;
    codec->state = 0;

    if (rate == RATE_9MBPS) {
      printf("WARNING: 9Mb/s is not supported by the Viterbi decoder\n");
      return -1;
    }
  }

  for (int i=0; i < 24; i++) {
    int a_i = (a>>i) & 1;
    int b_i = (b>>i) & 1;
    int a_mask_i = (a_mask>>i) & 1;
    int b_mask_i = (b_mask>>i) & 1;

    for (int state=0; state < 64; state++) {
      uint8_t s0 = compute_prev_state(state, 0);
      uint8_t s1 = compute_prev_state(state, 1);
      uint8_t ab0 = compute_transition_output(codec, s0, state);
      uint8_t ab1 = compute_transition_output(codec, s1, state);
      uint32_t b0 = (ab0>>1) & 1;
      uint32_t b1 = (ab1>>1) & 1;
      uint32_t a0 = ab0 & 1;
      uint32_t a1 = ab1 & 1;

      int cost0 = ((a_i ^ a0) & a_mask_i) + ((b_i ^ b0) & b_mask_i);
      int cost1 = ((a_i ^ a1) & a_mask_i) + ((b_i ^ b1) & b_mask_i);
      cost0 += codec->old_costs[s0];
      cost1 += codec->old_costs[s1];

      if (cost0 < cost1) {
        codec->trellis[i][state] = s0;
        codec->new_costs[state] = cost0;
      } else {
        codec->trellis[i][state] = s1;
        codec->new_costs[state] = cost1;
      }
    }

    uint32_t *tmp = codec->new_costs;
    codec->new_costs = codec->old_costs;
    codec->old_costs = tmp;
  }

  uint8_t state;
  uint32_t cost = 65536;

  for (int i=0; i < 64; i++) {
    if (codec->old_costs[i] < cost) {
      cost = codec->old_costs[i];
      state = i;
    }
  }

  uint32_t out = 0;
  for (int i=0; i < 24; i++) {
    out |= (state & 1) << (23-i);
    state = codec->trellis[23-i][state];
  }

  return out;
}

static uint8_t puncturing_2_3_sequence[36] = {
  0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 16, 17, 18, 20, 21, 22,
  24, 25, 26, 28, 29, 30, 32, 33, 34, 36, 37, 38, 40, 41, 42, 44, 45, 46
};

static uint8_t puncturing_3_4_sequence[32] = {
  0, 1, 2, 5, 6, 7, 8, 11, 12, 13, 14, 17, 18, 19, 20, 23, 24, 25,
  26, 29, 30, 31, 32, 35, 36, 37, 38, 41, 42, 43, 44, 47
};

///////////////////////////////////////////////////////////////////////////////////////////////////
/// Do puncturing depending on the rate
///////////////////////////////////////////////////////////////////////////////////////////////////
void apply_puncturing(rate_t rate, uint32_t a, uint32_t b, uint64_t *out) {
  uint32_t a_mask, b_mask;
  *out = 0;

  switch (puncturing_from_rate(rate)) {
    case PUNCTURING_1_2:
      a_mask = 0b111111111111111111111111;
      b_mask = 0b111111111111111111111111;
      break;
    case PUNCTURING_2_3:
      b_mask = 0b010101010101010101010101;
      a_mask = 0b111111111111111111111111;
      break;
    case PUNCTURING_3_4:
      a_mask = 0b011011011011011011011011;
      b_mask = 0b101101101101101101101101;
      break;
  }

  for (int i=0,j=0; i < 24; i++) {
    if (a_mask>>i&1) *out |= (a>>i&1) << j++;
    if (b_mask>>i&1) *out |= (b>>i&1) << j++;
  }
}

void undo_puncturing
  (rate_t rate, uint64_t in, uint32_t *a, uint32_t *b, uint32_t *a_mask, uint32_t *b_mask) {

  switch (puncturing_from_rate(rate)) {
    case PUNCTURING_1_2:
      *a_mask = 0b111111111111111111111111;
      *b_mask = 0b111111111111111111111111;
      break;
    case PUNCTURING_2_3:
      *b_mask = 0b010101010101010101010101;
      *a_mask = 0b111111111111111111111111;
      break;
    case PUNCTURING_3_4:
      *a_mask = 0b011011011011011011011011;
      *b_mask = 0b101101101101101101101101;
      break;
  }

  for (int i=0,j=0; i < 24; i++) {
    if (*a_mask>>i&1) *a |= (in>>j++&1) << i;
    if (*b_mask>>i&1) *b |= (in>>j++&1) << i;
  }
}
