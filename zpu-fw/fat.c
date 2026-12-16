/*
Cteni FAT16 / FAT32. Odvozeno z minfat.c (projekt ZPUFlex / MiSTLita). Hlavicka predlohy:

Copyright 2005, 2006, 2007 Dennis van Weeren
Copyright 2008, 2009 Jakub Bednarski
Copyright 2021 Alastair M. Robinson

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

Proti minfat: jen cteni a jen to, co potrebuje vyber ROM modulu; pole se ctou po bajtech; hleda se ve
vsech ctyrech oddilech; dlouha jmena nemuzou pretect a vzdy jsou ukoncena; chyba cteni zastavi
prochazeni.
*/
#include "sd.h"
#include "fat.h"

unsigned int fat_serial;
int fat_error;

static unsigned char sector[512] __attribute__((aligned(4)));
static unsigned int cached;

static int fat32;
static int cs_shift;                    /* log2 sektoru v clusteru */
static unsigned int cs;                 /* sektoru v clusteru */
unsigned int fat_cs;
static unsigned int fat_start, data_start, root_start, root_sectors, root_cluster;

/* stav prochazeni adresare */
static unsigned int dir_cluster, dir_lba, dir_left, dir_total;
static int dir_index;

static unsigned int le16(const unsigned char *p) { return p[0] | (p[1] << 8); }
static unsigned int le32(const unsigned char *p) { return le16(p) | (le16(p + 2) << 16); }

static int read_cached(unsigned int lba)
{
    if (cached == lba)
        return 1;
    cached = 0xffffffff;
    if (!sd_read_sector(lba, sector)) {
        fat_error = 1;
        return 0;
    }
    cached = lba;
    return 1;
}

static int sig(const unsigned char *p, const char *s)
{
    while (*s)
        if (*p++ != *s++)
            return 0;
    return 1;
}

static int is_bpb(void)
{
    if (sector[0] != 0xeb && sector[0] != 0xe9)
        return 0;
    if (le16(sector + 11) != 512 || sector[510] != 0x55 || sector[511] != 0xaa)
        return 0;
    return sig(sector + 0x36, "FAT16") || sig(sector + 0x52, "FAT32");
}

int fat_mount(void)
{
    unsigned int boot = 0, fat_size, entries, i, part[4];

    fat_error = 0;
    cached = 0xffffffff;
    if (!read_cached(0))
        return 0;

    if (!is_bpb()) {                    /* neni primo svazek: tabulka oddilu */
        if (sector[510] != 0x55 || sector[511] != 0xaa)
            return 0;
        for (i = 0; i < 4; ++i)
            part[i] = sector[446 + 4 + (i << 4)] ? le32(sector + 446 + 8 + (i << 4)) : 0;
        for (i = 0; ; ++i) {
            if (i == 4)
                return 0;
            if (part[i] && read_cached(part[i]) && is_bpb())
                break;
        }
        boot = part[i];
    }

    fat32 = sig(sector + 0x52, "FAT32");
    cs = fat_cs = sector[13];
    for (cs_shift = 0; cs_shift < 8 && (1u << cs_shift) != cs; ++cs_shift)
        ;
    if (cs_shift == 8)
        return 0;

    fat_start = boot + le16(sector + 14);
    entries = le16(sector + 17);
    fat_size = fat32 ? le32(sector + 36) : le16(sector + 22);
    root_start = fat_start;
    for (i = 0; i < sector[16]; ++i)
        root_start += fat_size;
    root_sectors = fat32 ? 0 : (entries + 15) >> 4;
    data_start = root_start + root_sectors;
    root_cluster = fat32 ? le32(sector + 44) : 0;
    fat_serial = le32(sector + (fat32 ? 67 : 39));
    return 1;
}

/* dalsi cluster retezce; 0 = konec nebo chyba */
static unsigned int next_cluster(unsigned int cluster)
{
    unsigned int n;

    if (fat32) {
        if (!read_cached(fat_start + (cluster >> 7)))
            return 0;
        n = le32(sector + ((cluster & 127) << 2)) & 0x0fffffff;
        return (n < 2 || n >= 0x0ffffff7) ? 0 : n;
    }
    if (!read_cached(fat_start + (cluster >> 8)))
        return 0;
    n = le16(sector + ((cluster & 255) << 1));
    return (n < 2 || n >= 0xfff7) ? 0 : n;
}

static unsigned int cluster_lba(unsigned int cluster)
{
    return data_start + ((cluster - 2) << cs_shift);
}

/* obsah sektoru lba z cache (pro kontrolu hlavicky souboru) nebo 0 pri chybe cteni */
const unsigned char *fat_peek(unsigned int lba)
{
    if (!read_cached(lba))
        return 0;
    return sector;
}

unsigned int fat_next(unsigned int cluster)
{
    return next_cluster(cluster);
}

unsigned int fat_lba(unsigned int cluster)
{
    return cluster_lba(cluster);
}

void fat_opendir(unsigned int cluster)
{
    if (!cluster)
        cluster = root_cluster;
    dir_cluster = cluster;
    if (cluster) {
        dir_lba = cluster_lba(cluster);
        dir_left = cs;
    } else {                            /* koren FAT16 */
        dir_lba = root_start;
        dir_left = root_sectors;
    }
    dir_index = 0;
    dir_total = 0;
    fat_error = 0;
}

/* dalsi 32B zaznam adresare, 0 = konec */
static const unsigned char *next_entry(void)
{
    const unsigned char *p;

    if (dir_index == 16) {
        dir_index = 0;
        ++dir_lba;
        --dir_left;
    }
    if (!dir_left) {
        if (!dir_cluster || !(dir_cluster = next_cluster(dir_cluster)))
            return 0;
        dir_lba = cluster_lba(dir_cluster);
        dir_left = cs;
    }
    if (++dir_total > 8192 || !read_cached(dir_lba))
        return 0;
    p = sector + (dir_index++ << 5);
    return p[0] ? p : 0;                /* 0 = dal uz nic neni */
}

int fat_readdir(struct dirent *e)
{
    static const unsigned char lfn_pos[13] = { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };
    const unsigned char *p;
    int lfn = 0, i, o, n;

    while ((p = next_entry()) != 0) {
        if (p[0] == 0xe5) {
            lfn = 0;
            continue;
        }
        if (p[11] == ATTR_LFN) {
            n = (p[0] & 0x1f) - 1;
            o = 0;
            for (i = 0; i < n && o <= LFN_MAX; ++i)
                o += 13;
            if (p[0] & 0x40) {          /* prvni zaznam jmena: za nim uz nic */
                lfn = 1;
                for (i = o; i <= LFN_MAX; ++i)
                    e->name[i] = 0;
            }
            for (i = 0; i < 13 && o + i < LFN_MAX; ++i)
                e->name[o + i] = p[lfn_pos[i] + 1] ? '?' : p[lfn_pos[i]];
            e->name[LFN_MAX] = 0;
            continue;
        }
        if (p[11] & ATTR_VOLUME) {
            lfn = 0;
            continue;
        }

        e->attr = p[11];
        e->cluster = le16(p + 26) | (fat32 ? le16(p + 20) << 16 : 0);
        e->size = le32(p + 28);
        for (i = 0; i < 3; ++i)
            e->ext[i] = p[8 + i];
        e->ext[3] = 0;

        if (!lfn) {                     /* jmeno 8.3; bity 3 a 4 bajtu 12 = mala pismena */
            for (n = 0; n < 8 && p[n] != ' '; ++n)
                e->name[n] = ((p[12] & 0x08) && p[n] >= 'A' && p[n] <= 'Z') ? p[n] + 32 : p[n];
            if (p[8] != ' ') {
                e->name[n++] = '.';
                for (i = 8; i < 11 && p[i] != ' '; ++i)
                    e->name[n++] = ((p[12] & 0x10) && p[i] >= 'A' && p[i] <= 'Z') ? p[i] + 32 : p[i];
            }
            e->name[n] = 0;
        }
        return 1;
    }
    return 0;
}

static int lower(int c)
{
    return (c >= 'A' && c <= 'Z') ? c + 32 : c;
}

/* shoduji se prvnich 26 znaku */
static int same_name(const char *a, const char *b)
{
    int i;

    for (i = 0; i < 26; ++i) {
        if (lower(a[i]) != lower(b[i]))
            return 0;
        if (!a[i])
            return 1;
    }
    return 1;
}

int fat_find(const char *p, struct dirent *e)
{
    unsigned int dir = 0;
    char comp[27];
    int n, last, found;

    for (;;) {
        while (*p == '/')
            ++p;
        for (n = 0; *p && *p != '/'; ++p)
            if (n < 26)
                comp[n++] = *p;
        comp[n] = 0;
        if (!n)
            return 0;
        last = 1;
        if (*p)
            last = 0;
        fat_opendir(dir);
        found = 0;
        while (fat_readdir(e)) {
            if (e->name[0] == '.')
                continue;
            if (last) {
                if (e->attr & (ATTR_DIRECTORY | ATTR_VOLUME))
                    continue;
            } else if (!(e->attr & ATTR_DIRECTORY))
                continue;
            if (same_name(e->name, comp)) {
                found = 1;
                break;
            }
        }
        if (!found)
            return 0;
        if (last)
            return 1;
        dir = e->cluster;
    }
}

int fat_load(unsigned int cluster, unsigned int size)
{
    unsigned int s = 0, n;

    fat_error = 0;
    while (size) {
        if (s == cs) {
            cluster = next_cluster(cluster);
            s = 0;
        }
        if (cluster < 2)
            return 0;
        n = size > 512 ? 512 : size;
        sd_dma_bytes = n;
        if (!sd_read_sector(cluster_lba(cluster) + s, 0))
            return 0;
        size -= n;
        ++s;
    }
    return 1;
}
