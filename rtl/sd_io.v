`default_nettype none
//------------------------------------------------------------------------------
// sd_io.v - periferie ZPU, ktery obsluhuje SD kartu (firmware zpu-fw/main.c). Vse na clk_sys.
//
//   adresa (0xFFFFFFxx)  zapis                                  cteni
//   C0  STATUS   b0 drz pocitac v resetu, b1 puls "hotovo"      b0 vyber souboru otevreny, b1 nove
//                (zavri OSD a resetuj), b2 smaz b1 cteni        otevreny, b2 Mato, b3 Mega ROM ceka na sektor,
//                                                               b4 disky PMD 32-SD, b5 vyber monitoru/ROM, b6 model 85-3
//   C4  KEY      -                                              klavesa 1..5 (0 = zadna), ctenim se smaze
//   C8  TEXT     [15:7] pozice {radek, sloupec}, [6:0] znak     -
//   CC  MS       -                                              citac milisekund
//   D0  SPI_CS   b0 vybrat kartu, b8 rychle hodiny              -
//   D4  SPI      posle bajt (cyklus konci az po prenosu)        prijaty bajt
//       b8 = 1:  precte 4 bajty (posila FFh)                    4 bajty, prvni v bitech 31-24
//   D8  DMA      [9:0] pocet bajtu, b16 zahodit: precte je z karty a zapise od DMA_ADDR
//                (cyklus konci az po poslednim)
//   DC  DMA_ADDR [18:0] adresa v SRAM, po kazdem bajtu +1; [20:19] cil: 0 SRAM, 1 ROM Mata (16 kB), 2 monitor 2A (4 kB),
//                3 monitor 3 (8 kB). Do ROM (BRAM, port B) jde bajt primo bez arbitru, adresa = [13:0]
//   E4  RP_LEN   [20:0] delka vlozeneho ROM modulu v bajtech, 0 = zadny modul, b21 Mega ROM (zrusi i chybu)
//   F0  P32      zapis: bajt pro pocitac (PMD 32-SD, pmd32_port.v), IBF = 1
//                cteni: bajt, ktery pocitac zapsal na port 4C (smaze OBF)
//   F4  P32_ST   cteni: b0 OBF (od pocitace ceka bajt), b1 IBF (predchozi bajt jeste neprecten), b2 pocitac je v modu 2,
//                b3 udalost "pocitac nastavil mod 2" (zapis b0 = 1 ji smaze)
//   E8  MEGA     cteni: cislo sektoru, na ktery Mega ROM ceka (11 bitu)
//                zapis: b12 = 0: sektor [10:0] je v cache (DMA hotovo), b12 = 1: chyba cteni
//   EC  CFG      (ukladani nastaveni) cteni: aktualni nastaveni OSD, zapis: nastavi je (plati hned)
//                b[1:0] output, [3:2] scanlines, [6:4] colour, [10:7] volume, [12:11] joystick (Mato: polarita pasky),
//                b13 MIF 85, b14 Musica, b15 model (PMD 2A/3, Mato 48/64 kB; pri cteni pracovni kopie menu, pri zapisu cfg_version)
//
// Po zapnuti drzi machine_hold pocitac v resetu, dokud firmware nenacte nastaveni a obrazy z INI (zapis C0 b0 = 0).
//------------------------------------------------------------------------------
module sd_io #(
    parameter MATO = 0
) (
    input  wire        clk,
    input  wire        reset,

    // sbernice ZPU (zpu_host)
    input  wire  [7:0] io_addr,
    input  wire        io_wr,
    input  wire        io_rd,
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata = 32'd0,
    output reg         io_ack = 1'b0,

    // SD karta
    input  wire        sd_miso,
    output reg         sd_sck = 1'b0,
    output reg         sd_mosi = 1'b1,
    output reg         sd_ncs = 1'b1,

    // zapis do SRAM (klient pozadi arbitru)
    output wire        wr_req,
    output reg  [18:0] wr_addr = 19'd0,
    output wire  [7:0] wr_data,
    input  wire        wr_ack,

    // zapis do ROM (BRAM port B v jadre)
    output wire        rom_we,
    output reg   [1:0] rom_sel = 2'd0,      // 0 = nic (SRAM), 1 Mato, 2 monitor 2A, 3 monitor 3

    // OSD
    input  wire        browse,          // vyber souboru je na obrazovce
    input  wire        browse_open,     // puls: prave otevren
    input  wire        browse_p32,      // vyber souboru je pro PMD 32-SD (jinak ROM Pack)
    input  wire        browse_mon,      // vyber souboru je pro monitor / ROM
    input  wire        model3,          // PMD 85-3 (cfg_version)
    input  wire [15:0] cfg_in,          // nastaveni OSD (viz registr EC)
    output wire        cfg_ld,          // zapis do EC: nastavit
    output wire [15:0] cfg_wd,
    input  wire  [2:0] browse_key,      // 1 takt: 1 nahoru, 2 dolu, 3 stranka zpet, 4 stranka vpred, 5 Enter
    output reg         txt_we = 1'b0,
    output reg   [8:0] txt_addr = 9'd0,
    output reg   [6:0] txt_data = 7'd0,

    output reg         machine_hold = 1'b1,     // 1 = pocitac drzet v resetu (po zapnuti, dokud firmware nenacte INI)
    output reg         done = 1'b0,             // puls: zavrit OSD a resetovat pocitac
    output reg  [20:0] rp_len = 21'd0,
    output reg         rp_mega = 1'b0,
    output reg         rp_err = 1'b0,
    input  wire        mega_miss,               // Mega ROM ceka na sektor mega_want
    input  wire [10:0] mega_want,
    output reg         mega_fill = 1'b0,        // puls: sektor mega_fill_sec je v cache
    output reg  [10:0] mega_fill_sec = 11'd0,

    // PMD 32-SD (pmd32_port.v v jadre)
    output reg         p32_send = 1'b0,
    output reg   [7:0] p32_wdata = 8'd0,
    output reg         p32_take = 1'b0,
    output reg         p32_evt_clr = 1'b0,
    input  wire  [7:0] p32_out,
    input  wire  [3:0] p32_status
);

localparam SLOW_HALF = 5'd23;           // 18,42 MHz / 48 = 384 kHz pri inicializaci karty; rychle 9,2 MHz

// citac milisekund
reg [14:0] ms_div = 15'd0;
reg [31:0] ms = 32'd0;
always @(posedge clk)
    if (ms_div == 15'd18420) begin
        ms_div <= 15'd0;
        ms     <= ms + 32'd1;
    end else
        ms_div <= ms_div + 15'd1;

reg       open_flag = 1'b0;
reg [2:0] key = 3'd0;

// SPI: jeden bajt, MOSI se meni se sestupnou hranou, MISO se bere s nabeznou
reg        spi_run = 1'b0;
reg        spi_fast = 1'b0;
reg  [4:0] spi_div = 5'd0;
reg  [4:0] spi_bit = 5'd0;
reg [31:0] shift = 32'hFFFFFFFF;
reg        spi_wide = 1'b0;             // prenos 32 bitu

wire [4:0] spi_last = spi_wide ? 5'd31 : 5'd7;
assign     wr_data  = shift[7:0];
assign     cfg_ld   = io_wr && (io_addr == 8'hEC);
assign     cfg_wd   = io_wdata[15:0];

// DMA
reg        dma = 1'b0;
reg        wrq = 1'b0;                  // bajt ceka na zapis (SRAM: wr_req, ROM: rom_we hned)
assign     wr_req = wrq & (rom_sel == 2'd0);
assign     rom_we = wrq & (rom_sel != 2'd0);
reg        dma_discard = 1'b0;
reg  [9:0] dma_cnt = 10'd0;
reg        spi_cpu = 1'b0;              // bezi prenos bajtu pro ZPU

wire spi_tick = spi_fast || (spi_div == SLOW_HALF);
wire spi_done = spi_run && spi_tick && sd_sck && (spi_bit == spi_last);

always @(posedge clk) begin
    io_ack <= 1'b0;
    txt_we <= 1'b0;
    done   <= 1'b0;
    mega_fill <= 1'b0;
    p32_send    <= 1'b0;
    p32_take    <= 1'b0;
    p32_evt_clr <= 1'b0;

    if (browse_open)         open_flag <= 1'b1;
    if (browse_key != 3'd0)  key <= browse_key;
    if (!browse)             key <= 3'd0;

    if (spi_run) begin
        spi_div <= spi_tick ? 5'd0 : spi_div + 5'd1;
        if (spi_tick) begin
            if (!sd_sck) begin
                sd_sck <= 1'b1;
                shift  <= {shift[30:0], sd_miso};
            end else begin
                sd_sck <= 1'b0;
                if (spi_bit == spi_last) begin
                    spi_run <= 1'b0;
                    sd_mosi <= 1'b1;
                end else begin
                    spi_bit <= spi_bit + 5'd1;
                    sd_mosi <= spi_wide | shift[7];
                end
            end
        end
    end

    if (spi_done && spi_cpu) begin
        spi_cpu <= 1'b0;
        io_ack  <= 1'b1;
    end

    if (dma) begin
        if (spi_done && !dma_discard)
            wrq <= 1'b1;
        if (wrq && (wr_ack || rom_sel != 2'd0)) begin
            wrq     <= 1'b0;
            wr_addr <= wr_addr + 19'd1;
        end
        // dalsi bajt, az je predchozi na svem miste
        if (!spi_run && !wrq && !spi_done) begin
            if (dma_cnt == 10'd0) begin
                dma    <= 1'b0;
                io_ack <= 1'b1;
            end else begin
                dma_cnt <= dma_cnt - 10'd1;
                spi_run <= 1'b1;
                spi_div <= 5'd0;
                spi_bit <= 5'd0;
                spi_wide <= 1'b0;
                shift   <= 32'hFFFFFFFF;
                sd_mosi <= 1'b1;
            end
        end
    end

    if (io_wr) begin
        case (io_addr)
            8'hC0: begin
                machine_hold <= io_wdata[0];
                done         <= io_wdata[1];
                if (io_wdata[2]) open_flag <= 1'b0;
                io_ack <= 1'b1;
            end
            8'hC8: begin
                txt_we   <= 1'b1;
                txt_addr <= io_wdata[15:7];
                txt_data <= io_wdata[6:0];
                io_ack   <= 1'b1;
            end
            8'hD0: begin
                sd_ncs   <= ~io_wdata[0];
                spi_fast <= io_wdata[8];
                io_ack   <= 1'b1;
            end
            8'hF0: begin
                p32_send  <= 1'b1;
                p32_wdata <= io_wdata[7:0];
                io_ack    <= 1'b1;
            end
            8'hF4: begin
                p32_evt_clr <= io_wdata[0];
                io_ack      <= 1'b1;
            end
            8'hD4: begin
                spi_cpu <= 1'b1;
                spi_run <= 1'b1;
                spi_div <= 5'd0;
                spi_bit <= 5'd0;
                spi_wide <= io_wdata[8];
                sd_mosi <= io_wdata[8] | io_wdata[7];
                shift   <= {24'hFFFFFF, io_wdata[7:0]};
            end
            8'hD8: begin
                dma         <= 1'b1;
                dma_cnt     <= io_wdata[9:0];
                dma_discard <= io_wdata[16];
            end
            8'hDC: begin
                wr_addr <= io_wdata[18:0];
                rom_sel <= io_wdata[20:19];
                io_ack  <= 1'b1;
            end
            8'hE4: begin
                rp_len  <= io_wdata[20:0];
                rp_mega <= io_wdata[21];
                rp_err  <= 1'b0;
                io_ack  <= 1'b1;
            end
            8'hE8: begin
                if (io_wdata[12])
                    rp_err <= 1'b1;
                else begin
                    mega_fill     <= 1'b1;
                    mega_fill_sec <= io_wdata[10:0];
                end
                io_ack <= 1'b1;
            end
            default: io_ack <= 1'b1;
        endcase
    end

    if (io_rd) begin
        io_ack <= 1'b1;
        case (io_addr)
            8'hC0:   io_rdata <= {25'd0, model3, browse_mon, browse_p32, mega_miss, MATO[0], open_flag, browse};
            8'hF0:   begin io_rdata <= {24'd0, p32_out}; p32_take <= 1'b1; end
            8'hF4:   io_rdata <= {28'd0, p32_status[3:0]};
            8'hE8:   io_rdata <= {21'd0, mega_want};
            8'hEC:   io_rdata <= {16'd0, cfg_in};
            8'hC4:   begin io_rdata <= {29'd0, key}; key <= 3'd0; end
            8'hCC:   io_rdata <= ms;
            8'hD4:   io_rdata <= shift;
            default: io_rdata <= 32'd0;
        endcase
    end

    if (reset) begin
        sd_ncs       <= 1'b1;
        sd_sck       <= 1'b0;
        spi_run      <= 1'b0;
        spi_cpu      <= 1'b0;
        dma          <= 1'b0;
        wrq          <= 1'b0;
        machine_hold <= 1'b1;
        io_ack       <= 1'b0;
    end
end

endmodule
