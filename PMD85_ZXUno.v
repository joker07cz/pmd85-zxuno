`timescale 1ns / 1ps
`default_nettype none
//------------------------------------------------------------------------------
// PMD85_ZXUno.v  -  Top-level jadra PMD 85 pro ZX-Uno / ZX-Uno+
//
// Cil:    Xilinx Spartan-6 XC6SLX9, ISE 14.7
// Obsah:  PMD85_core (8080 + monitor ROM + RAM v externi SRAM pres sram_arbiter_pmd,
//         interface board: i8251 s kazetou z EAR, i8253, i8255 K3/K4 s joystickem DB9) +
//         video na VGA (bypass 15 kHz / scandoubler 31 kHz / 800x600@60 z framebufferu v SRAM),
//         PS/2 klavesnice, beeper, OSD, hotkeys. LED sviti v rezimu AllRAM.
//
// PLL (VCO = 50 * 14 = 700 MHz):
//   CLKOUT0 /19 -> 36.842 MHz -> clk_sysDouble
//   CLKOUT1 /14 -> 50.000 MHz -> clk_scand (audio)
//   CLKOUT2 /7  -> 100.000 MHz            (vystup 15 kHz bypass)
//   clk_sys (18.421 MHz) = clk_sysDouble / 2 (delic toggle), zdroj hodin PMD (18.432 MHz v originale)
// DCM: 2x clk_sysDouble = 73.684 MHz -> scandoubler; BUFGMUX clk_out = 100 MHz (bypass) / 73.684 MHz.
// Druha PLL (VCO 800 MHz): /20 = 40.000 MHz -> clk_40 (vystup 800x600).
// SRAM: 00000h-0FFFFh RAM PMD, 10000h-1BFFFh tri framebuffery po 16 kB, 1C000h-2BFFFh ROM modul.
//
// Klavesy (F1-F12 bez Win jdou cele do pocitace jako K0-K11):
//   Win+F12            OSD menu; znovu Win+F12 = potvrdit (reset jen pri zmene modelu), ESC = zrusit
//   Win+F11            barevny rezim: bila (TV) -> zelena -> jantarova -> RGB -> bila ...
//   Ctrl+Num+ / Num-   hlasitost o krok (drzenim dal); Ctrl+Num* nedela nic. Do pocitace nejdou
//   ScrollLock         vystup: 15 kHz -> VGA 50 Hz -> 800x600 -> 15 kHz ..., vzdy bez radkovani
//   Ctrl+ScrollLock    radkovani: bez -> tlumene -> cerne radky (v 15 kHz nedela nic)
//   Ctrl+Alt+Del       reset stroje (klavesy jdou i do pocitace: Del = DEL; Ctrl v matici nic nedela, STOP je Esc)
//   Ctrl+Alt+Backspace reboot FPGA z SPI flash 000000h (jadro ZX-Uno) pres ICAP; do pocitace jde jen break kod
// Pri otevrenem OSD CPU stoji a do pocitace jdou jen uvolneni klaves (aby nic nezustalo viset).
// Vychozi hodnoty (DEF_*): PMD 85-2A, bypass 15 kHz, barva bila (TV), hlasitost 5 (-18 dB), joystick na K3.
// Nastaveni se ukladaji do INI na SD karte jen na povel (OSD: Save settings) a firmware ZPU je pri startu nacte.
//
// Vstupy NMI a SERVICE zatim nezapojene.
//
// MATO = 1 (bitstream MATO.ZX1, viz build.sh): Mato misto PMD 85. Video, vystupy, OSD a zkratky jsou
// stejne; v menu je misto modelu "Memory" (48/64 kB, meni se s resetem) a misto joysticku "Tape in"
// (polarita vstupu EAR: normal/inverted), barva nema RGB; Ctrl = CNT, Esc = STOP, Shift = SHF,
// reset jen Ctrl+Alt+Del.
//------------------------------------------------------------------------------

module PMD85_ZXUno #(
    parameter MATO = 0          // BUILD_VARIANT: build.sh v kopii pro MATO.ZX1 prepise na 1
) (
    input  wire        CLK_IN,

    // PS/2 keyboard
    inout  wire        PS2_CLK1,
    inout  wire        PS2_DAT1,

    // VGA output
    output wire        VGA_VSYNC,
    output wire        VGA_HSYNC,
    output wire [2:0]  VGA_RED,
    output wire [2:0]  VGA_GREEN,
    output wire [2:0]  VGA_BLUE,

    // Audio
    output wire        AUDIO_LEFT,
    output wire        AUDIO_RIGHT,

    // SD card (SPI)
    input  wire        SD_MISO,
    output wire        SD_SCK,
    output wire        SD_MOSI,
    output wire        SD_nCS,

    // EAR
    input  wire        EAR,

    // Joystick port DB9 (aktivni v 0), pripojeny na K3 nebo K4
    input  wire        JOY1_UP,
    input  wire        JOY1_DOWN,
    input  wire        JOY1_LEFT,
    input  wire        JOY1_RIGHT,
    input  wire        JOY1_FIRE,

    // Buttons (active low)
    input  wire        NMI,
    input  wire        SERVICE,

    // Status LED
    output wire        LED,

    // External SRAM (AS7C34096A 512KB)
    output wire [20:0] SRAM_ADDR,
    inout  wire [7:0]  SRAM_DATA,
    output wire        SRAM_WE_n
);

//------------------------------------------------------------------------------
// PLL
//------------------------------------------------------------------------------

wire clk_sysDouble;
wire clk_scand;     // 50.000 MHz: audio, vstup druhe PLL
wire clk_out;       // VGA vystup: 73.684 MHz scandoubler, 100 MHz bypass
wire pll_locked;

wire clkfbout, clkfbout_buf;
wire clkout0, clkout1, clkout2;

PLL_BASE #(
    .BANDWIDTH              ("OPTIMIZED"),
    .CLK_FEEDBACK           ("CLKFBOUT"),
    .COMPENSATION           ("SYSTEM_SYNCHRONOUS"),
    .DIVCLK_DIVIDE          (1),
    .CLKFBOUT_MULT          (14),
    .CLKFBOUT_PHASE         (0.000),
    .CLKOUT0_DIVIDE         (19),       // 700/19 = 36.842 MHz -> clk_sysDouble
    .CLKOUT0_PHASE          (0.000),
    .CLKOUT0_DUTY_CYCLE     (0.500),
    .CLKOUT1_DIVIDE         (14),       // 700/14 = 50.000 MHz -> clk_scand
    .CLKOUT1_PHASE          (0.000),
    .CLKOUT1_DUTY_CYCLE     (0.500),
    .CLKOUT2_DIVIDE         (7),        // 700/7  = 100.000 MHz -> clk_out v bypassu
    .CLKOUT2_PHASE          (0.000),
    .CLKOUT2_DUTY_CYCLE     (0.500),
    .CLKIN_PERIOD           (20.000),
    .REF_JITTER             (0.010)
) pll_inst (
    .CLKFBOUT   (clkfbout),
    .CLKOUT0    (clkout0),
    .CLKOUT1    (clkout1),
    .CLKOUT2    (clkout2),
    .CLKOUT3    (),
    .CLKOUT4    (),
    .CLKOUT5    (),
    .LOCKED     (pll_locked),
    .RST        (1'b0),
    .CLKFBIN    (clkfbout_buf),
    .CLKIN      (CLK_IN)
);

BUFG bufg_fb  (.O (clkfbout_buf),  .I (clkfbout));
BUFG bufg_sd  (.O (clk_sysDouble), .I (clkout0));
BUFG bufg_sc  (.O (clk_scand),     .I (clkout1));

// clk_sys = clk_sysDouble / 2 = 18.421 MHz
reg clk_sys_r = 1'b0;
always @(posedge clk_sysDouble)
    clk_sys_r <= ~clk_sys_r;
wire clk_sys;
BUFG bufg_sys (.O (clk_sys), .I (clk_sys_r));

// Vystupni hodiny scandobleru: presne 2x clk_sysDouble a ve fazi s nimi (zpetna vazba z CLK2X),
// takze se radek 2304 vzorku precte presne za pul vstupniho radku. DCM_SP v rezimu DLL.
reg [3:0] dcm2x_rst = 4'hF;     // reset na par taktu CLKIN po zamknuti PLL
always @(posedge clk_sysDouble or negedge pll_locked)
    if (~pll_locked) dcm2x_rst <= 4'hF;
    else             dcm2x_rst <= {dcm2x_rst[2:0], 1'b0};

wire clk2x_dcm, clk2x_fb, dcm2x_locked;
DCM_SP #(
    .CLKIN_PERIOD       (27.143),
    .CLK_FEEDBACK       ("2X"),
    .CLKIN_DIVIDE_BY_2  ("FALSE"),
    .CLKOUT_PHASE_SHIFT ("NONE"),
    .DESKEW_ADJUST      ("SYSTEM_SYNCHRONOUS"),
    .STARTUP_WAIT       ("FALSE")
) dcm2x_inst (
    .CLKIN    (clk_sysDouble),
    .CLKFB    (clk2x_fb),
    .RST      (dcm2x_rst[3]),
    .CLK2X    (clk2x_dcm),
    .CLK0     (),
    .CLK90    (),
    .CLK180   (),
    .CLK270   (),
    .CLK2X180 (),
    .CLKDV    (),
    .CLKFX    (),
    .CLKFX180 (),
    .LOCKED   (dcm2x_locked),
    .STATUS   (),
    .DSSEN    (1'b0),
    .PSCLK    (1'b0),
    .PSEN     (1'b0),
    .PSINCDEC (1'b0),
    .PSDONE   ()
);
BUFG bufg_2xfb (.O (clk2x_fb), .I (clk2x_dcm));

// bezglitchove prepnuti vystupnich hodin (out_sel_2x viz nize)
reg out_sel_2x = 1'b0;
BUFGMUX #(.CLK_SEL_TYPE("SYNC")) bufg_out (
    .O  (clk_out),
    .I0 (clkout2),      // 100 MHz
    .I1 (clk2x_dcm),    // 73.684 MHz
    .S  (out_sel_2x)
);

// 40 MHz pro 800x600: druha PLL (VCO 50 * 16 = 800 MHz, /20). Ne DCM_CLKGEN: jeho jitter
// delal na VGA neklidne hrany. Vstup z clk_scand, CLK_IN se na druhou PLL nedostane (Place:1113).
wire clk40_pll, clk40_fb, clk_40, pll40_locked;
PLL_BASE #(
    .BANDWIDTH              ("OPTIMIZED"),
    .CLK_FEEDBACK           ("CLKFBOUT"),
    .COMPENSATION           ("INTERNAL"),
    .DIVCLK_DIVIDE          (1),
    .CLKFBOUT_MULT          (16),
    .CLKFBOUT_PHASE         (0.000),
    .CLKOUT0_DIVIDE         (20),       // 800/20 = 40.000 MHz -> clk_40
    .CLKOUT0_PHASE          (0.000),
    .CLKOUT0_DUTY_CYCLE     (0.500),
    .CLKIN_PERIOD           (20.000),
    .REF_JITTER             (0.010)
) pll40_inst (
    .CLKFBOUT   (clk40_fb),
    .CLKOUT0    (clk40_pll),
    .CLKOUT1    (),
    .CLKOUT2    (),
    .CLKOUT3    (),
    .CLKOUT4    (),
    .CLKOUT5    (),
    .LOCKED     (pll40_locked),
    .RST        (~pll_locked),
    .CLKFBIN    (clk40_fb),
    .CLKIN      (clk_scand)
);
BUFG bufg_40 (.O (clk_40), .I (clk40_pll));

//------------------------------------------------------------------------------
// Reset: po zamknuti PLL drzi reset_main jeste 255 taktu clk_sys; Ctrl+Alt+Del (cfg_reset) ho spusti znovu
//------------------------------------------------------------------------------

reg [7:0] reset_cnt = 8'hFF;
wire      reset_main = (reset_cnt != 8'h00);
reg       cfg_reset  = 1'b0;     // jednotaktovy puls z klavesnice

always @(posedge clk_sys) begin
    if (~pll_locked)
        reset_cnt <= 8'hFF;
    else if (cfg_reset)
        reset_cnt <= 8'hFF;
    else if (reset_cnt != 8'h00)
        reset_cnt <= reset_cnt - 8'h01;
end

//------------------------------------------------------------------------------
// PS/2 klavesnice
//------------------------------------------------------------------------------

wire [7:0] kb_scancode;
wire       kb_released;
wire       kb_extended;
wire       kb_interrupt;
reg        kb_stb = 1'b0;

wire kb_rcv_en;
wire kb_init_done;

ps2_port kbd_port (
    .clk         (clk_sys),
    .enable_rcv  (kb_rcv_en),
    .kb_or_mouse (1'b0),
    .ps2clk_ext  (PS2_CLK1),
    .ps2data_ext (PS2_DAT1),
    .kb_interrupt(kb_interrupt),
    .scancode    (kb_scancode),
    .released    (kb_released),
    .extended    (kb_extended)
);

// reset klavesnice (FF -> AA) po startu: po primem startu z BIOSu ZX-Uno muze klavesnice mlcet
kb_init kbd_init (
    .clk     (clk_sys),
    .reset   (~pll_locked),
    .ps2clk  (PS2_CLK1),
    .ps2data (PS2_DAT1),
    .rx_stb  (kb_interrupt),
    .rx_code (kb_scancode),
    .rx_ext  (kb_extended),
    .rcv_en  (kb_rcv_en),
    .done    (kb_init_done)
);

// kb_interrupt je puls sirky 1 clk_sys z ps2_port
always @(posedge clk_sys)
    if (kb_interrupt)
        kb_stb <= ~kb_stb;

//------------------------------------------------------------------------------
// Hotkeys, nastaveni (out_cfg) a ovladani OSD
//------------------------------------------------------------------------------

// kompilovane vychozi hodnoty (pri startu je prepise INI z SD karty, pokud existuje)
localparam       DEF_VERSION = 1'b0;    // 0 = PMD 85-2A, 1 = PMD 85-3; Mato: 0 = 48 kB, 1 = 64 kB
localparam [1:0] DEF_DISPLAY = 2'd0;    // 0 = 15 kHz, 1 = VGA 50 Hz, 2 = 800x600
localparam [1:0] DEF_LINES   = 2'd0;    // 0 = bez radkovani, 1 = tlumene, 2 = cerne
localparam [2:0] DEF_COLOUR  = 3'd0;    // 0 = bila (TV), 1 = zelena, 2 = jantarova, 3 = RGB, 4 = Color ACE (jen PMD)
localparam [3:0] DEF_VOLUME  = 4'd5;    // 0 = vypnuto, 1..8 po 6 dB (5 = -18 dB)
localparam [1:0] DEF_JOY     = 2'd1;    // 0 = nepripojen, 1 = K3, 2 = K4

reg       cfg_version = DEF_VERSION;
wire [1:0] cfg_display;          // 00 = 15 kHz, 01 = VGA 50 Hz, 10 = 800x600
wire [1:0] cfg_lines;
wire [2:0] cfg_color;            // 0 = bila (TV), 1 = zelena (Green), 2 = jantarova, 3 = RGB, 4 = Color ACE (jen PMD, ne Mato)
wire [3:0] cfg_volume;
wire [1:0] cfg_joy;              // 00 = nepripojen, 01 = K3, 10 = K4
wire       cfg_mif;              // 1 = MIF 85 pripojen (jen PMD; beeper je zapnuty vzdy)
wire       cfg_musica;           // 1 = Musica pripojena (jen PMD)
wire [1:0] cfg_scandoubler;      // 00 = bypass 15 kHz, 01 = scandoubler, 10 = tlumene radky, 11 = cerne radky
wire       cfg_hires;            // 1 = 800x600
wire [1:0] cfg_hires_lines;      // 800x600: 00 = plne, 01 = tlumene, 10 = cerne radky

reg old_kb_stb = 1'b0;
reg ctrl_dn = 1'b0, alt_dn = 1'b0;
reg winl_dn = 1'b0, winr_dn = 1'b0;
reg f11_hk  = 1'b0, f12_hk  = 1'b0;     // F-klavesa byla pouzita ve zkratce s Win a jeste neni pustena
reg [2:0] num_hk = 3'b000;              // totez pro numericke * - + s Ctrl
reg zx_reboot = 1'b0;                // jednotaktovy puls: Ctrl+Alt+Backspace
wire kb_evt  = (old_kb_stb != kb_stb);                  // kazda udalost klavesnice vcetne extended
wire kb_make = kb_evt && ~kb_released;

wire win_dn = winl_dn | winr_dn;
wire is_f11 = ~kb_extended && (kb_scancode == 8'h78);
wire is_f12 = ~kb_extended && (kb_scancode == 8'h07);
wire is_scrolllock = ~kb_extended && (kb_scancode == 8'h7E);

wire hk_display = kb_make && is_scrolllock && ~ctrl_dn;    // s opakovanim klavesy krokuje dal
wire hk_lines   = kb_make && is_scrolllock &&  ctrl_dn;
wire hk_colour = kb_make && is_f11 && win_dn;               // s opakovanim klavesy krokuje dal
wire hk_menu   = kb_make && is_f12 && win_dn && ~f12_hk;    // bez opakovani, jinak by menu blikalo

// Ctrl+Num+ / Num- / Num*: hlasitost. Do jadra nejde make, a to ani opakovany po pusteni Ctrl driv nez klavesy;
// break projde vzdy. Opakovani klavesy s drzenym Ctrl krokuje dal.
wire [2:0] num_key = { 3{~kb_extended} } & { kb_scancode == 8'h79, kb_scancode == 8'h7B, kb_scancode == 8'h7C };  // + - *
wire ctrl_num      = ~kb_released && (num_key != 3'b000) && (ctrl_dn || (num_key & num_hk) != 3'b000);

wire hk_vol_up   = kb_make && num_key[2] && ctrl_dn;
wire hk_vol_down = kb_make && num_key[1] && ctrl_dn;

// Ctrl+Alt+Backspace: z jadra se bere jen make kod (break projde, takze klavesa, ktera byla stisknuta pred
// Ctrl+Alt, nezustane viset v matici).
wire zx_hotkey = ~kb_extended && (kb_scancode == 8'h66) && ~kb_released && ctrl_dn && alt_dn;

// F11/F12 ve zkratce s Win: do jadra nejde make, a to ani opakovany po pusteni Win driv nez F-klavesy.
// Break projde vzdy (v matici nic neuvolni navic, jen smi uvolnit klavesu stisknutou pred Win).
wire win_fkey = ~kb_released && ((is_f11 && (win_dn || f11_hk)) || (is_f12 && (win_dn || f12_hk)));

wire osd_visible;
// Pri otevrenem OSD jdou do jadra jen uvolneni klaves. CapsLock (58h) se v keyboard.v prepina prave pri
// uvolneni, proto se v menu nepousti ani to.
wire osd_block = osd_visible && (~kb_released || (~kb_extended && kb_scancode == 8'h58));

always @(posedge clk_sys) begin
    zx_reboot  <= 1'b0;
    old_kb_stb <= kb_stb;

    if (kb_evt) begin
        if (kb_scancode == 8'h14) ctrl_dn <= ~kb_released;   // Ctrl (levy, nebo pravy s E0)
        if (kb_scancode == 8'h11) alt_dn  <= ~kb_released;   // Alt  (levy, nebo AltGr s E0)
        if (kb_extended && kb_scancode == 8'h1F) winl_dn <= ~kb_released;
        if (kb_extended && kb_scancode == 8'h27) winr_dn <= ~kb_released;
        if (is_f11) f11_hk <= ~kb_released && (win_dn || f11_hk);
        if (is_f12) f12_hk <= ~kb_released && (win_dn || f12_hk);
        num_hk <= kb_released ? (num_hk & ~num_key) : (num_hk | (num_key & {3{ctrl_dn}}));
        if (zx_hotkey) zx_reboot <= 1'b1;
    end
end

// OSD
wire       sd_hold, sd_done;       // pocitac drzet v resetu / modul vymenen (sd_io)
wire       osd_browse, osd_browse_open, osd_browse_p32, osd_browse_mon;
wire [2:0] osd_browse_key;
wire       osd_txt_we;
wire [8:0] osd_txt_addr;
wire [6:0] osd_txt_data;
wire osd_display_next, osd_display_prev, osd_lines_next, osd_lines_prev, osd_colour_next, osd_colour_prev;
wire osd_volume_up, osd_volume_down, osd_volume_round, osd_save, osd_restore;
wire osd_joy_next, osd_joy_prev, osd_mif_toggle, osd_musica_toggle;
wire osd_new_version, osd_apply, osd_apply_needs_reset, osd_work_version;
wire        cfg_ld;                 // firmware ZPU (sd_io, registr EC) nastavuje vse najednou
wire [15:0] cfg_wd;
wire osd_active, osd_pixel;
wire osd_hsync, osd_vsync;       // synchronizace zvoleneho vystupu (viz video nize)

out_cfg #(.MATO(MATO), .DEF_DISPLAY(DEF_DISPLAY), .DEF_LINES(DEF_LINES), .DEF_COLOUR(DEF_COLOUR), .DEF_VOLUME(DEF_VOLUME), .DEF_JOY(MATO ? 2'd0 : DEF_JOY)) out_cfg_inst (
    .clk            (clk_sys),
    .display_next   (hk_display | osd_display_next),
    .display_prev   (osd_display_prev),
    .lines_next     (hk_lines | osd_lines_next),
    .lines_prev     (osd_lines_prev),
    .colour_next    (hk_colour | osd_colour_next),
    .colour_prev    (osd_colour_prev),
    .volume_up      (hk_vol_up | osd_volume_up),
    .volume_down    (hk_vol_down | osd_volume_down),
    .volume_round   (osd_volume_round),
    .joy_next       (osd_joy_next),
    .joy_prev       (osd_joy_prev),
    .mif_toggle     (osd_mif_toggle),
    .musica_toggle  (osd_musica_toggle),
    .save           (osd_save),
    .restore        (osd_restore),
    .ld             (cfg_ld),
    .ld_val         (cfg_wd[14:0]),
    .display        (cfg_display),
    .lines          (cfg_lines),
    .colour         (cfg_color),
    .volume         (cfg_volume),
    .joy            (cfg_joy),
    .mif            (cfg_mif),
    .musica         (cfg_musica),
    .scandoubler    (cfg_scandoubler),
    .hires          (cfg_hires),
    .hires_lines    (cfg_hires_lines)
);

wire [10:0] hi_hc;               // pozice a prekryv OSD vystupu 800x600
wire  [9:0] hi_vc;
wire        hi_osd_in, hi_osd_px;

osd #(.MATO(MATO)) osd_inst (
    .clk_vga            (clk_out),
    .clk_sys            (clk_sys),
    .key_evt            (kb_evt),
    .key_released       (kb_released),
    .key_extended       (kb_extended),
    .key_code           (kb_scancode),
    .menu_key           (hk_menu),
    .cfg_version        (cfg_version),
    .cfg_display        (cfg_display),
    .cfg_lines          (cfg_lines),
    .cfg_colour         (cfg_color),
    .cfg_volume         (cfg_volume),
    .cfg_joy            (cfg_joy),
    .cfg_mif            (cfg_mif),
    .cfg_musica         (cfg_musica),
    .cmd_mif_toggle     (osd_mif_toggle),
    .cmd_musica_toggle  (osd_musica_toggle),
    .cmd_joy_next       (osd_joy_next),
    .cmd_joy_prev       (osd_joy_prev),
    .cmd_display_next   (osd_display_next),
    .cmd_display_prev   (osd_display_prev),
    .cmd_lines_next     (osd_lines_next),
    .cmd_lines_prev     (osd_lines_prev),
    .cmd_colour_next    (osd_colour_next),
    .cmd_colour_prev    (osd_colour_prev),
    .cmd_volume_up      (osd_volume_up),
    .cmd_volume_down    (osd_volume_down),
    .cmd_volume_round   (osd_volume_round),
    .cmd_save           (osd_save),
    .cmd_restore        (osd_restore),
    .new_version        (osd_new_version),
    .apply_pulse        (osd_apply),
    .apply_needs_reset  (osd_apply_needs_reset),
    .osd_visible        (osd_visible),
    .work_version       (osd_work_version),
    .browse             (osd_browse),
    .browse_open        (osd_browse_open),
    .browse_p32         (osd_browse_p32),
    .browse_mon         (osd_browse_mon),
    .browse_key         (osd_browse_key),
    .loading            (sd_hold),
    .load_done          (sd_done),
    .txt_we             (osd_txt_we),
    .txt_addr           (osd_txt_addr),
    .txt_data           (osd_txt_data),
    .bypass             (cfg_scandoubler == 2'b00),
    .hsync              (osd_hsync),
    .vsync              (osd_vsync),
    .osd_active         (osd_active),
    .osd_pixel          (osd_pixel),
    .clk40              (clk_40),
    .hi_hc              (hi_hc),
    .hi_vc              (hi_vc),
    .hi_in              (hi_osd_in),
    .hi_px              (hi_osd_px)
);

// Potvrzeni z OSD a Ctrl+Alt+Del -> reset stroje (cfg_reset). Model se meni jen spolu s resetem.
always @(posedge clk_sys) begin
    cfg_reset <= 1'b0;
    if (kb_make && kb_scancode == 8'h71 && ctrl_dn && alt_dn) cfg_reset <= 1'b1;   // Del (E0 71, i numpad 71)
    if (cfg_ld) cfg_version <= cfg_wd[15];         // start: model z INI (pocitac je v resetu)
    if (osd_apply) begin
        cfg_version <= osd_new_version;
        if (osd_apply_needs_reset) cfg_reset <= 1'b1;
    end
end

// Co se dostane do jadra
reg kb_stb_masked = 1'b0;
always @(posedge clk_sys)
    if (kb_evt)
        if (!is_scrolllock && !zx_hotkey && !win_fkey && !ctrl_num && !osd_block)
            kb_stb_masked <= ~kb_stb_masked;

wire [10:0] ps2_key_core = { kb_stb_masked, ~kb_released, kb_extended, kb_scancode };

// Reboot do jadra ZX-Uno ze SPI flash 000000h (ICAP_SPARTAN6); clk_sys 18.4 MHz < 20 MHz
multiboot zxuno_reboot (
    .clk_icap (clk_sys),
    .reboot   (zx_reboot)
);

// vystupni hodiny: 100 MHz, dokud neni DCM zamknuty nebo je zvolen bypass
reg [1:0] dcm2x_ok = 2'b00;
always @(posedge clk_sys) begin
    dcm2x_ok   <= {dcm2x_ok[0], dcm2x_locked};
    out_sel_2x <= (cfg_scandoubler != 2'b00) && dcm2x_ok[1];
end

//------------------------------------------------------------------------------
// SD karta: maly pocitac ZPU (firmware zpu-fw/main.c) cte kartu, kresli vyber souboru do OSD a nahrava
// ROM modul do SRAM. Reset jen po zapnuti, Ctrl+Alt+Del ho nechava bezet a modul zasunuty.
//------------------------------------------------------------------------------

reg [7:0] sd_rst_cnt = 8'hFF;
reg       sd_reset = 1'b1;
always @(posedge clk_sys) begin
    if (~pll_locked)              sd_rst_cnt <= 8'hFF;
    else if (sd_rst_cnt != 8'h00) sd_rst_cnt <= sd_rst_cnt - 8'h01;
    sd_reset <= (sd_rst_cnt != 8'h00);
end

wire  [7:0] io_addr;
wire        io_wr, io_rd, io_ack;
wire [31:0] io_wdata, io_rdata;

wire        sdw_req, sdw_ack;
wire [18:0] sdw_addr;
wire  [7:0] sdw_data;
wire        rom_we;                            // zapis monitoru / ROM ze ZPU
wire  [1:0] rom_sel;
wire        p32_send, p32_take, p32_evt_clr;       // PMD 32-SD: sd_io <-> pmd32_port v jadre
wire  [7:0] p32_wdata, p32_out;
wire  [3:0] p32_status;
wire [20:0] rp_len;
wire        rp_mega, rp_err, rp_miss, rp_stall, rp_fill;
wire [10:0] rp_want, rp_fill_sec;
wire  [7:0] rp_page;
wire [15:0] rp_addr;
wire  [7:0] rp_data;
wire        rp_req;
wire [18:0] rp_rd_addr;

zpu_host zpu_host_inst (
    .clk      (clk_sys),
    .reset    (sd_reset),
    .io_addr  (io_addr),
    .io_wr    (io_wr),
    .io_rd    (io_rd),
    .io_wdata (io_wdata),
    .io_rdata (io_rdata),
    .io_ack   (io_ack)
);

sd_io #(.MATO(MATO)) sd_io_inst (
    .clk          (clk_sys),
    .reset        (sd_reset),
    .io_addr      (io_addr),
    .io_wr        (io_wr),
    .io_rd        (io_rd),
    .io_wdata     (io_wdata),
    .io_rdata     (io_rdata),
    .io_ack       (io_ack),
    .sd_miso      (SD_MISO),
    .sd_sck       (SD_SCK),
    .sd_mosi      (SD_MOSI),
    .sd_ncs       (SD_nCS),
    .wr_req       (sdw_req),
    .wr_addr      (sdw_addr),
    .wr_data      (sdw_data),
    .wr_ack       (sdw_ack),
    .browse       (osd_browse),
    .browse_open  (osd_browse_open),
    .browse_p32   (osd_browse_p32),
    .browse_mon   (osd_browse_mon),
    .model3       (cfg_version),
    .cfg_in       ({osd_work_version, cfg_musica, cfg_mif, cfg_joy, cfg_volume, cfg_color, cfg_lines, cfg_display}),
    .cfg_ld       (cfg_ld),
    .cfg_wd       (cfg_wd),
    .rom_we       (rom_we),
    .rom_sel      (rom_sel),
    .browse_key   (osd_browse_key),
    .txt_we       (osd_txt_we),
    .txt_addr     (osd_txt_addr),
    .txt_data     (osd_txt_data),
    .machine_hold (sd_hold),
    .done         (sd_done),
    .rp_len       (rp_len),
    .rp_mega      (rp_mega),
    .rp_err       (rp_err),
    .mega_miss    (rp_miss),
    .mega_want    (rp_want),
    .mega_fill    (rp_fill),
    .mega_fill_sec(rp_fill_sec),
    .p32_send     (p32_send),
    .p32_wdata    (p32_wdata),
    .p32_take     (p32_take),
    .p32_evt_clr  (p32_evt_clr),
    .p32_out      (p32_out),
    .p32_status   (p32_status)
);

//------------------------------------------------------------------------------
// Jadro PMD 85 + arbitr SRAM
//------------------------------------------------------------------------------

wire [15:0] ram_addr;
wire  [7:0] ram_wdata;
wire        ram_we;
wire        ram_slot;
wire  [7:0] ram_rdata;

wire        pmd_pixel, pmd_SR_n, pmd_SD_n, pmd_ZAT_n, pmd_blink;
wire  [1:0] pmd_pixelFunction, pmd_pixelFunction2;
wire  [1:0] ram_rdata2;
wire        pmd_beeper;
wire  [7:0] pmd_mif_l, pmd_mif_r;       // MIF 85 (SAA1099)
wire  [2:0] pmd_musica;                 // Musica (i8253)
wire        pmd_allram;
wire        pmd_postReset;
wire        ram_video;
wire        vid_load, vid_visible, vid_blank;
wire [13:0] vid_addr;

PMD85_core #(.MATO(MATO)) pmd (
    .clk_sys         (clk_sys),
    .reset_main      (reset_main | sd_hold),     // pri vymene modulu je pocitac v resetu
    .ps2_key         (ps2_key_core),
    .PMD_version     (cfg_version),
    .cpu_hold        (osd_visible),
    .cpu_wait        (rp_stall),
    .mif_en          (MATO ? 1'b0 : cfg_mif),
    .musica_en       (MATO ? 1'b0 : cfg_musica),

    .tape_in         (EAR),
    .mato_tape_inv   (MATO ? cfg_joy[0]  : 1'b0),   // Mato: radek menu "Tape in" (misto joysticku)
    .mato_ram64      (MATO ? cfg_version : 1'b0),   // Mato: radek menu "Memory" (misto modelu)
    .joystick        ({JOY1_FIRE, JOY1_LEFT, JOY1_RIGHT, JOY1_UP, JOY1_DOWN}),
    .joy_port        (cfg_joy),

    .ram_addr        (ram_addr),
    .ram_wdata       (ram_wdata),
    .ram_we          (ram_we),
    .ram_slot        (ram_slot),
    .ram_rdata       (ram_rdata),
    .ram_rdata2      (ram_rdata2),

    .pixel           (pmd_pixel),
    .SR_n            (pmd_SR_n),
    .SD_n            (pmd_SD_n),
    .ZAT_n           (pmd_ZAT_n),
    .pixelFunction_o (pmd_pixelFunction),
    .pixelFunction2_o(pmd_pixelFunction2),
    .blink_o         (pmd_blink),

    .ram_video       (ram_video),
    .vid_load        (vid_load),
    .vid_visible     (vid_visible),
    .vid_addr        (vid_addr),
    .vid_blank       (vid_blank),

    .beeper          (pmd_beeper),
    .mif_left        (pmd_mif_l),
    .mif_right       (pmd_mif_r),
    .musica_out      (pmd_musica),
    .allram_o        (pmd_allram),
    .postReset_o     (pmd_postReset),

    .rp_present      (rp_len != 21'd0),
    .rom_we          (rom_we),
    .rom_sel         (rom_sel),
    .rom_addr        (sdw_addr[13:0]),
    .rom_wdata       (sdw_data),
    .rp_addr         (rp_addr),
    .rp_page         (rp_page),
    .rp_data         (rp_data),

    .p32_send        (p32_send),
    .p32_wdata       (p32_wdata),
    .p32_take        (p32_take),
    .p32_evt_clr     (p32_evt_clr),
    .p32_out         (p32_out),
    .p32_status      (p32_status)
);

wire [18:0] sram_addr_arb;
assign SRAM_ADDR = {2'b00, sram_addr_arb};

// framebuffery: zapis zachytavani a cteni pro 800x600 (jen ve volnych taktech obrazovych oken)
wire        fbw_req, fbw_ack, fbr_req, fbr_ack, fbr_valid;
wire [18:0] fbw_addr, fbr_addr;
wire  [7:0] fbw_data, fbr_data;
wire  [1:0] fb_done_buf, fb_rd_buf;

// Pozadi arbitru: zapis ma prednost zachytavani obrazu, nahravani modulu pocka; cteni ma prednost
// ROM modul (jeden bajt po zmene adresy). rp_owner = komu patri bajt, ktery prave prisel.
wire        bg_wr_ack, bg_rd_ack, bg_rvalid;
assign      fbw_ack = bg_wr_ack &  fbw_req;
assign      sdw_ack = bg_wr_ack & ~fbw_req;
wire        rp_ack  = bg_rd_ack &  rp_req;
assign      fbr_ack = bg_rd_ack & ~rp_req;
reg   [2:0] rp_owner = 3'b000;
always @(posedge clk_sys) rp_owner <= {rp_owner[1:0], rp_ack};
wire        rp_valid = bg_rvalid &  rp_owner[2];
assign      fbr_valid = bg_rvalid & ~rp_owner[2];

rompack rompack_inst (
    .clk      (clk_sys),
    .flush    (sd_hold),
    .addr     (rp_addr),
    .page     (rp_page),
    .len      (rp_len),
    .mega     (rp_mega),
    .err      (rp_err),
    .data     (rp_data),
    .miss     (rp_miss),
    .want     (rp_want),
    .fill_we  (rp_fill),
    .fill_sec (rp_fill_sec),
    .stall    (rp_stall),
    .rd_req   (rp_req),
    .rd_addr  (rp_rd_addr),
    .rd_ack   (rp_ack),
    .rd_valid (rp_valid),
    .rd_data  (fbr_data)
);

sram_arbiter_pmd #(.ACE(MATO ? 0 : 1)) sram_arbiter (
    .clk        (clk_sys),
    .slot       (ram_slot),
    .addr       (ram_addr),
    .wdata      (ram_wdata),
    .we         (ram_we),
    .rdata      (ram_rdata),
    .rdata2     (ram_rdata2),
    .video      (ram_video),
    .bg_wr_req  (fbw_req | sdw_req),
    .bg_wr_addr (fbw_req ? fbw_addr : sdw_addr),
    .bg_wr_data (fbw_req ? fbw_data : sdw_data),
    .bg_wr_ack  (bg_wr_ack),
    .bg_rd_req  (rp_req | fbr_req),
    .bg_rd_addr (rp_req ? rp_rd_addr : fbr_addr),
    .bg_rd_ack  (bg_rd_ack),
    .bg_rvalid  (bg_rvalid),
    .bg_rdata   (fbr_data),
    .sram_addr  (sram_addr_arb),
    .sram_data  (SRAM_DATA),
    .sram_we_n  (SRAM_WE_n)
);

// Zachytavani i cteni pro 800x600 bezi ve vsech rezimech; cfg_hires jen vybira, co jde na piny.
fb_capture fb_capture (
    .clk      (clk_sys),
    .load     (vid_load),
    .visible  (vid_visible),
    .addr     (vid_addr),
    .data     (MATO ? {2'b00, ram_rdata[5:0]} : ram_rdata),   // Mato: atributy bez ucinku
    .vblank   (vid_blank),
    .wr_req   (fbw_req),
    .wr_addr  (fbw_addr),
    .wr_data  (fbw_data),
    .wr_ack   (fbw_ack),
    .rd_buf   (fb_rd_buf),
    .done_buf (fb_done_buf),
    .overflow ()
);

wire [2:0] hi_r, hi_g, hi_b;
wire       hi_hs, hi_vs;

fb_vga800 #(.ACE(MATO ? 0 : 1)) fb_vga800 (
    .clk       (clk_sys),
    .clk40     (clk_40),
    .locked    (pll40_locked),
    .colour    (cfg_color),
    .scanlines (cfg_hires_lines),
    .blink     (pmd_blink),
    .model3    (cfg_version),
    .done_buf  (fb_done_buf),
    .rd_buf    (fb_rd_buf),
    .rd_req    (fbr_req),
    .rd_addr   (fbr_addr),
    .rd_ack    (fbr_ack),
    .rd_valid  (fbr_valid),
    .rd_data   (fbr_data),
    .underrun  (),
    .pos_h     (hi_hc),
    .pos_v     (hi_vc),
    .osd_in    (hi_osd_in),
    .osd_px    (hi_osd_px),
    .vga_r     (hi_r),
    .vga_g     (hi_g),
    .vga_b     (hi_b),
    .vga_hs    (hi_hs),
    .vga_vs    (hi_vs)
);

// LED: sviti v rezimu AllRAM (ROM odpojena). Do prvniho OUT po resetu je zhasnuta.
assign LED = pll_locked & ~pmd_postReset & pmd_allram;

//------------------------------------------------------------------------------
// Video: vzorek {F2, F1, on} z jadra -> (scandoubler) -> barevny rezim -> 3+3+3 bity DAC
//   Vzorek je 3bitovy a barvy se pocitaji az na vystupu (clk_out), takze scandoubler i bypass jsou na barvach nezavisle.
//   on = pixel; v rezimech Green, Amber a White u 2A navic zhasina blikanim (F2 = 1: pixel & blink), jako v originalu.
//   White u 2A (televizor): F1 = snizeny jas, F2 jen blika; colmap proto dostane {F1, 0}, tj. jas 7 / 5.
//   White u 85-3 zustava na ctyrech stupnich jasu podle {F2, F1} bez blikani.
//------------------------------------------------------------------------------

wire       tv_2a     = (cfg_color == 3'd0) && !cfg_version;
wire       px_on     = pmd_pixel & ((cfg_color == 3'd1 || cfg_color == 3'd2 || tv_2a)   /* F2 = blikani */ ? (pmd_pixelFunction[1] ? pmd_blink : 1'b1) : 1'b1);
// Color ACE (jen PMD): vzorek nese rovnou {R, G, B}; atributy radku a jeho souseda (radek ^ 1) se michaji aditivne,
// viz ace_rgb v rtl/colmap.v
wire [2:0] ace_smp;
pmd_ace ace_vid (.on(pmd_pixel), .d(pmd_pixelFunction), .c(pmd_pixelFunction2), .rgb(ace_smp));
wire [2:0] sample_in = (!MATO && cfg_color == 3'd4) ? ace_smp : { tv_2a ? pmd_pixelFunction[0] : pmd_pixelFunction[1], pmd_pixelFunction[0] & ~tv_2a, px_on };

wire [2:0] sd_sample;
wire       sd_subline, sd_hsync, sd_vsync, sd_blank;

scandoubler #(.W(3)) scandoubler (
    .clk_wr         (clk_sysDouble),
    .clk_rd         (clk_out),
    .pixel_in       (sample_in),
    .h_offset       (2'd0),
    .hsync_in       (pmd_SR_n),
    .vsync_in       (pmd_SD_n),
    .pixel_out      (sd_sample),
    .out_subline    (sd_subline),
    .hsync_out      (sd_hsync),
    .vsync_out      (sd_vsync),
    .blank_out      (sd_blank)
);

// bypass 15 kHz: signaly z clk_sys prevzate na clk_out (100 MHz)
reg [2:0] raw_s1 = 3'b000, raw_s2 = 3'b000;
reg       hs_s1 = 1'b1, hs_s2 = 1'b1, vs_s1 = 1'b1, vs_s2 = 1'b1;
always @(posedge clk_out) begin
    raw_s1 <= sample_in;  raw_s2 <= raw_s1;
    hs_s1  <= pmd_SR_n;   hs_s2  <= hs_s1;
    vs_s1  <= pmd_SD_n;   vs_s2  <= vs_s1;
end

wire bypass_csync;
csync_bypass csync_inst (
    .clk   (clk_out),     // 100 MHz v bypassu, jedinem rezimu, ktery csync pouziva
    .hsync (hs_s2),
    .vsync (vs_s2),
    .csync (bypass_csync)
);

// barevne rezimy: rtl/colmap.v
wire       bypass   = (cfg_scandoubler == 2'b00);
wire [2:0] smp      = bypass ? raw_s2 : sd_sample;
wire [8:0] col;
pmd_colmap colmap_vga (.s(smp), .mode(cfg_color), .rgb(col));

// druhy pruchod scandobleru: 10 = tlumeny (pul jasu, zaokrouhleno nahoru), 11 = cerny, 01 = beze zmeny
wire       sl_dim   = ~bypass & cfg_scandoubler[1] & sd_subline & ~cfg_scandoubler[0];
wire       sl_blk   = ~bypass & cfg_scandoubler[1] & sd_subline &  cfg_scandoubler[0];
function [2:0] lvl;
    input [2:0] c; input dim; input blk;
    lvl = blk ? 3'd0 : dim ? (c - {1'b0, c[2:1]}) : c;
endfunction

// OSD: synchronizace vystupu, ze ktereho se pocita pozice okna
assign osd_hsync = bypass ? hs_s2 : sd_hsync;
assign osd_vsync = bypass ? vs_s2 : sd_vsync;

// prusvitne pozadi OSD (kryti asi 85 %: jasna slozka obrazu prida 1 ze 7): 3bitova slozka obrazu -> prispevek 0..1
function [2:0] glass(input [2:0] c);
    glass = {2'b00, c[2]};
endfunction

reg [8:0] vga_rgb_r = 9'd0;
reg       vga_hs_r  = 1'b1;
reg       vga_vs_r  = 1'b1;
always @(posedge clk_out) begin
    // OSD: bile pismo na prusvitnem tmave modrem pozadi (obraz pod nim bez radkovani)
    vga_rgb_r <= osd_active ? (osd_pixel ? 9'b111_111_111 : {glass(col[8:6]), glass(col[5:3]), 3'd2 + glass(col[2:0])})
               : { lvl(col[8:6], sl_dim, sl_blk), lvl(col[5:3], sl_dim, sl_blk), lvl(col[2:0], sl_dim, sl_blk) };
    vga_hs_r  <= bypass ? bypass_csync : sd_hsync;     // 15 kHz: kompozitni sync na pinu HSYNC (SCART)
    vga_vs_r  <= bypass ? vs_s2        : sd_vsync;
end

// 800x600 ma vlastni registry v domene clk_40; prepinaji se piny, ne hodiny. OSD pro nej vklada
// fb_vga800 (kresli ho osd.v).
assign VGA_HSYNC = cfg_hires ? hi_hs : vga_hs_r;
assign VGA_VSYNC = cfg_hires ? hi_vs : vga_vs_r;
assign VGA_RED   = cfg_hires ? hi_r  : vga_rgb_r[8:6];
assign VGA_GREEN = cfg_hires ? hi_g  : vga_rgb_r[5:3];
assign VGA_BLUE  = cfg_hires ? hi_b  : vga_rgb_r[2:0];

//------------------------------------------------------------------------------
// Zvuk: beeper -> delta-sigma na clk_scand (50 MHz), hlasitost z OSD (0..8 po 6 dB)
//------------------------------------------------------------------------------

wire audio_l, audio_r;

audio_dac audio_dac (
    .clk     (clk_scand),
    .beeper  (pmd_beeper),
    .volume  (cfg_volume),
    .mix     (MATO ? 1'b0 : cfg_mif),
    .mus_en  (MATO ? 1'b0 : cfg_musica),
    .mus     (pmd_musica),
    .mif_l   (pmd_mif_l),
    .mif_r   (pmd_mif_r),
    .dac_l   (audio_l),
    .dac_r   (audio_r)
);

assign AUDIO_LEFT  = audio_l;
assign AUDIO_RIGHT = audio_r;

endmodule
