/* Textove nastaveni "klic=hodnota": parser, generator, vycpani (viz ini.h). */
#include "ini.h"

/* tabulky jako retezce (bez ukazatelu, kratsi): klic = 1 znak ('0' + I_xxx pro cisla, 'a' + IS_xxx pro cesty), pak
   jmeno; konec = prazdny zaznam */
#define K(id, name) id name "\0"
static const char ktab[] =
    K("0","model") K("0","memory") K("1","output") K("1","display") K("2","scanlines") K("3","colour") K("3","color")
    K("4","volume") K("5","joystick") K("5","tape") K("6","mif85") K("6","sound") K("7","musica")
    K("a","rom") K("b","monitor2a") K("c","monitor3") K("d","rompack")
    K("e","drive_a") K("f","drive_b") K("g","drive_c") K("h","drive_d");

/* slova hodnot: 3 znaky (klic I_xxx, only, hodnota) + slovo. Prvni slovo pro dvojici (klic, hodnota) je kanonicke
   (zapisuje se), dalsi jsou jen pro cteni. only: 0 oba, 1 jen PMD, 2 jen Mato */
#define V(key, only, v, w) #key #only #v w "\0"
static const char vtab[] =
    V(0,1,0,"2A") V(0,1,1,"3") V(0,1,1,"85-3") V(0,2,0,"48") V(0,2,1,"64")
    V(1,0,0,"15kHz") V(1,0,1,"VGA") V(1,0,2,"800x600")
    V(2,0,0,"none") V(2,0,1,"dim") V(2,0,2,"black")
    V(3,0,0,"white") V(3,0,0,"tv") V(3,0,1,"green") V(3,0,2,"amber") V(3,1,3,"RGB") V(3,1,4,"ColorACE") V(3,1,4,"ace")
    V(5,1,0,"none") V(5,1,1,"K3") V(5,1,2,"K4") V(5,2,0,"normal") V(5,2,1,"inverted")
    V(6,1,0,"off") V(6,1,1,"on") V(6,1,0,"Beeper") V(6,1,1,"MIF85") V(6,1,1,"mif")
    V(7,1,0,"off") V(7,1,1,"on");

static int lower(int c)
{
    return (c >= 'A' && c <= 'Z') ? c + 32 : c;
}

/* s zacina slovem w (bez ohledu na velikost pismen) a za nim je konec, mezera, tabulator nebo strednik */
static int is_word(const char *s, const char *w)
{
    while (*w) {
        if (lower(*s) != lower(*w))
            return 0;
        ++s;
        ++w;
    }
    if (*s == 0 || *s == ' ' || *s == '\t' || *s == ';')
        return 1;
    return 0;
}

/* dalsi zaznam tabulky; 0 = konec */
static const char *next(const char *t)
{
    while (*t++)
        ;
    if (*t)
        return t;
    return 0;
}

/* hodnota pro ruzne (klic, slovo) nebo -1 (slovo == 0: hledat podle hodnoty v; vraci slovo jako ukazatel pres *w) */
static void set_line(char *k, char *v, struct ini *o, int mato)
{
    const char *t;
    int id = -1, x = -1;

    for (t = ktab; t; t = next(t))
        if (is_word(k, t + 1)) {
            id = *t;
            break;
        }
    if (id < 0)
        return;
    if (id >= 'a') {
        if (*v)
            o->s[id - 'a'] = v;
        return;
    }
    id -= '0';
    if (id == I_VOLUME) {
        if (v[0] >= '0' && v[0] <= '8' && (v[1] == 0 || v[1] == ' ' || v[1] == '\t' || v[1] == ';'))
            x = v[0] - '0';
    } else
        for (t = vtab; t; t = next(t))
            if (t[0] - '0' == id && (t[1] == '0' || t[1] == '1' + mato) && is_word(v, t + 3)) {
                x = t[2] - '0';
                break;
            }
    if (x < 0)
        return;
    o->n[id] = x;
    o->have |= 1u << id;
}

void ini_parse(char *buf, unsigned int len, struct ini *o, int mato)
{
    char *p = buf, *end = buf + len, *k, *v, *e;
    unsigned int i;

    for (i = 0; i < sizeof(*o); ++i)
        ((char *)o)[i] = 0;
    *end = 0;
    while (p < end) {
        k = p;
        while (p < end && *p != '\n' && *p != '\r' && *p != 0)
            ++p;
        *p++ = 0;                           /* konec radku (i CR LF: druhy znak je pak prazdny radek) */
        while (*k == ' ' || *k == '\t')
            ++k;
        if (*k == 0 || *k == ';' || *k == '#' || *k == '[')
            continue;
        v = k;
        while (*v && *v != '=')
            ++v;
        if (*v == 0)
            continue;                       /* radek bez '=' */
        e = v;
        *v++ = 0;
        while (e > k && (e[-1] == ' ' || e[-1] == '\t'))
            *--e = 0;
        while (*v == ' ' || *v == '\t')
            ++v;
        for (e = v; *e; ++e)
            ;
        while (e > v && (e[-1] == ' ' || e[-1] == '\t'))
            *--e = 0;
        set_line(k, v, o, mato);
    }
}

/* ---- generator ---------------------------------------------------------------------------------------------- */

static char *ob;
static unsigned int op;

static void raw(const char *s)
{
    while (*s)
        ob[op++] = *s++;
}

static unsigned int slen(const char *s)
{
    unsigned int n = 0;

    while (s[n])
        ++n;
    return n;
}

/* radek k=v (k == 0: jen text v); zacne novy sektor, kdyby se nevesel */
static void emit(const char *k, const char *v, int path)
{
    unsigned int need = slen(v) + 2, room = 512 - (op & 511);

    if (k)
        need += slen(k) + 1;
    if (path && v[0] && v[0] != '/')
        ++need;
    if (need > room) {
        while (room > 2) {
            ob[op++] = ' ';
            --room;
        }
        if (room == 2) {
            ob[op++] = '\r';
            ob[op++] = '\n';
        } else
            ob[op++] = ' ';
    }
    if (k) {
        raw(k);
        ob[op++] = '=';
    }
    if (path && v[0] && v[0] != '/')
        ob[op++] = '/';
    raw(v);
    ob[op++] = '\r';
    ob[op++] = '\n';
}

static const char *word_of(int key, int v, int mato)
{
    const char *t;

    for (t = vtab; t; t = next(t))
        if (t[0] - '0' == key && t[2] - '0' == v && (t[1] == '0' || t[1] == '1' + mato))
            return t + 3;
    return "";
}

static void put_enum(const char *name, int key, const struct ini *o, int mato)
{
    emit(name, word_of(key, o->n[key], mato), 0);
}

static void put_path(const char *name, const char *v)
{
    emit(name, v ? v : "", 1);
}

unsigned int ini_format(char *buf, const struct ini *o, int mato)
{
    char vol[2];

    ob = buf;
    op = 0;
    emit(0, mato ? "; Mato settings (OSD > Save settings). Keep the file size, comments are lost on save." : "; PMD 85 settings (OSD > Save settings). Keep the file size, comments are lost on save.", 0);
    put_enum(mato ? "memory" : "model", I_MODEL, o, mato);
    put_enum("output", I_DISPLAY, o, mato);
    put_enum("scanlines", I_LINES, o, mato);
    put_enum("colour", I_COLOUR, o, mato);
    vol[0] = '0' + o->n[I_VOLUME];
    vol[1] = 0;
    emit("volume", vol, 0);
    put_enum(mato ? "tape" : "joystick", I_JOY, o, mato);
    if (mato)
        put_path("rom", o->s[IS_ROM]);
    else {
        put_enum("mif85", I_MIF, o, mato);
        put_enum("musica", I_MUSICA, o, mato);
        put_path("monitor2a", o->s[IS_MON2A]);
        put_path("monitor3", o->s[IS_MON3]);
    }
    put_path("rompack", o->s[IS_PACK]);
    if (mato == 0) {
        put_path("drive_a", o->s[IS_DRV]);
        put_path("drive_b", o->s[IS_DRV + 1]);
        put_path("drive_c", o->s[IS_DRV + 2]);
        put_path("drive_d", o->s[IS_DRV + 3]);
    }
    return op;
}

unsigned int ini_pad(char *buf, unsigned int len, unsigned int size)
{
    unsigned int i, lim = size, end;
    char c;

    if (lim > INI_MAX)
        lim = INI_MAX;
    for (i = len; i < lim; ++i) {
        c = ' ';
        if (((i - len) & 63) == 62)
            c = '\r';
        else if (((i - len) & 63) == 63)
            c = '\n';
        buf[i] = c;
    }
    end = (lim + 511) & ~511u;
    for (; i < end; ++i)
        buf[i] = 0;
    return end;
}
