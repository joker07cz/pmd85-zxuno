`default_nettype none
//------------------------------------------------------------------------------
// keyboard_mato.v - klavesnice Mata z PS/2
//
// Matice 7 x 7 (schema zapojeni Mata, wiki "Klavesnica Mato", GPMD KeyMapMato):
//   sel    = port A systemoveho i8255 (PA0..PA6), 0 = sloupec vybran; vybranych smi byt vic (diody)
//   rows   = port B, 0 = stisknuto; PB7 = EOL je mimo matici, cte se pri kazdem vyberu
//   stop_n, shf_n, cnt_n = PC4, PC5, PC6 (nejsou v matici)
// Pismena a cislice se mapuji podle popisu na americke PC klavesnici, jen Y a Z jsou prohozene (QWERTZ), jako u PMD.
// Esc = STOP, Shift = SHF, Ctrl = CNT; funkce CNT+klavesa dela az monitor. CapsLock otaci SHF
// (jako u PMD). Num+ a Num* pridaji SHF.
//------------------------------------------------------------------------------
module keyboard_mato (
   input  wire        reset,
   input  wire        clk,
   input  wire [10:0] ps2_key,

   input  wire  [6:0] sel,
   output wire  [7:0] rows,
   output wire        stop_n,
   output wire        shf_n,
   output wire        cnt_n
);

wire       stb      = ps2_key[10];
wire       pressed  = ps2_key[9];
wire       extended = ps2_key[8];
wire [7:0] code     = ps2_key[7:0];

reg old_stb   = 1'b0;
reg old_reset = 1'b0;

// 1 = stisknuto
reg [6:0] k0 = 7'd0, k1 = 7'd0, k2 = 7'd0, k3 = 7'd0, k4 = 7'd0, k5 = 7'd0, k6 = 7'd0;
reg       eol = 1'b0;
reg       stop = 1'b0;
reg       shiftL = 1'b0, shiftR = 1'b0, capsLock = 1'b0;
reg       shiftExtra = 1'b0;              // Num+, Num*
reg       ctrlL = 1'b0, ctrlR = 1'b0;

wire [6:0] any = ({7{~sel[0]}} & k0) | ({7{~sel[1]}} & k1) | ({7{~sel[2]}} & k2) | ({7{~sel[3]}} & k3)
               | ({7{~sel[4]}} & k4) | ({7{~sel[5]}} & k5) | ({7{~sel[6]}} & k6);

assign rows   = { ~eol, ~any };
assign stop_n = ~stop;
assign shf_n  = ~(shiftExtra | ((shiftL | shiftR) ^ capsLock));
assign cnt_n  = ~(ctrlL | ctrlR);

always @(posedge clk)
begin
   old_stb   <= stb;
   old_reset <= reset;

   if (~old_reset & reset)
   begin
      k0 <= 7'd0;  k1 <= 7'd0;  k2 <= 7'd0;  k3 <= 7'd0;  k4 <= 7'd0;  k5 <= 7'd0;  k6 <= 7'd0;
      eol <= 1'b0;  stop <= 1'b0;
      shiftL <= 1'b0;  shiftR <= 1'b0;  capsLock <= 1'b0;  shiftExtra <= 1'b0;
      ctrlL <= 1'b0;  ctrlR <= 1'b0;
   end

   if (old_stb != stb)
   begin
      if (extended)
      begin
         case (code)
            8'h72 : k6[0] <= pressed;   // sipka dolu
            8'h75 : k6[1] <= pressed;   // sipka nahoru
            8'h6b : k6[4] <= pressed;   // sipka vlevo
            8'h74 : k6[5] <= pressed;   // sipka vpravo
            8'h4a : k5[1] <= pressed;   // /  NUMPAD
            8'h5a : eol   <= pressed;   // Enter NUMPAD
            8'h14 : ctrlR <= pressed;   // pravy Ctrl
         endcase
      end
      else
      begin
         case (code)
            8'h14 : ctrlL  <= pressed;
            8'h12 : shiftL <= pressed;
            8'h59 : shiftR <= pressed;
            8'h58 : if (~pressed) capsLock <= ~capsLock;
            8'h76 : stop   <= pressed;  // STOP = Esc
            8'h5a : eol    <= pressed;  // EOL = Enter

            // sloupec 0: 1 2 3 4 5 6 7
            8'h16, 8'h69 : k0[0] <= pressed;
            8'h1e, 8'h72 : k0[1] <= pressed;
            8'h26, 8'h7a : k0[2] <= pressed;
            8'h25, 8'h6b : k0[3] <= pressed;
            8'h2e, 8'h73 : k0[4] <= pressed;
            8'h36, 8'h74 : k0[5] <= pressed;
            8'h3d, 8'h6c : k0[6] <= pressed;

            // sloupec 1: Q W E R T Z U
            8'h15 : k1[0] <= pressed;
            8'h1d : k1[1] <= pressed;
            8'h24 : k1[2] <= pressed;
            8'h2d : k1[3] <= pressed;
            8'h2c : k1[4] <= pressed;
            8'h35 : k1[5] <= pressed;
            8'h3c : k1[6] <= pressed;

            // sloupec 2: A S D F G H J
            8'h1c : k2[0] <= pressed;
            8'h1b : k2[1] <= pressed;
            8'h23 : k2[2] <= pressed;
            8'h2b : k2[3] <= pressed;
            8'h34 : k2[4] <= pressed;
            8'h33 : k2[5] <= pressed;
            8'h3b : k2[6] <= pressed;

            // sloupec 3: Y X C V B N M
            8'h1a : k3[0] <= pressed;
            8'h22 : k3[1] <= pressed;
            8'h21 : k3[2] <= pressed;
            8'h2a : k3[3] <= pressed;
            8'h32 : k3[4] <= pressed;
            8'h31 : k3[5] <= pressed;
            8'h3a : k3[6] <= pressed;

            // sloupec 4: - 0 \ 8 , K I
            8'h4e : k4[0] <= pressed;                       // -
            8'h7b : k4[0] <= pressed;                       // -  NUMPAD
            8'h45, 8'h70 : k4[1] <= pressed;                // 0
            8'h5b, 8'h5d : k4[2] <= pressed;                // \  (PC klavesy ] a \)
            8'h3e, 8'h75 : k4[3] <= pressed;                // 8
            8'h41 : k4[4] <= pressed;                       // ,
            8'h42 : k4[5] <= pressed;                       // K
            8'h43 : k4[6] <= pressed;                       // I

            // sloupec 5: P / ; 9 . L O
            8'h4d : k5[0] <= pressed;                       // P
            8'h4a : k5[1] <= pressed;                       // /
            8'h4c : k5[2] <= pressed;                       // ;
            8'h79 : begin k5[2] <= pressed; shiftExtra <= pressed; end   // +  NUMPAD
            8'h46, 8'h7d : k5[3] <= pressed;                // 9
            8'h49, 8'h71 : k5[4] <= pressed;                // .
            8'h4b : k5[5] <= pressed;                       // L
            8'h44 : k5[6] <= pressed;                       // O

            // sloupec 6: dolu nahoru mezera @ vlevo vpravo :
            8'h29 : k6[2] <= pressed;                       // mezera
            8'h54 : k6[3] <= pressed;                       // @  (PC klavesa [)
            8'h66 : k6[4] <= pressed;                       // Backspace = sipka vlevo
            8'h52 : k6[6] <= pressed;                       // :  (PC klavesa ')
            8'h7c : begin k6[6] <= pressed; shiftExtra <= pressed; end   // *  NUMPAD
         endcase
      end
   end
end

endmodule // keyboard_mato
