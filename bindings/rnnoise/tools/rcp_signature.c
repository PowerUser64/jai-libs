/* Prints this CPU's RCPPS fingerprint (tools/include/rcp_signature.h) as 8 hex digits. Built and run by
 * tools/oracle.jai, to name the golden file. SPDX-License-Identifier: MIT */
#include <stdio.h>
#include "rcp_signature.h"
int main(void) { printf("%08x\n", rnnoise_jai_rcp_signature_impl()); return 0; }
