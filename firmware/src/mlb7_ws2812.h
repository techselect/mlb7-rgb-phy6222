#ifndef MLB7_WS2812_H
#define MLB7_WS2812_H

#include <stdint.h>

#define MLB7_NLED 32

void mlb7_ws2812_init(void);
void mlb7_ws2812_tick(void);
void mlb7_ws2812_handle_cmd(const uint8_t* data, uint16_t len);
uint8_t mlb7_ws2812_is_animating(void);

#endif
