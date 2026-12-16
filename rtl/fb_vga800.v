`default_nettype none
//------------------------------------------------------------------------------
// fb_vga800.v - vystup 800x600@60,32 Hz z framebufferu v externi SRAM
//
// Obraz PMD 288 x 256 bodu je uprostred jako 692 x 512 (54 bodu vlevo i vpravo,
// 44 radku nahore a dole), kazdy zdrojovy radek 2x (druhy z dvojice lze ztmavit
// nebo zhasnout; OSD se to netyka). Pomer stran obrazu 1,35 odpovida PMD na TV.
// Vodorovne 5 zdrojovych bodu -> 12 vystupnich (2,4x), vazeny prumer barev podle
// pokryti v petinach. 288 * 12/5 = 691,2, posledni bod je jen castecny.
//
// Dve hodinove domeny:
//   clk40  casovani a vystup. Dva radky pred zobrazenim si zada o zdrojovy radek
//          (req_tgl + req_line, req_line pak drzi 2 vystupni radky).
//   clk    (= clk_sys) cte 48 bajtu radku z SRAM do jedne poloviny radkoveho bufferu,
//          zatimco se z druhe zobrazuje. Ma na to 52,8 us, staci mu 24 obrazovych oken (23 us).
// Prechody: priznak zadosti pres synchronizator, data pres radkovy buffer (do
// poloviny, ktera se prave zobrazuje, se nezapisuje), ostatni se skoro nemeni.
//
// Color ACE: barva bodu zavisi i na atributech sousedniho radku (radek ^ 1) ve stejnem sloupci. V rezimu
// colour = 4 se po 48 bajtech radku (od zacatku radku) precte dalsich 48 bajtu sousedniho radku a z nich se
// uchovaji jen atributy (bity 7:6) v druhem radkovem bufferu; v ostatnich rezimech se nic navic nectne.
// Cteni 96 bajtu trva asi 870 z 972 taktu clk_sys, ktere radek ma (dva vystupni radky).
//
// Volba bufferu (rd_buf <= done_buf) se deje se zadosti o radek 0, cela v domene
// clk, tedy synchronne se zapisem (fb_capture).
//------------------------------------------------------------------------------

module fb_vga800 #(
   parameter ACE = 1                // 1 = rezim Color ACE (colour = 4), jen PMD
)
(
   input  wire        clk,          // clk_sys
   input  wire        clk40,        // 40 MHz
   input  wire        locked,       // clk40 je stabilni (libovolna domena)

   input  wire  [2:0] colour,       // 0 = bila (TV), 1 = zelena, 2 = jantarova, 3 = RGB, 4 = Color ACE
   input  wire  [1:0] scanlines,    // druhy radek dvojice: 00 = plny, 01 = ztmaveny, 10 = cerny
   input  wire        blink,        // blikani z jadra (rezimy zelena, jantarova a bila u 2A)
   input  wire        model3,       // PMD 85-3: bila ma ctyri stupne jasu misto snizeneho jasu a blikani

   // framebuffery
   input  wire  [1:0] done_buf,
   output reg   [1:0] rd_buf,

   // cteni z SRAM
   output reg         rd_req,
   output wire [18:0] rd_addr,
   input  wire        rd_ack,       // adresa prevzata
   input  wire        rd_valid,     // data (v poradi zadosti)
   input  wire  [7:0] rd_data,
   output reg         underrun,     // radek se nestihl nacist (jen pro simulaci)

   // OSD (domena clk40): ven pozice, zpet prekryv o 3 takty pozdeji
   output wire [10:0] pos_h,        // 0..799 viditelne
   output wire  [9:0] pos_v,        // 0..599 viditelne
   input  wire        osd_in,
   input  wire        osd_px,       // 1 = bod pisma (bila na tmave modre)

   // vystup (domena clk40)
   output reg   [2:0] vga_r,
   output reg   [2:0] vga_g,
   output reg   [2:0] vga_b,
   output reg         vga_hs,       // kladna
   output reg         vga_vs        // kladna
);

//------------------------------------------------------------------------------
// casovani 800x600 (VESA): radek 1056 = 800 + 40 + 128 + 88
//                          snimek 628 = 600 +  1 +   4 + 23
//------------------------------------------------------------------------------
localparam [10:0] H_LAST = 11'd1055, H_SYNC_ON = 11'd840, H_SYNC_OFF = 11'd968;
localparam [9:0]  V_LAST = 10'd627,  V_SYNC_ON = 10'd601, V_SYNC_OFF = 10'd605;

localparam [10:0] H_IMG = 11'd54;      // levy okraj obrazu
localparam [10:0] W_IMG = 11'd692;     // sirka obrazu
localparam [9:0]  V_IMG = 10'd44;      // horni okraj obrazu

reg [10:0] hc = 11'd0;
reg  [9:0] vc = 10'd0;

always @(posedge clk40)
   if (hc == H_LAST) begin
      hc <= 11'd0;
      vc <= (vc == V_LAST) ? 10'd0 : vc + 10'd1;
   end
   else
      hc <= hc + 11'd1;

assign pos_h = hc;
assign pos_v = vc;

// zadost o zdrojovy radek s na zacatku vystupniho radku 42 + 2s
wire [9:0] vreq = vc - (V_IMG - 10'd2);

reg       req_tgl  = 1'b0;
reg [7:0] req_line = 8'd0;

always @(posedge clk40)
   if (hc == 11'd0 && vc >= (V_IMG - 10'd2) && vreq < 10'd512 && !vreq[0]) begin
      req_line <= vreq[8:1];
      req_tgl  <= ~req_tgl;
   end

//------------------------------------------------------------------------------
// nacteni radku (domena clk)
//------------------------------------------------------------------------------
reg lk1 = 1'b0, lk2 = 1'b0;
reg rq1 = 1'b0, rq2 = 1'b0, rq3 = 1'b0;

always @(posedge clk) begin
   lk1 <= locked;
   lk2 <= lk1;
   rq1 <= req_tgl;
   rq2 <= rq1;
   rq3 <= rq2;
end

wire start = (rq2 ^ rq3) & lk2;

reg [6:0] a_idx = 7'd0;                // dalsi zadany bajt (bit 6 = soused, jen ACE)
reg [6:0] d_idx = 7'd48;               // dalsi prijaty bajt (48 nebo 112 = hotovo)
reg [7:0] line  = 8'd0;
reg       ace_r = 1'b0;                // tento radek se nacita i se sousedem

wire ace_on = (ACE != 0) && (colour == 3'd4);

assign rd_addr = {3'b001, rd_buf, line[7:1], line[0] ^ a_idx[6], a_idx[5:0]};

initial begin
   rd_req   = 1'b0;
   rd_buf   = 2'd0;
   underrun = 1'b0;
end

always @(posedge clk) begin
   if (rd_ack) begin
      if (a_idx[5:0] == 6'd47 && ace_r && !a_idx[6])
         a_idx <= 7'd64;                  // dal soused
      else
         a_idx <= a_idx + 7'd1;
      if (a_idx[5:0] == 6'd47 && !(ace_r && !a_idx[6])) rd_req <= 1'b0;
   end

   if (rd_valid) begin
      if (d_idx[5:0] == 6'd47 && ace_r && !d_idx[6])
         d_idx <= 7'd64;
      else
         d_idx <= d_idx + 7'd1;
   end

   if (start) begin
      if (d_idx != (ace_r ? 7'd112 : 7'd48)) underrun <= 1'b1;
      line  <= req_line;
      ace_r <= ace_on;
      if (req_line == 8'd0) rd_buf <= done_buf;
      rd_req <= 1'b1;
      a_idx  <= 7'd0;
      d_idx  <= 7'd0;
   end
end

// radkovy buffer: dve poloviny po 64 bajtech (pouzito 48)
(* ram_style = "distributed" *) reg [7:0] line_ram [0:127];

always @(posedge clk)
   if (rd_valid && !d_idx[6]) line_ram[{line[0], d_idx[5:0]}] <= rd_data;

// atributy sousedniho radku (jen ACE)
(* ram_style = "distributed" *) reg [1:0] nb_ram [0:127];

always @(posedge clk)
   if (ACE != 0 && rd_valid && d_idx[6]) nb_ram[{line[0], d_idx[5:0]}] <= rd_data[7:6];

//------------------------------------------------------------------------------
// zobrazeni (domena clk40), ctyri stupne: pozice -> barva bodu -> prumer -> vystup
//
// Vystupni bod je siroky 5 dilku, zdrojovy 12. Sleduje se, kde vystupni bod konci:
// zdrojovy bod (bajt sb, bit sbit; bit 0 je vlevo) a dilek p v nem (0..11). Vystupni
// bod zasahuje nejvys do dvou zdrojovych: do soucasneho (b) a pri p < 4 jeste
// (4 - p) dilky do predchoziho (a). Ten je vzdy prave bod, na kterem skoncil
// predchozi vystupni bod, staci tedy jedno cteni bufferu na vystupni bod.
//------------------------------------------------------------------------------
reg [2:0] col_1 = 3'd0, col_2 = 3'd0;
reg [1:0] sl_1 = 2'd0,  sl_2 = 2'd0;
reg       bl_1 = 1'b0,  bl_2 = 1'b0;
reg       m3_1 = 1'b0,  m3_2 = 1'b0;

always @(posedge clk40) begin
   col_1 <= colour;     col_2 <= col_1;
   sl_1  <= scanlines;  sl_2  <= sl_1;
   bl_1  <= blink;      bl_2  <= bl_1;
   m3_1  <= model3;     m3_2  <= m3_1;
end

wire [9:0] vimg  = vc - V_IMG;
wire       v_act = (vc >= V_IMG) && (vimg < 10'd512);
wire       bank  = vimg[1];             // = nejnizsi bit zdrojoveho radku

// 1. stupen: pozice
reg       act_a = 1'b0;
reg       hs_a  = 1'b0, vs_a = 1'b0;
reg [5:0] sb    = 6'd0;
reg [2:0] sbit  = 3'd0;
reg [3:0] p     = 4'd4;

wire [4:0] psum = {1'b0, p} + 5'd5;
wire       step = (psum >= 5'd12);

always @(posedge clk40) begin
   act_a <= v_act && (hc >= H_IMG) && (hc < H_IMG + W_IMG);
   hs_a  <= (hc >= H_SYNC_ON) && (hc < H_SYNC_OFF);
   vs_a  <= (vc >= V_SYNC_ON) && (vc < V_SYNC_OFF);
   if (hc == H_IMG) begin
      sb   <= 6'd0;
      sbit <= 3'd0;
      p    <= 4'd4;
   end
   else begin
      p <= step ? p - 4'd7 : p + 4'd5;       // p + 5, pres 11 minus 12
      if (step) begin
         if (sbit == 3'd5) begin
            sbit <= 3'd0;
            sb   <= sb + 6'd1;
         end
         else
            sbit <= sbit + 3'd1;
      end
   end
end

// 2. stupen: barva zdrojoveho bodu
wire [7:0] src      = line_ram[{bank, sb}];
wire [1:0] nbr      = (ACE != 0) ? nb_ram[{bank, sb}] : 2'b00;
wire       tv_2a    = (col_2 == 3'd0) && !m3_2;
wire       mono     = (col_2 == 3'd1) || (col_2 == 3'd2) || tv_2a;
wire       src_on   = (sb < 6'd48) && src[sbit] && !(mono && src[7] && !bl_2);
wire [2:0] ace_rgb;
wire [8:0] src_rgb;

pmd_ace    ace_hi    (.on((sb < 6'd48) && src[sbit]), .d(src[7:6]), .c(nbr), .rgb(ace_rgb));
pmd_colmap colmap_hi (.s((ACE != 0 && col_2 == 3'd4) ? ace_rgb : {tv_2a ? src[6] : src[7], src[6] & ~tv_2a, src_on}), .mode(col_2), .rgb(src_rgb));

reg       act_b = 1'b0;
reg       hs_b  = 1'b0, vs_b = 1'b0;
reg [8:0] ca = 9'd0, cb = 9'd0;         // a = predchozi, b = soucasny bod
reg [2:0] wa = 3'd0;                    // pocet petin, ktere patri bodu a

always @(posedge clk40) begin
   act_b <= act_a;
   hs_b  <= hs_a;
   vs_b  <= vs_a;
   cb    <= src_rgb;
   ca    <= cb;
   wa    <= (p < 4'd4) ? 3'd4 - p[2:0] : 3'd0;
end

// 3. stupen: (a * w + b * (5 - w)) / 5 se zaokrouhlenim, po slozkach
function [5:0] times(input [2:0] v, input [2:0] w);
   case (w)
      3'd1:    times = {3'd0, v};
      3'd2:    times = {2'd0, v, 1'b0};
      3'd3:    times = {2'd0, v, 1'b0} + {3'd0, v};
      3'd4:    times = {1'b0, v, 2'b00};
      3'd5:    times = {1'b0, v, 2'b00} + {3'd0, v};
      default: times = 6'd0;
   endcase
endfunction

function [2:0] fifth(input [5:0] s);    // s = 0..35
   fifth = (s < 6'd3)  ? 3'd0 : (s < 6'd8)  ? 3'd1 : (s < 6'd13) ? 3'd2 : (s < 6'd18) ? 3'd3 :
           (s < 6'd23) ? 3'd4 : (s < 6'd28) ? 3'd5 : (s < 6'd33) ? 3'd6 : 3'd7;
endfunction

function [2:0] mix(input [2:0] a, input [2:0] b, input [2:0] w);
   mix = fifth(times(a, w) + times(b, 3'd5 - w));
endfunction

reg       hs_c = 1'b0, vs_c = 1'b0;
reg [8:0] rgb_c = 9'd0;

always @(posedge clk40) begin
   hs_c  <= hs_b;
   vs_c  <= vs_b;
   rgb_c <= !act_b ? 9'd0 : { mix(ca[8:6], cb[8:6], wa), mix(ca[5:3], cb[5:3], wa), mix(ca[2:0], cb[2:0], wa) };
end

// 4. stupen: druhy radek dvojice (V_IMG je sudy, vc se meni jen v zatemneni radku) a OSD
wire second = vc[0] && (sl_2 != 2'b00);

// prusvitne pozadi OSD (kryti asi 85 %: jasna slozka obrazu prida 1 ze 7), stejne jako v PMD85_ZXUno.v
function [2:0] glass(input [2:0] c);
   glass = {2'b00, c[2]};
endfunction

function [2:0] shade(input [2:0] c, input sec, input blk);
   shade = !sec ? c : blk ? 3'd0 : c - {1'b0, c[2:1]};     // tlumeny: pul zaokrouhlene nahoru (7 -> 4)
endfunction

initial begin
   vga_r = 3'd0; vga_g = 3'd0; vga_b = 3'd0; vga_hs = 1'b0; vga_vs = 1'b0;
end

always @(posedge clk40) begin
   // OSD: bile pismo, pozadi prusvitne tmave modre
   vga_r  <= osd_in ? (osd_px ? 3'b111 : glass(rgb_c[8:6]))        : shade(rgb_c[8:6], second, sl_2[1]);
   vga_g  <= osd_in ? (osd_px ? 3'b111 : glass(rgb_c[5:3]))        : shade(rgb_c[5:3], second, sl_2[1]);
   vga_b  <= osd_in ? (osd_px ? 3'b111 : 3'd2 + glass(rgb_c[2:0])) : shade(rgb_c[2:0], second, sl_2[1]);
   vga_hs <= hs_c;
   vga_vs <= vs_c;
end

endmodule // fb_vga800
