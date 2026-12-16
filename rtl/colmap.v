`default_nettype none
//------------------------------------------------------------------------------
// colmap.v - barevne rezimy PMD 85: vzorek {F2, F1, on} -> {R,G,B} po 3 bitech.
// Spolecne pro vystup 15 kHz / VGA (PMD85_ZXUno.v) a 800x600 (fb_vga800.v).
// Rezimy: 0 bila = TV (FF/DF/BF/9F -> 7/6/5/4), 1 zelena (G = FF / 80 podle F1), 2 jantarova, 3 RGB.
// Rezim 4 = Color ACE (jen PMD): vzorek uz je {R, G, B} spocitany modulem pmd_ace, tady jen na 3 bity.
// "on" uz obsahuje blikani (v rezimech 1 a 2 zhasina bod s F2 = 1).
// Bila u PMD 85-2A: F2 = blikani, volajici proto dava {F1, 0} a jas je 7 / 5 podle F1; ctyri stupne zustavaji pro 85-3.
//------------------------------------------------------------------------------
module pmd_colmap
(
   input  wire [2:0] s,       // {F2, F1, on}; v rezimu 4 (Color ACE) uz hotove {R, G, B}
   input  wire [2:0] mode,
   output reg  [8:0] rgb
);

wire on = s[0], f1 = s[1], f2 = s[2];

reg [2:0] v;
always @(*) begin
   v = 3'd0;
   case (mode)
      3'd0: begin
         v   = on ? (f2 ? (f1 ? 3'd4 : 3'd5) : (f1 ? 3'd6 : 3'd7)) : 3'd0;
         rgb = {v, v, v};
      end
      3'd3:
         rgb = { (on & f1)        ? 3'd7 : 3'd0,
                 (on & ~f1 & ~f2) ? 3'd4 : 3'd0,
                 (on & f2)        ? 3'd7 : 3'd0 };
      3'd2: begin                       // jantarova (R plne, G polovicni); F1 = ztlumeno
         v   = on ? (f1 ? 3'd4 : 3'd7) : 3'd0;
         rgb = {v, 1'b0, v[2:1], 3'd0};
      end
      3'd4:
         rgb = { {3{s[2]}}, {3{s[1]}}, {3{s[0]}} };
      default:
         rgb = {3'd0, on ? (f1 ? 3'd4 : 3'd7) : 3'd0, 3'd0};
   endcase
end

endmodule // pmd_colmap


//------------------------------------------------------------------------------
// Color ACE: barva bodu z atributu radku (d = {F2, F1}) a atributu sousedniho radku (c, radek ^ 1).
// Aditivni michani: 00 -> G, 01 -> R, 10 -> B, 11 -> R + B (jako MiSTer, PMD85_core.v ColorAce_*):
//   R = F1 | F1', B = F2 | F2', G = (F2 F1 = 00) | (F2' F1' = 00); bez bodu (on = 0) cerna.
// Souhlasi s GPMD85emu (ScreenPMD85.cpp, CP_COLORACE) a s paletou editoru Color ACE ve vsech dvojicich,
// ktere editor pouziva (stejne atributy a dvojice 01/00, 10/00, 11/00); GPMD se od MiSTeru lisi jen v
// nepouzivanych dvojicich 01/10 a 10/01 (GPMD bila, MiSTer purpurova).
//------------------------------------------------------------------------------
module pmd_ace
(
   input  wire       on,
   input  wire [1:0] d,
   input  wire [1:0] c,
   output wire [2:0] rgb        // {R, G, B}
);

assign rgb = { on & (d[0] | c[0]),
               on & ((d == 2'b00) | (c == 2'b00)),
               on & (d[1] | c[1]) };

endmodule // pmd_ace
