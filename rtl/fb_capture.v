`default_nettype none
//------------------------------------------------------------------------------
// fb_capture.v - zapis obrazu PMD do framebufferu v externi SRAM (pro 800x600)
//
// Bere bajt, ktery jadro prave nahrava do posuvneho registru (load), s jeho adresou
// ve videoRAM {radek, sloupec}. Uklada se cely bajt vcetne atributu F1/F2, barvy
// a blikani se pocitaji az pri zobrazeni (fb_vga800).
//
// Adresa v SRAM (19 bitu):  { 001, buffer[1:0], radek[7:0], sloupec[5:0] }
//   tri buffery po 16 kB od 10000h, 14000h a 18000h; z 64 sloupcu se plni 48
//
// Bajty prichazeji po jednom za 18 osc a arbitr zapisuje jeden v kazdem obrazovem
// okne (taky 18 osc), fronta proto neni potreba, staci jedno cekaci misto.
//
// Tri buffery: po poslednim radku obrazu se hotovy buffer ohlasi v done_buf
// a o takt pozdeji se pro zapis zvoli ten, ktery neni hotovy ani zrovna cteny (rd_buf).
// Ctenar smi prejit jen na done_buf. Vse na clk_sys.
//------------------------------------------------------------------------------

module fb_capture
(
   input  wire        clk,          // clk_sys (= osc)

   // z jadra
   input  wire        load,         // 1 takt: bajt videoRAM se nahrava do posuvneho registru
   input  wire        visible,      // ... a patri do obrazu 48 x 256
   input  wire [13:0] addr,         // {radek, sloupec}
   input  wire  [7:0] data,
   input  wire        vblank,       // 1 = snimkove zatemneni (r[14])

   // zapis do SRAM
   output reg         wr_req,
   output wire [18:0] wr_addr,
   output reg   [7:0] wr_data,
   input  wire        wr_ack,

   // buffery
   input  wire  [1:0] rd_buf,
   output reg   [1:0] done_buf,
   output reg         overflow      // bajt se ztratil (jen pro simulaci)
);

reg [13:0] a_r = 14'd0;
reg  [1:0] wr_buf = 2'd1;
reg        vb_1 = 1'b0, swap_pend = 1'b0, pick = 1'b0;

initial begin
   wr_req   = 1'b0;
   wr_data  = 8'h00;
   done_buf = 2'd0;
   overflow = 1'b0;
end

wire take = load & visible;

always @(posedge clk) begin
   if (take) begin
      a_r     <= addr;
      wr_data <= data;
      wr_req  <= 1'b1;
      if (wr_req & ~wr_ack) overflow <= 1'b1;
   end
   else if (wr_ack)
      wr_req <= 1'b0;
end

always @(posedge clk) begin
   vb_1 <= vblank;
   pick <= 1'b0;

   if (vblank & ~vb_1)
      swap_pend <= 1'b1;
   else if (swap_pend & ~wr_req) begin
      swap_pend <= 1'b0;
      done_buf  <= wr_buf;
      pick      <= 1'b1;
   end

   if (pick)
      wr_buf <= (done_buf != 2'd0 && rd_buf != 2'd0) ? 2'd0 :
                (done_buf != 2'd1 && rd_buf != 2'd1) ? 2'd1 : 2'd2;
end

assign wr_addr = {3'b001, wr_buf, a_r};

endmodule // fb_capture
