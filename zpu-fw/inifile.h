#ifndef INIFILE_H
#define INIFILE_H

/* Soubor PMD85.INI / MATO.INI na SD karte. Soubor musi na karte predem existovat: firmware ho nikdy nevytvari,
   nezvetsuje ani neprodluzuje a nesahne do FAT ani do adresare. Cte a zapisuje se jen prvnich nejvyse 2 kB (4 sektory)
   uvnitr uz prideleneho retezce clusteru, takze mapovani je nejvyse 4 sektory (kazdy muze lezet jinde). */

#include "ini.h"

enum { INI_OK, INI_NOCARD, INI_NOFAT, INI_NOFILE, INI_READ, INI_WRITE, INI_SMALL };

struct inifile {
    unsigned int size;                  /* velikost souboru v adresari */
    unsigned int serial;                /* seriove cislo svazku, ve kterem soubor je */
    unsigned int nsec;                  /* sektoru k cteni a zapisu: (min(size, 2048) + 511) / 512 */
    unsigned int lba[INI_MAX / 512];
};

int inifile_open(void);                 /* sd_init + fat_mount: INI_OK, INI_NOCARD nebo INI_NOFAT */
/* najde soubor podle cesty (/PMD85/PMD85.INI, bez ohledu na velikost pismen) a namapuje sektory: INI_OK, INI_NOFILE, INI_READ */
int inifile_find(const char *path, struct inifile *f);
/* precte nejvic INI_MAX bajtu souboru do buf (zarovnany na 4 B, misto aspon INI_MAX + 4); vraci pocet bajtu, -1 pri chybe */
int inifile_read(const struct inifile *f, char *buf);
/* zapise f->nsec sektoru z buf; po chybe zkusi kartu znovu otevrit, ale jen kdyz je v ni tentyz svazek: INI_OK, INI_WRITE */
int inifile_write(const struct inifile *f, const char *buf);

#endif
