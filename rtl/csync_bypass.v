// Composite sync from the separate 15.99 kHz syncs (both active low).
// (radek 1152 osc).
// Normal lines: csync = hsync. Lines in vertical sync: low except for the horizontal
// front porch (96 osc = 5.21 us), so every line still has its falling edge exactly where
// the hsync falls. The vertical sync is sampled at that edge (u PMD se SD_n meni na zacatku radku,
// hsync je az na znaku 52, takze vzorkovani je jednoznacne). The porch is timed by a counter from
// the previous edge, so there is no new load on the hsync clock net.
`default_nettype none
module csync_bypass (
    input  wire clk,        // 100 MHz
    input  wire hsync,      // synchronized to clk
    input  wire vsync,      // synchronized to clk
    output wire csync
);
    // line = 1152 osc = 6254 clk, porch = 521 clk; win goes high FP_START+2 clk after the edge
    localparam [12:0] FP_START = 13'd5731;

    reg        hs_d    = 1'b1;
    reg        vs_line = 1'b1;
    reg        win     = 1'b0;
    reg [12:0] cnt     = 13'd0;

    always @(posedge clk) begin
        hs_d <= hsync;
        if (hs_d & ~hsync) begin
            cnt     <= 13'd0;
            win     <= 1'b0;
            vs_line <= vsync;
        end else begin
            if (cnt != 13'h1FFF) cnt <= cnt + 13'd1;
            if (cnt == FP_START) win <= 1'b1;
        end
    end

    // hsync is low whenever vs_line or win change, so the output cannot glitch
    assign csync = hsync & (vs_line | win);
endmodule
