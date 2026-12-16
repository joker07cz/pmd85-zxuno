// scandoubler.v - VGA scandoubler (upraveno pro PMD 85: sirka vzorku W, vsync zachycen na zacatku radku)
//
// Odvozeno z mist_scandoubler.vhd, verze upravena a z velke casti prepsana do Verilogu.
// Hlavicka predlohy:
//   scandoubler.vhd
//   Copyright (c) 2015 Till Harbaum <till@harbaum.org>
//   Migrated to VHDL by David Banks
//   This source file is free software: you can redistribute it and/or modify it under the terms of the GNU General
//   Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option)
//   any later version. This source file is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//   without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General
//   Public License for more details. You should have received a copy of the GNU General Public License along with
//   this program. If not, see <http://www.gnu.org/licenses/>.
//
// PMD 85 ma radek 1152 osc = 2304 vzorku clk_wr, pixel = 3 osc = 6 vzorku, hsync 72 osc.
// Vzorek je W bitu siroky (PMD: {F2, F1, pixel_on} - barvy se pocitaji az za scandoublerem).
//
//   clk_wr = clk_sysDouble 36.842 MHz  (capture)
//   clk_rd = 73.684 MHz in the scandoubled modes (DCM CLK2X of clk_wr, via BUFGMUX)
//
// The PMD 85 line is 1152 osc = exactly 2304 clk_wr cycles, and a pixel is a whole
// number of them (Video32 6, Video64 4, Grafik 3). The line is written once and read
// twice at exactly twice the rate, so every output line is 2304 clk_rd cycles long and
// every sample lasts one of them - the vertical edges cannot move from line to line.
// (Capture on an unrelated 50 MHz clock made them wander by 30 ns.)
//
// The two clocks are in phase (DCM deskew). The only signal that matters in time is
// the bank toggle: it changes on a rising edge of both and is taken half a clk_rd
// period later, on the falling edge, so it is always seen in the same cycle.
//
// In the 15 kHz mode clk_rd is 100 MHz and the outputs are not used.
//
// NUM/DEN = samples read per clk_rd cycle, for a read clock other than 2x clk_wr
// (the read clock must give a whole number of cycles per output line, e.g.
// 87.5 MHz with NUM = 16, DEN = 19).

`default_nettype none

module scandoubler #(
    parameter NUM = 1,
    parameter DEN = 1,
    parameter W   = 1
) (
    input  wire       clk_wr,           // clk_sysDouble
    input  wire       clk_rd,           // output clock

    input  wire [W-1:0] pixel_in,
    input  wire [1:0] h_offset,         // pixel read offset in samples (Video64 pipeline delay)
    input  wire       hsync_in,         // active low (SR_n)
    input  wire       vsync_in,         // active low (SS_n)

    output reg  [W-1:0] pixel_out,
    output reg        out_subline = 1'b0,  // 0=first pass (original), 1=second pass (repeat/scanline)
    output reg        hsync_out = 1'b1,    // active low, ~32 kHz
    output reg        vsync_out = 1'b1,
    output wire       blank_out
);

assign blank_out = 1'b0;

// radek: 1152 osc = 2304 vzorku. Vystupni hsync = 192 vzorku (2,6 us pri 31 kHz; vstupni hsync PMD je
// 144 vzorku = 1,95 us po zdvojeni; 192 je bezpecnejsi pro VGA monitory a zadni prah zustava 240 vzorku).
localparam [11:0] LINE_MAX = 12'd2303;
localparam [11:0] HS_MAX   = 12'd191;

// Line buffer: 2 x 4096 x W bit v blokove RAM (dvouportova, zapis clk_wr, cteni clk_rd).
// Blokova RAM se cte synchronne; registr pixel_out je jeji vystupni registr, takze latence
// je stejna jako driv (asynchronni cteni z distribuovane RAM + registr pixel_out).
(* ram_style = "block" *)
reg [W-1:0] sd_buffer [0:8191];

// ---------------------------------------------------------------------------
// Capture (clk_wr)
// ---------------------------------------------------------------------------
reg [W-1:0] px_r = {W{1'b0}};
reg        hs_r  = 1'b1, hs_rr = 1'b1;
reg        vs_r  = 1'b1;
reg        bank  = 1'b0;              // bank being written; toggles once per input line
reg [11:0] wcnt  = 12'd0;

always @(posedge clk_wr) begin
    px_r  <= pixel_in;
    hs_r  <= hsync_in;
    hs_rr <= hs_r;
    vs_r  <= vsync_in;

    if (hs_rr & ~hs_r) begin
        bank <= ~bank;
        wcnt <= 12'd0;
    end else
        wcnt <= wcnt + 12'd1;

    sd_buffer[{bank, wcnt}] <= px_r;
end

// ---------------------------------------------------------------------------
// Output (clk_rd): a new input line (bank toggled) starts the first pass, the end
// of the first pass starts the second one.
// ---------------------------------------------------------------------------
reg        bank_n = 1'b0;             // falling edge, see above
reg        bank1  = 1'b0, bank2 = 1'b0;
reg [11:0] rcnt  = 12'd0;
reg [5:0]  acc   = 6'd0;

wire newline = bank1 ^ bank2;
wire step    = (acc + NUM >= DEN);    // always 1 when NUM == DEN

always @(negedge clk_rd)
    bank_n <= bank;

always @(posedge clk_rd) begin
    bank1 <= bank_n;
    bank2 <= bank1;

    if (newline) begin
        rcnt        <= 12'd0;
        acc         <= 6'd0;
        out_subline <= 1'b0;
    end else if (step) begin
        acc <= acc + NUM - DEN;
        if (rcnt == LINE_MAX) begin
            rcnt        <= 12'd0;
            out_subline <= 1'b1;
        end else
            rcnt <= rcnt + 12'd1;
    end else
        acc <= acc + NUM;

    hsync_out <= (rcnt > HS_MAX);
    // vsync se meni jen na zacatku vystupniho radku (zarovnany s hsync), ne uprostred
    if (newline) vsync_out <= vs_r;
end

always @(posedge clk_rd)
    pixel_out <= sd_buffer[{~bank2, rcnt + {10'd0, h_offset}}];

endmodule
