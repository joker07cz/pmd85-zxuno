`default_nettype none
//------------------------------------------------------------------------------
// i8228 - systemovy radic 8080 pro PMD 85 (jedny hodiny clk, zadne odvozene hodiny)
//
// Puvod: jadra PMD85 pro MiSTer (github.com/PetrM1/PMD85, rtl/i8228.v; predloha nema autorskou hlavicku),
// upraveno pro ZX-Uno.
//
// Oproti predloze: stav CPU (status) se nezapisuje na "negedge ststb_n", ale na clk
// pri zjistene sestupne hrane ststb_n (hrana se zjisti porovnanim hodnoty po minule
// hrane clk, st_q, s vyhledem ststb_n_nx pro nasledujici hranu).
// busen_n: zapojuje se na hlda; originalni jadro MiSTer pro PMD ho nepouziva
// (v jadre PMD85 se pripoji na 0).
//------------------------------------------------------------------------------
module i8228(
   input  wire       clk,
   output wire       memr_n,            // Memory Read
   output wire       memw_n,            // Memory Write
   output wire       ior_n,             // IO Read
   output wire       iow_n,             // IO Write
   output wire       inta_n,            // Interrupt Acknowledge
   input  wire [7:0] databus_from_cpu,  // from CPU to 8228
   output wire [7:0] databus_to_cpu,    // from 8228 to CPU
   output wire [7:0] databus_from_8228, // from 8228 to peripherials
   input  wire [7:0] databus_to_8228,   // from 8228 to peripherials
   input  wire       busen_n,           // Bus Enable Input
   input  wire       ststb_n_nx,        // Status Strobe from 8224 po nasledujici hrane clk
   input  wire       dbin,              // Data Bus In Control from 8080
   input  wire       wr_n,              // WR from 8080
   input  wire       hlda,              // Hold Acknowledge from 8080

   // this is not present on original chip - instead if you need one level interrupt you were suppose to put 12V on inta_n pin.
   // This is replacement of this behavior
   input  wire       inta_12V
);

reg [7:0] status = 8'd0; // CPU status
reg       st_q   = 1'b1; // ststb_n po minule hrane clk

/*
D0 reading interrupt command, D1 reading (low = writing), D2 accessing stack, D3 halted,
D4 writing to an output port, D5 first byte of an instruction, D6 reading from an input port,
D7 reading data from memory
*/

wire memr = ( ~status[0] &  status[1]              & ~status[3] & ~status[4] & ~status[6] &  status[7] );
wire memw = ( ~status[0] & ~status[1]              & ~status[3] & ~status[4] & ~status[6] & ~status[7] );
wire ior  = ( ~status[0] &  status[1] & ~status[2] & ~status[3] & ~status[4] &  status[6] & ~status[7] );
wire iow  = ( ~status[0] & ~status[1] & ~status[2] & ~status[3] &  status[4] & ~status[6] & ~status[7] );
wire inta = ( status[0] );

assign memr_n            = ~( ~busen_n & memr );
assign memw_n            = ~( ~busen_n & ~wr_n & memw );
assign ior_n             = ~( ~busen_n & ior );
assign iow_n             = ~( ~busen_n & ~wr_n & iow );
assign inta_n            = ~( dbin & inta );
assign databus_to_cpu    = (inta & inta_12V) ? 8'hFF : databus_to_8228; // RST 7 or system bus
assign databus_from_8228 = databus_from_cpu;

always @(posedge clk)
begin
   st_q <= ststb_n_nx;
   if (st_q & ~ststb_n_nx)       // sestupna hrana ststb_n
      status <= databus_from_cpu;
end

endmodule // i8228
