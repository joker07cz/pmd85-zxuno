// dpram.v — Xilinx ISE compatible replacement
// Inferred true dual-port BRAM (Spartan 6)
// Nahrazuje dpram.v z jadra PMD85 pro MiSTer (github.com/PetrM1/PMD85; obal
// altsyncram pro Quartus, bez autorske hlavicky): stejne porty, pamet odvozena pro Spartan-6.

module dpram #(
    parameter DATAWIDTH   = 8,
    parameter ADDRWIDTH   = 8,
    parameter NUMWORDS    = 1 << ADDRWIDTH,
    parameter MEM_INIT_FILE = ""
)(
    input  wire                  clock,

    input  wire [ADDRWIDTH-1:0]  address_a,
    input  wire [DATAWIDTH-1:0]  data_a,
    input  wire                  wren_a,
    output reg  [DATAWIDTH-1:0]  q_a,

    input  wire [ADDRWIDTH-1:0]  address_b,
    input  wire [DATAWIDTH-1:0]  data_b,
    input  wire                  wren_b,
    output reg  [DATAWIDTH-1:0]  q_b
);

(* ram_style = "block" *)
reg [DATAWIDTH-1:0] mem [0:NUMWORDS-1];

// Initialize from hex file if provided
// NOTE: MIF files must be converted to .hex format first (see §6)
generate
    if (MEM_INIT_FILE != "") begin
        initial $readmemh(MEM_INIT_FILE, mem);
    end
endgenerate

// Port A
always @(posedge clock) begin
    if (wren_a)
        mem[address_a] <= data_a;
    q_a <= mem[address_a];
end

// Port B
always @(posedge clock) begin
    if (wren_b)
        mem[address_b] <= data_b;
    q_b <= mem[address_b];
end

endmodule
