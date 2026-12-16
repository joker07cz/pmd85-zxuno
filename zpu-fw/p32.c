/* PMD 32-SD: protokol disketove jednotky (viz pmd32-protokol.txt na pmd85.borik.net a Pmd32.cpp z GPMD85emu,
   podle ktereho se stavovy automat radi). Pocitac posila povely a data, firmware odpovida; bajty jdou pres
   registry HW_P32 / HW_P32_ST (rtl/pmd32_port.v). Bez DMA a bez casovani: bajt se posle, jakmile je predchozi
   precten. Obraz disku je soubor .p32 na FAT; cte se a zapisuje po sektorech 512 B (logicky sektor 128 B
   lezi vzdy v jednom z nich). Zadne zmeny FAT: soubor se nikdy nezvetsuje. */
/* Vzor chovani: src/Pmd32.cpp z emulatoru GPMD85emu (kod neni prevzaty doslova, je napsany znovu v C).
   Hlavicka predlohy: */

/*	Pmd32.cpp: Class for emulation of disk drive PMD 32
	Copyright (c) 2008-2026 Roman Borik <pmd85emu@gmail.com>
	Copyright (c) 2011-2026 Martin Borik <martin@borik.net>

	Permission is hereby granted, free of charge, to any person obtaining
	a copy of this software and associated documentation files (the "Software"),
	to deal in the Software without restriction, including without limitation
	the rights to use, copy, modify, merge, publish, distribute, sublicense,
	and/or sell copies of the Software, and to permit persons to whom
	the Software is furnished to do so, subject to the following conditions:

	The above copyright notice and this permission notice shall be included
	in all copies or substantial portions of the Software.

	THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
	OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
	FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
	THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES
	OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
	ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE
	OR OTHER DEALINGS IN THE SOFTWARE.
*/
#include "hw.h"
#include "sd.h"
#include "fat.h"
#include "p32.h"

#define ACK 0x33
#define NAK 0x99
#define PRESENT_MS 25

#define E_OK 0
#define E_WP 1
#define E_FE 2
#define E_RE 3
#define E_WE 4
#define E_BD 5
#define E_NF 6
#define E_TL 7
#define E_CE 8
#define E_OTHER 0x99

#define NTRK 80
#define NSEC 36
#define MAX_RUNS 16
#define NAME_MAX 63

enum { S_IDLE, S_PRESENT, S_COMMAND, S_SECTOR, S_TRACK, S_DRIVE, S_WP, S_FINDTYPE, S_LENNAME, S_NAME,
       S_DATA, S_CRC, S_ACK, S_NAK, S_RESULT, S_OUT, S_OUTCRC };

struct drive {
    int used;
    int wp;
    unsigned int serial;
    unsigned int sectors;               /* 512B sektoru souboru */
    int nruns;
    struct { unsigned int first, lba; } run[MAX_RUNS];
    char name[NAME_MAX + 1];
};

static struct drive drv[4];

static unsigned char iobuf[512] __attribute__((aligned(4)));
static int io_d = -1;
static unsigned int io_idx;

static int st = S_IDLE;
static int cmd, crc, d, trk, sec, wp, cnt, dp, ftype, nlen;
static unsigned char dbuf[520];         /* data od pocitace (S: 512 + 1) */
static char nm[NAME_MAX + 2];           /* jmeno od pocitace */
static unsigned char obuf[NAME_MAX + 4];/* data pro pocitac (G, K, L, P) */
static const unsigned char *op;         /* odesilana data */
static int ocnt;
static unsigned int tpres;

/* adresar na karte pro povely K, L, M, H */
static int cwd_ok;
static unsigned int cwd_serial, cwd;
static char cwd_path[NAME_MAX + 1];
static struct dirent de;

static int lower(int c)
{
    return (c >= 'A' && c <= 'Z') ? c + 32 : c;
}

static int same(const char *a, const char *b)
{
    while (*a && lower(*a) == lower(*b)) {
        ++a;
        ++b;
    }
    return lower(*a) == lower(*b);
}

static int slen(const char *s)
{
    int n = 0;

    while (s[n])
        ++n;
    return n;
}

/* ---- obraz disku ---------------------------------------------------------------------------- */

static int build_runs(struct drive *p, unsigned int cluster, unsigned int size)
{
    unsigned int sectors = (size + 511) >> 9, done = 0, prev = 0;
    int n = 0;

    fat_error = 0;
    while (done < sectors) {
        if (cluster < 2)
            return 0;
        if (n && cluster == prev + 1) {
        } else {
            if (n == MAX_RUNS)
                return 0;
            p->run[n].first = done;
            p->run[n].lba = fat_lba(cluster);
            ++n;
        }
        prev = cluster;
        done += fat_cs;
        if (done < sectors)
            cluster = fat_next(cluster);
    }
    if (fat_error)
        return 0;
    p->nruns = n;
    p->sectors = sectors;
    return 1;
}

int p32_insert(int dn, unsigned int cluster, unsigned int size, int w, const char *name)
{
    struct drive *p = &drv[dn];
    int i;

    if (io_d == dn)
        io_d = -1;
    p->used = 0;
    if (size < P32_IMAGE)
        return E_OTHER;
    if (!build_runs(p, cluster, size))
        return E_OTHER;
    p->serial = fat_serial;
    p->wp = w;
    while (*name == '/')
        ++name;
    for (i = 0; i < NAME_MAX && name[i]; ++i)
        p->name[i] = name[i];
    p->name[i] = 0;
    p->used = 1;
    return E_OK;
}

void p32_eject(int dn)
{
    drv[dn].used = 0;
    if (io_d == dn)
        io_d = -1;
}

const char *p32_name(int dn)
{
    if (drv[dn].used)
        return drv[dn].name;
    return 0;
}

static unsigned int lba_of(const struct drive *p, unsigned int idx)
{
    int i;

    for (i = p->nruns - 1; p->run[i].first > idx; --i)
        ;
    return p->run[i].lba + (idx - p->run[i].first);
}

/* po chybe cteni zkusit kartu znovu otevrit, ale jen kdyz je v ni tentyz svazek */
static int reopen(const struct drive *p)
{
    return sd_init() && fat_mount() && fat_serial == p->serial;
}

static int sec_read(int dn, unsigned int idx)
{
    struct drive *p = &drv[dn];
    unsigned int lba;

    if (io_d == dn && io_idx == idx)
        return 1;
    io_d = -1;
    if (idx >= p->sectors)
        return 0;
    lba = lba_of(p, idx);
    if (!sd_read_sector(lba, iobuf)) {
        if (!reopen(p) || !sd_read_sector(lba, iobuf))
            return 0;
    }
    io_d = dn;
    io_idx = idx;
    return 1;
}

static int sec_write(int dn, unsigned int idx)
{
    struct drive *p = &drv[dn];
    unsigned int lba = lba_of(p, idx);

    if (sd_write_sector(lba, iobuf))
        return 1;
    if (!reopen(p))
        return 0;
    return sd_write_sector(lba, iobuf);
}

/* logicky sektor sec na stope trk: vraci posun v souboru nebo 0xffffffff, kdyz neexistuje */
static unsigned int offset(int dn, int s, int t)
{
    if (!drv[dn].used || s >= NSEC || t >= NTRK)
        return 0xffffffffu;
    return ((unsigned int)(t * NSEC + s)) << 7;
}

static int read_logical(void)
{
    unsigned int o = offset(d, sec, trk);

    if (o == 0xffffffffu || !sec_read(d, o >> 9))
        return 0;
    op = iobuf + (o & 511);
    return 1;
}

static int write_logical(void)             /* T, W */
{
    unsigned int o = offset(d, sec, trk);
    int i;

    if (o == 0xffffffffu)
        return E_WE;
    if (drv[d].wp)
        return E_WP;
    if (!sec_read(d, o >> 9))
        return E_WE;
    for (i = 0; i < 128; ++i)
        iobuf[(o & 511) + i] = dbuf[i];
    if (!sec_write(d, o >> 9)) {
        io_d = -1;
        return E_WE;
    }
    return E_OK;
}

static int write_physical(void)            /* S: 512 B zarovnano na 4 logicke sektory */
{
    unsigned int o;
    int i;

    sec &= 0x3c;
    o = offset(d, sec, trk);
    if (o == 0xffffffffu)
        return E_WE;
    if (drv[d].wp)
        return E_WP;
    io_d = -1;
    for (i = 0; i < 512; ++i)
        iobuf[i] = dbuf[i];
    return sec_write(d, o >> 9) ? E_OK : E_WE;
}

static int format_track(void)              /* F: stopa se naplni E5h */
{
    unsigned int o = offset(d, 0, trk);
    unsigned int i;

    if (o == 0xffffffffu)
        return E_FE;
    if (drv[d].wp)
        return E_WP;
    io_d = -1;
    for (i = 0; i < 512; ++i)
        iobuf[i] = 0xe5;
    for (i = 0; i < (NSEC << 7) >> 9; ++i)
        if (!sec_write(d, (o >> 9) + i))
            return E_WE;
    return E_OK;
}

/* ---- adresare na karte ---------------------------------------------------------------------- */

static int cwd_init(void)
{
    int i;

    if (cwd_ok && cwd_serial == fat_serial)
        return 1;
    if (!fat_mount() && !(sd_init() && fat_mount()))     /* karta je obvykle uz inicializovana: staci cist */
        return 0;
    cwd = 0;
    cwd_path[0] = 0;
    fat_opendir(0);
    while (fat_readdir(&de))
        if ((de.attr & ATTR_DIRECTORY) && same(de.name, "PMD85")) {
            cwd = de.cluster;
            for (i = 0; de.name[i] && i < NAME_MAX; ++i)
                cwd_path[i] = de.name[i];
            cwd_path[i] = 0;
            break;
        }
    cwd_serial = fat_serial;
    cwd_ok = 1;
    return 1;
}

/* najde polozku jmena (vcetne cest po '/') od cluster; 1 = nalezeno v de */
static int resolve(const char *name)
{
    unsigned int cl = cwd;
    char part[NAME_MAX + 1];
    int i, last;

    if (*name == '/') {
        cl = 0;
        while (*name == '/')
            ++name;
    }
    for (;;) {
        for (i = 0; *name && *name != '/'; ++i)
            part[i] = *name++;
        part[i] = 0;
        while (*name == '/')
            ++name;
        last = (*name == 0);
        if (i == 0)
            return 0;
        fat_opendir(cl);
        for (;;) {
            if (!fat_readdir(&de))
                return 0;
            if (de.name[0] != '.' && same(de.name, part))
                break;
        }
        if (last)
            return 1;
        if (!(de.attr & ATTR_DIRECTORY))
            return 0;
        cl = de.cluster;
    }
}

/* ---- prijem bajtu od pocitace --------------------------------------------------------------- */

static void got(int v)
{
    if (st == S_PRESENT) {
        if (v == 0xaa && drv[0].used)
            st = S_COMMAND;
    }
    else if (st == S_COMMAND) {
        cmd = v;
        crc = v;
        switch (v) {
        case 'B': case '*': case '@': case 'K':
            st = S_CRC;
            break;
        case 'Q': case 'R': case 'T': case 'W': case 'S': case 'F':
            st = S_SECTOR;
            break;
        case 'I': case 'G': case 'H': case 'P':
            st = S_DRIVE;
            break;
        case 'L':
            st = S_FINDTYPE;
            break;
        case 'M': case 'N':
            st = S_LENNAME;
            break;
        case 0xaa:
            break;
        default:
            st = S_PRESENT;
            break;
        }
    }
    else if (st == S_SECTOR) {
        sec = v;
        d = sec >> 6;
        if (d > 0 && d < 3)
            d ^= 3;
        sec &= 0x3f;
        crc ^= v;
        st = S_TRACK;
    }
    else if (st == S_TRACK) {
        trk = v;
        crc ^= v;
        if (cmd == 'T' || cmd == 'W' || cmd == 'S') {
            dp = 0;
            cnt = (cmd == 'S') ? 513 : 128;
            st = S_DATA;
        } else
            st = S_CRC;
    }
    else if (st == S_DRIVE) {
        d = v;
        crc ^= v;
        st = (cmd == 'H') ? S_WP : S_CRC;
    }
    else if (st == S_WP) {
        wp = v;
        crc ^= v;
        st = S_LENNAME;
    }
    else if (st == S_DATA) {
        dbuf[dp++] = v;
        crc ^= v;
        if (--cnt == 0)
            st = S_CRC;
    }
    else if (st == S_FINDTYPE) {
        ftype = v;
        crc ^= v;
        st = S_CRC;
    }
    else if (st == S_LENNAME) {
        crc ^= v;
        nlen = v;
        dp = 0;
        nm[0] = 0;
        if (v == 0 || v == 0xff)
            st = S_CRC;
        else {
            cnt = v;
            st = S_NAME;
        }
    }
    else if (st == S_NAME) {
        if (dp < NAME_MAX)
            nm[dp++] = v;
        nm[dp] = 0;
        crc ^= v;
        if (--cnt == 0)
            st = S_CRC;
    }
    else if (st == S_CRC) {
        if (v == crc)
            st = S_ACK;
        else
            st = S_NAK;
    }
}

/* ---- odpoved -------------------------------------------------------------------------------- */

static int out_start(const unsigned char *p, int n)
{
    op = p;
    ocnt = n;
    crc = 0;
    st = S_OUT;
    return 0;
}

static int send_out(void)
{
    int v = *op++;

    crc ^= v;
    if (--ocnt == 0)
        st = S_OUTCRC;
    return v;
}

/* K a L: odpoved bez bajtu ERR */
static int out_text(const char *s, int n, int dir)
{
    int i = 0, k = 0;

    if (n > 33)
        n = 33;
    if (n && dir)
        obuf[1 + k++] = '[';
    while (i < n && k < NAME_MAX)
        obuf[1 + k++] = s[i++];
    if (n && dir && k < NAME_MAX)
        obuf[1 + k++] = ']';
    obuf[0] = k;
    out_start(obuf, k + 1);
    return send_out();
}

static int result(void)
{
    int i, n, e;

    st = S_COMMAND;
    switch (cmd) {
    case 'B':
        d = 0; trk = 0; sec = 0;
        /* dal jako Q */
    case 'Q':
    case 'R':
        if (read_logical()) {
            out_start(op, 128);
            return E_OK;
        }
        return E_RE;
    case 'T':
    case 'W':
        return write_logical();
    case 'S':
        return write_physical();
    case 'F':
        return format_track();
    case 'I': case '*': case '@':
        return E_OK;
    case 'G':
        if (d > 3)
            return E_BD;
        if (drv[d].used) {
            n = slen(drv[d].name);
            obuf[0] = drv[d].wp;
            obuf[1] = n;
            for (i = 0; i < n; ++i)
                obuf[2 + i] = drv[d].name[i];
        } else {
            obuf[0] = 0;
            obuf[1] = 0;
            n = 0;
        }
        out_start(obuf, 2 + n);
        return E_OK;
    case 'P':
        if (d > 3)
            return E_BD;
        if (drv[d].used) {
            obuf[0] = NTRK; obuf[1] = NSEC; obuf[2] = 2;
        } else {
            obuf[0] = 0; obuf[1] = 0; obuf[2] = 0;
        }
        out_start(obuf, 3);
        return E_OK;
    case 'H':
        if (d > 3)
            return E_BD;
        if (nlen == 0) {
            p32_eject(d);
            return E_OK;
        }
        if (nlen == 0xff) {
            drv[d].wp = wp;
            return E_OK;
        }
        if (nlen > NAME_MAX)
            return E_TL;
        if (!cwd_init() || !resolve(nm) || (de.attr & ATTR_DIRECTORY))
            return E_NF;
        e = p32_insert(d, de.cluster, de.size, wp, nm);
        return e;
    case 'N':
        return E_CE;                    /* vytvareni novych obrazu firmware neumi */
    case 'M':
        if (nlen == 0 || !cwd_init())
            return E_NF;
        if (nm[0] == '.' && nm[1] == 0)
            return E_OK;
        if (nm[0] == '.' && nm[1] == '.' && nm[2] == 0) {
            if (!cwd_path[0])
                return E_NF;
            fat_opendir(cwd);
            while (fat_readdir(&de))
                if (de.name[0] == '.' && de.name[1] == '.') {
                    cwd = de.cluster;
                    n = slen(cwd_path);
                    while (n && cwd_path[--n] != '/')
                        ;
                    cwd_path[n] = 0;
                    return E_OK;
                }
            return E_NF;
        }
        if (!resolve(nm) || !(de.attr & ATTR_DIRECTORY))
            return E_NF;
        n = slen(cwd_path);
        if (n + 2 + slen(nm) > NAME_MAX)
            return E_TL;
        if (n)
            cwd_path[n++] = '/';
        for (i = 0; nm[i]; ++i)
            cwd_path[n++] = nm[i];
        cwd_path[n] = 0;
        cwd = de.cluster;
        return E_OK;
    }
    return E_OK;
}

/* K a L nemaji bajt ERR: ACK a hned data */
static int result_noerr(void)
{
    int n;

    st = S_COMMAND;
    if (cmd == 'K') {
        if (!cwd_init()) {
            obuf[0] = 0;
            out_start(obuf, 1);
            return send_out();
        }
        return out_text(cwd_path, slen(cwd_path), 0);
    }
    /* L */
    if (!cwd_init())
        return out_text("", 0, 0);
    if (ftype == 0)
        fat_opendir(cwd);
    while (fat_readdir(&de)) {
        if (de.attr & (ATTR_HIDDEN | ATTR_SYSTEM))
            continue;
        if (de.name[0] == '.')
            continue;
        n = slen(de.name);
        return out_text(de.name, n, de.attr & ATTR_DIRECTORY);
    }
    return out_text("", 0, 0);
}

static int next_byte(void)
{
    /* if-else misto switch: dense switch prekladac ZPU (-mno-... skokova tabulka) tu pocita spatne */
    if (st == S_PRESENT) {
        /* bez obrazu v mechanice A jednotka mlci jako nepripojena: monitor 85-3 po chybe povelu B (F9B9/FA6B) nekontroluje
           CY a cte boot sektor bez timeoutu (FA85), takze by po ERR navzdy visel na "Testing memory"; takhle skonci po
           prvnim timeoutu 250 ms (F98A). Po vlozeni obrazu zacne jednotka AAh vysilat sama. */
        if (!drv[0].used)
            return -1;
        if (HW_MS - tpres >= PRESENT_MS) {
            tpres = HW_MS;
            return 0xaa;
        }
        return -1;
    }
    if (st == S_ACK) {
        st = S_RESULT;
        return ACK;
    }
    if (st == S_NAK) {
        st = S_COMMAND;
        return NAK;
    }
    if (st == S_RESULT) {
        if (cmd == 'K' || cmd == 'L')
            return result_noerr();
        return result();
    }
    if (st == S_OUT)
        return send_out();
    if (st == S_OUTCRC) {
        st = S_COMMAND;
        return crc;
    }
    return -1;
}

/* Proud dat (sektor): smycka bez stavoveho automatu, jinak by firmware zdrzoval kazdy bajt o stovky us.
   Konci po poslednim bajtu, po vypadku modu 2 nebo kdyz pocitac 20 ms nereaguje (zbytek dodela dalsi volani). */
static void fast_out(void)
{
    unsigned int t0 = HW_MS, s;
    int v;

    while (ocnt) {
        s = HW_P32_ST;
        if (!(s & 4))
            return;
        if (s & 2) {                    /* pocitac predchozi bajt jeste neprecetl */
            if (HW_MS - t0 > 20)
                return;
            continue;
        }
        v = *op++;
        crc ^= v;
        HW_P32 = v;
        --ocnt;
        t0 = HW_MS;
    }
    st = S_OUTCRC;
}

static void fast_in(void)
{
    unsigned int t0 = HW_MS, s;
    int v;

    while (cnt) {
        s = HW_P32_ST;
        if (!(s & 4) || (s & 8))
            return;
        if (!(s & 1)) {
            if (HW_MS - t0 > 20)
                return;
            continue;
        }
        v = HW_P32 & 0xff;
        dbuf[dp++] = v;
        crc ^= v;
        --cnt;
        t0 = HW_MS;
    }
    st = S_CRC;
}

void p32_poll(void)
{
    unsigned int s = HW_P32_ST;
    int v;

    if (!(s & 4)) {
        st = S_IDLE;
        return;
    }
    if (s & 8) {                        /* pocitac (znovu) nastavil mod 2: zacit prezentacnim bajtem */
        HW_P32_ST = 1;
        st = S_PRESENT;
        tpres = HW_MS - PRESENT_MS;
        s = HW_P32_ST;
    } else if (st == S_IDLE) {
        st = S_PRESENT;
        tpres = HW_MS - PRESENT_MS;
    }
    if (st == S_DATA) {
        fast_in();
        return;
    }
    if (st == S_OUT) {
        fast_out();
        return;
    }
    if (s & 1) {
        got(HW_P32 & 0xff);
        s = HW_P32_ST;
    }
    if (!(s & 2)) {
        v = next_byte();
        if (v >= 0)
            HW_P32 = v;
    }
}
