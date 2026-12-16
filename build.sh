#!/bin/bash
# Build PMD85_ZXUno v ISE 14.7 z prikazove radky (spoustet uvnitr VM).
#   ./build.sh [quick|full] [zx1] [mato]     (slova v libovolnem poradi)
#   ./build.sh              rychly build PMD 85 (jen zmenene kroky)
#   ./build.sh full         plny rebuild (to je jediny spolehlivy test rychlosti)
#   ./build.sh full zx1     (nebo ZX1=1 ./build.sh full) build a hned potom i .ZX1
#   ./build.sh full zx1 mato    totez pro Mata
#   ./build.sh zx1 [mato]   jen prevede uz hotove .bit na .ZX1 (bez buildu)
#   ./build.sh props        vypise nazvy vlastnosti projektu (hledej: effort, thread)
#   LOCAL=1 ./build.sh ...  build na lokalnim disku VM (~/ise_build), ne na sdilene slozce
# PMD 85: PMD85_ZXUno.bit a PMD85.ZX1. Mato: MATO.bit a MATO.ZX1 (reporty MATO.syr, MATO.par, ...).
# Mato se preklada z tychz zdroju v kopii build_mato/, kde se v topu prepise parametr MATO na 1.
# MiSTLita (JTAG) umi z SD primo nahrat .bit i .ZX1.
# .ZX1 (holy bitstream po 16 kB) je potreba pro zapis do flash ZX-Uno (BIOS, ZXFLASH).
# Na Windows: Bit2Bin.exe PMD85_ZXUno.bit PMD85.ZX1

SRC="$(dirname "$(readlink -f "$0")")"
MODE=""
MATO=""
for a in "$@"; do
    case "$a" in
        quick|full|props) MODE="$a" ;;
        zx1)  ZX1=1; ZX1_ARG=1 ;;
        mato) MATO=1 ;;
        *) echo "Neznamy parametr '$a' (quick, full, props, zx1, mato)" >&2; exit 2 ;;
    esac
done

make_zx1() {
    # make_zx1 <bit> <zx1>: .bit -> .ZX1 (Bit2Bin, A. Villena; linuxovy ./bit2bin je zkopirovany z projektu Ondry)
    rm -f "$SRC/$2"
    # POZOR: bit2bin nema v main() return, takze jeho navratovy kod je nahodny (nenula i pri uspechu).
    # Uspech se proto pozna podle vzniklého neprazdneho souboru, ne podle $?.
    ( cd "$SRC" && ./bit2bin "$1" "$2" )
    if [ -s "$SRC/$2" ]; then
        ls -l --time-style=+%H:%M:%S "$SRC/$2"
    else
        echo "bit2bin selhal - $2 nevznikl (je $1? je ./bit2bin spustitelny? chmod +x bit2bin)" >&2
        return 3
    fi
}

if [ -n "$ZX1_ARG" ] && [ -z "$MODE" ]; then
    if [ -n "$MATO" ]; then make_zx1 MATO.bit MATO.ZX1; else make_zx1 PMD85_ZXUno.bit PMD85.ZX1; fi
    exit $?
fi
MODE="${MODE:-quick}"

ISE_SETTINGS="${ISE_SETTINGS:-/opt/Xilinx/14.7/ISE_DS/settings64.sh}"
if [ ! -f "$ISE_SETTINGS" ]; then
    ISE_SETTINGS=$(find /opt /usr/local /home -maxdepth 6 -name settings64.sh -path '*ISE_DS*' 2>/dev/null | head -1)
fi
if [ ! -f "$ISE_SETTINGS" ]; then
    echo "Nenasel jsem settings64.sh - nastav ISE_SETTINGS=/cesta/k/settings64.sh" >&2
    exit 2
fi

source "$ISE_SETTINGS" > /dev/null

build_pmd() {
    local WORK="$SRC" rc
    # pojistka po prekladu Mata z GUI: se zapomenutym MATO = 1 by vznikl Mato pod jmenem PMD85
    if [ "$1" != "props" ]; then
        if ! grep -q 'parameter MATO = 0 *// BUILD_VARIANT' "$SRC/PMD85_ZXUno.v"; then
            echo "CHYBA: v PMD85_ZXUno.v neni 'parameter MATO = 0' (zustala jednicka po prekladu Mata z GUI?)." >&2
            echo "Vrat 0; Mato se stavi pres: ./build.sh full zx1 mato" >&2
            return 2
        fi
        if grep -q 'Generics, Parameters.*MATO' "$SRC/PMD85_ZXUno.xise"; then
            echo "CHYBA: v PMD85_ZXUno.xise je nastaveny parametr MATO (Synthesize - XST, Generics, Parameters). Smaz ho." >&2
            return 2
        fi
    fi
    if [ -n "$LOCAL" ] && [ "$1" != "props" ]; then
        WORK="$HOME/ise_build"
        mkdir -p "$WORK"
        # zdrojaky ze sdilene slozky -> lokalni disk (vygenerovane soubory se nemazou, ISE je pouzije pro inkrement)
        rsync -a --exclude='*.bit' --exclude='*.ZX1' --exclude='*.bak*' --exclude='*.7z' --exclude='/build_mato' "$SRC"/ "$WORK"/             || { echo "rsync selhal (je nainstalovany?)" >&2; return 2; }
    fi

    cd "$WORK" || return 2
    echo "Build PMD 85 ($(date +%H:%M:%S)) v $WORK ..."
    time xtclsh build.tcl "$1"
    rc=$?

    if [ $rc -eq 0 ] && [ "$1" != "props" ]; then
        if [ "$WORK" != "$SRC" ]; then
            cp -f PMD85_ZXUno.bit "$SRC"/ && cp -f PMD85_ZXUno.syr PMD85_ZXUno.par PMD85_ZXUno_map.mrp PMD85_ZXUno.bld "$SRC"/ 2>/dev/null
        fi
        ls -l --time-style=+%H:%M:%S "$SRC"/PMD85_ZXUno.bit
        if [ -n "$ZX1" ]; then
            make_zx1 PMD85_ZXUno.bit PMD85.ZX1 || rc=$?
        fi
    elif [ $rc -ne 0 ]; then
        echo "Build PMD 85 selhal (kod $rc), viz PMD85_ZXUno.syr / .bld / .par" >&2
    fi
    return $rc
}

copy_if_changed() {   # zachova cas souboru, ktery se nezmenil (rychly build pak preklada jen zmeny)
    cmp -s "$1" "$2" 2>/dev/null || cp -f "$1" "$2"
}

build_mato() {
    local WORK="$SRC/build_mato" rc f top=PMD85_ZXUno.v
    [ -n "$LOCAL" ] && WORK="$HOME/ise_build_mato"
    mkdir -p "$WORK/rtl/zpu" "$WORK/rtl/tv80" "$WORK/rom" || return 2
    for f in osd.v ps2_port.v PMD85_ZXUno.ucf build.tcl rtl/*.v rtl/tv80/*.v rtl/zpu/*.vhd rom/*.hex; do
        copy_if_changed "$SRC/$f" "$WORK/$f" || return 2
    done
    # projekt si ISE prepisuje, proto se kopiruje, jen kdyz se zmenil zdrojovy
    if ! cmp -s "$SRC/PMD85_ZXUno.xise" "$WORK/xise.src"; then
        cp -f "$SRC/PMD85_ZXUno.xise" "$WORK/xise.src" && cp -f "$SRC/PMD85_ZXUno.xise" "$WORK/PMD85_ZXUno.xise" || return 2
    fi
    sed '/BUILD_VARIANT/s/parameter MATO = 0/parameter MATO = 1/' "$SRC/$top" > "$WORK/$top.tmp"
    if ! grep -q 'parameter MATO = 1 *// BUILD_VARIANT' "$WORK/$top.tmp"; then
        echo "CHYBA: v $top neni radek 'parameter MATO = 0  // BUILD_VARIANT'" >&2
        return 2
    fi
    copy_if_changed "$WORK/$top.tmp" "$WORK/$top"
    rm -f "$WORK/$top.tmp"

    cd "$WORK" || return 2
    echo "Build Mato ($(date +%H:%M:%S)) v $WORK ..."
    [ "$1" = full ] && rm -f PMD85_ZXUno.bit
    rm -f "$SRC"/MATO.syr "$SRC"/MATO.par "$SRC"/MATO_map.mrp "$SRC"/MATO.bld
    time xtclsh build.tcl "$1"
    rc=$?
    # reporty pod jmenem MATO vedle MATO.bit; i po neuspechu
    for f in .syr .par _map.mrp .bld; do
        [ -f "PMD85_ZXUno$f" ] && cp -f "PMD85_ZXUno$f" "$SRC/MATO$f"
    done

    if [ $rc -eq 0 ] && [ -f PMD85_ZXUno.bit ]; then
        cp -f PMD85_ZXUno.bit "$SRC"/MATO.bit || return 2
        ls -l --time-style=+%H:%M:%S "$SRC"/MATO.bit
        if [ -n "$ZX1" ]; then
            make_zx1 MATO.bit MATO.ZX1 || rc=$?
        fi
    else
        [ $rc -eq 0 ] && rc=1
        echo "Build Mato selhal (kod $rc), viz $WORK/PMD85_ZXUno.syr / .bld / .par" >&2
    fi
    return $rc
}

if [ "$MODE" = props ]; then
    build_pmd props
elif [ -n "$MATO" ]; then
    build_mato "$MODE"
else
    build_pmd "$MODE"
fi
exit $?
