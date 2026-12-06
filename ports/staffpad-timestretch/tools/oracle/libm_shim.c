// SPDX-License-Identifier: GPL-2.0-or-later
// Overrides libm's sinf, cosf, atan2f, cargf and exp2f with the same arithmetic as math.jai.
// Linking this into the oracle removes the one thing the port deliberately doesn't share with it (the C library's
// elementary functions), so any remaining difference is a porting error.
#include <complex.h>
#include <math.h>
#include <stdint.h>

void sincosf(float x, float* s, float* c);

static const double PI = 3.14159265358979323846;
static const double PIO2_HI = 1.5707963267341256e+00;
static const double PIO2_LO = 6.0771005065061922e-11;
static const double TWO_OVER_PI = 0.63661977236758134308;

static void sincos_f64(float x, float* out_sin, float* out_cos)
{
   const double d = x;
   if (!(fabs(d) < 1e9)) { *out_sin = *out_cos = NAN; return; }
   const double v = d * TWO_OVER_PI;
   const long long ki = (long long)(v + (v < 0 ? -0.5 : 0.5));
   const double k = (double)ki;
   const double r = d - k * PIO2_HI - k * PIO2_LO;
   const double z = r * r;
   const double s = r + r * z * (-1.6666666666666666e-01 + z * (8.3333333333333332e-03 + z * (-1.9841269841269841e-04 + z * (2.7557319223985893e-06 + z * (-2.5052108385441720e-08 + z * 1.6059043836821613e-10)))));
   const double c = 1.0 + z * (-0.5 + z * (4.1666666666666664e-02 + z * (-1.3888888888888889e-03 + z * (2.4801587301587302e-05 + z * (-2.7557319223985888e-07 + z * (2.0876756987868099e-09 + z * -1.1470745597729725e-11))))));
   switch (ki & 3)
   {
   case 0: *out_sin = (float)s; *out_cos = (float)c; break;
   case 1: *out_sin = (float)c; *out_cos = (float)-s; break;
   case 2: *out_sin = (float)-s; *out_cos = (float)-c; break;
   default: *out_sin = (float)-c; *out_cos = (float)s; break;
   }
}

void sincosf(float x, float* s, float* c) { sincos_f64(x, s, c); }
float sinf(float x) { float s, c; sincos_f64(x, &s, &c); return s; }
float cosf(float x) { float s, c; sincos_f64(x, &s, &c); return c; }

static const double ATAN_EIGHTHS[9] = {
   0.0,
   0.12435499454676144,
   0.24497866312686414,
   0.35877067027057222,
   0.46364760900080612,
   0.55859931534356244,
   0.64350110879328437,
   0.71882999962162453,
   0.78539816339744828,
};

float atan2f(float y, float x)
{
   if (isnan(x) || isnan(y)) return NAN;
   const int neg_y = signbit(y), neg_x = signbit(x);
   const double ay = fabs((double)y), ax = fabs((double)x);
   double a;
   if (ay == 0) a = neg_x ? PI : 0.0;
   else if (ax == 0) a = PI / 2;
   else if (isinf(ax) || isinf(ay))
   {
      if (isinf(ax) && isinf(ay)) a = neg_x ? 3 * PI / 4 : PI / 4;
      else if (isinf(ay)) a = PI / 2;
      else a = neg_x ? PI : 0.0;
   }
   else
   {
      const int swapped = ay > ax;
      const double t = swapped ? ax / ay : ay / ax;
      const int i = (int)(t * 8 + 0.5);
      const double c = i / 8.0;
      const double u = (t - c) / (1 + t * c);
      const double w = u * u;
      a = ATAN_EIGHTHS[i] + (u + u * w * (-1.0 / 3 + w * (1.0 / 5 + w * (-1.0 / 7 + w * (1.0 / 9)))));
      if (swapped) a = PI / 2 - a;
      if (neg_x) a = PI - a;
   }
   return (float)(neg_y ? -a : a);
}

float cargf(float complex z) { return atan2f(cimagf(z), crealf(z)); }

float exp2f(float x)
{
   if (isnan(x)) return x;
   if (x >= 128.f) return INFINITY;
   if (x < -150.f) return 0.f;
   const double d = x;
   const long long ki = (long long)(d + (d < 0 ? -0.5 : 0.5));
   const double f = d - (double)ki;
   const double p = 1.0 + f * (6.9314718055994531e-01 + f * (2.4022650695910071e-01 + f * (5.5504108664821580e-02 + f * (9.6181291076284772e-03 + f * (1.3333558146428443e-03 + f * (1.5403530393381609e-04 + f * (1.5252733804059840e-05 + f * (1.3215486790144309e-06 + f * (1.0178086009239699e-07 + f * (7.0549116208011233e-09 + f * 4.4455382718708114e-10))))))))));
   union { uint64_t u; double d; } scale;
   scale.u = (uint64_t)(ki + 1023) << 52;
   return (float)(p * scale.d);
}
