`timescale 1ns/1ps
//------------------------------------------------------------------------------
// cpu8080 - procesor 8080 pro PMD 85 nad upravenym jadrem TV80 (rtl/tv80/)
//
// Nahrazuje vm80a_core: stejne porty a casovani na pinech (overeno porovnanim
// obou jader vedle sebe):
//  - T-takt jadra zacina s nabeznou fazi phi2; v tu chvili se meni SYNC, DBIN a adresa,
//  - WR_n a WAIT se meni na nabezne fazi phi1; READY a INT se vzorkuji behem phi2,
//  - po HLT jeden cyklus se stavem 8Ah a pak WAIT, preruseni probudi za 3 takty.
// HOLD jadro PMD nepouziva (drzi 0).
//------------------------------------------------------------------------------
// SPDX-License-Identifier: MIT
//
// Copyright (c) 2026 joker07cz
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//------------------------------------------------------------------------------
module cpu8080 (
    input  wire        pin_clk,       // hodiny (v PMD ~clk_sys)
    input  wire        pin_f1,        // faze phi1 z i8224
    input  wire        pin_f2,        // faze phi2 z i8224
    input  wire        pin_reset,
    output wire [15:0] pin_a,
    output wire [7:0]  pin_dout,
    input  wire [7:0]  pin_din,
    output wire        pin_aena,
    input  wire        pin_hold,
    output wire        pin_hlda,
    input  wire        pin_ready,
    output reg         pin_wait = 1'b0,
    input  wire        pin_int,
    output wire        pin_inte,
    output wire        pin_sync,
    output reg         pin_dbin = 1'b0,
    output reg         pin_wr_n = 1'b1
);
    reg f1_q = 1'b0, f2_q = 1'b0;
    always @(posedge pin_clk) begin
        f1_q <= pin_f1;
        f2_q <= pin_f2;
    end
    wire e1 = pin_f1 & ~f1_q;         // nabezna phi1
    wire e2 = pin_f2 & ~f2_q;         // nabezna phi2 = hranice T-taktu

    // reset: uvolnit az po dvou T-taktech, aby prvni M1 zacal stejne jako u 8080
    reg [1:0] rst_q = 2'b11;
    always @(posedge pin_clk)
        if (pin_reset)  rst_q <= 2'b11;
        else if (e2)    rst_q <= {rst_q[0], 1'b0};
    wire reset_n = ~rst_q[1];

    wire       iorq, no_read, write, halt_n, busak_n, intcycle_n, inte_core;
    wire [7:0] do_i;
    wire [6:0] mc, ts;                // "one-hot": mc[0] = M1, ts[1] = T1, ts[2] = T2
    reg  [7:0] di_reg = 8'h00;
    reg        rdy = 1'b1;            // READY vzorkovane behem phi2 (jako 8080)

    wire t1 = ts[1], t2 = ts[2], t3 = ts[3], m1 = mc[0];
    wire idle   = no_read & ~write;               // cyklus bez prenosu (DAD): bez SYNC
    // instrukce z preruseni (CALL od 8259 ma 3 bajty): zadny z nich neni MEMR; po prvnim bajtu ma bit INTA kazdy dalsi
    // cyklus te instrukce (i zapis navratove adresy), dokud INT po celou dobu trva; u RST uz ne (jako vm80a)
    wire intrd  = ~intcycle_n & ~write & ~no_read;   // cteni bajtu instrukce z preruseni
    reg  intp = 1'b0;                                // INT od potvrzeni porad trva
    wire inta   = ~intcycle_n & (m1 | intp);
    wire halted = ~halt_n & intcycle_n;           // po HLT: cykly naprazdno

    // HLT: prvni cyklus naprazdno ohlasi stav 8Ah, pak jadro stoji v T3 az do preruseni
    reg hlt_announced = 1'b0;
    reg wake = 1'b0;                              // preruseni pri HLT: jadro smi dal
    // 8080 vzorkuje INT po celou dobu phi2, rozhoduje podle posledniho vzorku
    reg int_q = 1'b0;
    reg [7:0] op_q = 8'h00;                       // opkod posledniho M1
    always @(posedge pin_clk) if (pin_f2) int_q <= pin_int;
    always @(posedge pin_clk)
        if (!reset_n)       intp <= 1'b0;
        else if (intcycle_n) intp <= 1'b1;
        else if ((pin_f1 & ~int_q) | (m1 & ts[4] & &{op_q[7:6], op_q[2:0]}))   // vm80a: jen behem phi1; RST v T4
            intp <= 1'b0;
    always @(posedge pin_clk) if (pin_f2) rdy <= pin_ready;
    wire frozen = halted & t3 & ~wake;
    always @(posedge pin_clk)
        if (!reset_n) begin
            hlt_announced <= 1'b0;
            wake <= 1'b0;
        end else if (e2) begin
            if (!halted)            hlt_announced <= 1'b0;
            else if (t2)            hlt_announced <= 1'b1;
            if (!halted)            wake <= 1'b0;
            else                    wake <= wake | (int_q & inte_core);
        end
    wire cen = e2 & ~frozen;

    // 8080 po HLT vzdy nejdriv ohlasi stav 8Ah, i kdyz uz preruseni ceka
    wire int_block;
    assign int_block = (op_q == 8'h76) & ~(halted & hlt_announced);

    tv80_core #(.Mode(2), .IOWait(0)) core (
        .cen(cen), .m1_n(), .iorq(iorq), .no_read(no_read), .write(write), .rfsh_n(), .halt_n(halt_n),
        .wait_n(rdy | halted | idle), .int_n(~(int_q & ~int_block)), .nmi_n(1'b1), .reset_n(reset_n), .busrq_n(~pin_hold),
        .busak_n(busak_n), .clk(pin_clk), .IntE(inte_core), .stop(), .A(pin_a), .dinst(pin_din), .di(di_reg),
        .dout(do_i), .mc(mc), .ts(ts), .intcycle_n(intcycle_n));

    assign pin_hlda = ~busak_n;
    assign pin_aena = busak_n;

    // SYNC a stavovy bajt: MEMR INP M1 OUT HLTA STACK WO_n INTA (STACK se neurcuje, PMD ho nepouziva)
    assign pin_sync = t1 & ~idle & ~(halted & hlt_announced) & reset_n;
    wire [7:0] status = { ~iorq & ~write & ~intrd, iorq & ~write, m1 & ~halted, iorq & write,
                          ~halt_n, 1'b0, ~write, inta };
    assign pin_dout = t1 ? status : do_i;

    // EI: jadro nastavi priznak az v T2 nasledujici instrukce, 8080 uz v jejim T1
    always @(posedge pin_clk)
        if (!reset_n)                  op_q <= 8'h00;
        else if (cen && m1 && t2 && rdy) op_q <= pin_din;
    // DI: 8080 priznak shodi az po T4
    reg inte_q = 1'b0;
    always @(posedge pin_clk)
        if (!reset_n)       inte_q <= 1'b0;
        else if (cen && t2) inte_q <= inte_core;
    assign pin_inte = (m1 & (t3 | ts[4]) & (op_q == 8'hF3)) ? inte_q
                    : inte_core | (m1 & (t1 | t2) & (op_q == 8'hFB) & ~inta);

    always @(posedge pin_clk)
        if (!reset_n) begin
            pin_dbin <= 1'b0;
            di_reg <= 8'h00;
        end else if (cen) begin
            pin_dbin <= 1'b0;
            if (!halted && !idle && !write && (t1 || (t2 && !rdy)))
                pin_dbin <= 1'b1;
            if (t2 && rdy)
                di_reg <= pin_din;
        end

    // signaly na fazi phi1
    always @(posedge pin_clk)
        if (!reset_n) begin
            pin_wr_n <= 1'b1;
            pin_wait <= 1'b0;
        end else if (e1) begin
            pin_wr_n <= ~(t2 & write);
            pin_wait <= (t2 & ~rdy & ~halted & ~idle) | (halted & (t2 | t3));
        end
endmodule
