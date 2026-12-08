#include <fixed.h>
#include <stdlib.h>

int fixed_int(fixed f) {
  return (int)(f >> FIXED_LOG_SCALE);
}

int fixed_frac(fixed f) {
  return (int)(f & (FIXED_SCALE-1));
}


fixed fixed_from_int(int i) {
  return (fixed)(i << FIXED_LOG_SCALE);
}

fixed fixed_mul(fixed lhs, fixed rhs) {
  fixed_double prod = (fixed_double)lhs * (fixed_double)rhs;
  return (fixed)(prod >> FIXED_LOG_SCALE);
}

fixed fixed_div(fixed n, fixed d) {
  fixed_double a = (fixed_double)(n) << FIXED_LOG_SCALE;
  fixed_double b = (fixed_double)(d);
  return (fixed)(a/b);
}

fixed fixed_atan2(fixed, fixed);

fixed fixed_sin(fixed x) {
  fixed pi = (fixed)(3.141592653589793f * FIXED_SCALE);
  return fixed_cos(pi / 2 - x);
}

fixed fixed_floor(fixed x) {
  return (x / FIXED_SCALE) * FIXED_SCALE;
}

fixed fixed_abs(fixed x) {
  return x > 0 ? x : -x;
}

fixed fixed_fmod(fixed x, fixed y) {
  x = fixed_div(x,y);
  return fixed_mul(y, x - fixed_floor(x));
}

fixed fixed_cos(fixed x) {
  fixed pi = (fixed)(3.141592653589793f * FIXED_SCALE);
  while (x < 0) x += 2*pi;
  while (x > 2*pi) x -= 2*pi;
  if (x >= pi) x = 2*pi - x;
  x = fixed_mul(x,x);
  fixed eps = 10;

  fixed n = fixed_from_int(0);
  fixed s = fixed_from_int(1);
  fixed t = fixed_from_int(1);

  while (s != 0 && fixed_abs(fixed_div(t,s)) > eps) {
    n = n + fixed_from_int(2);

    t = -fixed_div(fixed_mul(t,x), fixed_mul(n, n-FIXED_SCALE));
    s = s + t;
  }

  return s;
}

