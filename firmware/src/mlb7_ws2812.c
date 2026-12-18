/*
 * mlb7_ws2812.c -- 32x WS2812B SPI0 (P22) driver for MLB7-1097-RGB @ 32 MHz pclk.
 *
 * Pinout:
 *   P22 = SPI0 MOSI (6.4 MHz SCLK via BAUDR=5 @ 32 MHz; 0xF8='1', 0xC0='0', GRB)
 *   P9  = kept on UART0 TX for LOG() (UART TX idles HIGH at 3.3V)
 */
#include "mlb7_ws2812.h"
#include "log.h"

#define REG32(a) (*(volatile uint32_t *)(a))

#define PCR_SW_RESET0      REG32(0x40000000)
#define PCR_SW_CLK         REG32(0x40000008)
#define COM_PERI_MSEL      REG32(0x4000302C)

#define IOMUX_FULL_MUX0_EN REG32(0x4000380C)
#define IOMUX_GPIO_SEL(i)  REG32(0x40003800 + 0x18 + (i) * 4)

#define SPI0_CR0           REG32(0x40006000)
#define SPI0_SSIEN         REG32(0x40006008)
#define SPI0_SER           REG32(0x40006010)
#define SPI0_BAUDR         REG32(0x40006014)
#define SPI0_TXFTLR        REG32(0x40006018)
#define SPI0_SR            REG32(0x40006028)
#define SPI0_IMR           REG32(0x4000602C)
#define SPI0_DR            REG32(0x40006060)

#define SR_BUSY            0x01u
#define SR_TFNF            0x02u

#define MOD_IOMUX          7
#define MOD_SPI0           11
#define MOD_GPIO           13
#define FMUX_SPI_0_TX      18

static uint8_t s_fb[MLB7_NLED][3]; /* {R, G, B} */
static uint8_t s_power = 1;
static uint8_t s_mode = 1;       /* 0 = solid/manual, 1 = rainbow */
static uint8_t s_brightness = 40; /* safe low default (~16%) */
static uint8_t s_solid[3] = {255, 64, 0};
static uint8_t s_phase = 0;

static void busy_delay(volatile uint32_t n)
{
    while (n--) {
        __asm__ volatile("nop");
    }
}

static void spi0_p22_init(void)
{
    PCR_SW_CLK |= (1u << MOD_IOMUX) | (1u << MOD_SPI0) | (1u << MOD_GPIO);
    PCR_SW_RESET0 &= ~(1u << MOD_SPI0);
    busy_delay(300);
    PCR_SW_RESET0 |= (1u << MOD_SPI0);
    busy_delay(300);

    /* Route P22 -> SPI0 TX (MOSI): gpio_sel[5] bits[21:16] = 18; en bit22 */
    uint32_t v = IOMUX_GPIO_SEL(5);
    v &= ~(0x3Fu << 16);
    v |= ((uint32_t)FMUX_SPI_0_TX << 16);
    IOMUX_GPIO_SEL(5) = v;
    IOMUX_FULL_MUX0_EN |= (1u << 22);

    COM_PERI_MSEL |= 0x11; /* SPI0 as APB master (BIT0 | BIT4) */

    SPI0_SSIEN = 0;
    SPI0_CR0 = 0x0107;     /* DFS=8-bit, mode0, TMOD=TX-only */
    SPI0_BAUDR = 5;        /* 32 MHz / 5 = 6.4 MHz SCLK (1.25 us/byte) */
    SPI0_TXFTLR = 4;
    SPI0_IMR = 0;
    SPI0_SER = 1;
    SPI0_SSIEN = 1;
}

static inline void spi_tx(uint8_t b)
{
    while (!(SPI0_SR & SR_TFNF)) {}
    SPI0_DR = b;
}

static void ws_byte(uint8_t val)
{
    for (int i = 7; i >= 0; i--) {
        spi_tx(((val >> i) & 1u) ? 0xF8u : 0xC0u);
    }
}

static inline uint32_t irq_save(void)
{
    uint32_t primask;
    __asm__ volatile("mrs %0, primask\ncpsid i" : "=r"(primask) :: "memory");
    return primask;
}

static inline void irq_restore(uint32_t primask)
{
    __asm__ volatile("msr primask, %0" :: "r"(primask) : "memory");
}

static void ws_show(void)
{
    uint32_t primask = irq_save();
    for (int i = 0; i < MLB7_NLED; i++) {
        uint16_t r = s_power ? ((uint16_t)s_fb[i][0] * s_brightness) >> 8 : 0;
        uint16_t g = s_power ? ((uint16_t)s_fb[i][1] * s_brightness) >> 8 : 0;
        uint16_t b = s_power ? ((uint16_t)s_fb[i][2] * s_brightness) >> 8 : 0;
        /* WS2812B wire order is GRB */
        ws_byte((uint8_t)g);
        ws_byte((uint8_t)r);
        ws_byte((uint8_t)b);
    }
    for (int k = 0; k < 8; k++) {
        spi_tx(0x00);
    }
    while (SPI0_SR & SR_BUSY) {}
    irq_restore(primask);
    busy_delay(2500); /* >60 us latch at 32 MHz */
}

static void wheel(uint8_t pos, uint8_t* r, uint8_t* g, uint8_t* b)
{
    if (pos < 85) {
        *r = (uint8_t)(255 - pos * 3);
        *g = (uint8_t)(pos * 3);
        *b = 0;
    } else if (pos < 170) {
        pos -= 85;
        *r = 0;
        *g = (uint8_t)(255 - pos * 3);
        *b = (uint8_t)(pos * 3);
    } else {
        pos -= 170;
        *r = (uint8_t)(pos * 3);
        *g = 0;
        *b = (uint8_t)(255 - pos * 3);
    }
}

static void fill_solid(uint8_t r, uint8_t g, uint8_t b)
{
    for (int i = 0; i < MLB7_NLED; i++) {
        s_fb[i][0] = r;
        s_fb[i][1] = g;
        s_fb[i][2] = b;
    }
}

static void render_rainbow(uint8_t phase)
{
    for (int i = 0; i < MLB7_NLED; i++) {
        wheel((uint8_t)(phase + i * 8), &s_fb[i][0], &s_fb[i][1], &s_fb[i][2]);
    }
}

static void render_breathe(uint8_t phase)
{
    uint8_t tri = (phase < 128) ? (uint8_t)(phase * 2) : (uint8_t)((255 - phase) * 2);
    uint8_t r = (uint8_t)(((uint16_t)s_solid[0] * tri) >> 8);
    uint8_t g = (uint8_t)(((uint16_t)s_solid[1] * tri) >> 8);
    uint8_t b = (uint8_t)(((uint16_t)s_solid[2] * tri) >> 8);
    fill_solid(r, g, b);
}

static void render_chase(uint8_t phase)
{
    uint8_t head = (uint8_t)((phase >> 2) % MLB7_NLED);
    for (int i = 0; i < MLB7_NLED; i++) {
        uint8_t dist = (uint8_t)((head - i + MLB7_NLED) % MLB7_NLED);
        uint8_t scale = (dist == 0) ? 255 : (dist == 1) ? 128 : (dist == 2) ? 48 : 0;
        s_fb[i][0] = (uint8_t)(((uint16_t)s_solid[0] * scale) >> 8);
        s_fb[i][1] = (uint8_t)(((uint16_t)s_solid[1] * scale) >> 8);
        s_fb[i][2] = (uint8_t)(((uint16_t)s_solid[2] * scale) >> 8);
    }
}

static void render_current_mode(void)
{
    if (s_mode == 1) {
        render_rainbow(s_phase);
    } else if (s_mode == 2) {
        render_breathe(s_phase);
    } else if (s_mode == 3) {
        render_chase(s_phase);
    } else {
        fill_solid(s_solid[0], s_solid[1], s_solid[2]);
    }
}

void mlb7_ws2812_init(void)
{
    spi0_p22_init();
    render_rainbow(s_phase);
    ws_show();
    LOG("[WS2812] init P22 SPI0 @6.4MHz (32 LEDs, mode=%d, bri=%d)\n", s_mode, s_brightness);
}

void mlb7_ws2812_tick(void)
{
    if (!s_power || s_mode == 0) {
        return;
    }
    s_phase += 2;
    render_current_mode();
    ws_show();
}

uint8_t mlb7_ws2812_is_animating(void)
{
    return (s_power && s_mode != 0) ? 1 : 0;
}

void mlb7_ws2812_handle_cmd(const uint8_t* data, uint16_t len)
{
    if (!data || len < 2) {
        return;
    }
    uint8_t cmd = data[0];
    switch (cmd) {
    case 0x01: /* Power: 01 00 = OFF, 01 01 = ON */
        s_power = data[1] ? 1 : 0;
        if (s_power && s_mode == 1) {
            render_rainbow(s_phase);
        }
        ws_show();
        break;

    case 0x02: /* Solid RGB: 02 RR GG BB */
        if (len >= 4) {
            s_mode = 0;
            s_power = 1;
            s_solid[0] = data[1];
            s_solid[1] = data[2];
            s_solid[2] = data[3];
            fill_solid(s_solid[0], s_solid[1], s_solid[2]);
            ws_show();
        }
        break;

    case 0x03: /* Brightness: 03 BB (0..255) */
        s_brightness = data[1];
        ws_show();
        break;

    case 0x04: /* Mode: 04 00=solid, 01=rainbow, 02=breathe, 03=chase */
        s_mode = (data[1] <= 3) ? data[1] : 0;
        s_power = 1;
        render_current_mode();
        ws_show();
        break;

    case 0x05: /* Single pixel: 05 IDX RR GG BB (IDX=0xFF -> all) */
        if (len >= 5) {
            s_mode = 0;
            s_power = 1;
            if (data[1] == 0xFF) {
                fill_solid(data[2], data[3], data[4]);
            } else if (data[1] < MLB7_NLED) {
                s_fb[data[1]][0] = data[2];
                s_fb[data[1]][1] = data[3];
                s_fb[data[1]][2] = data[4];
            }
            ws_show();
        }
        break;

    case 0x06: /* Bulk pixels: 06 START_IDX R G B ... */
        if (len >= 5) {
            s_mode = 0;
            s_power = 1;
            uint16_t idx = data[1];
            for (uint16_t pos = 2; pos + 2 < len && idx < MLB7_NLED; pos += 3, idx++) {
                s_fb[idx][0] = data[pos];
                s_fb[idx][1] = data[pos + 1];
                s_fb[idx][2] = data[pos + 2];
            }
            ws_show();
        }
        break;

    default:
        break;
    }
}
