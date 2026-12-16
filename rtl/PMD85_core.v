`default_nettype none
//------------------------------------------------------------------------------
// PMD85_core.v - jadro PMD 85 pro ZX-Uno
//
// Odvozeno z PetrM1/PMD85: rtl/PMD85_core.v (GPL v2+). Rozdily proti originalu:
// (predloha: github.com/PetrM1/PMD85, commit 2aa9696; soubor predlohy sam autorskou ani licencni hlavicku nema)
//
//  * Vsechno bezi na jedny hodiny clk_sys (18.4 MHz) s clock-enable. Zadne odvozene hodiny:
//      posedge ststb_n          -> cpu_status_reading   (puls ststb_rise)
//      negedge ststb_n          -> status v i8228       (viz i8228.v)
//      posedge phi2             -> reset v i8224        (viz i8224.v)
//      negedge CAS              -> VIDEO                (puls cas_fall)
//      negedge STB              -> r, rNext             (puls stb_fall)
//      posedge rowActiveReset/Set -> rowActive          (pulsy ra_rst / ra_set)
//      posedge r[9]             -> blinkCounter         (puls r9_rise)
//      posedge clk_video        -> pixelBuffer          (puls cv_rise)
//      posedge clk_shift[3]     -> ECAS                 (zruseno: ECAS/CAS7_n se v originalu nikde nepouziva)
//    Kazda hrana je zjistena na hrane clk_sys z "vyhledu" (hodnota signalu po teto hrane) a
//    pouzita ve stejne hrane, takze poradi udalosti odpovida originalu.
//  * RAM neni dpram v jadre, ale externi SRAM: jadro nabizi jednu pristupovou "periodu" na
//    9 osc (jedno okno VIDEO), adresu ram_addr, zapis ram_we/ram_wdata a cteni ram_rdata.
//    Obsluhuje ji sram_arbiter_pmd.v. ram_slot = prvni takt okna (po prepnuti VIDEO).
//  * ROM monitory (v2A 4 kB, v3 8 kB) jsou dpram na clk_sys (cteni s latenci 1 takt).
//  * Interface board: i8251 (1C-1F, kazeta pres DSR), GPIO i8255 K3/K4 (4C-4F) s joystickem
//    a i8253 (5C-5F), vse na clk_sys.
//  * ROM Pack: i8255 na portech F8-FB (dekodovani A7, A3, A2 jako GPMD85emu), obsah v SRAM (rompack.v).
//    Ma ho i Mato: modul z PMD 85 se zapojoval na vyvedenou sbernici a ROM Mata ma pro nej obsluhu.
//  * MIF 85 (EC-EF) a Musica (FC-FF, i8253) jsou jen u PMD a jen kdyz jsou zapnute v menu (mif_en, musica_en);
//    jinak jejich porty vraci 8'hFF. Chybi: mys.
//  * Video: casovani (r, STB, rowActive, pixelBuffer) je zachovano; barvy zatim ne
//    (vystupy pixel, pixelFunction, blink, SR_n, SD_n, ZAT_n pro video).
//
// Vyber modelu (PLAN 6a): vse, co je specificke pro model PMD 85-2A / 85-3 (mapa pameti, ROM,
// adresa systemoveho i8255), je v sekci "MODEL" nize; CPU, video generator a pristup k RAM
// jsou na modelu nezavisle.
//
// MATO = 1: Mato (slovensky klon PMD 85), vybira se pri prekladu (dva bitstreamy, PLAN 6a).
// Podle schematu zapojeni Mata: ROM 16 kB na 8000-BFFF (po resetu i na 0000h a RAM cela odpojena,
// do prvniho OUT), RAM 48 kB, z periferii jen systemovy i8255 (CS = A3), reproduktor na PC1,
// magnetofon na PC7 (vystup PC0 nema na desce pin), atributy (bity 6-7 videobajtu) nemaji na obraz vliv.
// mato_ram64 = uprava na 64 kB: PC3 = 1 pripoji RAM misto ROM (AllRAM). Vstup PMD_version a joystick se ignoruji.
//------------------------------------------------------------------------------

// V bitstreamu je misto cizich ROM jen nahradni ROM (rom/make_stub.py), skutecne ROM nahraje firmware z SD karty.

module PMD85_core
#(
   parameter          MATO = 0
)
(
   input  wire        clk_sys,       // PMD85 system clock (for 8224), 18.432 MHz (v ZX-Uno 18.421 MHz)
   input  wire        reset_main,
   input  wire [10:0] ps2_key,

   input  wire        PMD_version,   // 0 = PMD85 2A, 1 = PMD85 v3
   input  wire        cpu_hold,      // 1 = pozastavit 8080 (otevrene OSD): CPU ceka v Tw, beeper ztichne
   input  wire        cpu_wait,      // 1 = CPU ceka v Tw (Mega ROM nacita sektor z karty), beeper hraje dal
   input  wire        mif_en,        // 1 = MIF 85 pripojen (porty EC-EF, prerusovani z citace 0 i8253); u Mata se nepouziva
   input  wire        musica_en,     // 1 = Musica pripojena (i8253 na portech FC-FF); u Mata se nepouziva

   // periferie interface boardu (asynchronni vstupy z pinu, synchronizuji se zde)
   input  wire        tape_in,       // signal z magnetofonu (EAR) -> DSR i8251, u Mata PC7
   input  wire        mato_tape_inv, // jen Mato: 1 = obratit vstup z magnetofonu (propojka PR3)
   input  wire        mato_ram64,    // jen Mato: 1 = 64 kB s AllRAM na PC3, 0 = 48 kB
   input  wire  [4:0] joystick,      // FIRE LEFT RIGHT UP DOWN, aktivni v 0
   input  wire  [1:0] joy_port,      // 00 = nepripojen, 01 = K3 (GPIO0, port A), 10 = K4 (GPIO1, port B)

   // RAM v externi SRAM (viz sram_arbiter_pmd.v)
   output wire [15:0] ram_addr,      // adresa: CPU (VIDEO = 0) nebo video {2'b11, r[13:0]} (VIDEO = 1)
   output wire  [7:0] ram_wdata,
   output wire        ram_we,        // zapis (uroven; arbitr ji vzorkuje v okne VIDEO = 0)
   output wire        ram_slot,      // 1 takt: prvni takt noveho okna (VIDEO se prave prepnulo)
   input  wire  [7:0] ram_rdata,     // prectena data (platna od 4. taktu okna do konce okna)
   input  wire  [1:0] ram_rdata2,    // Color ACE: atributy F2/F1 sousedniho radku (~addr[6]), platne od 5. taktu video okna

   // ROM modul (obsah dodava rompack.v ze SRAM)
   input  wire        rp_present,    // 1 = modul zasunuty
   input  wire        rom_we,        // zapis do ROM (ZPU, 1 = Mato, 2 = monitor 2A, 3 = monitor 3), CPU je pritom v resetu
   input  wire  [1:0] rom_sel,
   input  wire [13:0] rom_addr,
   input  wire  [7:0] rom_wdata,
   output wire [15:0] rp_addr,       // {port C, port B} i8255 modulu
   output reg   [7:0] rp_page = 8'd0,// Mega ROM: stranka (zapis na port 6Fh), po resetu 0
   input  wire  [7:0] rp_data,       // na port A

   // PMD 32-SD: druha strana i8255 v modu 2 na 4C-4F, obsluhuje firmware ZPU (pmd32_port.v)
   input  wire        p32_send,      // puls: bajt p32_wdata jde pocitaci
   input  wire  [7:0] p32_wdata,
   input  wire        p32_take,      // puls: ZPU precetl bajt od pocitace
   input  wire        p32_evt_clr,   // puls: smazat udalost "pocitac nastavil mod 2"
   output wire  [7:0] p32_out,       // bajt od pocitace (zapis na port 4C)
   output wire  [3:0] p32_status,    // {udalost, mod 2, IBF, OBF}

   // video
   output wire        pixel,
   output wire        SR_n,
   output wire        SD_n,
   output wire        ZAT_n,
   output wire  [1:0] pixelFunction_o,
   output wire  [1:0] pixelFunction2_o,  // Color ACE: atributy sousedniho radku
   output wire        blink_o,

   // zachytavani obrazu do framebufferu (800x600, viz fb_capture.v)
   output wire        ram_video,     // 1 = bezici okno patri videu (VIDEO)
   output wire        vid_load,      // 1 takt: ram_rdata se nahrava do posuvneho registru
   output wire        vid_visible,   // bajt patri do obrazu 48 x 256
   output wire [13:0] vid_addr,      // {radek, sloupec}
   output wire        vid_blank,     // 1 = snimkove zatemneni

   output wire        beeper,
   output wire  [7:0] mif_left,      // MIF 85 (SAA1099), 8 bitu bez znamenka; 0 pri otevrenem OSD (cpu_hold) a bez MIF 85
   output wire  [7:0] mif_right,
   output wire  [2:0] musica_out,    // Musica: vystupy tri citacu i8253 (1 bit), 0 pri otevrenem OSD (cpu_hold) a bez Musicy
   output wire        allram_o,      // 1 = rezim AllRAM (LED)
   output wire        postReset_o    // 1 = od resetu nebyl proveden zadny OUT (monitor jeste nenaboot)
);

//------------------------------------------------------------------------------
// CPU: i8224 + i8080 (vm80a) + i8228
//------------------------------------------------------------------------------
wire        osc;
wire        phi1;
wire        phi2;
wire        sync;
wire        reset;               // reset z i8224 do 8080
wire        reset_from_keyboard;
wire        ststb_n;
wire        ststb_n_nx;
wire        hold = 1'b0;
wire [15:0] address_bus;
wire        int8080Enable;
wire        mif_intr;            // prerusovani z MIF 85 (cast Interface board, viz nize)
wire        wait8080;
wire        dbin;
wire        wr_n;
wire        hlda;
wire        pin_aena;

wire        memr_n;
wire        memw_n;
wire        ior_n;
wire        iow_n;
wire        inta_n;

wire  [7:0] databus_from_8228;
wire  [7:0] databus_to_8228;
wire  [7:0] databus_from_cpu;
wire  [7:0] databus_to_cpu;

reg         VIDEO = 1'b0;               // 0 => adresa CPU; 1 => adresa videa (+refresh)
reg         cpu_status_reading = 1'b0;  // reading (low level means writing)
wire        ready8080 = cpu_status_reading ^ VIDEO;

// zachyceni D1 stavoveho slova na konci status strobe (puvodne "posedge ststb_n")
reg         st_q = 1'b1;               // ststb_n po minule hrane clk
wire        ststb_rise = ~st_q & ststb_n_nx;

always @(posedge clk_sys) begin
   st_q <= ststb_n_nx;
   if (ststb_rise)
      cpu_status_reading <= databus_from_cpu[1];
end

i8224 i8224
(
   .osc(osc),
   .phi1(phi1),
   .phi2(phi2),
   .ststb_n(ststb_n),
   .ststb_n_nx(ststb_n_nx),
   .reset(reset),
   .clk(clk_sys),
   .sync(sync),
   .resetin_n(~reset_main & ~reset_from_keyboard)
);

i8228 i8228
(
   .clk(clk_sys),
   .memr_n(memr_n),
   .memw_n(memw_n),
   .ior_n(ior_n),
   .iow_n(iow_n),
   .inta_n(inta_n),
   .inta_12V(1'b1),
   .databus_from_cpu(databus_from_cpu),
   .databus_to_cpu(databus_to_cpu),
   .databus_from_8228(databus_from_8228),
   .databus_to_8228(databus_to_8228),
   .busen_n(1'b0),               // v originalu jadra MiSTer se busen_n u i8228 nepouziva
   .ststb_n_nx(ststb_n_nx),
   .dbin(dbin),
   .wr_n(wr_n),
   .hlda(hlda)
);

cpu8080 cpu
(
   .pin_clk(~clk_sys),
   .pin_f1(phi1),
   .pin_f2(phi2),
   .pin_reset(reset),
   .pin_hold(hold),
   .pin_ready(ready8080 & ~cpu_hold & ~cpu_wait),   // pauza stejnym mechanismem jako cekani na video
   .pin_int(mif_intr),
   .pin_inte(int8080Enable),
   .pin_a(address_bus),
   .pin_aena(pin_aena),
   .pin_dout(databus_from_cpu),
   .pin_din(databus_to_cpu),
   .pin_dbin(dbin),
   .pin_wr_n(wr_n),
   .pin_hlda(hlda),
   .pin_sync(sync),
   .pin_wait(wait8080)
);

//------------------------------------------------------------------------------
// RAS + CAS + STB + VIDEO generator (puvodne 74LS164) a citac r (puvodne 4x 74LS93)
//------------------------------------------------------------------------------
reg  [7:0]  clk_shift = 8'd0;
wire [7:0]  shift_nx  = { clk_shift[6:0], phi2 };      // clk_shift po teto hrane clk

wire        RAS       = clk_shift[2];
wire        CAS       = clk_shift[4];
wire        STB       = VIDEO & clk_shift[4] & clk_shift[6];

wire        cas_fall  = clk_shift[4] & ~shift_nx[4];   // negedge CAS
wire        VIDEO_nx  = VIDEO ^ cas_fall;
wire        STB_nx    = VIDEO_nx & shift_nx[4] & shift_nx[6];
wire        stb_fall  = STB & ~STB_nx;                 // negedge STB

always @(posedge clk_sys) begin
   clk_shift <= shift_nx;
   VIDEO     <= VIDEO_nx;
end

reg  [14:0] r     = 15'd0;   // refresh + video mem address
reg  [14:0] rNext = 15'd0;
wire        r_wrap = rNext[12] & rNext[14];
wire [14:0] r_nx   = stb_fall ? (r_wrap ? 15'd0 : rNext) : r;

always @(posedge clk_sys) begin
   if (stb_fall) begin
      r     <= r_nx;
      rNext <= r_wrap ? 15'd1 : (rNext + 15'd1);
   end
end

wire [5:0] video_column = r[5:0];

// ram_slot: prvni takt noveho okna
reg slot_r = 1'b0;
always @(posedge clk_sys)
   slot_r <= cas_fall;
assign ram_slot = slot_r;

//------------------------------------------------------------------------------
// Video procesor (casovani; barvy a vystup na VGA jsou v topu)
//------------------------------------------------------------------------------
wire      rowActiveReset_now = r[5]    & r[4]    & r[0];     // radek je za zobrazenou casti od znaku 49
wire      rowActiveSet_now   = ~r[5]             & r[0];     // radek zacina od znaku 65
wire      rowActiveReset_nx  = r_nx[5] & r_nx[4] & r_nx[0];
wire      rowActiveSet_nx    = ~r_nx[5]          & r_nx[0];
wire      ra_rst             = ~rowActiveReset_now & rowActiveReset_nx;
wire      ra_set             = ~rowActiveSet_now   & rowActiveSet_nx;
reg       rowActive          = 1'b0;
wire      rowActive_n        = ~rowActive;

// puvodne "always @(posedge rowActiveReset or posedge rowActiveSet)": pri kazde z hran se
// rozhodne podle urovne rowActiveReset (reset ma prednost)
always @(posedge clk_sys)
   if (ra_rst | ra_set)
      rowActive <= ~rowActiveReset_nx;

// blink signal (should be 500ms); puvodne "posedge r[9]"
reg [13:0] blinkCounter = 14'd0;
wire       r9_rise      = ~r[9] & r_nx[9];
always @(posedge clk_sys)
   if (r9_rise)
      blinkCounter <= blinkCounter + 14'd1;
wire       blink        = blinkCounter[9];

// clk_video (puvodne kombinacni z clk_shift): pixel se posouva na vzestupne hrane
wire cv_now  = ( clk_shift[1] & clk_shift[7] ) | ( clk_shift[1] & clk_shift[4] ) | ( clk_shift[3] & clk_shift[7] );
wire cv_nx   = ( shift_nx[1]  & shift_nx[7]  ) | ( shift_nx[1]  & shift_nx[4]  ) | ( shift_nx[3]  & shift_nx[7]  );
wire cv_rise = ~cv_now & cv_nx;

reg [5:0] pixelBuffer   = 6'd0;   // 6 pixels to be rolled out with video clock
reg [1:0] pixelFunction = 2'd0;   // pixelFunction[1] = F2, pixelFunction[0] = F1
reg [1:0] pixelFunction2 = 2'd0;   // Color ACE: atributy sousedniho radku (stejny sloupec, radek ^ 1)
reg       ZAT_n_XXX     = 1'b0;

always @(posedge clk_sys) begin
   if (cv_rise) begin
      if (STB_nx) begin
         pixelBuffer   <= ram_rdata[5:0];
         pixelFunction <= MATO ? 2'b00 : ram_rdata[7:6];   // Mato: atributy do obrazu nevedou
         pixelFunction2 <= ram_rdata2;
         if ((video_column == 6'd0) & (~r[14]))
            ZAT_n_XXX <= 1'b1;
         else if (video_column == 6'd48)
            ZAT_n_XXX <= 1'b0;
      end
      else
         pixelBuffer <= { 1'b0, pixelBuffer[5:1] };
   end
end

assign SD_n  = ~( r[14] & (r[11:8] == 4'b1000) );    // SD_n = 0 .... 0x4800 - 0x4900 Video RAM = r counter
assign SR_n  = ~( (r[3:2] == 2'b01) & rowActive_n ); // horizontalni synchronizace
assign ZAT_n =  ( ~r[14] & rowActive );              // 1 = display ON
assign pixel = pixelBuffer[0] & ZAT_n_XXX;
assign pixelFunction_o = pixelFunction;
assign pixelFunction2_o = pixelFunction2;
assign blink_o         = blink;

assign ram_video   = VIDEO;
assign vid_load    = cv_rise & STB_nx;
assign vid_visible = ~r[14] & ~(r[5] & r[4]);     // sloupce 0..47
assign vid_addr    = r[13:0];
assign vid_blank   = r[14];

//------------------------------------------------------------------------------
// Klavesnice + systemovy i8255 + beeper
//------------------------------------------------------------------------------
wire [7:0] PA;
wire [7:0] PB;
wire [7:0] PC;
wire       PCHisInput;
wire [7:0] dataKey8255;
wire [7:0] sys_pc_in;

wire sys8255_cs_n;           // adresa systemoveho i8255 (MODEL, viz nize)

i8255 Key8255
(
   .PA_In(8'hFF),
   .PA_Out(PA),
   .PB_In(PB),
   .PC_In(sys_pc_in),
   .PC_Out(PC),
   .D_In(databus_from_8228),
   .D_Out(dataKey8255),
   .PCHisInput(PCHisInput),
   .clk(clk_sys),
   .RD_n(ior_n),
   .WR_n(iow_n),
   .A(address_bus[1:0]),
   .RESET(reset),
   .CS_n(sys8255_cs_n)
);

wire [6:0] pmd_columns;
keyboard keyboard
(
   .reset(reset),
   .clk(clk_sys),
   .ps2_key(ps2_key),
   .row(PA[3:0]),
   .columns(pmd_columns)
);

wire [7:0] mato_rows;
wire       mato_stop_n, mato_shf_n, mato_cnt_n;
generate
   if (MATO) begin : g_mato_kbd
      keyboard_mato kbd
      (
         .reset(reset),
         .clk(clk_sys),
         .ps2_key(ps2_key),
         .sel(PA[6:0]),
         .rows(mato_rows),
         .stop_n(mato_stop_n),
         .shf_n(mato_shf_n),
         .cnt_n(mato_cnt_n)
      );
   end else begin : g_no_mato_kbd
      assign mato_rows   = 8'hFF;
      assign mato_stop_n = 1'b1;
      assign mato_shf_n  = 1'b1;
      assign mato_cnt_n  = 1'b1;
   end
endgenerate

assign PB = MATO ? mato_rows : { 1'b1, pmd_columns };

// Mato cte STOP, SHF, CNT a magnetofon na PC4-PC7. Magnetofon: ROM ceka na PC7 = 1 v prvni casti
// bitu (jako IifTapeMato v GPMD); na schematu jde vstup pres komparator a XOR s propojkou PR3, ktera
// polaritu prizpusobuje magnetofonu (tady volba v OSD). tape_filt je filtrovany EAR (nize).
reg        tape_filt = 1'b0;
wire       mato_tape_in = tape_filt ^ mato_tape_inv;
assign     sys_pc_in    = MATO ? { mato_tape_in, mato_cnt_n, mato_shf_n, mato_stop_n, 4'h0 } : 8'h00;

assign beeper = (MATO ? PC[1] : (PC[0] & r[9] | PC[1] & r[7] | PC[2])) & ~cpu_hold;

wire allRam_n   = PCHisInput ? 1'b1 : PC[4];   // PMD85 v2+3 ... 1 .. ROM, 0 .. RAM only (ALL RAM)
wire ROM_Mirror = PCHisInput ? 1'b1 : PC[5];   // PMD85 v3 only ... 1 .. ROM is mirrored over all data RAM space

// reset ze STOP+SHIFT (PB[6] = STOP, PB[5] = SHIFT), 500 ms. Jen PMD: u Mata jsou PB5, PB6 radky matice.
reg [28:0] resetFromKBD_cnt = 29'd0;
assign     reset_from_keyboard = (resetFromKBD_cnt != 29'd0);

always @(posedge clk_sys) begin
   if (!MATO && ~(PB[6] | PB[5]))
      resetFromKBD_cnt <= 29'd18_432_000 / 29'd2;
   else if (resetFromKBD_cnt != 29'd0)
      resetFromKBD_cnt <= resetFromKBD_cnt - 29'd1;
end

reg  postReset = 1'b1;
always @(posedge clk_sys) begin
   if (reset)
      postReset <= 1'b1;
   else if (~iow_n)
      postReset <= 1'b0;
end
assign postReset_o = postReset;

//------------------------------------------------------------------------------
// Interface board: i8251 (kazeta, V.24), i8255 GPIO (K3/K4) a i8253
//------------------------------------------------------------------------------
wire ifc_uart_cs_n;          // adresy a pritomnost obvodu (MODEL, viz nize)
wire ifc_gpio_cs_n;
wire ifc_pit_cs_n;

// magnetofon: synchronizace a potlaceni zakmitu (zmena se prevezme po 64 shodnych vzorcich = 3,5 us;
// pulbit na pasce trva 417 us)
reg [1:0] tape_s    = 2'b00;
reg [5:0] tape_cnt  = 6'd0;
always @(posedge clk_sys) begin
   tape_s <= { tape_s[0], tape_in };
   if (tape_s[1] == tape_filt)
      tape_cnt <= 6'd0;
   else begin
      tape_cnt <= tape_cnt + 6'd1;
      if (tape_cnt == 6'd63) tape_filt <= tape_s[1];
   end
end

wire [7:0] ifc_uart_dout;
wire       ifc_txd;
wire       ifc_rts_n;
wire       ifc_out0;         // prerusovaci vystup pro MIF85 (viz nize)
wire       ifc_out1;         // hodiny TxC a RxC i8251
wire       ifc_out2;

i8251 ifc_i8251
(
   .clk(clk_sys),
   .reset(reset),
   .cs_n(ifc_uart_cs_n),
   .rd_n(ior_n),
   .wr_n(iow_n),
   .cd(address_bus[0]),
   .din(databus_from_cpu),
   .dout(ifc_uart_dout),
   .rxd(1'b1),               // V.24 na ZX-Uno neni: linka v klidu, nikdy neprijde bajt
   .rxc(ifc_out1),
   .txd(ifc_txd),            // vystup na magnetofon (ifc_out1 ^ ifc_txd) nema na desce pin
   .txc(ifc_out1),
   .dsr_n(~tape_filt),
   .dtr_n(),
   .cts_n(ifc_rts_n),
   .rts_n(ifc_rts_n)
);

// 1 Hz pro citac 2 (hodiny realneho casu, na desce PMD obvod U114): pulperioda = 0,5 s
localparam [23:0] HALF_SEC = 24'd9_210_526;
reg [23:0] rtc_cnt = 24'd0;
reg        clk_1Hz = 1'b0;
always @(posedge clk_sys) begin
   if (rtc_cnt == HALF_SEC - 24'd1) begin
      rtc_cnt <= 24'd0;
      clk_1Hz <= ~clk_1Hz;
   end else
      rtc_cnt <= rtc_cnt + 24'd1;
end

// citac 0 ma hodiny jen s MIF85 (jako v jadru MiSTer: ~phi2), citac 1 phi2 (2,048 MHz), citac 2 1 Hz
wire [7:0] ifc_pit_dout;
k580vi53 ifc_i8253
(
   .reset(reset),
   .clk_sys(clk_sys),
   .addr(address_bus[1:0]),
   .din(databus_from_cpu),
   .dout(ifc_pit_dout),
   .wr(~iow_n & ~ifc_pit_cs_n),
   .rd(~ior_n & ~ifc_pit_cs_n),
   .clk_timer({ clk_1Hz, phi2, mif_en & ~phi2 }),
   .gate(3'b111),
   .out({ ifc_out2, ifc_out1, ifc_out0 }),
   .sound_active()
);

//------------------------------------------------------------------------------
// MIF 85 (zvukovy interface): SAA1099 na portech EE (data) a EF (adresa), EC bit 0 povoluje prerusovani.
// Prerusovani: sestupna hrana vystupu citace 0 i8253 (hodiny phi2, programuje software) vyvola pulz INT
// na 222 taktu clk_sys (12 us, jako v jadru MiSTer; delsi nez nejdelsi instrukce, takze ho CPU vzdy zahlidne).
// CPU pak dostane RST 7 od i8228. EC se po resetu nuluje (GPMD85emu); bez MIF85 (mif_en = 0) INT nikdy neni.
// SAA1099 ma hodiny ce 8 MHz z clk_sys (18,421 MHz) zlomkovym delicem 1779/4096; MiSTer ma clk_sys/2 =
// 9,2 MHz, tedy o 15 % vys. Beeper a ostatni zustava na jedinych hodinach clk_sys.
// Mato: MIF85 nema, vse se odstrani.
//------------------------------------------------------------------------------
generate if (!MATO) begin : g_mif
   wire mif_data_cs_n = ~(address_bus[7:1] == 7'b1110_111);                     // EE-EF
   wire mif_int_cs    = (address_bus[7:0] == 8'hEC) & ~iow_n;                   // EC (zapis)

   reg        mif_inte = 1'b0;
   always @(posedge clk_sys)
      if (reset)         mif_inte <= 1'b0;
      else if (mif_int_cs) mif_inte <= databus_from_cpu[0];

   reg        out0_q = 1'b1;
   reg  [7:0] int_cnt = 8'd0;
   always @(posedge clk_sys) begin
      out0_q <= ifc_out0;
      if (mif_en & mif_inte & out0_q & ~ifc_out0) int_cnt <= 8'd221;
      else if (int_cnt != 8'd0)                   int_cnt <= int_cnt - 8'd1;
   end
   assign mif_intr = mif_en & (int_cnt != 8'd0);

   reg [11:0] saa_acc = 12'd0;
   reg        saa_ce  = 1'b0;
   always @(posedge clk_sys) {saa_ce, saa_acc} <= {1'b0, saa_acc} + 13'd1779;

   wire [7:0] saa_l, saa_r;
   saa1099 saa (
      .clk_sys(clk_sys), .ce(saa_ce), .rst_n(~reset), .cs_n(mif_data_cs_n | ~mif_en),
      .a0(address_bus[0]), .wr_n(iow_n), .din(databus_from_cpu), .out_l(saa_l), .out_r(saa_r));
   assign mif_left  = (mif_en & ~cpu_hold) ? saa_l : 8'd0;
   assign mif_right = (mif_en & ~cpu_hold) ? saa_r : 8'd0;
end else begin : g_nomif
   assign mif_intr  = 1'b0;
   assign mif_left  = 8'd0;
   assign mif_right = 8'd0;
end endgenerate

//------------------------------------------------------------------------------
// Musica (zvukova karta): i8253 na portech FC-FF (A[7:2] = 111111), jako v jadru MiSTer (modul
// musica_i8253: hodiny vsech tri citacu ~phi2 = 2,048 MHz, GATE = 1). Vystupy citacu jdou do mixu audio_dac
// (zapojeni smesovani na desce Musicy neni znamo). Zapis i cteni jen se zapnutou Musicou
// (musica_en = 1), jinak porty vraci FF. Mato: Musicu nema.
//------------------------------------------------------------------------------
wire       musica_cs;
wire [7:0] musica_dout;
generate if (!MATO) begin : g_musica
   assign musica_cs = (address_bus[7:2] == 6'b1111_11) & musica_en;
   wire [2:0] m_out;
   k580vi53 musica_i8253
   (
      .reset(reset),
      .clk_sys(clk_sys),
      .addr(address_bus[1:0]),
      .din(databus_from_cpu),
      .dout(musica_dout),
      .wr(~iow_n & musica_cs),
      .rd(~ior_n & musica_cs),
      .clk_timer({ ~phi2, ~phi2, ~phi2 }),
      .gate(3'b111),
      .out(m_out),
      .sound_active()
   );
   assign musica_out = (musica_en & ~cpu_hold) ? m_out : 3'b000;
end else begin : g_nomusica
   assign musica_cs   = 1'b0;
   assign musica_dout = 8'hFF;
   assign musica_out  = 3'b000;
end endgenerate

// GPIO i8255. Joystick 4004/482 (ZO Svazarmu): na K3 se cte portem A, kdyz je PC4 = 1, na K4 portem B,
// kdyz je PC0 = 1 (jako GPMD85emu); jinak jsou na portu same jednicky.
// PMD 32-SD (mod 2) je pripojene pres gpio_pa_out a handshake na gpio_pc_in / gpio_pc_out.
wire [7:0] ifc_gpio_dout;        // vystup i8255 (joystick) ...
wire [7:0] gpio_dout;            // ... a po nastaveni modu 2 PMD 32-SD
wire [7:0] gpio_pa_out, gpio_pb_out, gpio_pc_out;
wire [7:0] gpio_pc_in = 8'hFF;

reg [4:0] joy_s1 = 5'h1F, joy_s2 = 5'h1F;
always @(posedge clk_sys) begin
   joy_s1 <= joystick;
   joy_s2 <= joy_s1;
end

wire [7:0] gpio_pa_in = (joy_port == 2'b01 && gpio_pc_out[4]) ? { 3'b111, joy_s2 } : 8'hFF;
wire [7:0] gpio_pb_in = (joy_port == 2'b10 && gpio_pc_out[0]) ? { 3'b111, joy_s2 } : 8'hFF;

i8255 ifc_i8255
(
   .PA_In(gpio_pa_in),
   .PA_Out(gpio_pa_out),
   .PB_In(gpio_pb_in),
   .PB_Out(gpio_pb_out),
   .PC_In(gpio_pc_in),
   .PC_Out(gpio_pc_out),
   .D_In(databus_from_cpu),
   .D_Out(ifc_gpio_dout),
   .clk(clk_sys),
   .RD_n(ior_n),
   .WR_n(iow_n),
   .A(address_bus[1:0]),
   .RESET(reset),
   .CS_n(ifc_gpio_cs_n),
   .PAisInput(),
   .PBisInput(),
   .PCLisInput(),
   .PCHisInput()
);

// PMD 32-SD: v modu 2 (rizeni slovo C4h na 4Fh) cte pocitac z portu A a C bajty od ZPU (pmd32_port.v)
pmd32_port ifc_pmd32
(
   .clk(clk_sys),
   .reset(reset),
   .cs_n(ifc_gpio_cs_n),
   .ior_n(ior_n),
   .iow_n(iow_n),
   .a(address_bus[1:0]),
   .din(databus_from_cpu),
   .pass_dout(ifc_gpio_dout),
   .dout(gpio_dout),
   .z_send(p32_send),
   .z_wdata(p32_wdata),
   .z_take(p32_take),
   .z_evt_clr(p32_evt_clr),
   .out_byte(p32_out),
   .status(p32_status)
);

//------------------------------------------------------------------------------
// ROM modul: vlastni i8255 (mod 0: A vstup = data, B a C vystup = adresa). Bez modulu na portech nic neni.
//------------------------------------------------------------------------------
always @(posedge clk_sys) begin
   if (reset)
      rp_page <= 8'd0;
   else if (~iow_n && address_bus[7:0] == 8'h6F)
      rp_page <= databus_from_cpu;
end

wire       rp_cs_n = ~(rp_present & address_bus[7] & address_bus[3] & ~address_bus[2]);   // F8-FB (i 88-8B)
wire [7:0] rp_dout;

i8255 rompack_i8255
(
   .PA_In(rp_data),
   .PA_Out(),
   .PB_In(8'hFF),
   .PB_Out(rp_addr[7:0]),
   .PC_In(8'hFF),
   .PC_Out(rp_addr[15:8]),
   .D_In(databus_from_cpu),
   .D_Out(rp_dout),
   .clk(clk_sys),
   .RD_n(ior_n),
   .WR_n(iow_n),
   .A(address_bus[1:0]),
   .RESET(reset),
   .CS_n(rp_cs_n),
   .PAisInput(),
   .PBisInput(),
   .PCLisInput(),
   .PCHisInput()
);

//------------------------------------------------------------------------------
// MODEL: PMD 85-2A / PMD 85-3 (vstup PMD_version) nebo Mato (parametr MATO)
//   - adresa systemoveho i8255 (CS_n)
//   - ROM monitor a prepinani ROM/RAM v pameti (isEprom), rezim AllRAM
//   - obvody interface boardu a jejich adresy (pouzitelne jsou jen x'C az x'F)
//------------------------------------------------------------------------------
assign sys8255_cs_n = address_bus[3];

wire ifc_sel         = ~address_bus[7] & address_bus[3] & address_bus[2];
// Mato interface board nema (obvody nejsou nikdy vybrane a synteza je vypusti).
// Volitelna druha i8255 na portech 00-7F (joystick, milnik M3) se zapoji sem.
assign ifc_uart_cs_n = MATO ? 1'b1 : ~(ifc_sel & (address_bus[6:4] == 3'b001));   // 1C-1F
assign ifc_gpio_cs_n = MATO ? 1'b1 : ~(ifc_sel & (address_bus[6:4] == 3'b100));   // 4C-4F
assign ifc_pit_cs_n  = MATO ? 1'b1 : ~(ifc_sel & (address_bus[6:4] == 3'b101));   // 5C-5F

// Uprava Mata na 64 kB (v zakladnim zapojeni neni): PC3 = 1 schova ROM a pripoji RAM na 8000-BFFF
// (jako SystemPIO::WriteSound v GPMD). PC3 = 0: stejne jako 48 kB. Ve stavu po resetu je PC3 = 0
// (i8255 po resetu ma port C jako vstup a ten cte Mato jako 0).
wire mato_allram = mato_ram64 & PC[3];

assign allram_o = MATO ? mato_allram : PMD_version ? (~allRam_n & ~ROM_Mirror) : ~allRam_n;

wire isEprom_v2A = ( ~memr_n & ~address_bus[12] & ~address_bus[14] & allRam_n & ~VIDEO & ( address_bus[15] | postReset ) );
wire isEprom_v3  = ~( (~(address_bus[15:13] == 3'b111) & ~ROM_Mirror) | memr_n | VIDEO | ~memw_n | (~allRam_n & ~ROM_Mirror) );
// Mato (schema: U3, U7): ROM pri A14 = 0 a (A15 = 1 nebo stav po resetu)
wire mato_rom_area = ~address_bus[14] & (address_bus[15] | postReset);
wire isEprom_mato  = ~memr_n & ~VIDEO & mato_rom_area & ~mato_allram;
wire isEprom     = MATO ? isEprom_mato : PMD_version ? isEprom_v3 : isEprom_v2A;

// pristup CPU do DRAM. PMD: vzdy (i zapis pod ROM). Mato: ve stavu po resetu /CAS vubec nejde
// (cteni mimo ROM vraci FFh), v ROM oblasti se do RAM nezapisuje.
wire ram_cpu_en = MATO ? ~postReset : 1'b1;
wire ram_wr_en  = MATO ? (ram_cpu_en & (~mato_rom_area | mato_allram)) : 1'b1;

wire [7:0] data_EPROM_out_v2A;
wire [7:0] data_EPROM_out_v3;
wire [7:0] data_EPROM_out_mato;
wire [7:0] data_EPROM_out = MATO ? data_EPROM_out_mato : PMD_version ? data_EPROM_out_v3 : data_EPROM_out_v2A;

generate
   if (MATO) begin : g_mato_rom
      dpram #(.ADDRWIDTH(14), .MEM_INIT_FILE("./rom/stub_mato.hex")) myEPROM_mato
      (
         .clock(clk_sys),
         .address_a(address_bus[13:0]),
         .data_a(8'd0),
         .wren_a(1'b0),
         .q_a(data_EPROM_out_mato),
         .address_b(rom_addr),
         .data_b(rom_wdata),
         .wren_b(rom_we && rom_sel == 2'd1)
      );
   end else begin : g_no_mato_rom
      assign data_EPROM_out_mato = 8'hFF;
   end
endgenerate

dpram #(.ADDRWIDTH(12), .MEM_INIT_FILE("./rom/stub_2A.hex")) myEPPROM_v2A
(
   .clock(clk_sys),
   .address_a(address_bus[11:0]),
   .data_a(8'd0),
   .wren_a(1'b0),
   .q_a(data_EPROM_out_v2A),
   .address_b(rom_addr[11:0]),
   .data_b(rom_wdata),
   .wren_b(!MATO && rom_we && rom_sel == 2'd2)
);

dpram #(.ADDRWIDTH(13), .MEM_INIT_FILE("./rom/stub_3.hex")) myEPPROM_v3
(
   .clock(clk_sys),
   .address_a(address_bus[12:0]),
   .data_a(8'd0),
   .wren_a(1'b0),
   .q_a(data_EPROM_out_v3),
   .address_b(rom_addr[12:0]),
   .data_b(rom_wdata),
   .wren_b(!MATO && rom_we && rom_sel == 2'd3)
);

//------------------------------------------------------------------------------
// Datova sbernice do CPU. Porty prislusenstvi, ktere neni (mys), vraceji 8'hFF.
//------------------------------------------------------------------------------
assign databus_to_8228 =
        (~ifc_uart_cs_n  & ~ior_n)  ? ifc_uart_dout  :  // interface i8251
        (~address_bus[3] & ~ior_n)  ? dataKey8255    :  // Keyboard
        (~ifc_gpio_cs_n  & ~ior_n)  ? gpio_dout      :  // interface i8255 (K3/K4), PMD 32-SD
        (~ifc_pit_cs_n   & ~ior_n)  ? ifc_pit_dout   :  // interface i8253
        (~rp_cs_n        & ~ior_n)  ? rp_dout        :  // ROM modul
        (musica_cs       & ~ior_n)  ? musica_dout    :  // Musica (i8253)
        (               ~ior_n)     ? 8'hFF          :  // porty, kde nic neni
        (isEprom         & ~memr_n) ? data_EPROM_out :  // EPROM
        (~isEprom        & ~memr_n & ram_cpu_en) ? ram_rdata :  // RAM
        8'hFF;

//------------------------------------------------------------------------------
// RAM (externi SRAM)
//------------------------------------------------------------------------------
assign ram_addr  = VIDEO ? { 2'b11, r[13:0] } : address_bus;
assign ram_wdata = databus_from_8228;
assign ram_we    = RAS & CAS & ~memw_n & ~VIDEO & ram_wr_en;   // stejna podminka jako puvodni wren_a dpram

endmodule // PMD85_core
