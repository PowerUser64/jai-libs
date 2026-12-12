/* What C and C++ objects expect from the C compiler's own start-up files and runtime, for a compiler that links without them. Used
   only if linking a library fails for want of symbols: see try_with_extras in run_libs.jai. They're weak, so a definition the linker has already
   wins. */
#define WEAK __attribute__((weak))
extern int __cxa_atexit(void (*function)(void *), void *argument, void *object);

WEAK void *__dso_handle = 0;                   /* crtbegin.o */

static void call(void *function) { ((void (*)(void)) function)(); }
WEAK int atexit(void (*function)(void)) {      /* libc_nonshared.a */
    return __cxa_atexit(call, (void *) function, 0);
}

WEAK int __popcountdi2(long value) {           /* libgcc.a */
    unsigned long v = (unsigned long) value;
    int count = 0;
    while (v) { v &= v - 1; count++; }
    return count;
}
