#ifndef CONSTANTS_H
#define CONSTANTS_H

#include <stdint.h>

typedef enum {
  BPSK = 1,
  QPSK = 2,
  QAM16 = 4,
  QAM64 = 6
} mapping_type_t;

typedef enum {
  RATE_6MBPS = 0b1011,
  RATE_9MBPS = 0b1111,
  RATE_12MBPS = 0b1010,
  RATE_18MBPS = 0b1110,
  RATE_24MBPS = 0b1001,
  RATE_36MBPS = 0b1101,
  RATE_48MBPS = 0b1000,
  RATE_54MBPS = 0b1100
} rate_t;

typedef enum {
  PUNCTURING_1_2 = 6,
  PUNCTURING_2_3 = 8,
  PUNCTURING_3_4 = 9
} puncturing_t;


#define PILOT_WIDTH = 127
#define PILOT_RESET = 0xe275a0abd218d4cf928b9bbf6cb08f

/*
  This function returns the coding rate associated with a data rate, the coding rate is
  represented using 12 times the puncturing (as a fraction). This way the result can be
  represented as an integer are the possible coding rates are 1/2, 2/3, 3/4
  (represented by 6, 8, 9)

  Source
  ------
  Table 78 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
puncturing_t puncturing_from_rate(rate_t rate);

/*
  This function returns the modulation type associated with a data rate, the modulation
  type is represented by the number of bits per symbol (1 for BPSK, 2 for QAM...).

  Source
  ------
  Table 78 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
mapping_type_t modulation_from_rate(rate_t rate);


/*
  This function returns the number of coded bits per subcarier symbols.

  Source
  ------
  Table 78 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
int coded_bits_per_subcarier(rate_t rate);

/*
  This function returns the number of coded bits per OFDM symbols.

  Source
  ------
  Table 78 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
int coded_bits_per_ofdm(rate_t rate);

/*
  This function returns the number of data bits per OFDM symbols.

  Source
  ------
  Table 78 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
int data_bits_per_ofdm(rate_t rate);


/*
  Returns the puncturing sequence associated with each puncturing type for the outputs
  A and B of the convolutional encoder.

  Source
  ------
  Figure 115 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
void puncturing_mask(puncturing_t puncturing, unsigned *maskA, unsigned *maskB);

/*
  This function compute the SIGNAL field of a message using the coding rate of the
  message and the length of the message. The result is returned as a list of 24 integers
  in the interval {0, 1}, representing the 24 bits of the output field (i-th element
  represent the i-th bit).

  Source
  ------
  Section 17.3.4 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
void encode_header(uint32_t *header, rate_t rate, int length);

/*
  This function is in charge of decoding the header received at the begining of a frame,
  it returns the decoded length and rate in case of success, or None in case of a
  failure

  Source
  ------
  Section 17.3.4 of https://pdos.csail.mit.edu/archive/decouto/papers/802.11a.pdf
*/
int decode_header(uint32_t header, rate_t* rate, int *length);

#endif
