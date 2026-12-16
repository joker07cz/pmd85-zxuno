`default_nettype none
//------------------------------------------------------------------------------
// sram_arbiter_pmd.v - RAM PMD 85 (64 kB) v externi SRAM AS7C34096A (512 kB, 10 ns)
//
// Zapojeni SRAM: registry v IOB, OE/CE SRAM trvale aktivni, FPGA smi
// budit datovou sbernici jen kolem zapisoveho pulzu).
//
// Cas: vse na clk (= clk_sys = osc), zadny prechod domen. Pristupova perioda ("okno")
// = 9 osc = jedna faze VIDEO (CPU fazi a video fazi jadro striduje, viz PMD85_core.v).
// Jadro da na zacatku okna puls slot (takt c0 = prvni takt po prepnuti VIDEO) a drzi
// adresu addr (CPU adresa nebo video adresa) po cele okno. Takty okna: c0..c8.
//
//   c0   addr_r <= addr (konec c0)                     -> adresa na pinech v c1
//   c1   SRAM data platna na pinech, din_r je vzorkuje na konci c1
//   c2   rdata <= din_r (konec c2)                     -> ram_rdata platne od c3 do c2 dalsiho okna
//   c4-6 zapis (jen okno VIDEO = 0): we = 1 -> wreq, dout_r <= wdata (posledni platna data)
//   c7   WE_n = 0, FPGA buzdi data (hiz_r = 0)        (jen pri wreq)
//   c8   WE_n = 1, data jeste drzi
//   c0'  hiz_r <= Hi-Z (uvolneni sbernice, cteni dalsiho okna zacne az v c1')
//
// CPU i video ctou 1 bajt v kazdem okne; CPU navic zapisuje, pokud jadro v c4..c6 drzi we.
// rdata se meni jen v c3 (jednou za okno), takze ho CPU i pixelBuffer vidi stabilni.
//
// Pozadi (framebuffery 800x600) dostava jen volne takty obrazovych oken (video = 1), kde CPU
// nikdy nezapisuje; okna CPU (video = 0) se proti fazi 1 nemeni.
//   c2   zapis prevzat: addr_r, dout_r <= pozadi (bg_wr_ack)
//   c4   WE_n = 0, FPGA budi data      c5  WE_n = 1, data drzi      c6  sbernice Hi-Z
//   c6   cteni A prevzato (bg_rd_ack), c7 cteni B prevzato
//   c8   bg_rdata <= A                 c0' bg_rdata <= B   (bg_rvalid v obou, 3. takt po ack)
//
// Color ACE (parametr ACE): v obrazovem okne se navic precte sousedni radek videoRAM (adresa ^ 40h
// = ~addr[6]); jen atributy F2/F1 jdou do rdata2 (platne od c4).
//   c1   addr_r <= addr ^ 40h (cteni primarniho bajtu je hotove)   c2  din_r vzorkuje soused
//   c3   rdata2 <= din_r[7:6]  (konec c3)
// Pred c2 (bg_wr_ack) je vzorek hotovy, takze se zadne pozadi nepotkava.
//
// Vsechny vystupy k SRAM i vstup dat jdou z/do registru v IOB.
//------------------------------------------------------------------------------

module sram_arbiter_pmd #(
   parameter ACE = 1
)
(
   input  wire        clk,          // clk_sys (= osc)

   input  wire        slot,         // 1 takt: c0 okna
   input  wire [15:0] addr,         // adresa RAM PMD
   input  wire  [7:0] wdata,
   input  wire        we,           // zapis (uroven)
   output reg   [7:0] rdata = 8'h00,
   output reg   [1:0] rdata2 = 2'b00,   // ACE: atributy sousedniho radku (jen v obrazovem okne)

   // pozadi (framebuffery); *_ack = 1 -> pozadavek je hranou na konci taktu prevzat
   input  wire        video,        // 1 = bezici okno patri videu
   input  wire        bg_wr_req,
   input  wire [18:0] bg_wr_addr,
   input  wire  [7:0] bg_wr_data,
   output wire        bg_wr_ack,
   input  wire        bg_rd_req,
   input  wire [18:0] bg_rd_addr,
   output wire        bg_rd_ack,
   output reg         bg_rvalid = 1'b0,
   output reg   [7:0] bg_rdata  = 8'h00,

   // SRAM
   output wire [18:0] sram_addr,
   inout  wire  [7:0] sram_data,
   output wire        sram_we_n
);

// pozice v okne (c0 = slot)
reg [8:0] ph = 9'd0;      // ph[k] = 1 v taktu ck
always @(posedge clk)
   ph <= { ph[7:0], slot };
wire c0 = slot;
wire c1 = ph[0];
wire c2 = ph[1];
wire c3 = ph[2];
wire c4 = ph[3];
wire c5 = ph[4];
wire c6 = ph[5];
wire c7 = ph[6];
wire c8 = ph[7];

reg bwr = 1'b0;           // probiha zapis pozadi
assign bg_wr_ack = video & c2 & bg_wr_req;
assign bg_rd_ack = video & (c6 | c7) & bg_rd_req;

reg wreq = 1'b0;

(* IOB = "TRUE" *) reg [18:0] addr_r = 19'h00000;
(* IOB = "TRUE" *) reg        we_n_r = 1'b1;
(* IOB = "TRUE" *) reg  [7:0] dout_r = 8'hFF;
(* IOB = "TRUE" *) reg  [7:0] din_r  = 8'h00;
// 8 samostatnych kopii rizeni tristate (1 = Hi-Z), aby sly do IOB
(* IOB = "TRUE", equivalent_register_removal = "no", keep = "true" *)
reg [7:0] hiz_r = 8'hFF;

assign sram_addr = addr_r;
assign sram_we_n = we_n_r;

genvar i;
generate
   for (i = 0; i < 8; i = i + 1) begin : data_pins
      assign sram_data[i] = hiz_r[i] ? 1'bz : dout_r[i];
   end
endgenerate

always @(posedge clk)
   din_r <= sram_data;

reg rd1 = 1'b0, rd2 = 1'b0;
always @(posedge clk) begin
   rd1       <= bg_rd_ack;
   rd2       <= rd1;
   bg_rvalid <= rd2;
   if (rd2) bg_rdata <= din_r;
end

always @(posedge clk)
begin
   if (c0) begin
      addr_r <= {3'b000, addr};
      hiz_r  <= 8'hFF;                // uvolneni po zapisu predchoziho okna
   end

   if (c2)
      rdata <= din_r;

   if (ACE) begin
      if (c1 & video)
         addr_r <= {3'b000, addr[15:7], ~addr[6], addr[5:0]};
      if (c3 & video)
         rdata2 <= din_r[7:6];
   end

   if (we) begin                      // jadro drzi we jen v c4..c6 okna VIDEO = 0
      wreq   <= 1'b1;
      dout_r <= wdata;
   end

   if (c7 & wreq) begin
      we_n_r <= 1'b0;
      hiz_r  <= 8'h00;
      wreq   <= 1'b0;
   end

   if (c8)
      we_n_r <= 1'b1;

   // ---- pozadi, jen v obrazovych oknech ----
   if (bg_wr_ack) begin
      addr_r <= bg_wr_addr;
      dout_r <= bg_wr_data;
      bwr    <= 1'b1;
   end
   if (c3 & bwr) begin
      we_n_r <= 1'b0;
      hiz_r  <= 8'h00;
   end
   if (c4 & bwr)
      we_n_r <= 1'b1;               // data drzi jeste jeden takt
   if (c5 & bwr) begin
      hiz_r <= 8'hFF;
      bwr   <= 1'b0;
   end
   if (bg_rd_ack)
      addr_r <= bg_rd_addr;
end

endmodule // sram_arbiter_pmd
