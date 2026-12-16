`default_nettype none
// multiboot.v - restart FPGA z SPI flash (adresa 000000h = jadro ZX-Uno) pres ICAP_SPARTAN6 (Ctrl+Alt+Backspace).
//
// Prevzato z github.com/mcleod-ideafix/zxuno_spectrum_core, soubor zxuno_v4/multiboot_spartan6.v (moduly
// seq_multiboot_spartan6 a icap). Upraveno 12. 12. 2026 pro jadro PMD 85:
//   * misto horniho modulu s registry ZX-Una (vyber jadra ze Spectra) je maly obal: puls "reboot", adresa 000000h;
//   * bez delice hodin: clk_icap je clk_sys (18,4 MHz), mez je 20 MHz;
//   * tabulka povelu je "case" misto pole plneneho za behu (stejne povely), vystupy maji po konfiguraci CE a WE v 1.
//
// Hlavicka predlohy:
//
//    This file is part of the ZXUNO Spectrum core. 
//    Creation date is UNKNOWN by Miguel Angel Rodriguez Jodar
//    (c)2014-2020 ZXUNO association.
//    ZXUNO official repository: http://svn.zxuno.com/svn/zxuno
//    Username: guest   Password: zxuno
//    Github repository for this core: https://github.com/mcleod-ideafix/zxuno_spectrum_core
//
//    ZXUNO Spectrum core is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    ZXUNO Spectrum core is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with the ZXUNO Spectrum core.  If not, see <https://www.gnu.org/licenses/>.
//
//    Any distributed copy of this file must keep this notice intact.

module multiboot (
    input  wire clk_icap,   // pozor: nejvys 20 MHz (perioda 50 ns)
    input  wire reboot      // puls 1 takt (domena clk_icap) spusti restart
    );

    wire        icap_ce_n, icap_we_n;
    wire [15:0] icap_data;

    seq_multiboot_spartan6 secuenciador_multiboot (
        .clk         (clk_icap),
        .spi_address (24'h000000),
        .reboot      (reboot),
        .icap_ce     (icap_ce_n),
        .icap_we     (icap_we_n),
        .icap_data   (icap_data)
    );

    icap el_icap (
        .clk  (clk_icap),
        .ce_n (icap_ce_n),
        .we_n (icap_we_n),
        .din  (icap_data)
    );
endmodule

// posila do ICAP povely: synchronizace, adresa v SPI flash (GENERAL_1/2), rezim cteni 4x, IPROG
module seq_multiboot_spartan6 (
    input  wire        clk,
    input  wire [23:0] spi_address,
    input  wire        reboot,
    output reg         icap_ce = 1'b1,
    output reg         icap_we = 1'b1,
    output reg  [15:0] icap_data = 16'hFFFF
    );

    reg [4:0] indx = 5'b00000;      // bit 4 = posila se, bity 3:0 = cislo povelu
    reg [17:0] command;             // {CE_n, WE_n, data}

    always @* begin
        case (indx[3:0])
            4'd0:    command = {2'b11, 16'hFFFF};                   // klid (i po skonceni)
            4'd1:    command = {2'b00, 16'hAA99};                   // synchronizacni slovo
            4'd2:    command = {2'b00, 16'h5566};
            4'd3:    command = {2'b00, 16'h30A1};                   // zapis do CMD
            4'd4:    command = {2'b00, 16'h0000};                   // NULL
            4'd5:    command = {2'b00, 16'h3261};                   // GENERAL_1
            4'd6:    command = {2'b00, spi_address[15:0]};          // adresa SPI, dolni cast
            4'd7:    command = {2'b00, 16'h3281};                   // GENERAL_2
            4'd8:    command = {2'b00, 8'h6B, spi_address[23:16]};  // prikaz cteni 4x a horni cast adresy
            4'd9:    command = {2'b00, 16'h3301};                   // MODE
            4'd10:   command = {2'b00, 16'h3100};                   // pri konfiguraci cist 4x
            4'd11:   command = {2'b00, 16'h30A1};                   // zapis do CMD
            4'd12:   command = {2'b00, 16'h000E};                   // IPROG
            default: command = {2'b00, 16'h2000};                   // NOOP (13 az 15)
        endcase
    end

    always @(posedge clk) begin
        if (reboot == 1'b1 && indx[4] == 1'b0)
            indx <= 5'b10000;
        else begin
            {icap_ce, icap_we, icap_data} <= command;
            indx <= indx + {4'b0000, indx[4]};
        end
    end
endmodule

// ICAP cte bity kazdeho bajtu v opacnem poradi
module icap (
    input wire        clk,
    input wire        ce_n,
    input wire        we_n,
    input wire [15:0] din
    );

    wire [15:0] swapped;
    genvar j;
    generate
        for (j = 0; j < 16; j = j + 1) begin : swap
            assign swapped[j] = din[15-j];
        end
    endgenerate

    ICAP_SPARTAN6 ICAP_SPARTAN6_inst (
        .BUSY  (),
        .O     (),
        .CE    (ce_n),
        .CLK   (clk),
        .I     ({swapped[7:0], swapped[15:8]}),
        .WRITE (we_n)
    );
endmodule
