// Prevzato z jadra PMD85 pro MiSTer (github.com/PetrM1/PMD85, rtl/saa1099.sv), prepsano do Verilogu-2001.
// Hlavicka predlohy:

//============================================================================
// 
//  SAA1099 sound generator
//  Copyright (C) 2016 Sorgelig
//
//  Based on SAA1099.v code from Miguel Angel Rodriguez Jodar
//  Based on SAASound code  from Dave Hooper
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================

`timescale 1ns / 1ps
`default_nettype none
// =============================================================================
// saa1099.v  --  SAA1099 (zvukovy cip MIF 85), stereo
//
// Vzorek po vzorku shodny s rtl/saa1099.sv z jadra PMD85_MiSTer (Sorgelig, podle SAA1099.v
// M. A. Rodrigueze Jodara a SAASound Davea Hoopera), GPL. Jen prepis do Verilogu-2001 (XST nezna
// pole na portech): registry, generatory tonu a sumu, obalka, michani.
//
// Rozdily proti predloze (nemeni vystup):
//   * amplitudy 0 a 1 nemaji obalku (v predloze envreg = 0, tedy obalka trvale vypnuta), jen kanal 2
//     kazde trojice ma generator obalky;
//   * vystupni michac nasobi 91 v DSP48 (ve predloze obycejny nasobicka).
//
// ce = hodinovy puls 8 MHz (SAA1099 na MIF 85 ma 8 MHz; jadro PMD85_MiSTer dava clk_sys / 2).
// =============================================================================
module saa1099 (
    input  wire       clk_sys,
    input  wire       ce,
    input  wire       rst_n,
    input  wire       cs_n,
    input  wire       a0,         // 1 = adresa, 0 = data
    input  wire       wr_n,
    input  wire [7:0] din,
    output wire [7:0] out_l,
    output wire [7:0] out_r
);

reg [7:0] amplit0, amplit1, amplit2, amplit3, amplit4, amplit5;
reg [7:0] freq0, freq1, freq2, freq3, freq4, freq5;
reg [7:0] oct10, oct32, oct54;
reg [7:0] freqenable, noiseenable, noisegen;
reg [7:0] envelope0, envelope1;
reg [7:0] ctrl;

reg [4:0] addr;
wire      rst = ~rst_n | ctrl[1];
reg       wr;
reg       old_wr;

always @(posedge clk_sys) begin
    old_wr <= wr_n;
    wr <= 1'b0;
    if (~rst_n) begin
        addr <= 5'd0;
        {amplit0, amplit1, amplit2, amplit3, amplit4, amplit5} <= 48'd0;
        {freq0, freq1, freq2, freq3, freq4, freq5} <= 48'd0;
        {oct10, oct32, oct54} <= 24'd0;
        {freqenable, noiseenable, noisegen} <= 24'd0;
        {envelope0, envelope1} <= 16'd0;
        ctrl <= 8'd0;
    end else if (!cs_n & old_wr & !wr_n) begin
        wr <= 1'b1;
        if (a0) addr <= din[4:0];
        else begin
            case (addr)
                5'h00: amplit0 <= din;
                5'h01: amplit1 <= din;
                5'h02: amplit2 <= din;
                5'h03: amplit3 <= din;
                5'h04: amplit4 <= din;
                5'h05: amplit5 <= din;

                5'h08: freq0 <= din;
                5'h09: freq1 <= din;
                5'h0A: freq2 <= din;
                5'h0B: freq3 <= din;
                5'h0C: freq4 <= din;
                5'h0D: freq5 <= din;

                5'h10: oct10 <= din;
                5'h11: oct32 <= din;
                5'h12: oct54 <= din;

                5'h14: freqenable  <= din;
                5'h15: noiseenable <= din;
                5'h16: noisegen    <= din;

                5'h18: envelope0 <= din;
                5'h19: envelope1 <= din;

                5'h1C: ctrl <= din;
                default: ;
            endcase
        end
    end
end

// spolecny predelic taktu ce (nulovany spolu s generatory)
reg  [7:0] pre = 8'd0;
always @(posedge clk_sys)
    if (rst) pre <= 8'd0;
    else if (ce) pre <= pre + 8'd1;
wire [8:1] ones = {&pre[7:0], &pre[6:0], &pre[5:0], &pre[4:0], &pre[3:0], &pre[2:0], &pre[1:0], pre[0]};

wire [21:0] out0, out1;

saa1099_triplet top (
    .rst(rst), .clk_sys(clk_sys), .ce(ce), .ones(ones),
    .vol({amplit0, amplit1, amplit2}),
    .env(envelope0),
    .freq({freq0, freq1, freq2}),
    .octave({oct10[2:0], oct10[6:4], oct32[2:0]}),
    .freq_en(freqenable[2:0]),
    .noise_en(noiseenable[2:0]),
    .noise_freq(noisegen[1:0]),
    .wr_addr(wr &  a0 & (din[4:0] == 5'h18)),
    .wr_data(wr & !a0 & (addr == 5'h18)),
    .out(out0)
);

saa1099_triplet bottom (
    .rst(rst), .clk_sys(clk_sys), .ce(ce), .ones(ones),
    .vol({amplit3, amplit4, amplit5}),
    .env(envelope1),
    .freq({freq3, freq4, freq5}),
    .octave({oct32[6:4], oct54[2:0], oct54[6:4]}),
    .freq_en(freqenable[5:3]),
    .noise_en(noiseenable[5:3]),
    .noise_freq(noisegen[5:4]),
    .wr_addr(wr &  a0 & (din[4:0] == 5'h19)),
    .wr_data(wr & !a0 & (addr == 5'h19)),
    .out(out1)
);

saa1099_output_mixer outmix_l (.clk_sys(clk_sys), .ce(ce), .en(ctrl[0]), .in0(out0[10:0]),  .in1(out1[10:0]),  .out(out_l));
saa1099_output_mixer outmix_r (.clk_sys(clk_sys), .ce(ce), .en(ctrl[0]), .in0(out0[21:11]), .in1(out1[21:11]), .out(out_r));

endmodule

/////////////////////////////////////////////////////////////////////////////////
// Tri kanaly: 3 generatory tonu (prvni a druhy davaji impulsy sumu a obalce), sum, 3 zesilovace.
// Poradi ve vektorech: kanal 0 = nejvyssi bity (jako '{a, b, c} v predloze).
module saa1099_triplet (
    input  wire        rst,
    input  wire        clk_sys,
    input  wire        ce,
    input  wire  [8:1] ones,
    input  wire [23:0] vol,        // {vol0, vol1, vol2}
    input  wire  [7:0] env,
    input  wire [23:0] freq,       // {freq0, freq1, freq2}
    input  wire  [8:0] octave,     // {oct0, oct1, oct2}
    input  wire  [2:0] freq_en,
    input  wire  [2:0] noise_en,
    input  wire  [1:0] noise_freq,
    input  wire        wr_addr,
    input  wire        wr_data,
    output wire [21:0] out
);

wire        tone0, tone1, tone2, noise;
wire        pulse_noise, pulse_envelope;
wire [17:0] out0, out1, out2;

saa1099_tone  freq_gen0 (.rst(rst), .clk_sys(clk_sys), .ce(ce), .ones(ones), .out(tone0), .octave(octave[8:6]), .freq(freq[23:16]), .pulse(pulse_noise));
saa1099_tone  freq_gen1 (.rst(rst), .clk_sys(clk_sys), .ce(ce), .ones(ones), .out(tone1), .octave(octave[5:3]), .freq(freq[15:8]),  .pulse(pulse_envelope));
saa1099_tone  freq_gen2 (.rst(rst), .clk_sys(clk_sys), .ce(ce), .ones(ones), .out(tone2), .octave(octave[2:0]), .freq(freq[7:0]),   .pulse());
saa1099_noise noise_gen (.rst(rst), .clk_sys(clk_sys), .ce(ce), .pulse_noise(pulse_noise), .noise_freq(noise_freq), .out(noise));

saa1099_amp #(.ENV(0)) amp0 (.rst(rst), .clk_sys(clk_sys), .envreg(8'd0), .mixmode({noise_en[0], freq_en[0]}), .tone(tone0), .noise(noise),
                              .wr_addr(wr_addr), .wr_data(wr_data), .pulse_envelope(pulse_envelope), .vol(vol[23:16]), .out(out0));
saa1099_amp #(.ENV(0)) amp1 (.rst(rst), .clk_sys(clk_sys), .envreg(8'd0), .mixmode({noise_en[1], freq_en[1]}), .tone(tone1), .noise(noise),
                              .wr_addr(wr_addr), .wr_data(wr_data), .pulse_envelope(pulse_envelope), .vol(vol[15:8]),  .out(out1));
saa1099_amp #(.ENV(1)) amp2 (.rst(rst), .clk_sys(clk_sys), .envreg(env),  .mixmode({noise_en[2], freq_en[2]}), .tone(tone2), .noise(noise),
                              .wr_addr(wr_addr), .wr_data(wr_data), .pulse_envelope(pulse_envelope), .vol(vol[7:0]),   .out(out2));

assign out[10:0]  = {2'b00, out0[8:0]}  + {2'b00, out1[8:0]}  + {2'b00, out2[8:0]};
assign out[21:11] = {2'b00, out0[17:9]} + {2'b00, out1[17:9]} + {2'b00, out2[17:9]};

endmodule

/////////////////////////////////////////////////////////////////////////////////
module saa1099_tone (
    input  wire       rst,
    input  wire       clk_sys,
    input  wire       ce,
    input  wire [8:1] ones,      // ones[k] = 1, kdyz poslednich k taktu ce je cislo delitele 2^k (spolecny predeliC)
    input  wire [2:0] octave,
    input  wire [7:0] freq,
    output reg        out,
    output reg        pulse
);

// Predloha pocita (511 - freq) << (8 - octave) taktu ce kazdou pulperiodu v 17bitovem citaci. Tady je to
// totez rozlozene na spolecny predelic (kazdy 2^(8-octave). takt ce) a 9bitovy citac (511 - freq) techto taktu.
// Vystup je shodny, dokud se oktava generatoru nemeni mezi dvema resety (zapis ctrl[1] / rst_n); pri zmene
// oktavy za behu se prvni pulperioda po ni lisi o zlomek.
wire       tick = ones[4'd8 - {1'b0, octave}];
wire [8:0] load = {1'b1, ~freq};                 // 511 - freq
reg  [8:0] count;

always @(posedge clk_sys) begin
    pulse <= 1'b0;
    if (rst) begin
        count <= load;
        out   <= 1'b0;
    end else if (ce && tick) begin
        if (count == 9'd1) begin
            count <= load;
            pulse <= 1'b1;
            out   <= ~out;
        end else begin
            count <= count - 9'd1;
        end
    end
end

endmodule

/////////////////////////////////////////////////////////////////////////////////
module saa1099_noise (
    input  wire       rst,
    input  wire       clk_sys,
    input  wire       ce,
    input  wire       pulse_noise,
    input  wire [1:0] noise_freq,
    output wire       out
);

reg  [16:0] lfsr = 17'd0;
wire [16:0] new_lfsr = {(lfsr[0] ^ lfsr[2] ^ (lfsr == 17'd0)), lfsr[16:1]};
wire [10:0] fcount = (11'd256 << noise_freq) - 11'd1;
reg  [10:0] count;

always @(posedge clk_sys) begin
    if (rst) begin
        count <= fcount;
    end else if (noise_freq != 2'd3) begin
        if (ce) begin
            if (count == 11'd0) begin
                count <= fcount;
                lfsr  <= new_lfsr;
            end else begin
                count <= count - 11'd1;
            end
        end
    end else if (pulse_noise) begin
        lfsr <= new_lfsr;
    end
end

assign out = lfsr[0];

endmodule

/////////////////////////////////////////////////////////////////////////////////
// Zesilovac jednoho kanalu s volitelnou obalkou (ENV = 1 jen u kanalu 2 kazde trojice)
module saa1099_amp #(
    parameter ENV = 1
) (
    input  wire        rst,
    input  wire        clk_sys,
    input  wire  [7:0] envreg,
    input  wire  [1:0] mixmode,
    input  wire        tone,
    input  wire        noise,
    input  wire        wr_addr,
    input  wire        wr_data,
    input  wire        pulse_envelope,
    input  wire  [7:0] vol,
    output reg  [17:0] out
);

wire       resolution = envreg[4];
wire       enable     = (ENV != 0) && envreg[7];

reg  [2:0] shape = 3'd0;
reg        stereo = 1'b0;
reg  [3:0] counter = 4'd0;
reg        phase = 1'b0;
reg        clock = 1'b0;
reg        new_data = 1'b0;
wire [3:0] mask = {3'b000, resolution};

// fazy obalky pro tvar: 0,0,0,0,1,1,0,0
function phases(input [2:0] s);
    phases = (s == 3'd4) || (s == 3'd5);
endfunction

// nr. urovne (0 = 0, 1 = 15, 2 = 15 - cnt, 3 = cnt) podle {tvar, faze}
function [1:0] envmode(input [2:0] s, input p);
    case (s)
        3'd0: envmode = 2'd0;
        3'd1: envmode = 2'd1;
        3'd2: envmode = p ? 2'd0 : 2'd2;
        3'd3: envmode = p ? 2'd0 : 2'd2;
        3'd4: envmode = p ? 2'd2 : 2'd3;
        3'd5: envmode = p ? 2'd2 : 2'd3;
        3'd6: envmode = p ? 2'd0 : 2'd3;
        default: envmode = p ? 2'd0 : 2'd3;
    endcase
endfunction

generate if (ENV != 0) begin : g_env
    always @(posedge clk_sys) begin
        if (rst | ~enable) begin
            new_data <= 1'b0;
            stereo   <= envreg[0];
            shape    <= envreg[3:1];
            clock    <= envreg[5];
            phase    <= 1'b0;
            counter  <= 4'd0;
        end else begin
            if (wr_data) new_data <= 1'b1;
            if (clock ? wr_addr : pulse_envelope) begin   // impuls z vnitrnich nebo vnejsich hodin
                counter <= counter + {3'b000, resolution} + 4'd1;
                if ((counter | mask) == 4'd15) begin
                    if (phase >= phases(shape)) begin
                        if (~shape[0]) counter <= 4'd15;
                        if (new_data | shape[0]) begin    // v bode (3) nebo (4) a cekaji nova data: nacist
                            new_data <= 1'b0;
                            stereo   <= envreg[0];
                            shape    <= envreg[3:1];
                            clock    <= envreg[5];
                            phase    <= 1'b0;
                            if (new_data) counter <= 4'd0;
                        end
                    end else begin
                        phase <= 1'b1;
                    end
                end
            end
        end
    end
end endgenerate

wire [1:0] em     = envmode(shape, phase);
wire [3:0] lvl    = (em == 2'd0) ? 4'd0 : (em == 2'd1) ? 4'd15 : (em == 2'd2) ? (4'd15 - counter) : counter;
wire [3:0] env_l  = lvl & ~mask;
wire [3:0] env_r  = stereo ? (4'd15 & ~mask) - env_l : env_l;   // bit 0 registru obalky obraci tvar

reg  [1:0] outmix;
always @(*) begin
    case (mixmode)
        2'd0: outmix = 2'b00;
        2'd1: outmix = {tone, 1'b0};
        2'd2: outmix = {noise, 1'b0};
        default: outmix = {tone & ~noise, tone & noise};
    endcase
end

wire [8:0] vol_mix_l = {vol[3:1], vol[0] & ~enable, 5'b00000} >> outmix[0];
wire [8:0] vol_mix_r = {vol[7:5], vol[4] & ~enable, 5'b00000} >> outmix[0];
wire [8:0] env_out_l, env_out_r;
saa1099_mul_env mod_l (.vol(vol_mix_l[8:4]), .env(env_l), .out(env_out_l));
saa1099_mul_env mod_r (.vol(vol_mix_r[8:4]), .env(env_r), .out(env_out_r));

always @(*) begin
    case ({enable, outmix})
        3'b100, 3'b101: out = {env_out_r, env_out_l};
        3'b001, 3'b010: out = {vol_mix_r, vol_mix_l};
        default:        out = 18'd0;
    endcase
end

endmodule

/////////////////////////////////////////////////////////////////////////////////
module saa1099_mul_env (
    input  wire [4:0] vol,
    input  wire [3:0] env,
    output wire [8:0] out
);

assign out = (env[0] ? {4'd0, vol}        : 9'd0) +
             (env[1] ? {3'd0, vol, 1'b0}  : 9'd0) +
             (env[2] ? {2'd0, vol, 2'b00} : 9'd0) +
             (env[3] ? {1'd0, vol, 3'b000}: 9'd0);

endmodule

/////////////////////////////////////////////////////////////////////////////////
module saa1099_output_mixer (
    input  wire        clk_sys,
    input  wire        ce,
    input  wire        en,
    input  wire [10:0] in0,
    input  wire [10:0] in1,
    output reg   [7:0] out = 8'd0
);

(* use_dsp48 = "yes" *) wire [17:0] o = 18'd91 * ({1'b0, in0} + {1'b0, in1});

reg ced = 1'b0;
always @(posedge clk_sys) begin
    ced <= ce;
    if (ced) out <= ~en ? 8'h00 : o[17:10];
end

endmodule
