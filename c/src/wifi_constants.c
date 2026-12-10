#include <wifi_constants.h>
#include <stdint.h>

puncturing_t puncturing_from_rate(rate_t rate) {
  if (rate == RATE_6MBPS) return PUNCTURING_1_2;
  if (rate == RATE_9MBPS) return PUNCTURING_3_4;
  if (rate == RATE_12MBPS) return PUNCTURING_1_2;
  if (rate == RATE_18MBPS) return PUNCTURING_3_4;
  if (rate == RATE_24MBPS) return PUNCTURING_1_2;
  if (rate == RATE_36MBPS) return PUNCTURING_3_4;
  if (rate == RATE_48MBPS) return PUNCTURING_2_3;
  if (rate == RATE_54MBPS) return PUNCTURING_3_4;
}

mapping_type_t modulation_from_rate(rate_t rate) {
  if (rate == RATE_6MBPS) return BPSK;
  if (rate == RATE_9MBPS) return BPSK;
  if (rate == RATE_12MBPS) return QPSK;
  if (rate == RATE_18MBPS) return QPSK;
  if (rate == RATE_24MBPS) return QAM16;
  if (rate == RATE_36MBPS) return QAM16;
  if (rate == RATE_48MBPS) return QAM64;
  if (rate == RATE_54MBPS) return QAM64;
}

int coded_bits_per_subcarier(rate_t rate) {
  return modulation_from_rate(rate);
}

int coded_bits_per_ofdm(rate_t rate) {
  return coded_bits_per_subcarier(rate) * 48;
}

int data_bits_per_ofdm(rate_t rate) {
  return (coded_bits_per_ofdm(rate) * puncturing_from_rate(rate)) / 12;
}

void puncturing_mask(puncturing_t puncturing, unsigned *maskA, unsigned *maskB) {
  if (puncturing == PUNCTURING_1_2) {
    *maskA = 0b11111111;
    *maskB = 0b11111111;
  }

  if (puncturing == PUNCTURING_2_3) {
    *maskA = 0b111111;
    *maskB = 0b101010;
  }

  if (puncturing == PUNCTURING_3_4) {
    *maskA = 0b110110110;
    *maskB = 0b101101101;
  }
}


void encode_header(uint32_t *header, rate_t rate, int length) {
  uint32_t length_mask = (1 << 12) - 1;
  *header = (uint32_t)rate | (((uint32_t)length & length_mask) << 5);

  uint32_t parity = 0;
  for (int i=0; i < 17; i++) parity ^= (*header>>i)&1;

  *header |= parity << 17;
}

int decode_header(uint32_t header, rate_t* rate, int *length) {
  uint32_t rate_mask = (1 << 4) - 1;
  uint32_t length_mask = (1 << 12) - 1;

  uint32_t parity = (header >> 17) & 1;

  if (header >> 18) return -1;
  if ((header >> 5) & 1) return -1;
  for (int i=0; i < 17; i++) parity ^= (header>>i)&1;
  if (parity) return -1;

  *length = (header >> 5) & length_mask;
  *rate = header & rate_mask;

  switch (*rate) {
    case RATE_6MBPS:
    case RATE_9MBPS:
    case RATE_12MBPS:
    case RATE_18MBPS:
    case RATE_24MBPS:
    case RATE_36MBPS:
    case RATE_48MBPS:
    case RATE_54MBPS:
      return 0;
    default:
      return -1;
  }
}
