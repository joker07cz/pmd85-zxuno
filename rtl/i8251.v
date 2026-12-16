// Nahrada za rtl/i8251.v z jadra PMD85 pro MiSTer (github.com/PetrM1/PMD85), napsana znovu pro jedny hodiny clk.
// Hlavicka predlohy:
//
// *******************************************************
// Verilog implementation of MHB8251 - clone of i8251
// 2022 Petr Mrzena
//
// Please note - only Async mode is implemented

`default_nettype none
//------------------------------------------------------------------------------
// i8251 (MHB8251) - USART na interface boardu PMD 85, jen asynchronni rezim
//
// Vse bezi na jedny hodiny clk. TxC a RxC nejsou hodiny, ale vstupy, u kterych se na clk
// hledaji hrany (vysilac se posouva na sestupne hrane TxC, prijimac vzorkuje na vzestupne
// hrane RxC). Nahrada i8251.v z jadra PetrM1/PMD85 (to ma hodiny z logiky).
//
// Chovani podle datasheetu, na kterem zavisi PMD:
//  * po resetu se ceka instrukce rezimu, pak povely; povel s bitem 6 (IR) vrati cekani na rezim;
//  * RxRDY muze vzniknout jen s povolenym prijimacem (RxE) - monitor pri nem prestane cist klavesnici;
//  * status bit 7 = DSR (= signal z magnetofonu, monitor 2A/3 ho demoduluje programove);
//  * status bit 0 = prazdny vysilaci registr (bez ohledu na TxEN a CTS).
// Synchronni rezim neni: instrukce rezimu s B = 00 a synchronizacni znaky se prijmou, ale
// vysila a prijima se jako v rezimu 1x.
//------------------------------------------------------------------------------
module i8251
(
   input  wire       clk,
   input  wire       reset,
   input  wire       cs_n,
   input  wire       rd_n,
   input  wire       wr_n,
   input  wire       cd,          // 1 = povel/status, 0 = data
   input  wire [7:0] din,
   output wire [7:0] dout,

   input  wire       rxd,
   input  wire       rxc,
   output wire       txd,
   input  wire       txc,

   input  wire       dsr_n,
   output wire       dtr_n,
   input  wire       cts_n,
   output wire       rts_n
);

localparam [1:0] W_MODE = 2'd0, W_SYNC1 = 2'd1, W_SYNC2 = 2'd2, W_CMD = 2'd3;
localparam [2:0] S_IDLE = 3'd0, S_START = 3'd1, S_DATA = 3'd2, S_PARITY = 3'd3, S_STOP = 3'd4;

//------------------------------------------------------------------------------
// registry
//------------------------------------------------------------------------------
reg [1:0] wstate = W_MODE;
reg [7:0] mode   = 8'h00;     // S1 S0 EP PEN L1 L0 B1 B0
reg       c_txen = 1'b0, c_dtr = 1'b0, c_rxe = 1'b0, c_sbrk = 1'b0, c_rts = 1'b0;
reg       int_reset = 1'b0;   // 1 takt po povelu IR

wire [3:0] nbits    = 4'd5 + {2'b00, mode[3:2]};                 // 5..8 datovych bitu
wire       pen      = mode[4];
wire       even     = mode[5];
// pocet taktu TxC/RxC na jeden bit
wire [7:0] factor   = (mode[1:0] == 2'b10) ? 8'd16 : (mode[1:0] == 2'b11) ? 8'd64 : 8'd1;
// delka stop bitu: 1 / 1,5 / 2 bity
wire [7:0] stop_len = (mode[7:6] == 2'b10) ? factor + {1'b0, factor[7:1]} :
                      (mode[7:6] == 2'b11) ? {factor[6:0], 1'b0} : factor;

//------------------------------------------------------------------------------
// sbernice: zapis i cteni se provede na konci impulsu (do te doby jsou data platna)
//------------------------------------------------------------------------------
wire       wr = ~cs_n & ~wr_n;
wire       rd = ~cs_n & ~rd_n;
reg        wr_q = 1'b0, rd_q = 1'b0;
reg        cd_q = 1'b0;
reg [7:0]  din_q = 8'h00;

always @(posedge clk) begin
   wr_q <= wr;
   rd_q <= rd;
   if (wr | rd) cd_q <= cd;
   if (wr)      din_q <= din;
end

wire wr_end    = wr_q & ~wr;
wire cmd_write = wr_end &  cd_q;
wire dat_write = wr_end & ~cd_q;
wire dat_read  = rd_q & ~rd & ~cd_q;
wire err_reset = cmd_write & (wstate == W_CMD) & din_q[4];

wire rst = reset | int_reset;

always @(posedge clk) begin
   int_reset <= 1'b0;
   if (rst) begin
      wstate <= W_MODE;
      c_txen <= 1'b0;  c_dtr <= 1'b0;  c_rxe <= 1'b0;  c_sbrk <= 1'b0;  c_rts <= 1'b0;
   end
   else if (cmd_write) begin
      case (wstate)
         W_MODE: begin
            mode   <= din_q;
            wstate <= (din_q[1:0] == 2'b00) ? W_SYNC1 : W_CMD;
         end
         W_SYNC1: wstate <= mode[7] ? W_CMD : W_SYNC2;     // mode[7] = jen jeden synchronizacni znak
         W_SYNC2: wstate <= W_CMD;
         default: begin
            c_txen <= din_q[0];
            c_dtr  <= din_q[1];
            c_rxe  <= din_q[2];
            c_sbrk <= din_q[3];
            c_rts  <= din_q[5];
            if (din_q[6]) int_reset <= 1'b1;
         end
      endcase
   end
end

assign dtr_n = ~c_dtr;
assign rts_n = ~c_rts;

//------------------------------------------------------------------------------
// synchronizace vstupu a hrany hodin
//------------------------------------------------------------------------------
reg [1:0] dsr_s = 2'b00, rxd_s = 2'b11;
reg       txc_q = 1'b0, rxc_q = 1'b0;

always @(posedge clk) begin
   dsr_s <= {dsr_s[0], ~dsr_n};
   rxd_s <= {rxd_s[0], rxd};
   txc_q <= txc;
   rxc_q <= rxc;
end

wire txc_fall = txc_q & ~txc;
wire rxc_rise = ~rxc_q & rxc;

//------------------------------------------------------------------------------
// vysilac
//------------------------------------------------------------------------------
reg [7:0] tx_buf   = 8'h00;
reg       tx_full  = 1'b0;
reg [2:0] tx_state = S_IDLE;
reg [7:0] tx_shift = 8'h00;
reg [3:0] tx_bit   = 4'd0;
reg [7:0] tx_cnt   = 8'd0;
reg       tx_par   = 1'b0;
reg       tx_line  = 1'b1;

always @(posedge clk) begin
   if (rst) begin
      tx_state <= S_IDLE;
      tx_full  <= 1'b0;
      tx_line  <= 1'b1;
   end
   else begin
      if (txc_fall) begin
         if (tx_state != S_IDLE && tx_cnt != 8'd0)
            tx_cnt <= tx_cnt - 8'd1;
         else begin
            case (tx_state)
               S_START: begin
                  tx_state <= S_DATA;
                  tx_line  <= tx_shift[0];
                  tx_par   <= tx_shift[0] ^ ~even;
                  tx_shift <= {1'b0, tx_shift[7:1]};
                  tx_bit   <= nbits - 4'd1;
                  tx_cnt   <= factor - 8'd1;
               end
               S_DATA: begin
                  if (tx_bit != 4'd0) begin
                     tx_line  <= tx_shift[0];
                     tx_par   <= tx_par ^ tx_shift[0];
                     tx_shift <= {1'b0, tx_shift[7:1]};
                     tx_bit   <= tx_bit - 4'd1;
                     tx_cnt   <= factor - 8'd1;
                  end else if (pen) begin
                     tx_state <= S_PARITY;
                     tx_line  <= tx_par;
                     tx_cnt   <= factor - 8'd1;
                  end else begin
                     tx_state <= S_STOP;
                     tx_line  <= 1'b1;
                     tx_cnt   <= stop_len - 8'd1;
                  end
               end
               S_PARITY: begin
                  tx_state <= S_STOP;
                  tx_line  <= 1'b1;
                  tx_cnt   <= stop_len - 8'd1;
               end
               default: begin       // S_IDLE, nebo konec stop bitu: hned dalsi znak
                  if (tx_full & c_txen & ~cts_n) begin
                     tx_state <= S_START;
                     tx_line  <= 1'b0;
                     tx_shift <= tx_buf;
                     tx_full  <= 1'b0;
                     tx_cnt   <= factor - 8'd1;
                  end else begin
                     tx_state <= S_IDLE;
                     tx_line  <= 1'b1;
                  end
               end
            endcase
         end
      end
      if (dat_write) begin
         tx_buf  <= din_q;
         tx_full <= 1'b1;
      end
   end
end

assign txd = c_sbrk ? 1'b0 : tx_line;

//------------------------------------------------------------------------------
// prijimac
//------------------------------------------------------------------------------
reg [2:0] rx_state = S_IDLE;
reg [7:0] rx_shift = 8'h00;
reg [7:0] rx_buf   = 8'h00;
reg [3:0] rx_bit   = 4'd0;
reg [7:0] rx_cnt   = 8'd0;
reg       rx_par   = 1'b0;
reg       rx_mark  = 1'b0;     // linka uz byla v klidu (1): start bit je az sestup
reg       rx_ready = 1'b0;
reg       pe = 1'b0, oe = 1'b0, fe = 1'b0;

always @(posedge clk) begin
   if (dat_read)  rx_ready <= 1'b0;
   if (err_reset) begin pe <= 1'b0; oe <= 1'b0; fe <= 1'b0; end

   if (rst) begin
      rx_state <= S_IDLE;
      rx_mark  <= 1'b0;
      rx_buf   <= 8'h00;
      rx_ready <= 1'b0;
      pe <= 1'b0; oe <= 1'b0; fe <= 1'b0;
   end
   else if (rxc_rise) begin
      if (rxd_s[1]) rx_mark <= 1'b1;
      if (rx_state != S_IDLE && rx_cnt != 8'd0)
         rx_cnt <= rx_cnt - 8'd1;
      else begin
         case (rx_state)
            S_IDLE: if (rx_mark & ~rxd_s[1]) begin
               rx_mark  <= 1'b0;
               rx_shift <= 8'h00;
               rx_bit   <= nbits - 4'd1;
               rx_par   <= ~even;
               if (factor == 8'd1) begin
                  rx_state <= S_DATA;
                  rx_cnt   <= 8'd0;
               end else begin
                  rx_state <= S_START;
                  rx_cnt   <= {1'b0, factor[7:1]} - 8'd1;     // do stredu start bitu
               end
            end
            S_START: begin
               rx_state <= rxd_s[1] ? S_IDLE : S_DATA;
               rx_cnt   <= factor - 8'd1;
            end
            S_DATA: begin
               rx_shift <= {rxd_s[1], rx_shift[7:1]};
               rx_par   <= rx_par ^ rxd_s[1];
               rx_cnt   <= factor - 8'd1;
               if (rx_bit == 4'd0) rx_state <= pen ? S_PARITY : S_STOP;
               else                rx_bit   <= rx_bit - 4'd1;
            end
            S_PARITY: begin
               if (rxd_s[1] != rx_par) pe <= 1'b1;
               rx_state <= S_STOP;
               rx_cnt   <= factor - 8'd1;
            end
            default: begin          // S_STOP
               rx_state <= S_IDLE;
               if (c_rxe) begin
                  rx_buf   <= rx_shift >> (4'd8 - nbits);
                  rx_ready <= 1'b1;
                  if (~rxd_s[1]) fe <= 1'b1;
                  if (rx_ready)  oe <= 1'b1;
               end
            end
         endcase
      end
   end

   if (~c_rxe) rx_ready <= 1'b0;
end

//------------------------------------------------------------------------------
// cteni
//------------------------------------------------------------------------------
wire       tx_empty = ~tx_full & (tx_state == S_IDLE);
wire [7:0] status   = { dsr_s[1], 1'b0, fe, oe, pe, tx_empty, rx_ready, ~tx_full };

assign dout = cd ? status : rx_buf;

endmodule // i8251
