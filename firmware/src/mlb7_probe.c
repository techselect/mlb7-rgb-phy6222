/*===========================================================================
 * mlb7_probe.c -- bare-metal UART bisection probe for the MLB7-1097-RGB.
 *
 * Self-contained (zero SDK/ROM deps): direct register writes only, exactly the
 * sequence proven in boot_bisect/firmware/custom_boot.c. Used to find where the
 * SDK init hangs on this chip by printing a marker at successive points in
 * main(). TX on P9 @ 115200. Divisor is a parameter because the ROM hands off
 * at 32 MHz (divisor 17) and the SDK then switches to 16 MHz (divisor 9) inside
 * hal_rfphy_init -- so markers BEFORE the switch use 17, AFTER use 9.
 *
 * Revert: remove the #include + MLB7_PROBE() calls in main.c and the
 * `SRC_PRJ += mlb7_probe.c` line in the Makefile.
 *=========================================================================*/
#include <stdint.h>
#include "mlb7_probe.h"

#define REG32(a) (*(volatile uint32_t *)(a))
#define REG8(a)  (*(volatile uint8_t  *)(a))

#define PCR_SW_RESET0  REG32(0x40000000)
#define PCR_SW_CLK     REG32(0x40000008)
#define IOMUX_FULLMUX0 REG32(0x4000380C)
#define IOMUX_GPIO_SEL2 REG32(0x40003800 + 0x18 + 2*4)
#define UART_THR REG8 (0x40004000)
#define UART_DLL REG8 (0x40004000)
#define UART_DLM REG8 (0x40004004)
#define UART_IER REG32(0x40004004)
#define UART_FCR REG8 (0x40004008)
#define UART_LCR REG8 (0x4000400C)
#define UART_MCR REG8 (0x40004010)
#define UART_LSR REG8 (0x40004014)
#define LSR_THRE 0x20u

#define MOD_IOMUX 7
#define MOD_UART0 8
#define MOD_GPIO  13
#define FMUX_UART0_TX 4

static void pdelay(volatile uint32_t n){ while(n--) __asm__ volatile("nop"); }

static void probe_uart_init(uint32_t div)
{
    PCR_SW_CLK |= (1u<<MOD_IOMUX)|(1u<<MOD_UART0)|(1u<<MOD_GPIO);
    PCR_SW_RESET0 &= ~(1u<<MOD_UART0); pdelay(8);
    PCR_SW_RESET0 |=  (1u<<MOD_UART0);
    {   /* P9 -> UART0 TX: gpio_sel[2] bits[13:8]=4 ; full_mux0_en bit9 */
        uint32_t v = IOMUX_GPIO_SEL2;
        v &= ~(0x3Fu<<8); v |= ((uint32_t)FMUX_UART0_TX<<8);
        IOMUX_GPIO_SEL2 = v;
        IOMUX_FULLMUX0 |= (1u<<9);
    }
    UART_LCR = 0x00; UART_MCR = 0x00;
    UART_LCR = 0x80;
    UART_DLM = (div>>8)&0xFF; UART_DLL = div&0xFF;
    UART_LCR = 0x03; UART_FCR = 0x07; UART_IER = 0x00;
}

/* NOTE: deliberately does NOT mask interrupts -- masking could change whether
 * an init step that waits on an IRQ (clock-ready, calibration-done) completes,
 * giving a false hang. UART IRQs are off (IER=0); other IRQs may preempt the
 * print harmlessly. */
void mlb7_probe(const char *marker, uint32_t div)
{
    probe_uart_init(div);
    while (*marker) { while(!(UART_LSR & LSR_THRE)){} UART_THR = (uint8_t)*marker++; }
    pdelay(40000);                        /* let the shifter drain before we move on */
}
