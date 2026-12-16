`timescale 1ns / 1ps
`default_nettype none
// =============================================================================
// audio_dac.v  --  1st order delta-sigma outputs (left, right) for the beeper and the MIF 85
//
// The modulator input ("sum", 256 = full scale) is
//   * beeper only (mix = 0):   0 or 256 (beeper low / high),
//   * with MIF 85  (mix = 1):  beeper 0 or 64 + the SAA1099 level of that side (0..255), limited to 256.
//     The same proportion as in PMD85_MiSTer (beeper 0FFF against 3FC0 of the SAA1099): the beeper is
//     a quarter of the full scale of the sound card, which is a lot louder than anything the SAA1099
//     plays in practice.
//   * with Musica (mus_en = 1): beeper 0 or 64 + 48 for each of the three i8253 outputs that is high (0..144),
//     plus the SAA1099 if the MIF 85 is on as well, and then everything is halved (so that the sum does not
//     clip: at most (64 + 255 + 144) / 2). The weights of the Musica channels are a guess (equal 1-bit square
//     channels), the real board mixing is not known.
// The volume scales the sum in 6 dB steps (level = sum >> (8 - volume), 0 = off):
//
//   volume   0    1    2    3    4    5    6    7    8
//   level    0    2    4    8   16   32   64  128  256    (for sum = 256)
//   dB     off  -42  -36  -30  -24  -18  -12   -6    0
//
// Accumulator with the carry as output: the density of ones is level/256.
// The same principle as XAPP154 / dac.vhd (RC low-pass on the board), with a
// 9-bit input so that volume 8 gives a steady 1 like the plain beeper did.
//
// All inputs come from the clk_sys domain and are synchronised here (the SAA1099 level changes at most
// once per 8 MHz clock enable; a wrong sample of the bus in the 20 ns of a change is not audible).
// =============================================================================
module audio_dac (
    input  wire       clk,        // 50 MHz, free running
    input  wire       beeper,
    input  wire [3:0] volume,     // 0 = off, 1..8 in 6 dB steps
    input  wire       mix,        // 1 = MIF 85 connected
    input  wire       mus_en,     // 1 = Musica connected
    input  wire [2:0] mus,        // Musica: the three i8253 outputs (already 0 when off / paused)
    input  wire [7:0] mif_l,
    input  wire [7:0] mif_r,
    output reg        dac_l = 1'b0,
    output reg        dac_r = 1'b0
);

reg       beep_s0 = 1'b0, beep_s1 = 1'b0, mix_s0 = 1'b0, mix_s1 = 1'b0, me_s0 = 1'b0, me_s1 = 1'b0;
reg [2:0] mus_s0 = 3'd0, mus_s1 = 3'd0;
reg [3:0] vol_s0  = 4'd0, vol_s1  = 4'd0;
reg [7:0] ml_s0 = 8'd0, ml_s1 = 8'd0, mr_s0 = 8'd0, mr_s1 = 8'd0;
reg [8:0] level_l = 9'd0, level_r = 9'd0;
reg [7:0] acc_l   = 8'd0, acc_r   = 8'd0;

wire [8:0] base = !beep_s1 ? 9'd0 : (mix_s1 | me_s1) ? 9'd64 : 9'd256;
wire [7:0] mus_v = (mus_s1[0] ? 8'd48 : 8'd0) + (mus_s1[1] ? 8'd48 : 8'd0) + (mus_s1[2] ? 8'd48 : 8'd0);
reg  [8:0] mb = 9'd0;                                           // beeper + Musica, at most 208 (registered: shorter path)
wire [9:0] sum_l = {1'b0, mb} + {2'b00, ml_s1};
wire [9:0] sum_r = {1'b0, mb} + {2'b00, mr_s1};
wire       half  = mix_s1 & me_s1;                              // both cards: halve the sum
wire [9:0] hs_l  = half ? {1'b0, sum_l[9:1]} : sum_l;
wire [9:0] hs_r  = half ? {1'b0, sum_r[9:1]} : sum_r;
wire [8:0] lim_l = hs_l[9] | (hs_l[8] & |hs_l[7:0]) ? 9'd256 : hs_l[8:0];
wire [8:0] lim_r = hs_r[9] | (hs_r[8] & |hs_r[7:0]) ? 9'd256 : hs_r[8:0];

always @(posedge clk) begin
    mb <= base + {1'b0, mus_v};
    beep_s0 <= beeper;
    beep_s1 <= beep_s0;
    mix_s0  <= mix;
    mix_s1  <= mix_s0;
    me_s0   <= mus_en;
    me_s1   <= me_s0;
    mus_s0  <= mus;
    mus_s1  <= mus_s0;
    vol_s0  <= volume;           // changes only by keys
    vol_s1  <= vol_s0;
    ml_s0 <= mif_l;  ml_s1 <= ml_s0;
    mr_s0 <= mif_r;  mr_s1 <= mr_s0;

    level_l <= (vol_s1 == 4'd0) ? 9'd0 : lim_l >> (4'd8 - vol_s1);
    level_r <= (vol_s1 == 4'd0) ? 9'd0 : lim_r >> (4'd8 - vol_s1);

    {dac_l, acc_l} <= {1'b0, acc_l} + level_l;
    {dac_r, acc_r} <= {1'b0, acc_r} + level_r;
end

endmodule
