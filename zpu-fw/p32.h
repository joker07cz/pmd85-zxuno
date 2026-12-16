#ifndef P32_H
#define P32_H

/* Emulace disketove jednotky PMD 32-SD (protokol viz pmd85.borik.net): druha strana i8255 v modu 2
   na portech 4C-4F (rtl/pmd32_port.v). Disky A:-D: jsou obrazy .p32 (360 kB) na SD karte. */

#define P32_IMAGE  368640u      /* 80 stop x 36 sektoru x 128 B */

void p32_poll(void);            /* volat co nejcasteji (nejmene jednou za par ms) */
/* vlozi obraz do mechaniky d (0-3); vraci 0 nebo kod chyby protokolu (6 nenalezen, 99h jina chyba) */
int  p32_insert(int d, unsigned int cluster, unsigned int size, int wp, const char *name);
void p32_eject(int d);
const char *p32_name(int d);    /* jmeno vlozeneho obrazu, 0 = mechanika je prazdna */

#endif
