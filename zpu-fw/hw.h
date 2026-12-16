/* Registry periferii ZPU (rtl/sd_io.v) */
#ifndef HW_H
#define HW_H

#define REG(a)       (*(volatile unsigned int *)(0xFFFFFF00u | (a)))
#define HW_STATUS    REG(0xC0)
#define HW_KEY       REG(0xC4)
#define HW_TEXT      REG(0xC8)
#define HW_MS        REG(0xCC)
#define HW_SPI_CS    REG(0xD0)
#define HW_SPI       REG(0xD4)
#define HW_DMA       REG(0xD8)
#define HW_DMA_ADDR  REG(0xDC)
#define HW_RP_LEN    REG(0xE4)
#define HW_MEGA      REG(0xE8)
#define HW_P32       REG(0xF0)   /* PMD 32-SD: zapis = bajt pro pocitac, cteni = bajt od pocitace */
#define HW_CFG       REG(0xEC)   /* nastaveni OSD: b[1:0] output, [3:2] scanlines, [6:4] colour, [10:7] volume, [12:11] joy, 13 MIF 85, 14 Musica, 15 model */
#define HW_P32_ST    REG(0xF4)   /* cteni: b0 OBF, b1 IBF, b2 mod 2, b3 udalost; zapis b0 = smazat udalost */

#define ST_BROWSE    1          /* cteni */
#define ST_OPEN      2
#define ST_MATO      4
#define ST_MISS      8          /* Mega ROM ceka na sektor */
#define ST_P32       16         /* vyber souboru je pro PMD 32-SD (disky), jinak ROM Pack */
#define ST_MON       32         /* vyber souboru je pro monitor PMD / ROM Mata */
#define ST_V3        64         /* model PMD 85-3 */
#define CMD_HOLD     1          /* zapis */
#define CMD_DONE     2
#define CMD_CLR_OPEN 4

#define DMA_DISCARD  0x10000
#define ROM_MATO     (1u << 19) /* HW_DMA_ADDR: cil DMA je ROM v FPGA (BRAM), ne SRAM; adresa = offset v ROM */
#define ROM_2A       (2u << 19)
#define ROM_V3       (3u << 19)
#define ROMPACK_BASE 0x1C000    /* ROM modul v SRAM, viz rtl/rompack.v */
#define ROMPACK_MAX  0x10000
#define RP_MEGA      0x200000   /* HW_RP_LEN: Mega ROM */
#define MEGA_BASE    0x40000    /* cache sektoru Mega ROM, 512 pozic po 512 B */
#define MEGA_MAX     0x100000   /* 1 MB = 32 stranek po 32 kB */
#define MEGA_ERR     0x1000     /* HW_MEGA: chyba cteni */

#endif
