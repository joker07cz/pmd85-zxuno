`default_nettype none
// =============================================================================
// osd.v  --  OSD menu jadra PMD 85 pro ZX-Uno
//
// Win+F12 otevre menu; sipky nahoru/dolu vybiraji, vlevo/vpravo/Enter/mezera meni.
// Polozka Model je pracovni kopie: Win+F12 ji potvrdi a pri zmene resetuje pocitac.
// Joystick a polozky OUTPUT jsou registry v out_cfg a plati hned; menu jen posila povely.
// ESC zahodi zmenu modelu a vrati joystick a OUTPUT na stav pri otevreni.
//
// Polozka ROM Pack (Enter) otevre vyber souboru: cele okno pak kresli firmware ZPU do textove
// pameti (txt_*) a dostava klavesy sipky a Enter. ESC se vrati do menu, Win+F12 zavre OSD. Po vlozeni
// nebo vyjmuti modulu firmware posle load_done: OSD se zavre a pocitac resetuje. Jmeno vlozeneho
// modulu v menu je tez z textove pameti (radek 10, sloupce 14-27).
//
// Kresli se v domene clk_vga (73,684 MHz scandoubler, 100 MHz bypass 15 kHz) jako
// prekryti znaku 6x8; font rom/osd_font.hex je vlastni pismo (rom/font6x8.py) a bod fontu
// je stejne velky jako bod PMD. Texty rom/osd_menu.hex a osd_words.hex (vse vyrabi
// rom/make_osd.py). V 800x600 kresli druhy render na clk40 (druhy port fontu), prekryv
// vklada fb_vga800.
//
// MATO = 1: menu rom/osd_mato.hex a slova rom/osd_wmato.hex. Radek 1 jen vypisuje ROM, na miste
// modelu je "Memory" (48/64 kB, stejne chovani vcetne resetu), na miste joysticku "Tape in"
// (normal/inverted, plati hned); barva bez RGB (Mato atributy nema).
// =============================================================================

// =============================================================================
// out_cfg: nastaveni vystupu a joysticku. Plati hned; povely chodi z klaves a z menu.
// "save" (otevreni menu) si pamatuje stav pro "restore" (ESC).
// Zmena typu vystupu (klavesou i v menu) vzdy zacina bez radkovani.
// =============================================================================
module out_cfg #(
    parameter       MATO        = 0,
    parameter [1:0] DEF_DISPLAY = 2'd0,     // 0 = 15kHz, 1 = VGA 50Hz, 2 = 800x600
    parameter [1:0] DEF_LINES   = 2'd0,     // 0 = none, 1 = dim, 2 = black
    parameter [1:0] DEF_COLOUR  = 2'd0,     // 0 = white, 1 = green, 2 = amber, 3 = RGB
    parameter [3:0] DEF_VOLUME  = 4'd5,     // 0 = off, 1..8
    parameter [1:0] DEF_JOY     = 2'd1,     // 0 = none, 1 = K3, 2 = K4
    parameter       DEF_MIF     = 1'b0,     // 1 = MIF 85 pripojen (beeper je vzdy zapnuty)
    parameter       DEF_MUSICA  = 1'b0      // 1 = Musica pripojena
) (
    input  wire       clk,              // clk_sys

    // jednotaktove povely
    input  wire       display_next, display_prev,  // 15kHz -> VGA 50Hz -> 800x600
    input  wire       lines_next,   lines_prev,    // pri 15kHz se ignoruji
    input  wire       colour_next,  colour_prev,
    input  wire       volume_up,    volume_down,   // na koncich stoji
    input  wire       volume_round,                // 8 -> OFF
    input  wire       joy_next,     joy_prev,
    input  wire       mif_toggle,                  // MIF 85 Off <-> On
    input  wire       musica_toggle,               // Musica Off <-> On
    input  wire       save,
    input  wire       restore,
    input  wire       ld,               // nastavit vse najednou (firmware ZPU: start z INI), viz sd_io registr EC
    input  wire [14:0] ld_val,          // {musica, mif, joy, volume, colour, lines, display}

    output reg  [1:0] display = DEF_DISPLAY,
    output reg  [1:0] lines   = DEF_LINES,
    output reg  [2:0] colour  = DEF_COLOUR,
    output reg  [3:0] volume  = DEF_VOLUME,
    output reg  [1:0] joy     = DEF_JOY,
    output reg        mif     = DEF_MIF,
    output reg        musica  = DEF_MUSICA,

    // totez ve tvaru pro video vystup: 00=bypass, 01=scandoubler, 10=dim, 11=black
    // (v 800x600 bezi nepouzity scandoubler bez radkovani)
    output reg  [1:0] scandoubler = (DEF_DISPLAY == 2'd0) ? 2'b00 : (DEF_DISPLAY == 2'd1) ? DEF_LINES + 2'd1 : 2'b01,
    output reg        hires       = (DEF_DISPLAY == 2'd2),                 // 1 = 800x600
    output reg  [1:0] hires_lines = (DEF_DISPLAY == 2'd2) ? DEF_LINES : 2'd0
);

localparam [3:0] VOL_MAX = 4'd8;

reg [1:0] s_display = DEF_DISPLAY;
reg [1:0] s_lines = DEF_LINES;
reg [2:0] s_colour = DEF_COLOUR;
reg [3:0] s_volume = DEF_VOLUME;
reg [1:0] s_joy = DEF_JOY;
reg       s_mif    = DEF_MIF;
reg       s_musica = DEF_MUSICA;

function [1:0] up3(input [1:0] v);   up3   = (v == 2'd2) ? 2'd0 : v + 2'd1; endfunction
function [1:0] down3(input [1:0] v); down3 = (v == 2'd0) ? 2'd2 : v - 2'd1; endfunction

always @(posedge clk) begin
    if (save) begin
        s_display <= display;
        s_lines   <= lines;
        s_colour  <= colour;
        s_volume  <= volume;
        s_joy     <= joy;
        s_mif     <= mif;
        s_musica  <= musica;
    end

    if (display_next) display <= up3(display);
    if (display_prev) display <= down3(display);
    if (lines_next && display != 2'd0) lines <= up3(lines);
    if (lines_prev && display != 2'd0) lines <= down3(lines);
    if (display_next || display_prev) lines <= 2'd0;

    // bila, zelena, jantarova, RGB, Color ACE; Mato konci u jantarove (nema RGB ani ACE)
    if (colour_next) colour <= (colour == (MATO ? 3'd2 : 3'd4)) ? 3'd0 : colour + 3'd1;
    if (colour_prev) colour <= (colour == 3'd0) ? (MATO ? 3'd2 : 3'd4) : colour - 3'd1;

    if (volume_up    && volume != VOL_MAX) volume <= volume + 4'd1;
    if (volume_down  && volume != 4'd0)    volume <= volume - 4'd1;
    if (volume_round)                      volume <= (volume == VOL_MAX) ? 4'd0 : volume + 4'd1;

    // Mato: tentyz registr je polarita vstupu z magnetofonu (0 = normal, 1 = inverted)
    if (joy_next) joy <= MATO ? {1'b0, ~joy[0]} : up3(joy);
    if (joy_prev) joy <= MATO ? {1'b0, ~joy[0]} : down3(joy);

    if (mif_toggle)    mif    <= ~mif;
    if (musica_toggle) musica <= ~musica;

    if (restore) begin
        display <= s_display;
        lines   <= s_lines;
        colour  <= s_colour;
        volume  <= s_volume;
        joy     <= s_joy;
        mif     <= s_mif;
        musica  <= s_musica;
    end

    if (ld) begin
        display <= ld_val[1:0];
        lines   <= ld_val[3:2];
        colour  <= ld_val[6:4];
        volume  <= ld_val[10:7];
        joy     <= ld_val[12:11];
        mif     <= ld_val[13];
        musica  <= ld_val[14];
    end

    scandoubler <= (display == 2'd0) ? 2'b00 : (display == 2'd1) ? lines + 2'd1 : 2'b01;
    hires       <= (display == 2'd2);
    hires_lines <= (display == 2'd2) ? lines : 2'd0;
end

endmodule

// =============================================================================
// osd_text: znak menu na pozici (char_row, char_col). Pevny text a slova hodnot jsou
// tabulky v LUT ROM, tady se jen vybiraji. txt_char je o 1 takt za pozici (registr
// uprostred, kvuli 100 MHz).
// =============================================================================
module osd_text #(
    parameter          MATO = 0
) (
    input  wire        clk,
    input  wire [4:0]  char_row,        // radek okna 0..24 (Mato 0..21), prirazeni k radkum pameti viz nize
    input  wire [4:0]  char_col,
    input  wire [3:0]  cursor,
    input  wire        w_version,       // 0 = PMD 85-2A, 1 = PMD 85-3
    input  wire [1:0]  display,         // 0 = 15kHz, 1 = VGA 50Hz, 2 = 800x600
    input  wire [1:0]  lines,
    input  wire [2:0]  colour,
    input  wire [3:0]  volume,
    input  wire [1:0]  joy,
    input  wire        mif,             // MIF 85: 0 = Off, 1 = On
    input  wire        musica,          // Musica: 0 = Off, 1 = On
    input  wire        needs_reset,     // v paticce je "+ RESET"
    input  wire        browse,          // cele okno z textove pameti
    output wire [6:0]  txt_char,

    // zapis do textove pameti (firmware ZPU)
    input  wire        wr_clk,
    input  wire        wr_en,
    input  wire [8:0]  wr_addr,         // {radek, sloupec}
    input  wire [6:0]  wr_data
);

// radky okna: textova pamet a tabulky menu maji 16 radku, okno vyssi (PMD 25, Mato 22 radku). Tabulka prirazuje radku
// okna radek pameti, nebo ho kresli logika: 1 volny radek (jen okraje), 2 cara, 3 dolni ramecek. Prohlizec souboru
// (browse) ma vlastni rozlozeni: ramecek kresli firmware, linky (radky pameti 2 a 13, se sipkami rolovani) tesne
// obepinaji seznam, volne radky jsou nad a pod nimi.
reg [5:0] rm;                                              // {druh, radek pameti}
generate if (MATO) begin : g_rows_mato
    always @(*) begin
        if (browse)
            case (char_row)
                5'd0 : rm = {2'd0, 4'd0};  5'd1 : rm = {2'd1, 4'd0};  5'd2 : rm = {2'd0, 4'd1};  5'd3 : rm = {2'd1, 4'd0};
                5'd4 : rm = {2'd1, 4'd0};  5'd5 : rm = {2'd0, 4'd2};  5'd6 : rm = {2'd0, 4'd3};  5'd7 : rm = {2'd0, 4'd4};
                5'd8 : rm = {2'd0, 4'd5};  5'd9 : rm = {2'd0, 4'd6};  5'd10: rm = {2'd0, 4'd7};  5'd11: rm = {2'd0, 4'd8};
                5'd12: rm = {2'd0, 4'd9};  5'd13: rm = {2'd0, 4'd10};  5'd14: rm = {2'd0, 4'd11};  5'd15: rm = {2'd0, 4'd12};
                5'd16: rm = {2'd0, 4'd13};  5'd17: rm = {2'd1, 4'd0};  5'd18: rm = {2'd1, 4'd0};  5'd19: rm = {2'd0, 4'd14};
                5'd20: rm = {2'd1, 4'd0};  5'd21: rm = {2'd0, 4'd15};
                default: rm = {2'd1, 4'd0};
            endcase
        else
            case (char_row)
                5'd0 : rm = {2'd0, 4'd0};  5'd1 : rm = {2'd1, 4'd0};  5'd2 : rm = {2'd0, 4'd1};  5'd3 : rm = {2'd0, 4'd2};
                5'd4 : rm = {2'd0, 4'd3};  5'd5 : rm = {2'd1, 4'd0};  5'd6 : rm = {2'd0, 4'd4};  5'd7 : rm = {2'd1, 4'd0};
                5'd8 : rm = {2'd0, 4'd5};  5'd9 : rm = {2'd0, 4'd6};  5'd10: rm = {2'd0, 4'd7};  5'd11: rm = {2'd0, 4'd8};
                5'd12: rm = {2'd1, 4'd0};  5'd13: rm = {2'd0, 4'd9};  5'd14: rm = {2'd1, 4'd0};  5'd15: rm = {2'd0, 4'd10};
                5'd16: rm = {2'd0, 4'd11};  5'd17: rm = {2'd0, 4'd12};  5'd18: rm = {2'd0, 4'd13};  5'd19: rm = {2'd0, 4'd14};
                5'd20: rm = {2'd0, 4'd15};  5'd21: rm = {2'd3, 4'd0};
                default: rm = {2'd1, 4'd0};
            endcase
    end
end else begin : g_rows_pmd
    always @(*) begin
        if (browse)
            case (char_row)
                5'd0 : rm = {2'd0, 4'd0};  5'd1 : rm = {2'd1, 4'd0};  5'd2 : rm = {2'd1, 4'd0};  5'd3 : rm = {2'd0, 4'd1};
                5'd4 : rm = {2'd1, 4'd0};  5'd5 : rm = {2'd1, 4'd0};  5'd6 : rm = {2'd0, 4'd2};  5'd7 : rm = {2'd0, 4'd3};
                5'd8 : rm = {2'd0, 4'd4};  5'd9 : rm = {2'd0, 4'd5};  5'd10: rm = {2'd0, 4'd6};  5'd11: rm = {2'd0, 4'd7};
                5'd12: rm = {2'd0, 4'd8};  5'd13: rm = {2'd0, 4'd9};  5'd14: rm = {2'd0, 4'd10};  5'd15: rm = {2'd0, 4'd11};
                5'd16: rm = {2'd0, 4'd12};  5'd17: rm = {2'd0, 4'd13};  5'd18: rm = {2'd1, 4'd0};  5'd19: rm = {2'd1, 4'd0};
                5'd20: rm = {2'd0, 4'd14};  5'd21: rm = {2'd1, 4'd0};  5'd22: rm = {2'd1, 4'd0};  5'd23: rm = {2'd1, 4'd0};
                5'd24: rm = {2'd0, 4'd15};
                default: rm = {2'd1, 4'd0};
            endcase
        else
            case (char_row)
                5'd0 : rm = {2'd0, 4'd0};  5'd1 : rm = {2'd1, 4'd0};  5'd2 : rm = {2'd0, 4'd1};  5'd3 : rm = {2'd0, 4'd2};
                5'd4 : rm = {2'd0, 4'd3};  5'd5 : rm = {2'd1, 4'd0};  5'd6 : rm = {2'd0, 4'd4};  5'd7 : rm = {2'd1, 4'd0};
                5'd8 : rm = {2'd0, 4'd5};  5'd9 : rm = {2'd0, 4'd6};  5'd10: rm = {2'd0, 4'd7};  5'd11: rm = {2'd0, 4'd8};
                5'd12: rm = {2'd1, 4'd0};  5'd13: rm = {2'd2, 4'd0};  5'd14: rm = {2'd1, 4'd0};  5'd15: rm = {2'd0, 4'd9};
                5'd16: rm = {2'd0, 4'd10};  5'd17: rm = {2'd0, 4'd11};  5'd18: rm = {2'd0, 4'd12};  5'd19: rm = {2'd1, 4'd0};
                5'd20: rm = {2'd0, 4'd13};  5'd21: rm = {2'd0, 4'd14};  5'd22: rm = {2'd1, 4'd0};  5'd23: rm = {2'd0, 4'd15};
                5'd24: rm = {2'd3, 4'd0};
                default: rm = {2'd1, 4'd0};
            endcase
    end
end endgenerate
wire [1:0] kind = rm[5:4];
wire [3:0] mrow = rm[3:0];

// textova pamet: cte se stejne rychle jako registr q_base nize
(* ram_style = "block" *)
reg [6:0] user_ram [0:511];
reg [6:0] q_user;
always @(posedge wr_clk)
    if (wr_en) user_ram[wr_addr] <= wr_data;
always @(posedge clk)
    q_user <= user_ram[{mrow, char_col}];

localparam [3:0] NAME_ROW = 4'd10;
localparam [4:0] NAME_FIRST = 5'd14, NAME_LAST = 5'd27;

localparam [4:0] CUR_COL   = 5'd1;     // sloupec sipky kurzoru
localparam [4:0] VAL_COL   = 5'd14;    // prvni sloupec hodnot
localparam [3:0] FOOT_ROW  = 4'd15;                  // paticka je v dolnim ramecku
localparam [4:0] RST_FIRST = 5'd13, RST_LAST = 5'd18;     // "+RESET" v paticce

// cisla slov v osd_words.hex
localparam [4:0] WD_2A    = 5'd0,  WD_V3    = 5'd1,  WD_15KHZ = 5'd2,  WD_VGA   = 5'd3,
                 WD_DASH  = 5'd4,  WD_NONE  = 5'd5,  WD_DIM   = 5'd6,  WD_BLACK = 5'd7,
                 WD_WHITE = 5'd8,  WD_GREEN = 5'd9,  WD_AMBER = 5'd10, WD_RGB   = 5'd11,
                 WD_K3    = 5'd12, WD_K4    = 5'd13, WD_800   = 5'd14, WD_ACE   = 5'd15,
                 WD_OFF   = 5'd16, WD_ON    = 5'd17;

// kody fontu ukazatele hlasitosti (osd_font.hex)
localparam [6:0] CH_CURSOR = 7'h04, CH_SPACE = 7'h20, CH_LINE  = 7'h11,
                 CH_LSTOP  = 7'h7D, CH_RSTOP = 7'h7E, CH_BLOCK = 7'h7F;

(* ram_style = "distributed", rom_style = "distributed" *)
reg [6:0] menu_rom [0:511];          // {radek, sloupec}
(* ram_style = "distributed", rom_style = "distributed" *)
reg [6:0] word_rom [0:255];          // {slovo, pozice}
localparam MENU_FILE = MATO ? "rom/osd_mato.hex"  : "rom/osd_menu.hex";     // oba nazvy stejne dlouhe
localparam WORD_FILE = MATO ? "rom/osd_wmato.hex" : "rom/osd_words.hex";    // (taky)
initial begin
    $readmemh(MENU_FILE, menu_rom);
    $readmemh(WORD_FILE, word_rom);
end

// ---- prvni polovina: co je na teto pozici ----------------------------------
reg       item_row;                  // radek s polozkou menu
reg [3:0] item;
always @(*) begin
    item_row = 1'b1;
    case (mrow)
        4'd2:    item = 4'd0;        // Model
        4'd3:    item = 4'd1;        // Joystick
        4'd5:    item = 4'd2;        // Display
        4'd6:    item = 4'd3;        // Scanlines
        4'd7:    item = 4'd4;        // Colour
        4'd8:    item = 4'd5;        // Volume
        4'd9:    begin item = 4'd6; item_row = !MATO; end   // PMD: PMD 32-SD (Mato: oddelovac)
        4'd1:    item = 4'd11;       // PMD: Monitor, Mato: ROM (soubor ze SD)
        4'd10:   item = 4'd7;        // ROM Pack
        4'd11:   begin item = 4'd8; item_row = !MATO; end   // PMD: MIF 85 (Mato: prazdny radek)
        4'd12:   item = MATO ? 4'd10 : 4'd9;                // PMD: Musica, Mato: Reset machine
        4'd13:   item = MATO ? 4'd12 : 4'd10;               // PMD: Reset machine, Mato: Save settings
        4'd14:   begin item = 4'd12; item_row = !MATO; end  // PMD: Save settings (Mato: prazdny radek)
        default: begin item = 4'd0; item_row = 1'b0; end
    endcase
end

reg [4:0] word;                      // hodnota polozky
always @(*) begin
    case (item)
        4'd0:    word = w_version ? WD_V3 : WD_2A;
        4'd1:    word = (joy == 2'd1) ? WD_K3 : (MATO || joy == 2'd2) ? WD_K4 : WD_NONE;
        4'd2:    word = (display == 2'd0) ? WD_15KHZ : (display == 2'd1) ? WD_VGA : WD_800;
        4'd8:    word = mif    ? WD_ON : WD_OFF;
        4'd9:    word = musica ? WD_ON : WD_OFF;
        4'd3:    word = (display == 2'd0) ? WD_DASH :
                        (lines == 2'd0) ? WD_NONE : (lines == 2'd1) ? WD_DIM : WD_BLACK;
        default: word = (colour == 3'd0) ? WD_WHITE : (colour == 3'd1) ? WD_GREEN :
                        (colour == 3'd2) ? WD_AMBER : (colour == 3'd3) ? WD_RGB : WD_ACE;
    endcase
end

wire [4:0] val_pos  = char_col - VAL_COL;                 // vlevo od VAL_COL prete na >= 10
wire       sel_word = item_row && (item <= 4'd4 || item == 4'd8 || item == 4'd9) && (val_pos[4:3] == 2'b00);   // 8 sloupcu
wire       sel_bar  = item_row && (item == 4'd5) && (val_pos[4:3] == 2'b00);   // 8 sloupcu

wire cur_here = item_row && (char_col == CUR_COL) && (cursor == item);
// maze se "+ RESET", kdyz neni potreba, a koncove "A" z "PMD 85-2A" u modelu 85-3
wire blank    = ((mrow == FOOT_ROW) && (char_col >= RST_FIRST) && (char_col <= RST_LAST) && !needs_reset)
              | (!MATO && (mrow == 4'd2) && (char_col == 5'd22) && w_version);

wire [6:0] menu_ch = menu_rom[{mrow, char_col}];
wire [6:0] base_ch = cur_here ? CH_CURSOR : blank ? CH_SPACE : menu_ch;

reg        q_bar, q_word, q_sel_user, q_left, q_right;
reg [1:0]  q_kind;
reg [3:0]  q_pos;
reg [4:0]  q_wd;
reg [6:0]  q_base;
always @(posedge clk) begin
    q_sel_user <= browse || ((mrow == NAME_ROW || mrow == 4'd1 || (!MATO && mrow == NAME_ROW - 4'd1)) && char_col >= NAME_FIRST && char_col <= NAME_LAST);
    q_kind  <= kind;
    q_left  <= (char_col == 5'd0);
    q_right <= (char_col == 5'd29);
    q_bar  <= sel_bar;
    q_word <= sel_word;
    q_pos  <= val_pos[3:0];
    q_wd   <= word;
    q_base <= base_ch;
end

// ---- druha polovina: slovo hodnoty nebo ukazatel hlasitosti ----------------
wire [6:0] word_ch = word_rom[{q_wd, q_pos[2:0]}];
// osm policek (pozice 0..7); plna policka prepisuji caru zleva
wire [6:0] bar_ch  = (q_pos < volume)  ? CH_BLOCK :
                     (q_pos == 4'd0)   ? CH_LSTOP :
                     (q_pos == 4'd7)   ? CH_RSTOP : CH_LINE;

// radky kreslene logikou: volny ("|"), cara ("|-" okraje) a dolni ramecek
wire [6:0] frame_ch = (q_kind == 2'd1) ? ((q_left | q_right) ? 7'h14 : CH_SPACE) :
                      (q_kind == 2'd2) ? (q_left ? 7'h13 : q_right ? 7'h0E : CH_LINE) :
                                         (q_left ? 7'h0B : q_right ? 7'h0A : CH_LINE);

assign txt_char = (q_kind != 2'd0) ? frame_ch : q_sel_user ? q_user : q_bar ? bar_ch : q_word ? word_ch : q_base;

endmodule

// =============================================================================
// osd: ovladani menu (clk_sys) a kresleni okna 30 x 25 znaku (Mato 30 x 22) (clk_vga a clk40)
// =============================================================================
(* KEEP_HIERARCHY = "TRUE" *)
module osd #(
    parameter          MATO = 0
) (
    input  wire        clk_vga,
    input  wire        clk_sys,

    // udalost klavesnice (clk_sys): key_evt je 1 takt, kod a priznaky plati s nim
    input  wire        key_evt,
    input  wire        key_released,
    input  wire        key_extended,
    input  wire [7:0]  key_code,
    input  wire        menu_key,        // 1 takt: Win+F12 (jen prvni stisk, bez opakovani)

    // aktualni nastaveni
    input  wire        cfg_version,     // 0 = PMD 85-2A, 1 = PMD 85-3
    input  wire [1:0]  cfg_display,
    input  wire [1:0]  cfg_lines,
    input  wire [2:0]  cfg_colour,
    input  wire [3:0]  cfg_volume,
    input  wire [1:0]  cfg_joy,
    input  wire        cfg_mif,
    input  wire        cfg_musica,

    // povely pro out_cfg
    output wire        cmd_joy_next,     cmd_joy_prev,
    output wire        cmd_mif_toggle,
    output wire        cmd_musica_toggle,
    output wire        cmd_display_next, cmd_display_prev,
    output wire        cmd_lines_next,   cmd_lines_prev,
    output wire        cmd_colour_next,  cmd_colour_prev,
    output wire        cmd_volume_up,    cmd_volume_down,  cmd_volume_round,
    output wire        cmd_save,
    output wire        cmd_restore,

    // potvrzeni polozek stroje
    output reg         new_version = 1'b0,      // plati s apply_pulse
    output reg         apply_pulse = 1'b0,
    output reg         apply_needs_reset = 1'b0,
    output reg         osd_visible = 1'b0,      // 1 = menu otevrene (CPU stoji)
    output wire        work_version,            // pracovni kopie modelu (to, co je v menu), pro ulozeni nastaveni

    // vyber souboru (firmware ZPU, clk_sys)
    output reg         browse = 1'b0,
    output reg         browse_open = 1'b0,      // puls
    output reg         browse_p32 = 1'b0,       // vyber souboru je pro PMD 32-SD (disky), jinak ROM Pack
    output reg         browse_mon = 1'b0,       // vyber souboru je pro monitor / ROM
    output wire [2:0]  browse_key,              // 1 takt: 1 nahoru, 2 dolu, 3 stranka zpet, 4 vpred, 5 Enter
    input  wire        loading,                 // modul se prave nahrava: ESC a Win+F12 neplati
    input  wire        load_done,               // puls: zavrit a resetovat
    input  wire        txt_we,
    input  wire [8:0]  txt_addr,
    input  wire [6:0]  txt_data,

    // obraz (clk_vga): synchronizace toho vystupu, ktery je prave zvoleny
    input  wire        bypass,          // 1 = 15 kHz
    input  wire        hsync,           // aktivni v 0
    input  wire        vsync,           // aktivni v 0
    output wire        osd_active,      // 1 = bod patri oknu OSD
    output wire        osd_pixel,       // 1 = bod pisma

    // 800x600 (domena clk40): pozice z fb_vga800, prekryv zpet o 3 takty pozdeji
    input  wire        clk40,
    input  wire [10:0] hi_hc,           // 0..799 viditelne
    input  wire  [9:0] hi_vc,           // 0..599 viditelne
    output wire        hi_in,           // 1 = bod patri oknu OSD
    output wire        hi_px            // 1 = bod pisma
);

wire key_make   = key_evt & ~key_released;
wire key_esc    = key_make & ~key_extended & (key_code == 8'h76);
wire key_toggle = key_make & ((key_code == 8'h5A) |                       // Enter i na numpadu
                              (~key_extended & (key_code == 8'h29)));     // mezera
wire key_up     = key_make &  key_extended & (key_code == 8'h75);
wire key_down   = key_make &  key_extended & (key_code == 8'h72);
wire key_left   = key_make &  key_extended & (key_code == 8'h6B);
wire key_right  = key_make &  key_extended & (key_code == 8'h74);

localparam [3:0] IT_MODEL  = 4'd0, IT_JOY    = 4'd1, IT_DISPLAY = 4'd2, IT_LINES = 4'd3,
                 IT_COLOUR = 4'd4, IT_VOLUME = 4'd5, IT_PMD32 = 4'd6, IT_ROMPACK = 4'd7, IT_MIF = 4'd8, IT_MUSICA = 4'd9, IT_RESET = 4'd10,
                 IT_ROM = 4'd11,                  // radek 1 (PMD monitor, Mato ROM), v poradi kurzoru je prvni
                 IT_SAVE = 4'd12;                 // Save settings, v poradi kurzoru za Reset machine

localparam [3:0] IT_FIRST = IT_MODEL;             // prvni volitelna polozka

reg [3:0] cursor    = IT_FIRST;
reg       w_version = 1'b0;                       // pracovni kopie modelu (Mato: velikosti RAM)

assign work_version = w_version;
wire needs_reset = (w_version != cfg_version);    // joystick a OUTPUT reset nikdy nepotrebuji

wire key_change = key_toggle | key_left | key_right;
wire key_next   = key_toggle | key_right;

// OUTPUT: vlevo zpet, vpravo / Enter / mezera vpred. Hlasitost: vlevo / vpravo na koncich
// stoji, Enter / mezera dokola.
assign cmd_joy_next       = osd_visible && (cursor == IT_JOY)     && key_next;
assign cmd_joy_prev       = osd_visible && (cursor == IT_JOY)     && key_left;
assign cmd_display_next   = osd_visible && (cursor == IT_DISPLAY) && key_next;
assign cmd_display_prev   = osd_visible && (cursor == IT_DISPLAY) && key_left;
assign cmd_lines_next     = osd_visible && (cursor == IT_LINES)   && key_next;
assign cmd_lines_prev     = osd_visible && (cursor == IT_LINES)   && key_left;
assign cmd_colour_next    = osd_visible && (cursor == IT_COLOUR)  && key_next;
assign cmd_colour_prev    = osd_visible && (cursor == IT_COLOUR)  && key_left;
assign cmd_volume_up      = osd_visible && (cursor == IT_VOLUME)  && key_right;
assign cmd_volume_down    = osd_visible && (cursor == IT_VOLUME)  && key_left;
assign cmd_volume_round   = osd_visible && (cursor == IT_VOLUME)  && key_toggle;
assign cmd_mif_toggle     = !MATO && osd_visible && !browse && (cursor == IT_MIF)    && key_change;   // jen PMD (Mato kurzor na MIF 85 a Musicu nedostane)
assign cmd_musica_toggle  = !MATO && osd_visible && !browse && (cursor == IT_MUSICA) && key_change;
assign cmd_save           = !osd_visible && menu_key;
assign cmd_restore        = osd_visible && key_esc && !browse;

wire key_enter = key_make & (key_code == 8'h5A);
assign browse_key = !(browse && !loading) ? 3'd0 :
                    key_up    ? 3'd1 :
                    key_down  ? 3'd2 :
                    key_left  ? 3'd3 :
                    key_right ? 3'd4 :
                    key_enter ? 3'd5 : 3'd0;

always @(posedge clk_sys) begin
    apply_pulse <= 1'b0;
    browse_open <= 1'b0;

    if (!osd_visible) begin
        if (menu_key) begin
            osd_visible <= 1'b1;
            cursor      <= IT_FIRST;
            w_version   <= cfg_version;
        end
    end else if (browse) begin
        if (!loading) begin
            if (menu_key) begin
                osd_visible       <= 1'b0;
                browse            <= 1'b0;
                new_version       <= w_version;
                apply_pulse       <= 1'b1;
                apply_needs_reset <= needs_reset;
            end
            if (key_esc) browse <= 1'b0;
        end
        if (load_done) begin
            osd_visible       <= 1'b0;
            browse            <= 1'b0;
            new_version       <= w_version;
            apply_pulse       <= 1'b1;
            apply_needs_reset <= 1'b1;
        end
    end else begin
        // Mato polozky PMD 32-SD, MIF 85 a Musica nema: kurzor je preskoci
        // poradi nahoru-dolu: ROM (radek 1), Model, Joystick, ..., Reset a zase ROM
        if (key_up)   cursor <= (cursor == IT_ROM) ? IT_SAVE : (cursor == IT_SAVE) ? IT_RESET : (cursor == IT_FIRST) ? IT_ROM :
                                (MATO && cursor == IT_RESET) ? IT_ROMPACK :
                                (MATO && cursor == IT_ROMPACK) ? IT_VOLUME : cursor - 4'd1;
        if (key_down) cursor <= (cursor == IT_RESET) ? IT_SAVE : (cursor == IT_SAVE) ? IT_ROM : (cursor == IT_ROM) ? IT_FIRST :
                                (MATO && cursor == IT_ROMPACK) ? IT_RESET :
                                (MATO && cursor == IT_VOLUME) ? IT_ROMPACK : cursor + 4'd1;

        if (cursor == IT_MODEL && key_change) w_version <= ~w_version;

        // Save settings: obrazovka firmwaru, rozlisena obema priznaky najednou (browse_p32 = browse_mon = 1)
        if ((cursor == IT_ROMPACK || cursor == IT_PMD32 || cursor == IT_ROM || cursor == IT_SAVE) && key_toggle) begin
            browse      <= 1'b1;
            browse_open <= 1'b1;
            browse_p32  <= (cursor == IT_PMD32 || cursor == IT_SAVE);
            browse_mon  <= (cursor == IT_ROM   || cursor == IT_SAVE);
        end

        // "Reset machine": zavrit a resetovat s dosavadnim modelem, OUTPUT zustava
        if (cursor == IT_RESET && key_toggle) begin
            osd_visible       <= 1'b0;
            new_version       <= cfg_version;
            apply_pulse       <= 1'b1;
            apply_needs_reset <= 1'b1;
        end

        // Win+F12: potvrdit
        if (menu_key) begin
            osd_visible       <= 1'b0;
            new_version       <= w_version;
            apply_pulse       <= 1'b1;
            apply_needs_reset <= needs_reset;
        end

        if (key_esc) osd_visible <= 1'b0;
    end
end

// =============================================================================
// Pozice bodu (clk_vga): hcnt od sestupne hrany hsync, vcnt radky od vsync.
// Okno je uprostred viditelne plochy PMD (288 x 256 bodu). Konstanty plynou z mereni
// v simulaci:
//   scandoubler: radek 2304 taktu, obraz od 463. taktu, 1728 taktu, radky 65..576
//   bypass:      radek 6254 taktu, obraz od 1259. taktu, 4691 taktu, radky 32..287
// Od citacu k vystupnimu registru jsou 4 takty.
// =============================================================================
localparam [12:0] OSD_LEFT_SD = 13'd783;     // 463 + (1728 - 1080) / 2 - 4
localparam [9:0]  OSD_TOP_SD  = MATO ? 10'd145 : 10'd121;     //  65 + (512 - vyska) / 2
localparam [12:0] OSD_W_SD    = 13'd1080;    // 30 znaku po 6 bodech po 6 taktech (= bod PMD)
localparam [9:0]  OSD_H_SD    = MATO ? 10'd352 : 10'd400;     // 22 (Mato) / 25 radku po 16 (2x)
localparam [12:0] OSD_LEFT_BP = 13'd2160;    // 1259 + (4691 - 2880) / 2 - 4
localparam [9:0]  OSD_TOP_BP  = MATO ? 10'd72 : 10'd60;       //  32 + (256 - vyska) / 2
localparam [12:0] OSD_W_BP    = 13'd2880;    // 30 znaku po 6 bodech po 16 taktech (bod PMD = 16,3)
localparam [9:0]  OSD_H_BP    = MATO ? 10'd176 : 10'd200;     // 22 (Mato) / 25 radku po 8 (1x)

reg ov0 = 1'b0, ov1 = 1'b0;                  // osd_visible do clk_vga
reg bp0 = 1'b0, bp1 = 1'b0;
always @(posedge clk_vga) begin
    ov0 <= osd_visible; ov1 <= ov0;
    bp0 <= bypass;      bp1 <= bp0;
end

reg [12:0] hcnt = 13'd0;
reg [9:0]  vcnt = 10'd0;
reg        hs_prev = 1'b1, vs_prev = 1'b1;
always @(posedge clk_vga) begin
    hs_prev <= hsync;
    vs_prev <= vsync;

    if (hs_prev & ~hsync) hcnt <= 13'd0;
    else                  hcnt <= hcnt + 13'd1;

    if (vs_prev & ~vsync)      vcnt <= 10'd0;
    else if (hs_prev & ~hsync) vcnt <= vcnt + 10'd1;
end

// vodorovne: sloupec znaku (0..29) a bod ve znaku (0..5); bod trva 6 taktu (scandoubler) nebo 16 (bypass).
// Citace jsou nulove pri hcnt == levy okraj okna.
reg [3:0] sub_cnt = 4'd0;
reg [2:0] pix_cnt = 3'd0;
reg [4:0] col_cnt = 5'd0;
always @(posedge clk_vga) begin
    if (hcnt == (bp1 ? OSD_LEFT_BP - 13'd1 : OSD_LEFT_SD - 13'd1)) begin
        sub_cnt <= 4'd0;
        pix_cnt <= 3'd0;
        col_cnt <= 5'd0;
    end else if (sub_cnt == (bp1 ? 4'd15 : 4'd5)) begin
        sub_cnt <= 4'd0;
        if (pix_cnt == 3'd5) begin
            pix_cnt <= 3'd0;
            col_cnt <= col_cnt + 5'd1;
        end else
            pix_cnt <= pix_cnt + 3'd1;
    end else
        sub_cnt <= sub_cnt + 4'd1;
end

wire [12:0] osd_left = bp1 ? OSD_LEFT_BP : OSD_LEFT_SD;
wire  [9:0] osd_top  = bp1 ? OSD_TOP_BP  : OSD_TOP_SD;
wire [12:0] osd_w    = bp1 ? OSD_W_BP    : OSD_W_SD;
wire  [9:0] osd_h    = bp1 ? OSD_H_BP    : OSD_H_SD;

wire [12:0] hoff = hcnt - osd_left;          // vlevo od okna prete na velke cislo
wire  [9:0] voff = vcnt - osd_top;
wire        in_osd = ov1 && (hoff < osd_w) && (voff < osd_h);

wire [4:0] char_col = col_cnt;
wire [4:0] char_row = bp1 ? voff[7:3]  : voff[8:4];
wire [2:0] pix_col  = pix_cnt;
wire [2:0] pix_row  = bp1 ? voff[2:0]  : voff[3:1];

// registry: pozice -> text -> font (jinak se do 10 ns nevejde)
reg       in_osd_t = 1'b0, in_osd_u = 1'b0, in_osd_r = 1'b0;
reg [4:0] char_col_t;
reg [4:0] char_row_t;
reg [2:0] pix_col_t, pix_col_u, pix_col_r, pix_row_t, pix_row_u;
always @(posedge clk_vga) begin
    in_osd_t   <= in_osd;
    char_col_t <= char_col;
    char_row_t <= char_row;
    pix_col_t  <= pix_col;
    pix_row_t  <= pix_row;
    in_osd_u   <= in_osd_t;
    pix_col_u  <= pix_col_t;
    pix_row_u  <= pix_row_t;
    in_osd_r   <= in_osd_u;
    pix_col_r  <= pix_col_u;
end

wire [6:0] txt_char;
osd_text #(.MATO(MATO)) text_vga (
    .clk(clk_vga), .char_row(char_row_t), .char_col(char_col_t), .cursor(cursor),
    .w_version(w_version), .display(cfg_display), .lines(cfg_lines), .colour(cfg_colour),
    .volume(cfg_volume), .joy(cfg_joy), .mif(cfg_mif), .musica(cfg_musica), .needs_reset(needs_reset), .browse(browse), .txt_char(txt_char),
    .wr_clk(clk_sys), .wr_en(txt_we), .wr_addr(txt_addr), .wr_data(txt_data));

// font: 128 znaku x 8 radku po 6 bodech v bitech 7..2, bit 7 = levy bod. Dve stejne kopie, aby vznikl 18kb blok (RAMB16): u 9kb bloku
// (RAMB8) Xilinx varuje pred chybnou inicializaci (AR 39999). Ktera kopie se cte, je jedno.
(* ram_style = "block" *)
reg [7:0] font_rom [0:2047];
initial begin
    $readmemh("rom/osd_font.hex", font_rom, 0, 1023);
    $readmemh("rom/osd_font.hex", font_rom, 1024, 2047);
end

reg [7:0] font_row_r = 8'd0;
always @(posedge clk_vga) font_row_r <= font_rom[{bp1, txt_char, pix_row_u}];

assign osd_active = in_osd_r;
assign osd_pixel  = in_osd_r & font_row_r[3'd7 - pix_col_r];

// =============================================================================
// 800x600 (clk40): bod fontu 2 x 2, okno 360 x 256 uprostred obrazovky.
// Tri stupne (pozice -> text -> font), v kroku s fb_vga800. Font cte druhym portem
// horni kopii.
// =============================================================================
localparam [10:0] HI_LEFT = 11'd220, HI_W = 11'd360;   // (800 - 360) / 2
localparam [9:0]  HI_TOP  = MATO ? 10'd124 : 10'd100, HI_H = MATO ? 10'd352 : 10'd400;   // (600 - vyska) / 2

reg ovh0 = 1'b0, ovh1 = 1'b0;
always @(posedge clk40) begin ovh0 <= osd_visible; ovh1 <= ovh0; end

wire [9:0] hi_oy = hi_vc - HI_TOP;

// vodorovne: bod trva 2 takty, znak 6 bodu; citace jsou nulove pri hi_hc == HI_LEFT
reg       hsub = 1'b0;
reg [2:0] hpix = 3'd0;
reg [4:0] hcol = 5'd0;
reg       hin_a = 1'b0;
reg [8:0] hy = 9'd0;
always @(posedge clk40) begin
    hin_a <= ovh1 && (hi_hc >= HI_LEFT) && (hi_hc < HI_LEFT + HI_W)
                  && (hi_vc >= HI_TOP)  && (hi_vc < HI_TOP  + HI_H);
    hy    <= hi_oy[8:0];
    if (hi_hc == HI_LEFT) begin
        hsub <= 1'b0;
        hpix <= 3'd0;
        hcol <= 5'd0;
    end else begin
        hsub <= ~hsub;
        if (hsub) begin
            if (hpix == 3'd5) begin
                hpix <= 3'd0;
                hcol <= hcol + 5'd1;
            end else
                hpix <= hpix + 3'd1;
        end
    end
end

wire [6:0] hi_char;
osd_text #(.MATO(MATO)) text_hi (
    .clk(clk40), .char_row(hy[8:4]), .char_col(hcol), .cursor(cursor),
    .w_version(w_version), .display(cfg_display), .lines(cfg_lines), .colour(cfg_colour),
    .volume(cfg_volume), .joy(cfg_joy), .mif(cfg_mif), .musica(cfg_musica), .needs_reset(needs_reset), .browse(browse), .txt_char(hi_char),
    .wr_clk(clk_sys), .wr_en(txt_we), .wr_addr(txt_addr), .wr_data(txt_data));

reg       hin_b = 1'b0, hin_c = 1'b0;
reg [2:0] hpix_b = 3'd0, hpix_c = 3'd0, hrow_b = 3'd0;
reg [7:0] hi_row_r = 8'd0;
always @(posedge clk40) begin
    hin_b    <= hin_a;
    hpix_b   <= hpix;
    hrow_b   <= hy[3:1];
    hin_c    <= hin_b;
    hpix_c   <= hpix_b;
    hi_row_r <= font_rom[{1'b1, hi_char, hrow_b}];
end

assign hi_in = hin_c;
assign hi_px = hin_c & hi_row_r[3'd7 - hpix_c];

endmodule
