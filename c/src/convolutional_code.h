#ifndef CONVOLUTIONAL_CODE_H
#define CONVOLUTIONAL_CODE_H

#include <stdint.h>
#include <stdbool.h>
#include <wifi_constants.h>

#define NUM_POLYNOME 2
#define POLYNOME_LEN 7

typedef struct {
  // For each state/input bits and polynome
  bool outputs[NUM_POLYNOME][1 << POLYNOME_LEN];

  // Trellis: give the previous state for each (state,position) pair
  uint8_t trellis[24][1 << (POLYNOME_LEN-1)];

  // 6-bits state
  uint8_t state;

  // Contains the concatenated new and old costs
  uint32_t costs_buffer[128];

  // Cost function for the previous depth, point either to the lower or higher part of costs_buffer
  uint32_t *old_costs;

  // Cost function for the current depth, point either to the lower or higher part of costs_buffer
  uint32_t *new_costs;
} codec_t;

void init_codec(codec_t* codec);


uint32_t run_codec
  (codec_t* codec, rate_t rate, uint32_t a, uint32_t b, uint32_t a_mask, uint32_t b_mask);

#endif
