/* SD karta pres SPI. Poradi prikazu pri inicializaci podle spi.c z ZPUFlex (A. M. Robinson);
   navic maji vsechna cekani casovy limit a data umi jit DMA primo do SRAM. */
#include "hw.h"
#include "sd.h"

int sd_dma_bytes;
static int sd_is_sdhc;

static int spi(int v)
{
    HW_SPI = v & 0xff;                  /* bit 8 by znamenal 32bitovy prenos */
    return HW_SPI & 0xff;
}

static void spi_spin(void)
{
    int i;
    for (i = 0; i < 20; ++i)
        spi(0xff);
}

/* prikaz; vraci R1 nebo 0xff, kdyz karta neodpovi */
static int cmd(int c, unsigned int arg, int crc)
{
    int i, r;

    spi(0xff);
    spi(c);
    spi(arg >> 24);
    spi(arg >> 16);
    spi(arg >> 8);
    spi(arg);
    spi(crc);
    for (i = 0; i < 100; ++i) {
        r = spi(0xff);
        if (r != 0xff)
            break;
    }
    return r;
}

static int wait_ready(void)
{
    unsigned int t0 = HW_MS;

    while (HW_MS - t0 < 1500) {
        if (sd_is_sdhc) {                       /* karta V2: ACMD41 s HCS */
            if (cmd(0x77, 0, 0xff) == 1 && cmd(0x69, 0x40000000, 0x87) == 0)
                return 1;
        } else if (cmd(0x41, 0, 0xff) == 0)     /* stara karta: CMD1 */
            return 1;
    }
    return 0;
}

int sd_init(void)
{
    int i, r;

    sd_is_sdhc = 0;
    for (i = 0; ; ++i) {
        if (i == 5)
            return 0;
        HW_SPI_CS = 0;
        spi_spin();                             /* aspon 74 hodin bez vyberu */
        HW_SPI_CS = 1;
        if (cmd(0x40, 0, 0x95) == 1)            /* CMD0: rezim SPI */
            break;
    }

    if (cmd(0x48, 0x1aa, 0x87) == 1) {          /* CMD8: karta V2 */
        r = 0;
        for (i = 0; i < 4; ++i)
            r = (r << 8) | spi(0xff);
        if ((r & 0xffff) != 0x1aa)
            return 0;
        sd_is_sdhc = 1;
    }

    if (!wait_ready())
        return 0;

    if (sd_is_sdhc) {
        if (cmd(0x7a, 0, 0xff) != 0)            /* CMD58: OCR, bit 30 = adresuje se po sektorech */
            return 0;
        r = spi(0xff);
        for (i = 0; i < 3; ++i)
            spi(0xff);
        sd_is_sdhc = (r & 0x40) != 0;
    }
    if (!sd_is_sdhc && cmd(0x50, 512, 0xff) != 0)   /* CMD16: blok 512 B */
        return 0;

    HW_SPI_CS = 0;
    spi(0xff);
    return 1;
}

int sd_read_sector(unsigned int lba, unsigned char *buf)
{
    unsigned int t0;
    int i, r, ok = 0;

    HW_SPI_CS = 0x101;                          /* vybrat, rychle hodiny */
    if (cmd(0x51, sd_is_sdhc ? lba : lba << 9, 0xff) == 0) {
        t0 = HW_MS;
        do
            r = spi(0xff);
        while (r == 0xff && HW_MS - t0 < 500);

        if (r == 0xfe) {                        /* zacatek dat */
            if (buf) {                          /* po slovech; ZPU je big-endian, poradi bajtu sedi */
                unsigned int *w = (unsigned int *)buf;
                for (i = 0; i < 128; ++i) {
                    HW_SPI = 0x1ff;
                    *w++ = HW_SPI;
                }
            } else {
                HW_DMA = sd_dma_bytes;
                HW_DMA = DMA_DISCARD | (512 - sd_dma_bytes);
            }
            spi(0xff);                          /* CRC */
            spi(0xff);
            ok = 1;
        }
    }
    HW_SPI_CS = 0x100;
    spi(0xff);
    return ok;
}

/* zapise sektor (512 B, buf zarovnany na 4 bajty); 1 = potvrzeno kartou */
int sd_write_sector(unsigned int lba, const unsigned char *buf)
{
    unsigned int t0;
    int i, r, ok = 0;

    HW_SPI_CS = 0x101;
    if (cmd(0x58, sd_is_sdhc ? lba : lba << 9, 0xff) == 0) {
        spi(0xff);
        spi(0xfe);                              /* zacatek dat */
        for (i = 0; i < 512; ++i)
            spi(buf[i]);
        spi(0xff);                              /* CRC (v rezimu SPI se nekontroluje) */
        spi(0xff);
        r = spi(0xff);
        if ((r & 0x1f) == 5) {                  /* data prijata */
            t0 = HW_MS;
            do
                r = spi(0xff);
            while (r != 0xff && HW_MS - t0 < 1000);     /* karta je zaneprazdnena, dokud vraci 0 */
            if (r == 0xff)
                ok = 1;
        }
    }
    HW_SPI_CS = 0x100;
    spi(0xff);
    return ok;
}
