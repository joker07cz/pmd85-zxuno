# PMD 85 / Maťo pro ZX-Uno

Jádro československých počítačů **Tesla PMD 85** (2A a 85-3) a **Maťo** pro desku ZX-Uno / ZX-Uno+
(Xilinx Spartan-6 XC6SLX9, ISE 14.7). Z jedněch zdrojů se překládají dva bitstreamy: `PMD85.ZX1` a `MATO.ZX1`.

*English summary is [below](#english).*

## Co umí

- procesor 8080 (upravené jádro TV80), RAM v externí SRAM,
- obraz 15 kHz, VGA 50 Hz a 800×600, volitelné scanlines (ztmavené řádky jako na CRT monitoru); barvy bílá (TV), zelená, jantarová, RGB a Color ACE,
- zvuk (pípák), u PMD navíc MIF 85 (SAA1099) a Musica,
- joystick na K3/K4, kazetový vstup EAR,
- z SD karty: výběr monitoru / ROM, ROM Pack (`.rmm`) a Mega ROM (`.mrm`), diskety PMD 32-SD (`.p32`),
- menu na obrazovce a ukládání nastavení na kartu.

Maťo nemá MIF 85, Musicu, PMD 32-SD, joystick ani barvy RGB a Color ACE.

## Hotové jádro

Ve složce [release/](release/) jsou přeložené `PMD85.ZX1` a `MATO.ZX1` pro zápis do flash ZX-Uno, případně pro nahrání z SD karty pomocí MiSTLita do ZX-Uno+.

## Karta SD

Obsah složky `sd_karta/` zkopírujte do kořene karty (FAT16 nebo FAT32), budou na ní tedy složky `/PMD85` a `/MATO`.
Bez ROM na kartě jádro jen vypíše, který soubor chybí. **ROM nejsou pod GPL**, viz [sd_karta/ROM.md](sd_karta/ROM.md).

Nastavení se ukládá do `PMD85.INI` / `MATO.INI`. Soubor musí na kartě předem existovat (jádro ho nevytváří ani
nezvětšuje), popis klíčů je přímo v něm.

Nové obrazy disket jádro nevytváří, připravte je na PC: soubor `.p32` o velikosti 368 640 B, nejlépe vyplněný bajty `E5h`.

## Klávesy

| Klávesy | Funkce |
|---|---|
| Win+F12 | menu; znovu Win+F12 potvrdí, Esc zruší |
| Win+F11 | barevný režim |
| ScrollLock | výstup 15 kHz → VGA 50 Hz → 800×600 |
| Ctrl+ScrollLock | scanlines: vypnuté / ztmavené / černé |
| Ctrl+Num + / − | hlasitost |
| Ctrl+Alt+Del | reset počítače |
| Ctrl+Alt+Backspace | návrat do výchozího jádra ZX-Uno |

F1–F12 jsou klávesy K0–K11 počítače, Esc je STOP. Písmena jsou v rozložení QWERTZ jako na PMD 85 a Maťovi:
klávesa nahoře vedle T píše Z, klávesa vlevo dole Y (i na americké klávesnici).

## Překlad

V prostředí s ISE 14.7 (Linux):

```sh
./build.sh full zx1          # PMD85_ZXUno.bit a PMD85.ZX1
./build.sh full zx1 mato     # MATO.bit a MATO.ZX1
```

### Překlad v ISE Project Navigatoru

Otevřete `PMD85_ZXUno.xise` a spusťte **Generate Programming File**: vznikne PMD 85 (`PMD85_ZXUno.bit`).
Pro Maťa je potřeba nastavit parametr `MATO` na 1, jedním z těchto způsobů:

- v `PMD85_ZXUno.v` na řádku s `BUILD_VARIANT` změnit `parameter MATO = 0` na `1`, nebo
- pravým na **Synthesize - XST** → **Process Properties**, **Property display level** přepnout na **Advanced**
  a do **Generics, Parameters** napsat `MATO=1` (hodnota se uloží do `.xise`).

Výsledek se i pro Maťa jmenuje `PMD85_ZXUno.bit`. Po překladu parametr vraťte, jinak `build.sh` překlad odmítne.

Soubor `.ZX1` pro zápis do flash se vyrobí z `.bit` (ve Windows):

```
Bit2Bin.exe PMD85_ZXUno.bit PMD85.ZX1
Bit2Bin.exe PMD85_ZXUno.bit MATO.ZX1
```

(první příkaz po překladu PMD 85, druhý po překladu Maťa).

### Firmware

Firmware pro SD kartu (procesor ZPU) je už přeložený v `rtl/zpu/sdfw_rom.vhd`. Po změně ve `zpu-fw/` je potřeba
`zpu-elf-gcc` 3.4.2: `ZPU_GCC=<adresář> python zpu-fw/build_fw.py`. Volbu `-mno-neg` s ním nepoužívejte, negaci pak
skládá chybně.

## Licence a poděkování

Zdroje psané pro tento projekt jsou pod **GPL-3.0-or-later** ([LICENSE](LICENSE)). Cizí části a jejich licence
popisuje [THIRD_PARTY.md](THIRD_PARTY.md). Jádro vychází z [PMD85 pro MiSTer](https://github.com/PetrM1/PMD85)
(PetrM1); emulace PMD 32-SD (moderní náhrady disketové jednotky PMD 32) je napsána podle [GPMD85emu](https://github.com/mborik/GPMD85Emulator) bratrů Bórikových.

Projekt vznikl s pomocí modelů Claude Sonnet 5.5 a Claude Opus 5.5 (Anthropic).

## English

An FPGA core of the Czechoslovak computers Tesla PMD 85 (2A and 85-3) and Maťo for the ZX-Uno board
(Spartan-6 XC6SLX9, ISE 14.7). Video at 15 kHz, VGA 50 Hz and 800×600, ROM modules and PMD 32-SD disk images from
the SD card, on-screen menu. Prebuilt `PMD85.ZX1` and `MATO.ZX1` are in `release/`. Copy the contents of `sd_karta/` to the root of the card, so that it has the folders `/PMD85` and `/MATO`. The ROM images
there are **not covered by the GPL**, see [sd_karta/ROM.md](sd_karta/ROM.md). Project sources are GPL-3.0-or-later,
third-party parts are listed in [THIRD_PARTY.md](THIRD_PARTY.md). Comments in the sources are mostly in Czech.
The project was developed with the help of Claude Sonnet 5.5 and Claude Opus 5.5 (Anthropic).
