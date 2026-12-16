`default_nettype none
//------------------------------------------------------------------------------
// rompack.v - obsah ROM modulu v SRAM pro i8255 modulu (ta je v PMD85_core)
//
// Klasicky ROM Pack (.rmm, do 64 kB): cely soubor je v SRAM od BASE.
//
// Adresa modulu {PC, PB} se meni nejvys jednou za par mikrosekund (OUT procesoru), bajt se proto
// precte predem jako klient pozadi arbitru (do 2 us) a CPU ho pri IN uz jen vezme.
// Za koncem souboru a bez modulu cte FFh.
//
// Mega ROM Pack (.mrm, do 1 MB): stranky po 32 kB (port 6Fh, registr je v PMD85_core, po resetu
// stranka 0), soubor se do SRAM nenacita cely. SRAM od MBASE je cache po 512B sektorech souboru:
// pametova mapa 512 pozic (256 kB), pozice = nizkych 9 bitu cisla sektoru, v BRAM je ke kazde pozici
// 3 bity {platne, vyssi 2 bity cisla sektoru}. Kdyz sektor v cache neni, CPU stoji (stall -> READY)
// a firmware ZPU ho nacte z karty (miss, want); po nacteni zapise znacku (fill_we, fill_sec).
// CPU stoji i po dobu, kdy se z cache bere bajt po zmene adresy, takze IN vzdy dostane aktualni bajt.
// Chyba cteni z karty (err) vrati do konce modulu FFh a CPU uz nezdrzuje.
// Cislo sektoru: {stranka[4:0], C[6:1]} (11 bitu), bajt v sektoru: {C[0], B}.
//------------------------------------------------------------------------------
module rompack #(
    parameter [18:0] BASE = 19'h1C000,      // klasicky ROM Pack
    parameter [18:0] MBASE = 19'h40000      // cache Mega ROM (256 kB, od hranice 256 kB, aby nebylo treba scitat)
) (
    input  wire        clk,             // clk_sys
    input  wire        flush,           // obsah SRAM se meni (pocitac je v resetu)
    input  wire [15:0] addr,            // {port C, port B} i8255 modulu
    input  wire  [7:0] page,            // Mega ROM: stranka (port 6Fh)
    input  wire [20:0] len,             // delka souboru, 0 = zadny modul
    input  wire        mega,            // modul je Mega ROM
    input  wire        err,             // chyba cteni: modul vraci FFh
    output wire  [7:0] data,            // na port A

    // pozadavek na sektor od firmware (Mega ROM)
    output wire        miss,            // CPU ceka na sektor want
    output wire [10:0] want,
    input  wire        fill_we,         // sektor fill_sec je v cache
    input  wire [10:0] fill_sec,
    output wire        stall,           // CPU zdrzet (READY)

    output wire        rd_req,
    output wire [18:0] rd_addr,
    input  wire        rd_ack,
    input  wire        rd_valid,
    input  wire  [7:0] rd_data
);

// poloha v souboru
wire [22:0] idx      = mega ? {page, addr[14:0]} : {7'd0, addr};
wire        in_range = !(mega && addr[15]) && (idx < {2'b00, len});
wire [10:0] sec      = idx[19:9];

// znacky cache
reg  [2:0] tmem [0:511];
reg  [2:0] tg = 3'd0;
reg [10:0] sec_q = 11'd0;
reg  [8:0] sweep = 9'd0;

wire        tw_en   = flush | fill_we;
wire  [8:0] tw_addr = flush ? sweep : fill_sec[8:0];
wire  [2:0] tw_data = flush ? 3'b000 : {1'b1, fill_sec[10:9]};

always @(posedge clk) begin
    if (tw_en)
        tmem[tw_addr] <= tw_data;
    tg    <= tmem[sec[8:0]];
    sec_q <= sec;
    if (flush)
        sweep <= sweep + 9'd1;
end

wire hit = !mega || (tg[2] && tg[1:0] == sec_q[10:9] && sec_q == sec);

// bajt predem precteny ze SRAM
reg [23:0] tag = 24'd0;
reg        valid = 1'b0;
reg        busy = 1'b0;
reg  [7:0] q = 8'hFF;

wire [23:0] cur = {mega ? page : 8'd0, addr};
wire        have = valid && tag == cur;

wire act = in_range && !err && !flush;

assign rd_req  = act && hit && !busy && !have;
assign rd_addr = mega ? (MBASE | {1'b0, sec[8:0], addr[8:0]}) : (BASE + {3'b000, addr});
assign data    = (in_range && !err) ? q : 8'hFF;

assign miss  = mega && act && !hit;
assign want  = sec;
assign stall = mega && act && !(hit && have);

always @(posedge clk) begin
    if (rd_ack) begin
        busy  <= 1'b1;
        valid <= 1'b0;          // do prichodu bajtu q patri stare adrese
        tag   <= cur;
    end
    if (busy && rd_valid) begin
        busy  <= 1'b0;
        valid <= 1'b1;
        q     <= rd_data;
    end
    if (flush)
        valid <= 1'b0;
end

endmodule
