#ifndef SD_H
#define SD_H

int sd_init(void);
/* precte sektor do buf (zarovnaneho na 4 bajty); buf == 0: prvnich dma_bytes bajtu jde DMA do SRAM od HW_DMA_ADDR */
int sd_read_sector(unsigned int lba, unsigned char *buf);
/* zapise sektor z buf (zarovnany na 4 bajty) */
int sd_write_sector(unsigned int lba, const unsigned char *buf);
extern int sd_dma_bytes;

#endif
