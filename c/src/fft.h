#ifndef FFT_H
#define FFT_H

#include <fixed.h>

void init_fft();

void fft(fixed* rel, fixed* img, unsigned size);

#endif
