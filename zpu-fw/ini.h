#ifndef INI_H
#define INI_H

/* Textove nastaveni "klic=hodnota" (soubor PMD85.INI / MATO.INI na SD karte). Cisty kod bez hardwaru:
   parser (tolerantni), generator kanonickeho tvaru a vycpani na velikost souboru. */

enum { I_MODEL, I_DISPLAY, I_LINES, I_COLOUR, I_VOLUME, I_JOY, I_MIF, I_MUSICA, I_NUM };       /* ciselne klice, bit v "have" */
enum { IS_ROM, IS_MON2A, IS_MON3, IS_PACK, IS_DRV /* A: az IS_DRV + 3 */, IS_NUM = IS_DRV + 4 };
#define INI_MAX 2048u               /* nejvic, co se z/do souboru bere */

struct ini {
    unsigned int have;              /* bit I_xxx: klic byl v souboru platny */
    unsigned char n[I_NUM];
    const char *s[IS_NUM];          /* cesty (ukazuji do bufferu parseru), 0 = klic chybi nebo je prazdny */
};

/* buf[0..len-1] = obsah souboru (len <= INI_MAX); buf musi mit misto na len + 1 bajtu, parser ho meni.
   mato: hodnoty, ktere Mato nema (RGB, K3 ...), a naopak se preskoci. */
void ini_parse(char *buf, unsigned int len, struct ini *o, int mato);

/* vyrobi kanonicky obsah do buf (aspon INI_MAX B), vraci jeho delku. Zadny radek neprechazi pres hranici sektoru (512 B),
   takze neuplny zapis sektoru nerozbije zadny radek, jen smici stare a nove. */
unsigned int ini_format(char *buf, const struct ini *o, int mato);

/* buf[len..] doplni do velikosti souboru size (nejvic INI_MAX) mezerami a konci radku, za konec souboru az do
   konce sektoru nuly; vraci pocet bajtu k zapisu (zaokrouhleno na sektor) */
unsigned int ini_pad(char *buf, unsigned int len, unsigned int size);

#endif
