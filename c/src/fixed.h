#ifndef FIXED_H
#define FIXED_H

#include <stdint.h>

///////////////////////////////////////////////////////////////////////////////////////////////////
/// Fixed point definition:
/// - 8 bits of (signed) integer part
/// - 8 bits of fractional part
///////////////////////////////////////////////////////////////////////////////////////////////////
typedef int32_t fixed;

// Double of the number of bits of a fixed, used for multiplication divisions
typedef int64_t fixed_double;

#define FIXED_LOG_SCALE 16
#define FIXED_SCALE (1 << FIXED_LOG_SCALE)

int fixed_int(fixed);
int fixed_frac(fixed);
fixed fixed_from_int(int);
fixed fixed_mul(fixed, fixed);
fixed fixed_div(fixed, fixed);
fixed fixed_atan2(fixed, fixed);
fixed fixed_sin(fixed);
fixed fixed_cos(fixed);
fixed fixed_floor(fixed);
fixed fixed_abs(fixed);
fixed fixed_fmod(fixed, fixed);

#endif
