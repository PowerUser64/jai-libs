/* A small header of the project's own, for asking what each option of the bindings generator does. */
#include <trial_more.h>
#define TRIAL_LIMIT 12
/* TRIAL COMMENT: a point. */
typedef struct trial_point { int x; double y; } trial_point;
typedef enum trial_color { TRIAL_RED, TRIAL_GREEN = 5 } trial_color;
int trial_add(int a, int b);
#ifdef TRIAL_EXTRA
typedef struct trial_extra { int extra; } trial_extra;
#endif
