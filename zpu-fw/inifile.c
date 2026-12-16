/* Soubor INI na SD karte, viz inifile.h. Zadne zmeny FAT: zapisuji se jen sektory uvnitr prideleneho retezce clusteru
   a jen do velikosti souboru zaokrouhlene na sektor; bajty za koncem souboru v poslednim sektoru lezi v uz
   prideleneho clusteru a nikdo je necte (FAT ani adresar je nezajimaji). */
#include "sd.h"
#include "fat.h"
#include "inifile.h"

static struct dirent de;

int inifile_open(void)
{
    if (!sd_init())
        return INI_NOCARD;
    if (!fat_mount())
        return INI_NOFAT;
    return INI_OK;
}

int inifile_find(const char *path, struct inifile *f)
{
    unsigned int c, s, lim;
    unsigned int i;

    if (!fat_find(path, &de)) {
        if (fat_error)
            return INI_READ;
        return INI_NOFILE;
    }
    f->size = de.size;
    f->serial = fat_serial;
    lim = de.size;
    if (lim > INI_MAX)
        lim = INI_MAX;
    f->nsec = (lim + 511) >> 9;
    c = de.cluster;
    s = 0;
    for (i = 0; i < f->nsec; ++i) {
        if (s == fat_cs) {
            c = fat_next(c);
            s = 0;
        }
        if (c < 2)
            return INI_READ;                /* retez clusteru je kratsi nez velikost souboru */
        f->lba[i] = fat_lba(c) + s;
        ++s;
    }
    if (fat_error)
        return INI_READ;
    return INI_OK;
}

/* po chybe znovu otevrit kartu, ale jen kdyz je v ni tentyz svazek */
static int reopen(const struct inifile *f)
{
    if (sd_init() && fat_mount() && fat_serial == f->serial)
        return 1;
    return 0;
}

int inifile_read(const struct inifile *f, char *buf)
{
    unsigned int i, n;

    for (i = 0; i < f->nsec; ++i)
        if (!sd_read_sector(f->lba[i], (unsigned char *)buf + (i << 9))) {
            if (!reopen(f) || !sd_read_sector(f->lba[i], (unsigned char *)buf + (i << 9)))
                return -1;
        }
    n = f->size;
    if (n > INI_MAX)
        n = INI_MAX;
    return n;
}

int inifile_write(const struct inifile *f, const char *buf)
{
    unsigned int i;

    for (i = 0; i < f->nsec; ++i)
        if (!sd_write_sector(f->lba[i], (const unsigned char *)buf + (i << 9))) {
            if (!reopen(f) || !sd_write_sector(f->lba[i], (const unsigned char *)buf + (i << 9)))
                return INI_WRITE;
        }
    return INI_OK;
}
