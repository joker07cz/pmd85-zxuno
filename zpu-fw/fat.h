#ifndef FAT_H
#define FAT_H

#define ATTR_HIDDEN    0x02
#define ATTR_SYSTEM    0x04
#define ATTR_VOLUME    0x08
#define ATTR_DIRECTORY 0x10
#define ATTR_LFN       0x0F
#define LFN_MAX        104          /* delsi dlouha jmena se zkrati */

struct dirent {
    unsigned char attr;
    unsigned int  cluster;
    unsigned int  size;
    char          name[LFN_MAX + 1];    /* dlouhe jmeno, jinak 8.3 */
    char          ext[4];               /* pripona kratkeho jmena */
};

int  fat_mount(void);                   /* FAT16 nebo FAT32 */
void fat_opendir(unsigned int cluster); /* 0 = koren */
int  fat_readdir(struct dirent *e);     /* 0 = konec */
/* soubor podle cesty /adresar/.../soubor (bez ohledu na velikost pismen; porovnava se nejvic 26 znaku kazde slozky,
   protoze delsi jmena jsou v seznamu OSD zkracena): 1 = nalezen (zaznam v *e), 0 = nenalezen nebo chyba (fat_error) */
int  fat_find(const char *path, struct dirent *e);
int  fat_load(unsigned int cluster, unsigned int size);     /* soubor DMA od HW_DMA_ADDR */
const unsigned char *fat_peek(unsigned int lba);            /* sektor z cache, 0 = chyba cteni */
unsigned int fat_next(unsigned int cluster);                /* dalsi cluster retezce, 0 = konec nebo chyba */
unsigned int fat_lba(unsigned int cluster);                 /* prvni sektor clusteru */
extern unsigned int fat_cs;                                 /* sektoru v clusteru */

extern unsigned int fat_serial;         /* seriove cislo svazku */
extern int fat_error;                   /* nastala chyba cteni */

#endif
