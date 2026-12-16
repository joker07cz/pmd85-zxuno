// kb_init.v - reset the PS/2 keyboard after the core starts.
//
// After a direct boot from the ZX-Uno BIOS the keyboard can be left in a state
// where it sends nothing (it works again after replugging).  The core only
// received, so it never got it out of that state.  Here we send 0xFF (reset),
// wait for the self-test result 0xAA and, if it does not come (no keyboard,
// still in self-test), try again a few times and then give up.
//
// rcv_en disables ps2_port while we drive the bus.  The reply 0xFA/0xAA is
// received by ps2_port as an ordinary byte; kb_scancode FA and AA are not
// mapped in keyboard.v, so they do nothing in the computer.
module kb_init #(
    parameter DELAY_BITS = 22,      // start after 2^22 clk (0.23 s @ 18.4 MHz)
    parameter WAIT_BITS  = 24,      // wait for AA 2^24 clk (0.9 s)
    parameter TRIES      = 4
)(
    input  wire        clk,
    input  wire        reset,       // 1 = hold (PLL not locked)

    inout  wire        ps2clk,
    inout  wire        ps2data,

    input  wire        rx_stb,      // ps2_port.kb_interrupt (1 clk)
    input  wire [7:0]  rx_code,     // ps2_port.scancode
    input  wire        rx_ext,      // ps2_port.extended

    output wire        rcv_en,      // enable_rcv of ps2_port
    output wire        done         // 1 = finished (OK or given up)
);

localparam S_DELAY = 3'd0,
           S_LOAD  = 3'd1,
           S_SEND  = 3'd2,
           S_WAIT  = 3'd3,
           S_DONE  = 3'd4;

reg [2:0]  state = S_DELAY;
reg [WAIT_BITS:0] cnt = 0;       // WAIT_BITS > DELAY_BITS
reg [2:0]  tries = 0;
reg        load = 1'b0;
reg        busy_seen = 1'b0;

wire busy, error;

ps2_host_to_kb tx (
    .clk        (clk),
    .ps2clk_ext (ps2clk),
    .ps2data_ext(ps2data),
    .data       (8'hFF),
    .dataload   (load),
    .ps2busy    (busy),
    .ps2error   (error)
);

assign rcv_en = ~busy & ~load;
assign done   = (state == S_DONE);

wire got_aa = rx_stb && !rx_ext && rx_code == 8'hAA;

always @(posedge clk) begin
    load <= 1'b0;
    if (reset) begin
        state     <= S_DELAY;
        cnt       <= 0;
        tries     <= 0;
        busy_seen <= 1'b0;
    end else begin
        case (state)
            S_DELAY: begin
                cnt <= cnt + 1'b1;
                if (cnt[DELAY_BITS]) begin
                    cnt   <= 0;
                    state <= S_LOAD;
                end
            end
            S_LOAD: begin               // 1-clk pulse for ps2_host_to_kb
                load      <= 1'b1;
                busy_seen <= 1'b0;
                cnt       <= 0;
                state     <= S_SEND;
            end
            S_SEND: begin               // wait until the byte has been sent
                if (busy) busy_seen <= 1'b1;
                if (busy_seen && !busy) begin
                    cnt   <= 0;
                    state <= S_WAIT;    // error is ignored: the time limit below decides
                end
            end
            S_WAIT: begin               // wait for AA (self-test passed)
                cnt <= cnt + 1'b1;
                if (got_aa)
                    state <= S_DONE;
                else if (cnt[WAIT_BITS]) begin       // time limit 2^WAIT_BITS clk
                    cnt   <= 0;
                    tries <= tries + 1'b1;
                    state <= S_DELAY;
                end
            end
            S_DONE: ;
            default: state <= S_DELAY;
        endcase
        // give up after TRIES failed attempts (in the S_DELAY state at the latest)
        if (tries >= TRIES && state != S_DONE)
            state <= S_DONE;
    end
end

endmodule
