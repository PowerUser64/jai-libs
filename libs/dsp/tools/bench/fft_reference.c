// Maintainer-only speed reference: PFFFT (float, SSE baseline, BSD-like) and pocketfft C (double, BSD-3-Clause), ns per
// forward transform (best of 30). Neither is part of this repository. Fetch them somewhere outside it, then:
//   git clone https://github.com/marton78/pffft; git clone https://github.com/mreineck/pocketfft
//   P=pffft; gcc -O2 -I$P/src -I$P/include/pffft -I$P/include -Ipocketfft fft_reference.c \
//       $P/src/pffft.c $P/src/pffft_double.c $P/src/pffft_common.c pocketfft/pocketfft.c -lm -o fft_reference
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "pffft.h"
#include "pffft_double.h"
#include "pocketfft.h"
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e9+t.tv_nsec;}
#define TIME(expr) ({ long it=1; double el; for(;;){ double t0=now(); for(long i=0;i<it;i++){expr;} el=now()-t0; if(el>5e6) break; it*=2;} double best=1e30; for(int r=0;r<30;r++){ double t0=now(); for(long i=0;i<it;i++){expr;} el=(now()-t0)/it; if(el<best) best=el;} best; })
int main(void){
  printf("%-7s %12s %12s %12s %12s %12s %12s\n","n","pffft_c32","pffft_r32","pffft_c64","pffft_r64","pocket_c64","pocket_r64");
  for(int n=64;n<=65536;n*=2){
    float *a=pffft_aligned_malloc(2*n*4),*b=pffft_aligned_malloc(2*n*4),*w=pffft_aligned_malloc(2*n*4);
    double *ad=pffftd_aligned_malloc(2*n*8),*bd=pffftd_aligned_malloc(2*n*8),*wd=pffftd_aligned_malloc(2*n*8);
    for(int i=0;i<2*n;i++){a[i]=rand()/(float)RAND_MAX; ad[i]=a[i];}
    PFFFT_Setup*sc=pffft_new_setup(n,PFFFT_COMPLEX),*sr=pffft_new_setup(n,PFFFT_REAL);
    PFFFTD_Setup*scd=pffftd_new_setup(n,PFFFT_COMPLEX),*srd=pffftd_new_setup(n,PFFFT_REAL);
    double t1=TIME(pffft_transform_ordered(sc,a,b,w,PFFFT_FORWARD));
    double t2=TIME(pffft_transform_ordered(sr,a,b,w,PFFFT_FORWARD));
    double t3=TIME(pffftd_transform_ordered(scd,ad,bd,wd,PFFFT_FORWARD));
    double t4=TIME(pffftd_transform_ordered(srd,ad,bd,wd,PFFFT_FORWARD));
    cfft_plan cp=make_cfft_plan(n); rfft_plan rp=make_rfft_plan(n);
    double t5=TIME(cfft_forward(cp,ad,1.0));
    double t6=TIME(rfft_forward(rp,ad,1.0));
    printf("%-7d %12.0f %12.0f %12.0f %12.0f %12.0f %12.0f\n",n,t1,t2,t3,t4,t5,t6);
    destroy_cfft_plan(cp); destroy_rfft_plan(rp);
    pffft_destroy_setup(sc);pffft_destroy_setup(sr);pffftd_destroy_setup(scd);pffftd_destroy_setup(srd);
  }
}
