/* Firmware ZPU: vyber ROM modulu (.rmm) nebo Mega ROM (.mrm) z SD karty v OSD; nastaveni a vybrane soubory
   se na povel ukladaji do PMD85.INI / MATO.INI na karte a pri startu se z nich nacitaji (pocitac je pritom v resetu).
   Klasicky modul (puvodni popis): Klasicky modul se nahraje
   cely do SRAM; z Mega ROM se sektory (512 B) nacitaji, az je pocitac potrebuje (viz rtl/rompack.v).

   Okno OSD ma 30 x 16 znaku; pri vyberu souboru ho cele kresli tento program. V hlavnim menu se z teto
   textove pameti ctou jen jmena vlozeneho modulu (radek 10, sloupce 14-27). */
#include "hw.h"
#include "sd.h"
#include "fat.h"
#include "p32.h"
#include "ini.h"
#include "inifile.h"

#define MAX_ENTRIES 176
#define SHOWN       26          /* znaku jmena v seznamu */
#define ROWS        10          /* radku seznamu */
#define FIRST_ROW   3
#define NAME_ROW    10
#define NAME_COL    14
#define NAME_LEN    14

enum { K_UP = 1, K_DOWN, K_PGUP, K_PGDN, K_ENTER };
enum { T_EJECT, T_UP, T_DIR, T_FILE };
#define MEGA_FLAG    0x80000000u    /* v entry.size: soubor .mrm */
#define MAX_RUNS     24             /* nejvic souvislych useku Mega ROM na karte */

/* znaky ramecku a kurzor ve fontu OSD (rom/make_osd.py) */
#define CH_CURSOR 0x04
#define CH_UP     0x02
#define CH_DOWN   0x03
#define CH_TL 0x10
#define CH_TR 0x1f
#define CH_BL 0x0b
#define CH_BR 0x0a
#define CH_H  0x11
#define CH_V  0x14
#define CH_LT 0x13
#define CH_RT 0x0e

struct entry {
    unsigned int cluster;
    unsigned int size;
    unsigned char type;
    char name[SHOWN + 1];
};

static struct entry list[MAX_ENTRIES];
static unsigned char order[MAX_ENTRIES];
static int count;
static int selected, top;

static unsigned int cur_dir;            /* cluster, 0 = koren */
static unsigned int cur_serial;
static int have_dir;
static int depth;
static char path[64];

static char module_name[NAME_LEN + 1] = "none";
static int disk;                        /* vyber obrazu pro PMD 32-SD misto ROM modulu */
static int mon;                         /* vyber monitoru PMD / ROM Mata misto ROM modulu */
static char mon_name[3][NAME_LEN + 1] = { "missing", "missing", "missing" };        /* Mato, 85-2A, 85-3 */
static int cur_drive;                   /* mechanika, do ktere se vklada (0 = A:) */
static struct dirent de;
static int boot;                        /* start: pocitac zustava v resetu, dokud se nenactou nastaveni a obrazy z INI */
static int sav;                         /* obrazovka Save settings misto vyberu souboru */
static char rp_path[64];                /* cesty vybranych souboru (pro ulozeni nastaveni); prazdna = zadny */
static char mon_path[3][64];            /* jako mon_name: Mato, 85-2A, 85-3 */

/* misto v textove pameti uz posunute na bity registru; dalsi znak je o TEXT_STEP dal */
#define TEXT_STEP 128

static unsigned int at(int row, int col)
{
    return ((row << 5) | col) << 7;
}

static void put(int row, int col, int c)
{
    HW_TEXT = at(row, col) | c;
}

/* text doplneny mezerami na width znaku */
static void text(int row, int col, const char *s, int width)
{
    unsigned int pos = at(row, col);
    int c;

    while (width-- > 0) {
        c = *s ? (unsigned char)*s++ : ' ';
        if (c < 0x20 || c > 0x7c)       /* za 7Ch jsou ve fontu OSD jine znaky */
            c = '?';
        HW_TEXT = pos | c;
        pos += TEXT_STEP;
    }
}

static void hline(int row, int left, int right, const char *title)
{
    int i, n = 0;

    put(row, 0, left);
    for (i = 1; i < 29; ++i)
        put(row, i, CH_H);
    put(row, 29, right);
    if (title) {
        while (title[n])
            ++n;
        text(row, (30 - n) >> 1, title, n);
    }
}

static void frame(void)
{
    int r;

    for (r = 1; r < 15; ++r) {
        put(r, 0, CH_V);
        text(r, 1, "", 28);
        put(r, 29, CH_V);
    }
    hline(0, CH_TL, CH_TR, sav ? " Save settings " : disk ? " PMD 32-SD " : mon ? ((HW_STATUS & ST_MATO) ? " ROM " : " Monitor ") : " ROM Pack ");
    hline(2, CH_LT, CH_RT, 0);
    hline(13, CH_LT, CH_RT, 0);
    hline(15, CH_BL, CH_BR, 0);
    text(14, 2, sav ? "Enter=Save again  ESC=Back" : disk ? "Enter=Insert  </>=Drive" : "Enter=Select    ESC=Back", 26);
}

static void message(const char *s)
{
    text(1, 2, s, 26);
}

static void show_name(void)
{
    text(NAME_ROW, NAME_COL, module_name, NAME_LEN);
}

static int lower(int c)
{
    return (c >= 'A' && c <= 'Z') ? c + 32 : c;
}

/* poradi: vysunuti, nadrazeny adresar, adresare, soubory; uvnitr podle jmena */
static int before(int a, int b)
{
    const struct entry *x = &list[a], *y = &list[b];
    const char *p = x->name, *q = y->name;

    if (x->type != y->type)
        return x->type < y->type;
    while (*p && lower(*p) == lower(*q)) {
        ++p;
        ++q;
    }
    return lower(*p) < lower(*q);
}

static void sort(void)
{
    int gap, i, j;
    unsigned char t;

    for (i = 0; i < count; ++i)
        order[i] = i;
    for (gap = 64; gap; gap >>= 1)
        for (i = gap; i < count; ++i) {
            t = order[i];
            for (j = i; j >= gap && before(t, order[j - gap]); j -= gap)
                order[j] = order[j - gap];
            order[j] = t;
        }
}

static void add(int type, const char *name, unsigned int cluster, unsigned int size)
{
    struct entry *e;
    int i;

    if (count == MAX_ENTRIES)
        return;
    e = &list[count++];
    e->type = type;
    e->cluster = cluster;
    e->size = size;
    for (i = 0; i < SHOWN && name[i]; ++i)
        e->name[i] = name[i];
    e->name[i] = 0;
}

/* pripona rmm nebo mrm (jakakoli velikost pismen) */
static int ext_name(const char *p)
{
    return lower(p[2]) == 'm' && ((lower(p[0]) == 'r' && lower(p[1]) == 'm') || (lower(p[0]) == 'm' && lower(p[1]) == 'r'));
}

/* 1 = .rmm, 2 = .mrm, jinak 0 (pripona kratkeho jmena je velkymi pismeny) */
static int rom_kind(const char *ext)
{
    if (ext[0] == 'R' && ext[1] == 'M' && ext[2] == 'M')
        return 1;
    if (ext[0] == 'M' && ext[1] == 'R' && ext[2] == 'M')
        return 2;
    return 0;
}

/* velikost souboru ROM: Mato 16 kB, monitor PMD 4 kB (85-2A) nebo 8 kB (85-3) */
static int mon_size_ok(unsigned int size)
{
    if (HW_STATUS & ST_MATO)
        return size == 16384;
    return size == 4096 || size == 8192;
}

static void read_dir(void)
{
    count = 0;
    if (!mon)
        add(T_EJECT, disk ? "<eject>" : "<no module>", 0, 0);

    fat_opendir(cur_dir);
    while (fat_readdir(&de)) {
        if (de.attr & (ATTR_HIDDEN | ATTR_SYSTEM))
            continue;
        if (de.attr & ATTR_DIRECTORY) {
            if (de.name[0] == '.') {
                if (de.name[1] == '.')
                    add(T_UP, "..", de.cluster, 0);
            } else
                add(T_DIR, de.name, de.cluster, 0);
        } else if (mon) {
            if (de.ext[0] == 'R' && de.ext[1] == 'O' && de.ext[2] == 'M' && de.name[0] != '.' && mon_size_ok(de.size))
                add(T_FILE, de.name, de.cluster, de.size);
        } else if (disk) {
            if (de.ext[0] == 'P' && de.ext[1] == '3' && de.ext[2] == '2' && de.name[0] != '.')
                add(T_FILE, de.name, de.cluster, de.size);
        } else if (rom_kind(de.ext) && de.name[0] != '.')
            add(T_FILE, de.name, de.cluster, de.size | (rom_kind(de.ext) == 2 ? MEGA_FLAG : 0));
    }
    sort();
}

/* nastavi cur_dir na podadresar korene daneho jmena (bez ohledu na velikost pismen) */
static int enter_root_dir(const char *name)
{
    int i;

    fat_opendir(0);
    while (fat_readdir(&de)) {
        if (!(de.attr & ATTR_DIRECTORY))
            continue;
        for (i = 0; name[i] && lower(name[i]) == lower(de.name[i]); ++i)
            ;
        if (!name[i] && !de.name[i]) {
            cur_dir = de.cluster;
            return 1;
        }
    }
    return 0;
}

static void path_add(const char *name)
{
    int n = 0;

    while (path[n])
        ++n;
    if (n < (int)sizeof(path) - 2)
        path[n++] = '/';
    while (*name && n < (int)sizeof(path) - 1)
        path[n++] = *name++;
    path[n] = 0;
}

static void path_up(void)
{
    int n = 0;

    while (path[n])
        ++n;
    while (n && path[--n] != '/')
        ;
    path[n] = 0;
}

/* cesta vybraneho souboru: aktualni adresar + jmeno, nejvic 63 znaku */
static void make_full(char *dst, const char *name)
{
    int n = 0, i;

    while (path[n] && n < 62) {
        dst[n] = path[n];
        ++n;
    }
    dst[n++] = '/';
    for (i = 0; name[i] && n < 63; ++i)
        dst[n++] = name[i];
    dst[n] = 0;
}

static void copy_path(char *dst, const char *src)
{
    int i;

    for (i = 0; src[i] && i < 63; ++i)
        dst[i] = src[i];
    dst[i] = 0;
}

static void show_path(void)
{
    const char *s = path;
    int n = 0;

    while (s[n])
        ++n;
    while (n-- > SHOWN)             /* dlouha cesta: konec je dulezitejsi */
        ++s;
    message(*s ? s : "/");
}

static int cursor_row;              /* kde je nakresleny kurzor */

static void scroll_to_selected(void)
{
    if (selected < top)
        top = selected;
    if (selected >= top + ROWS)
        top = selected - ROWS + 1;
}

static void draw_cursor(void)
{
    put(FIRST_ROW + cursor_row, 1, ' ');
    cursor_row = selected - top;
    put(FIRST_ROW + cursor_row, 1, CH_CURSOR);
}

/* sipka uprostred linky nad (radek 2) a pod (radek 13) seznamem, kdyz se da tim smerem rolovat */
static void arrow(int row, int c, int on)
{
    put(row, 13, on ? ' ' : CH_H);
    if (on)
        put(row, 14, c);
    else
        put(row, 14, CH_H);
    put(row, 15, on ? ' ' : CH_H);
}

static void draw_list(void)
{
    int r, i, n;
    const struct entry *e;

    scroll_to_selected();
    for (r = 0; r < ROWS; ++r) {
        i = top + r;
        if (i >= count) {
            text(FIRST_ROW + r, 2, "", SHOWN + 1);
            continue;
        }
        e = &list[order[i]];
        text(FIRST_ROW + r, 2, e->name, SHOWN + 1);
        if (e->type == T_DIR) {
            for (n = 0; e->name[n]; ++n)
                ;
            put(FIRST_ROW + r, 2 + n, '/');
        }
    }
    arrow(FIRST_ROW - 1, CH_UP, top > 0);
    arrow(FIRST_ROW + ROWS, CH_DOWN, top + ROWS < count);
    draw_cursor();
}

/* po posunu kurzoru: prekreslit seznam jen kdyz se odroloval */
static void move(void)
{
    int old = top;

    scroll_to_selected();
    if (top != old)
        draw_list();
    else
        draw_cursor();
}

/* otevre kartu a aktualni adresar */
static int open_card(void)
{
    frame();
    message("Reading card...");

    if (!sd_init()) {
        message("No SD card");
        return 0;
    }
    if (!fat_mount()) {
        message("Card is not FAT16/FAT32");
        return 0;
    }
    if (!have_dir || cur_serial != fat_serial) {     /* jina karta: zacit znovu */
        cur_serial = fat_serial;
        cur_dir = 0;
        path[0] = 0;
        depth = 0;
        selected = top = 0;
        if (enter_root_dir((HW_STATUS & ST_MATO) ? "MATO" : "PMD85")) {
            path_add((HW_STATUS & ST_MATO) ? "MATO" : "PMD85");
            depth = 1;
        }
        have_dir = 1;
    }
    read_dir();
    if (fat_error) {
        have_dir = 0;
        message("Read error");
        return 0;
    }
    if (selected >= count)
        selected = top = 0;
    show_path();
    draw_list();
    return 1;
}

static void wait_ms(unsigned int ms)
{
    unsigned int t0 = HW_MS;

    while (HW_MS - t0 <= ms)
        ;
}

/* pocitac po nahrani souboru pustit z resetu; pri startu (boot) zustava v resetu, dokud nedobehne nacteni INI */
static void release(void)
{
    if (boot)
        HW_STATUS = CMD_HOLD;
    else
        HW_STATUS = 0;
}

/* zavrit OSD a resetovat pocitac (pri startu zadny reset navic) */
static void restart(void)
{
    if (boot)
        return;
    HW_STATUS = CMD_HOLD | CMD_DONE;
    wait_ms(1);
    HW_STATUS = 0;
}

/* Mega ROM: kde na karte lezi souvisle useky souboru (po sektorech) */
static struct { unsigned int first, lba; } runs[MAX_RUNS];     /* first = cislo prvniho sektoru useku v souboru */
static int nruns;
static unsigned int mega_serial;

static int build_runs(unsigned int cluster, unsigned int size)
{
    unsigned int sectors = (size + 511) >> 9, done = 0, lba, prev = 0;

    nruns = 0;
    fat_error = 0;
    while (done < sectors) {
        if (cluster < 2)
            return 0;
        lba = fat_lba(cluster);
        if (nruns && cluster == prev + 1) {     /* pokracuje stejny usek */
        } else {
            if (nruns == MAX_RUNS)
                return 0;
            runs[nruns].first = done;
            runs[nruns].lba = lba;
            ++nruns;
        }
        prev = cluster;
        done += fat_cs;
        if (done < sectors)
            cluster = fat_next(cluster);
    }

    if (fat_error)
        return 0;
    return 1;
}

/* pocitac ceka na sektor Mega ROM: nacist ho z karty do cache (zkusi i znovu otevrit kartu) */
static void mega_fill(void)
{
    unsigned int sec = HW_MEGA & 0x7ff, lba;
    int i, ok;

    for (i = nruns - 1; runs[i].first > sec; --i)
        ;
    lba = runs[i].lba + (sec - runs[i].first);
    HW_DMA_ADDR = MEGA_BASE + ((sec & 511) << 9);
    sd_dma_bytes = 512;
    ok = sd_read_sector(lba, 0);
    if (!ok && sd_init() && fat_mount() && fat_serial == mega_serial) {
        HW_DMA_ADDR = MEGA_BASE + ((sec & 511) << 9);
        ok = sd_read_sector(lba, 0);
    }
    HW_MEGA = ok ? sec : MEGA_ERR;
}

/* vlozeni nebo vyjmuti modulu (full = cesta souboru, pro vyjmuti ""); pocitac je po celou dobu v resetu; 1 = hotovo */
static int rom_load(const struct entry *e, const char *full)
{
    int i, ok = 1;
    unsigned int size = e->size & ~MEGA_FLAG;
    int mega = e->size >> 31;

    if (e->type == T_FILE && (size == 0 || size > (mega ? MEGA_MAX : ROMPACK_MAX))) {
        message(mega ? "Module must be 1B..1MB" : "Module must be 1B..64kB");
        return 0;
    }

    HW_STATUS = CMD_HOLD;
    HW_RP_LEN = 0;
    if (e->type == T_FILE) {
        message("Loading...");
        if (mega) {
            ok = build_runs(e->cluster, size);
            mega_serial = fat_serial;
            if (!ok && !fat_error)
                message("Fragmented file");
        } else {
            HW_DMA_ADDR = ROMPACK_BASE;
            ok = fat_load(e->cluster, size);
        }
    }

    if (!ok) {
        for (i = 0; i < 5; ++i)
            module_name[i] = "none"[i];
        release();
        rp_path[0] = 0;
        if (!mega || fat_error)
            message("Read error");
        return 0;
    }

    if (e->type == T_FILE) {
        HW_RP_LEN = size | (mega ? RP_MEGA : 0);
        for (i = 0; i < NAME_LEN && e->name[i]; ++i) {
            if (e->name[i] == '.' && ext_name(e->name + i + 1) && !e->name[i + 4])
                break;
            module_name[i] = e->name[i];
        }
        module_name[i] = 0;
    } else
        for (i = 0; i < 5; ++i)
            module_name[i] = "none"[i];

    copy_path(rp_path, full);
    return 1;
}

static void insert(const struct entry *e)
{
    char full[64];

    full[0] = 0;
    if (e->type == T_FILE)
        make_full(full, e->name);
    if (rom_load(e, full))
        restart();
}

/* jmeno ROM v menu (radek 1): pro Mato, PMD 85-2A a 85-3 zvlast */
static int mon_slot(void)
{
    if (HW_STATUS & ST_MATO)
        return 0;
    return (HW_STATUS & ST_V3) ? 2 : 1;
}

static void show_mon(void)
{
    text(1, NAME_COL, mon_name[mon_slot()], NAME_LEN);
}

/* nahraje vybrany soubor do ROM v FPGA (DMA pres port B BRAM); pocitac je po celou dobu v resetu.
   Soubor se nejdriv zkontroluje (velikost, hlavicka), aby se nezapsal nesmysl. */
static int mon_load(const struct entry *e, const char *full)
{
    unsigned int dst;
    int slot, i, mato = (HW_STATUS & ST_MATO) != 0;
    const unsigned char *h;

    if (!mon_size_ok(e->size)) {
        message(mato ? "ROM must be 16 kB" : "Monitor: 4 kB or 8 kB");
        return 0;
    }
    message("Checking...");
    fat_error = 0;
    h = 0;
    if (e->cluster >= 2)
        h = fat_peek(fat_lba(e->cluster));      /* prvni sektor souboru */
    if (!h) {
        message("Read error");
        return 0;
    }
    /* hlavicky: Mato a monitory 2/2A 31 00 80 C3 (LXI SP,8000h; JMP 80xxh), monitor 1 C3 xx 80 (JMP 80xxh),
       monitor 85-3 31 00 BF C3 (LXI SP,BF00h; JMP E0xxh) */
    if (mato) {
        if (h[0] != 0x31 || h[2] != 0x80 || h[3] != 0xC3) {
            message("Not a Mato ROM");
            return 0;
        }
        dst = ROM_MATO;
    } else if (e->size == 4096) {
        if (!((h[0] == 0x31 && h[2] == 0x80 && h[3] == 0xC3) || (h[0] == 0xC3 && h[2] == 0x80))) {
            message("Not a PMD monitor ROM");
            return 0;
        }
        dst = ROM_2A;
    } else {
        if (h[0] != 0x31 || h[2] != 0xBF || h[3] != 0xC3) {
            if (h[0] == 0x31 && h[2] == 0x80)
                message("2E (8 kB) unsupported");
            else
                message("Not a 85-3 ROM");
            return 0;
        }
        dst = ROM_V3;
    }
    /* PMD: monitor jiného modelu, nez prave bezi, by se zapsal, ale pocitac by dal bezel starou ROM bez jakeho hlaseni
       (pri startu z INI se zapisou obe ROM bez ohledu na model) */
    slot = 0;
    if (!mato) {
        slot = 1;
        if (dst == ROM_V3)
            slot = 2;
        if (!boot) {
            if (slot == 2) {
                if (!(HW_STATUS & ST_V3)) {
                    message("8 kB ROM needs model 85-3");
                    return 0;
                }
            } else if (HW_STATUS & ST_V3) {
                message("4 kB ROM needs model 2A");
                return 0;
            }
        }
    }

    message("Loading...");
    HW_STATUS = CMD_HOLD;
    HW_DMA_ADDR = dst;
    if (!fat_load(e->cluster, e->size)) {
        release();
        message("Read error - load again");
        return 0;
    }
    for (i = 0; i < NAME_LEN && e->name[i]; ++i) {
        if (e->name[i] == '.' && !e->name[i + 4])
            break;
        mon_name[slot][i] = e->name[i];
    }
    mon_name[slot][i] = 0;
    copy_path(mon_path[slot], full);
    return 1;
}

static void mon_pick(const struct entry *e)
{
    char full[64];

    make_full(full, e->name);
    if (mon_load(e, full))
        restart();
}

/* PMD 32-SD: radek menu ukazuje, ve kterych mechanikach je obraz */
static void show_p32(void)
{
    char s[12];
    int i;

    if (HW_STATUS & ST_MATO)
        return;
    for (i = 0; i < 4; ++i) {
        s[i * 3] = 'A' + i;
        s[i * 3 + 1] = p32_name(i) ? '+' : '-';
        s[i * 3 + 2] = ' ';
    }
    s[11] = 0;
    text(9, NAME_COL, s, NAME_LEN);
}

static void show_drive(void)
{
    const char *n = p32_name(cur_drive);
    char s[27];
    int i, len = 0, skip = 0;

    s[0] = 'A' + cur_drive;
    s[1] = ':';
    s[2] = ' ';
    if (n) {
        while (n[len])
            ++len;
        if (len > 23)
            skip = len - 23;
        for (i = 0; n[skip + i]; ++i)
            s[3 + i] = n[skip + i];
        s[3 + i] = 0;
    } else {
        for (i = 0; "<empty>"[i]; ++i)
            s[3 + i] = "<empty>"[i];
        s[3 + i] = 0;
    }
    message(s);
}

static void disk_pick(const struct entry *e)
{
    char full[64];
    int r;

    if (e->type == T_EJECT)
        p32_eject(cur_drive);
    else {
        if (e->size < P32_IMAGE) {
            message("Image must be 360 kB");
            return;
        }
        message("Loading...");
        make_full(full, e->name);
        r = p32_insert(cur_drive, e->cluster, e->size, 0, full);
        if (r) {
            message(fat_error ? "Read error" : "Fragmented file");
            return;
        }
    }
    show_drive();
    /* stav disku v menu (show_p32) se obnovi az po zavreni prohlizece; ted je v textove pameti okno se seznamem */
}


/* ---- nastaveni v INI na karte --------------------------------------------------------------------- */

/* kde v HW_CFG je ktery ciselny klic: {posun, sirka} podle poradi I_xxx v ini.h */
static const unsigned char cfg_pos[I_NUM][2] = { { 15, 1 }, { 0, 2 }, { 2, 2 }, { 4, 3 }, { 7, 4 }, { 11, 2 }, { 13, 1 }, { 14, 1 } };

static unsigned int cfg_get(unsigned int v, int i)
{
    return (v >> cfg_pos[i][0]) & ((1u << cfg_pos[i][1]) - 1);
}

static unsigned int cfg_put(unsigned int v, int i, unsigned int x)
{
    unsigned int m = ((1u << cfg_pos[i][1]) - 1) << cfg_pos[i][0];

    return (v & ~m) | (x << cfg_pos[i][0]);
}

static int ext_is(const char *x, const char *w)
{
    if (x[0] == w[0] && x[1] == w[1] && x[2] == w[2])
        return 1;
    return 0;
}

/* soubor podle cesty; ext = pripona (3 znaky velkymi pismeny) */
static int find_path(const char *p, struct entry *e, char *ext)
{
    int i;

    if (!fat_find(p, &de))
        return 0;
    e->type = T_FILE;
    e->cluster = de.cluster;
    e->size = de.size;
    for (i = 0; i < SHOWN && de.name[i]; ++i)
        e->name[i] = de.name[i];
    e->name[i] = 0;
    for (i = 0; i < 4; ++i)
        ext[i] = de.ext[i];
    return 1;
}

/* nastaveni a vybrane soubory z INI; pocitac je po celou dobu v resetu (boot), takze ROM se smi zapsat */
static void boot_ini(void)
{
    struct inifile f;
    struct ini c;
    struct entry e;
    char ext[4];
    char *buf = (char *)list;           /* seznam souboru se pri startu nepouziva: misto pro 2 kB INI */
    int mato = (HW_STATUS & ST_MATO) != 0, n, i;
    unsigned int v;
    const char *p;

    if (inifile_open() != INI_OK)
        return;
    if (inifile_find(mato ? "/MATO/MATO.INI" : "/PMD85/PMD85.INI", &f) != INI_OK)
        return;
    n = inifile_read(&f, buf);
    if (n <= 0)
        return;
    ini_parse(buf, n, &c, mato);

    v = HW_CFG;
    for (i = 0; i < I_NUM; ++i)
        if (c.have & (1u << i))
            v = cfg_put(v, i, c.n[i]);
    if (cfg_get(v, I_DISPLAY) == 0)
        v = cfg_put(v, I_LINES, 0);     /* 15 kHz je vzdy bez radkovani */
    HW_CFG = v;

    for (i = IS_ROM; i <= IS_MON3; ++i) {       /* monitor / ROM Mata */
        p = c.s[i];
        if (!p)
            continue;
        if (mato) {
            if (i != IS_ROM)
                continue;
        } else if (i == IS_ROM)
            continue;
        if (find_path(p, &e, ext) && ext_is(ext, "ROM") && mon_size_ok(e.size))
            mon_load(&e, p);
    }
    p = c.s[IS_PACK];
    if (p && find_path(p, &e, ext) && rom_kind(ext)) {
        if (rom_kind(ext) == 2)
            e.size |= MEGA_FLAG;
        rom_load(&e, p);
    }
    if (!mato)
        for (i = 0; i < 4; ++i) {
            p = c.s[IS_DRV + i];
            if (p && find_path(p, &e, ext) && ext_is(ext, "P32") && e.size >= P32_IMAGE)
                p32_insert(i, e.cluster, e.size, 0, p);
        }
}

/* ROM, ktere neurcil INI (nebo nesly nacist): zkusit vychozi cesty; bez nich bezi nahradni ROM s hlasenim */
static void boot_roms(void)
{
    static const char *const def[3] = { "/MATO/mato-mb.rom", "/PMD85/monit2A.rom", "/PMD85/monit3.rom" };
    struct entry e;
    char ext[4];
    int slot, last = 2;

    if (inifile_open() != INI_OK)
        return;
    slot = 1;
    if (HW_STATUS & ST_MATO)
        slot = last = 0;
    for (; slot <= last; ++slot)
        if (!mon_path[slot][0] && find_path(def[slot], &e, ext) && ext_is(ext, "ROM") && mon_size_ok(e.size))
            mon_load(&e, def[slot]);
}

static char *cat(char *d, const char *s)
{
    while (*s)
        *d++ = *s++;
    *d = 0;
    return d;
}

static char *num(char *d, unsigned int v)
{
    static const unsigned int pw[4] = { 1000, 100, 10, 1 };
    int i, started = 0;
    unsigned int dg;

    for (i = 0; i < 4; ++i) {
        dg = 0;
        while (v >= pw[i]) {
            v -= pw[i];
            ++dg;
        }
        if (dg || started || i == 3) {
            *d++ = '0' + dg;
            started = 1;
        }
    }
    *d = 0;
    return d;
}

static void line(int row, const char *s)
{
    text(row, 2, s, 26);
}

/* ulozi nastaveni a vybrane soubory do INI na karte a vypise vysledek (obrazovka Save settings) */
static void do_save(void)
{
    struct inifile f;
    struct ini c;
    char s[40], *d;
    char *buf = (char *)list;
    int mato = (HW_STATUS & ST_MATO) != 0, i, r;
    unsigned int v, n;
    const char *name = mato ? "/MATO/MATO.INI" : "/PMD85/PMD85.INI";

    for (r = 3; r < 13; ++r)
        line(r, "");
    message("Saving...");
    v = HW_CFG;
    c.have = 0;
    for (i = 0; i < I_NUM; ++i)
        c.n[i] = cfg_get(v, i);
    for (i = 0; i < IS_NUM; ++i)
        c.s[i] = 0;
    c.s[IS_PACK] = rp_path;
    if (mato)
        c.s[IS_ROM] = mon_path[0];
    else {
        c.s[IS_MON2A] = mon_path[1];
        c.s[IS_MON3] = mon_path[2];
        for (i = 0; i < 4; ++i)
            c.s[IS_DRV + i] = p32_name(i);
    }
    n = ini_format(buf, &c, mato);

    r = inifile_open();
    if (r == INI_OK)
        r = inifile_find(name, &f);
    if (r == INI_OK && f.size < n)
        r = INI_SMALL;
    if (r == INI_OK) {
        ini_pad(buf, n, f.size);
        r = inifile_write(&f, buf);
    }

    switch (r) {
    case INI_OK:
        message("Settings saved");
        d = cat(s, name + (mato ? 6 : 7));        /* jmeno bez adresare */
        d = cat(d, ": ");
        d = num(d, n);
        d = cat(d, " B of ");
        d = num(d, f.size);
        cat(d, " B");
        line(3, s);
        break;
    case INI_NOCARD:
        message("No SD card");
        break;
    case INI_NOFAT:
        message("Card is not FAT16/FAT32");
        break;
    case INI_NOFILE:
        message("File not found:");
        line(3, name);
        line(5, "Copy the template to");
        line(6, "the card first.");
        break;
    case INI_SMALL:
        message("INI file is too small");
        d = cat(s, name + (mato ? 6 : 7));
        d = cat(d, " is ");
        d = num(d, f.size);
        cat(d, " B, needs");
        line(3, s);
        d = cat(s, "at least ");
        d = num(d, n);
        cat(d, " B.");
        line(4, s);
        line(6, "Enlarge it on a PC.");
        break;
    case INI_WRITE:
        message("Write error");
        break;
    default:
        message("Read error");
    }
}

static void select_entry(void)
{
    const struct entry *e = &list[order[selected]];

    switch (e->type) {
    case T_DIR:
        cur_dir = e->cluster;
        path_add(e->name);
        ++depth;
        selected = top = 0;
        break;
    case T_UP:
        cur_dir = e->cluster;
        path_up();
        if (depth && !--depth)
            cur_dir = 0;
        selected = top = 0;
        break;
    default:
        if (disk)
            disk_pick(e);
        else if (mon)
            mon_pick(e);
        else
            insert(e);
        return;
    }
    message("Reading card...");
    read_dir();
    if (fat_error) {
        have_dir = 0;
        count = 0;
        message("Read error");
    } else
        show_path();
    draw_list();
}

/* bezi, dokud je vyber souboru na obrazovce */
static void browser(void)
{
    int ok, key, was = disk | (mon << 1);
    unsigned int st = HW_STATUS;

    /* obe volby najednou (browse_p32 a browse_mon) = Save settings */
    sav = 0;
    if ((st & ST_P32) && (st & ST_MON))
        sav = 1;
    if (sav) {
        disk = mon = 0;
        frame();
        do_save();
        HW_KEY;
        while ((HW_STATUS & (ST_BROWSE | ST_OPEN)) == ST_BROWSE) {
            p32_poll();
            if (HW_KEY == K_ENTER) {
                do_save();
                HW_KEY;
            }
        }
        sav = 0;
        return;
    }
    disk = (st & ST_P32) != 0;
    mon = (st & ST_MON) != 0;
    if ((disk | (mon << 1)) != was)
        selected = top = 0;
    ok = open_card();
    if (ok && disk)
        show_drive();
    HW_KEY;                             /* klavesy stisknute behem cteni zahodit */
    while ((HW_STATUS & (ST_BROWSE | ST_OPEN)) == ST_BROWSE) {
        p32_poll();
        key = HW_KEY;
        if (!key)
            continue;
        if (!ok || !count) {            /* po chybe: Enter zkusi kartu znovu */
            if (key == K_ENTER) {
                ok = open_card();
                HW_KEY;
            }
            continue;
        }
        switch (key) {
        case K_UP:
            selected = selected ? selected - 1 : count - 1;
            break;
        case K_DOWN:
            selected = (selected + 1 < count) ? selected + 1 : 0;
            break;
        case K_PGUP:
            if (disk) {
                cur_drive = (cur_drive + 3) & 3;
                show_drive();
                break;
            }
            selected = (selected > ROWS) ? selected - ROWS : 0;
            break;
        case K_PGDN:
            if (disk) {
                cur_drive = (cur_drive + 1) & 3;
                show_drive();
                break;
            }
            selected = (selected + ROWS < count) ? selected + ROWS : count - 1;
            break;
        case K_ENTER:
            select_entry();
            HW_KEY;
            continue;
        }
        move();
    }
}

int main(void)
{
    int shown_slot;

    boot = 1;                           /* pocitac je od zapnuti v resetu (sd_io.v), pustime ho po nacteni INI */
    HW_STATUS = CMD_HOLD;
    HW_RP_LEN = 0;
    boot_ini();
    boot_roms();
    boot = 0;
    HW_STATUS = 0;
    show_name();
    show_p32();
    show_mon();
    shown_slot = mon_slot();

    for (;;) {
        p32_poll();
        if (mon_slot() != shown_slot) {
            shown_slot = mon_slot();
            show_mon();
        }
        if (HW_STATUS & ST_MISS)
            mega_fill();
        else if (HW_STATUS & ST_OPEN) {
            HW_STATUS = CMD_CLR_OPEN;
            browser();
            show_name();
            show_p32();
            show_mon();
        }
    }
    return 0;
}
