`default_nettype none
//------------------------------------------------------------------------------
// i8224 - generator hodin 8080 pro PMD 85 (jedny hodiny clk, zadne odvozene hodiny)
//
// Puvod: jadra PMD85 pro MiSTer (github.com/PetrM1/PMD85, rtl/i8224.v; predloha nema autorskou hlavicku), upraveno pro ZX-Uno.
//
// Oproti verzi z MiSTer: registr reset se nenacita na "posedge phi2", ale na clk
// s povolenim phi2_rise (= phi2 vzestupna hrana). Navic vystup ststb_n_nx = hodnota,
// kterou bude mit ststb_n po teto hrane clk (pro zachyceni hran ststb_n v i8228
// a v jadre bez odvozenych hodin).
//------------------------------------------------------------------------------
module i8224(
   output wire osc,        // oscilator output - same as clk
   output wire phi1,       // phi 1+2 = 8080 Clocks
   output wire phi2,
   output wire ststb_n,    // Status STB
   output wire ststb_n_nx, // ststb_n po nasledujici hrane clk (vyhled)
   output reg  reset,      // Reset output
   input  wire clk,        // clock input - instead of crystal used in real HW
   input  wire sync,       // z 8080, meni se na sestupne hrane clk
   input  wire resetin_n   // Reset in
);

reg [8:0] phi1reg = 9'b110000000;
reg [8:0] phi2reg = 9'b001111100;

assign osc     = clk;
assign phi1    = phi1reg[0];
assign phi2    = phi2reg[0];
assign ststb_n = ~( (phi1 & sync) | reset );

wire phi1_nx    = phi1reg[8];
wire phi2_nx    = phi2reg[8];
wire phi2_rise  = phi2_nx & ~phi2reg[0];
wire reset_nx   = phi2_rise ? ~resetin_n : reset;

assign ststb_n_nx = ~( (phi1_nx & sync) | reset_nx );

initial
begin
   reset = 1'b0;
end

always @(posedge clk)
begin
   phi1reg <= { phi1reg[7:0], phi1reg[8] };
   phi2reg <= { phi2reg[7:0], phi2reg[8] };
   if (phi2_rise)
      reset <= ~resetin_n;
end

endmodule //i8224
