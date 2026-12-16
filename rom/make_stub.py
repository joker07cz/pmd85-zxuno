# Vyrobi nahradni ROM (misto monitoru PMD 85 a ROM Mata): vypise, ktery soubor na SD karte chybi.
#   stub_2A.hex (4 kB), stub_3.hex (8 kB), stub_mato.hex (16 kB)
# Po zmene spustit:  python rom/make_stub.py
# Program nepouziva zasobnik ani necte RAM (u 85-3 po resetu cteni vsude vraci ROM): textovy ukazatel je v BC,
# adresa obrazu v DE, ukazatel do pisma v HL. Video: C000h, radek 64 B (48 viditelnych), bit 0 = levy bod.
import os
import font6x8

HERE = os.path.dirname(os.path.abspath(__file__))
FONT_AT, TEXT_AT = 0x100, 0x400


def font_bytes():
    return [sum(1 << x for x in range(6) if row[x] == '#') for g in font6x8.glyphs() for row in g]


def build(size, base, lines, mato):
    code, fix = [], {}
    labels = {}

    def b(*x):
        code.extend(x)

    def label(n):
        labels[n] = len(code)

    def jump(op, n):
        b(op, 0, 0)
        fix[len(code) - 2] = n

    jump(0xC3, 'start')                     # JMP do oblasti ROM (po resetu bezime od 0000h)
    label('start')
    b(0xF3)                                 # DI
    if mato:
        b(0xD3, 0x08)                       # OUT 08h: nikdo tam neni; prvni OUT pripoji RAM (a ROM zmizi z 0000h)
    b(0x21, 0x00, 0xC0)                     # LXI H,C000h  - smazat obraz
    label('cls')
    b(0x36, 0x00, 0x23, 0x7C, 0xB5)         # MVI M,0 ; INX H ; MOV A,H ; ORA L
    jump(0xC2, 'cls')
    b(0x01, (base + TEXT_AT) & 255, (base + TEXT_AT) >> 8)     # LXI B,texty
    label('entry')
    b(0x0A, 0x5F, 0x03, 0x0A, 0x57, 0x03)   # LDAX B ; MOV E,A ; INX B ; LDAX B ; MOV D,A ; INX B
    b(0xB3)                                 # ORA E
    jump(0xCA, 'done')
    label('chr')
    b(0x0A, 0x03, 0xB7)                     # LDAX B ; INX B ; ORA A
    jump(0xCA, 'entry')
    b(0xD6, 0x20, 0x6F, 0x26, 0x00, 0x29, 0x29, 0x29)          # SUI 20h ; MOV L,A ; MVI H,0 ; DAD H (3x)
    font = base + FONT_AT
    b(0x7D, 0xC6, font & 255, 0x6F, 0x7C, 0xCE, font >> 8, 0x67)     # HL += pismo
    label('row')
    b(0x7E, 0x12, 0x23)                     # MOV A,M ; STAX D ; INX H
    b(0x7B, 0xC6, 0x40, 0x5F, 0x7A, 0xCE, 0x00, 0x57)          # DE += 64
    b(0x7D, 0xE6, 0x07)                     # MOV A,L ; ANI 7   (pismo je zarovnane na 8 B)
    jump(0xC2, 'row')
    b(0x15, 0x15, 0x1C)                     # DCR D ; DCR D ; INR E   (zpet o 8 radku, o znak doprava)
    jump(0xC3, 'chr')
    label('done')
    b(0x76)                                 # HLT
    jump(0xC3, 'done')

    for at, n in fix.items():
        a = base + labels[n]
        code[at], code[at + 1] = a & 255, a >> 8

    rom = [0xFF] * size
    assert len(code) <= FONT_AT
    rom[:len(code)] = code
    f = font_bytes()
    rom[FONT_AT:FONT_AT + len(f)] = f
    assert FONT_AT + len(f) <= TEXT_AT
    t = []
    for row, s in lines:
        assert len(s) <= 46 and all(0x20 <= ord(c) < 0x80 for c in s), s
        a = 0xC000 + row * 64 + 1
        t += [a & 255, a >> 8] + [ord(c) for c in s] + [0]
    t += [0, 0]
    rom[TEXT_AT:TEXT_AT + len(t)] = t
    return rom


def lines(title, path):
    return [(40, title),
            (70, 'Copy this file to the SD card:'),
            (86, '    ' + path),
            (112, 'Then restart the core, or select the file'),
            (124, 'in the menu (Win+F12).')]


if __name__ == '__main__':
    for name, size, base, title, path, mato in (
            ('stub_2A.hex', 4096, 0x8000, 'PMD 85-2A: monitor ROM is missing.', '/PMD85/monit2A.rom', False),
            ('stub_3.hex', 8192, 0xE000, 'PMD 85-3: monitor ROM is missing.', '/PMD85/monit3.rom', False),
            ('stub_mato.hex', 16384, 0x8000, 'Mato: ROM is missing.', '/MATO/mato-mb.rom', True)):
        rom = build(size, base, lines(title, path), mato)
        with open(os.path.join(HERE, name), 'w', newline='\r\n') as f:
            f.write(''.join('%02X\n' % x for x in rom))
        print(name, len(rom))
