# Vyrobi tabulky textu OSD, ktere osd.v (modul osd_text) cte pres $readmemh:
#   osd_menu.hex   16 radku x 32 sloupcu, adresa {radek, sloupec}: pevny text menu
#   osd_mato.hex   totez pro Mata: misto modelu pamet, misto joysticku polarita magnetofonu
#   osd_words.hex  16 slov x 8 znaku, adresa {slovo, pozice}: hodnoty polozek
#   osd_wmato.hex  totez pro Mata (jina slova na mistech modelu a joysticku)
#   osd_font.hex   font OSD 6x8: znaky 20h-7Fh z vlastniho pisma font6x8.py a dokreslene
#                  ramecky, sipka kurzoru a ukazatel hlasitosti
# Po zmene textu spustit:  python rom/make_osd.py
import os
import font6x8

HERE = os.path.dirname(os.path.abspath(__file__))

# kody ramecku a car ve fontu OSD (kresli se nize)
GLYPH = {'┌': 0x10, '┐': 0x1F, '└': 0x0B, '┘': 0x0A,
         '─': 0x11, '│': 0x14, '├': 0x13, '┤': 0x0E, '⊞': 0x01}

# Sloupce: 0 ramecek, 1 kurzor, 3-11 popisek, 12 dvojtecka, 14-21 hodnota, 22-28 klavesa.
# Radky polozek musi souhlasit s tabulkou v osd_text. "+ RESET" (radek 13, sloupce 18-24)
# osd.v maze, kdyz zadna zmena reset nepotrebuje.
MENU = [
    '┌─── PMD 85 Configuration ───┐',
    '│  Monitor  :                │',
    '│  Model    :         A      │',
    '│  Joystick :                │',
    '├── OUTPUT ──────────────────┤',
    '│  Display  :           ScrLk│',
    '│  Scanlines:          ^ScrLk│',
    '│  Colour   :           ⊞+F11│',
    '│  Volume   :                │',
    '│  PMD 32-SD:                │',
    '│  ROM Pack :                │',
    '│  MIF 85   :                │',       # dve nezavisle polozky (Off/On), beeper je zapnuty vzdy
    '│  Musica   :                │',
    '│  Reset machine             │',
    '│  Save settings             │',       # obrazovka firmwaru (uklada nastaveni do INI na karte)
    '│ ⊞+F12=Apply+RESET  ESC=Undo│',       # paticka; dolni ramecek a volne radky vklada osd.v (tabulka radku okna)
]
assert MENU[15][13:19] == '+RESET'          # osd.v (RST_FIRST/RST_LAST, FOOT_ROW = 15) maze, kdyz zadna zmena reset nepotrebuje
# "PMD 85-2A" ma 9 znaku, slovo hodnoty jen 8: koncove "A" (sloupec 22) je v textu menu a osd.v ho u 85-3 maze
assert MENU[2][22] == 'A'

# Mato: stejne rozlozeni; radek 1 je ROM (soubor ze SD; jmeno pise firmware)
# Mato nema MIF 85 ani Musicu: ROM Pack (radek 10), volny radek, Reset machine (12), Save settings (13), volny radek
# a paticka (radek 15, stejna jako u PMD)
MENU_MATO = ['┌──── Mato Configuration ────┐',
             '│  ROM      :                │',
             '│  Memory   :                │',
             '│  Tape in  :                │'] + MENU[4:9] + ['├────────────────────────────┤'] + MENU[10:11] + \
            ['│                            │', MENU[13], MENU[14], '│                            │', MENU[15]]
assert MENU_MATO[15][13:19] == '+RESET'

# poradi = cislo slova v osd.v (localparam WD_*)
WORDS = ['PMD 85-2', 'PMD 85-3',
         '15kHz', 'VGA 50Hz',
         '-', 'none', 'dim', 'black',
         'white', 'green', 'amber', 'RGB',
         'K3', 'K4', '800x600', 'ColorACE',
         'Off', 'On']

# Mato: cisla slov jsou stejna, jina je jen napln tech, ktera patri modelu a joysticku
# (WD_2A/WD_V3 = velikost RAM, WD_K3/WD_K4 = vstup z magnetofonu obraceny / normalni)
WORDS_MATO = list(WORDS)
WORDS_MATO[0], WORDS_MATO[1] = '48 kB', '64 kB'
WORDS_MATO[12], WORDS_MATO[13] = 'inverted', 'normal'

# Dokreslene znaky 6x8, radek = retezec bodu zleva. Cara je v radku 3, svisla v sloupci 2.
E, H, V = '......', '######', '..#...'
RT, LT = '..####', '###...'          # cara doprava / doleva od svisle
OWN = {
    0x10: [E, E, E, RT, V, V, V, V],        # ┌
    0x1F: [E, E, E, LT, V, V, V, V],        # ┐
    0x0B: [V, V, V, RT, E, E, E, E],        # └
    0x0A: [V, V, V, LT, E, E, E, E],        # ┘
    0x11: [E, E, E, H, E, E, E, E],         # ─
    0x14: [V] * 8,                          # │
    0x13: [V, V, V, RT, V, V, V, V],        # ├
    0x0E: [V, V, V, LT, V, V, V, V],        # ┤
    0x01: ['.##.##', '.##.##', '.##.##', E, '##.##.', '##.##.', '##.##.', E],   # logo Windows (klavesa Win)
    0x02: [E, E, '..#...', '.###..', '#####.', E, E, E],                  # trojuhelnik nahoru (seznam lze rolovat)
    0x03: [E, E, '#####.', '.###..', '..#...', E, E, E],                  # trojuhelnik dolu
    0x04: [E, '.#....', '.##...', '.###..', '.##...', '.#....', E, E],      # sipka kurzoru
    # ukazatel hlasitosti: plne policko 5 bodu (vpravo mezera), zarazky na jeho okrajich
    0x7D: [E, '#.....', '#.....', H, '#.....', '#.....', E, E],              # leva zarazka
    0x7E: [E, '....#.', '....#.', '#####.', '....#.', '....#.', E, E],       # prava zarazka
    0x7F: [E, '#####.', '#####.', '#####.', '#####.', '#####.', E, E],       # plne policko
}


def osd_font():
    """128 znaku po 8 bajtech, bit 7 = levy bod. Znaky 20h-7Fh z font6x8.py, ramecky a symboly z OWN."""
    font = [0] * 1024
    for i, rows in enumerate(font6x8.glyphs()):
        c = 0x20 + i
        font[c * 8:c * 8 + 8] = [sum(0x80 >> x for x in range(6) if r[x] == '#') for r in rows]
    for c, rows in OWN.items():
        assert len(rows) == 8 and all(len(r) == 6 for r in rows), c
        font[c * 8:c * 8 + 8] = [sum(0x80 >> x for x in range(6) if r[x] == '#') for r in rows]
    return font


ROWS, COLS, NWORDS, WLEN = 16, 32, 32, 8


def code(ch):
    c = GLYPH.get(ch, ord(ch))
    assert c < 128, ch
    return c


def write(name, data):
    with open(os.path.join(HERE, name), 'w', newline='\r\n') as f:
        for b in data:
            f.write('%02X\n' % b)


for m in (MENU, MENU_MATO):
    assert len(m) == ROWS and all(len(r) == 30 for r in m), [len(r) for r in m]
for w in (WORDS, WORDS_MATO):
    assert len(w) <= NWORDS and all(len(s) <= WLEN for s in w)

def menu_data(lines):
    return [code(c) for line in lines for c in line.ljust(COLS)]


menu = menu_data(MENU)

def word_data(lst):
    return [code(c) for i in range(NWORDS) for c in (lst[i] if i < len(lst) else '').ljust(WLEN)]


words = word_data(WORDS)

font = osd_font()

write('osd_font.hex', font)
write('osd_menu.hex', menu)
write('osd_mato.hex', menu_data(MENU_MATO))
write('osd_words.hex', words)
write('osd_wmato.hex', word_data(WORDS_MATO))
print('osd_menu.hex %d, osd_words.hex %d, osd_font.hex %d' % (len(menu), len(words), len(font)))
