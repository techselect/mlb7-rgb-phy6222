#ifndef MLB7_PROBE_H
#define MLB7_PROBE_H
#include <stdint.h>
/* Print a marker string on P9 UART0 @115200. div=17 before the SDK clock
 * switch (32 MHz ROM hand-off), div=9 after (16 MHz). See mlb7_probe.c. */
void mlb7_probe(const char *marker, uint32_t div);
#define MLB7_PROBE(s, div) mlb7_probe((s), (div))
#endif
