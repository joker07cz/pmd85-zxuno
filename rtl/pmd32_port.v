`default_nettype none
//------------------------------------------------------------------------------
// pmd32_port.v - druha strana i8255 v modu 2 na portech 4C-4F (GPIO/0, K3) pro emulaci PMD 32-SD
//. Pocitac vidi obvod i8255; protejsek (disketovou jednotku) obsluhuje firmware ZPU
// pres registry v sd_io.v. Vse na clk_sys.
//
// Dokud pocitac nenastavi mod 2 (rizeni slovo s bity 6:5 = 1x na port 4Fh), je modul neviditelny:
// cteni portu 4C a 4E jde dal z beznych i8255 (joystick). Po resetu je mod 0.
//
// Chovani v modu 2 (jako i8255 podle Intel 8255A):
//   - zapis na 4C: bajt jde ZPU (obf = 1, "vystupni buffer plny"), ZPU ho precte a obf se smaze (ACK)
//   - ZPU posle bajt: ibf = 1, konec cteni portu 4C smaze ibf
//   - cteni portu C (4E) vraci stavove slovo {/OBF, INTE1, IBF, INTE2, INTRA, bity skupiny B z i8255}
//     INTRA = (IBF & INTE2) | (~OBF & INTE1); INTE1 = PC6, INTE2 = PC4 (bit set/reset na 4F)
//   - zapis rizeniho slova (4F, D7 = 1) smaze ibf, obf a INTE; v modu 2 nastavi i udalost evt
//     (ZPU zacne od prezentacniho bajtu)
//------------------------------------------------------------------------------
module pmd32_port (
    input  wire       clk,
    input  wire       reset,

    // sbernice pocitace (clk_sys): aktivni v 0
    input  wire       cs_n,         // 4C-4F
    input  wire       ior_n,
    input  wire       iow_n,
    input  wire [1:0] a,
    input  wire [7:0] din,          // data od CPU
    input  wire [7:0] pass_dout,    // cteni z beznych i8255 (joystick)
    output wire [7:0] dout,

    // ZPU
    input  wire       z_send,       // puls: bajt z_wdata jde pocitaci
    input  wire [7:0] z_wdata,
    input  wire       z_take,       // puls: ZPU precetl bajt od pocitace
    input  wire       z_evt_clr,    // puls: smazat evt
    output reg  [7:0] out_byte = 8'd0,
    output wire [3:0] status        // {evt, m2, ibf, obf}
);

reg       m2 = 1'b0, ibf = 1'b0, obf = 1'b0, inte1 = 1'b0, inte2 = 1'b0, evt = 1'b0;
reg [7:0] in_byte = 8'd0;

wire wr = ~cs_n & ~iow_n;
wire rd = ~cs_n & ~ior_n & (a == 2'b00);
reg  wr1 = 1'b0, wr2 = 1'b0, wr3 = 1'b0, rd1 = 1'b0;
reg  [1:0] a_q = 2'b00;

always @(posedge clk) begin
    wr1 <= wr; wr2 <= wr1; wr3 <= wr2;
    rd1 <= rd;
    if (wr) a_q <= a;

    if (z_evt_clr) evt <= 1'b0;
    if (z_take)    obf <= 1'b0;
    if (z_send) begin
        in_byte <= z_wdata;
        ibf     <= 1'b1;
    end
    if (rd1 & ~rd)                          // konec cteni portu A: IBF dolu
        ibf <= 1'b0;

    if (wr2 & ~wr3) begin                   // zapis (data platna 3. takt po zacatku)
        if (m2 && a_q == 2'b00) begin
            out_byte <= din;
            obf      <= 1'b1;
        end
        if (a_q == 2'b11) begin
            if (din[7]) begin
                m2    <= din[6];
                ibf   <= 1'b0;
                obf   <= 1'b0;
                inte1 <= 1'b0;
                inte2 <= 1'b0;
                evt   <= din[6];
            end else if (din[3:1] == 3'd6)
                inte1 <= din[0];            // C6
            else if (din[3:1] == 3'd4)
                inte2 <= din[0];            // C4
        end
    end

    if (reset) begin
        m2 <= 1'b0; ibf <= 1'b0; obf <= 1'b0; inte1 <= 1'b0; inte2 <= 1'b0; evt <= 1'b0;
    end
end

wire intra = (ibf & inte2) | (~obf & inte1);

assign dout   = (m2 && a == 2'b00) ? in_byte :
                (m2 && a == 2'b10) ? { ~obf, inte1, ibf, inte2, intra, pass_dout[2:0] } : pass_dout;
assign status = { evt, m2, ibf, obf };

endmodule
