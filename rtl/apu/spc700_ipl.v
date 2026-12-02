// spc700_ipl.v - 64-byte IPL boot ROM at $FFC0-$FFFF (phase F6).
// Implements the standard SNES S-CPU <-> SPC700 boot handshake:
//   1. Clear $0001-$00EF and set SP = $EF.
//   2. Write $AA to $F4 and $BB to $F5, then wait for $F4 == $CC.
//   3. Read target address ($F6/$F7 -> $00/$01), echo $F4, read $F5:
//      - if $F5 != 0: upload bytes via $F4/$F5 until ($F4 - Y) < 0, then repeat step 3.
//      - if $F5 == 0: jump to [$0000].
module spc700_ipl (
  input [5:0] addr,
  output reg [7:0] data
);
  always @* begin
    case (addr)
      6'h00: data = 8'hCD; // $FFC0: MOV X, #$EF
      6'h01: data = 8'hEF;
      6'h02: data = 8'hBD; // $FFC2: MOV SP, X
      6'h03: data = 8'hE8; // $FFC3: MOV A, #$00
      6'h04: data = 8'h00;
      6'h05: data = 8'hC6; // $FFC5: MOV (X), A
      6'h06: data = 8'h1D; // $FFC6: DEC X
      6'h07: data = 8'hD0; // $FFC7: BNE $FFC5
      6'h08: data = 8'hFC;
      6'h09: data = 8'h8F; // $FFC9: MOV $F4, #$AA
      6'h0A: data = 8'hAA;
      6'h0B: data = 8'hF4;
      6'h0C: data = 8'h8F; // $FFCC: MOV $F5, #$BB
      6'h0D: data = 8'hBB;
      6'h0E: data = 8'hF5;
      6'h0F: data = 8'h78; // $FFCF: CMP $F4, #$CC
      6'h10: data = 8'hCC;
      6'h11: data = 8'hF4;
      6'h12: data = 8'hD0; // $FFD2: BNE $FFCF
      6'h13: data = 8'hFB;
      6'h14: data = 8'h2F; // $FFD4: BRA $FFEB
      6'h15: data = 8'h15;
      6'h16: data = 8'hEB; // $FFD6: MOV Y, $F4
      6'h17: data = 8'hF4;
      6'h18: data = 8'hD0; // $FFD8: BNE $FFD6
      6'h19: data = 8'hFC;
      6'h1A: data = 8'hE4; // $FFDA: MOV A, $F5
      6'h1B: data = 8'hF5;
      6'h1C: data = 8'hCB; // $FFDC: MOV $F4, Y
      6'h1D: data = 8'hF4;
      6'h1E: data = 8'hD7; // $FFDE: MOV [$00]+Y, A
      6'h1F: data = 8'h00;
      6'h20: data = 8'hFC; // $FFE0: INC Y
      6'h21: data = 8'hD0; // $FFE1: BNE $FFE5
      6'h22: data = 8'h02;
      6'h23: data = 8'hAB; // $FFE3: INC $01
      6'h24: data = 8'h01;
      6'h25: data = 8'h7E; // $FFE5: CMP Y, $F4
      6'h26: data = 8'hF4;
      6'h27: data = 8'hF0; // $FFE7: BEQ $FFDA
      6'h28: data = 8'hF1;
      6'h29: data = 8'h10; // $FFE9: BPL $FFE5
      6'h2A: data = 8'hFA;
      6'h2B: data = 8'hFA; // $FFEB: MOV $00, $F6
      6'h2C: data = 8'hF6;
      6'h2D: data = 8'h00;
      6'h2E: data = 8'hFA; // $FFEE: MOV $01, $F7
      6'h2F: data = 8'hF7;
      6'h30: data = 8'h01;
      6'h31: data = 8'hFA; // $FFF1: MOV $F4, $F4
      6'h32: data = 8'hF4;
      6'h33: data = 8'hF4;
      6'h34: data = 8'hE4; // $FFF4: MOV A, $F5
      6'h35: data = 8'hF5;
      6'h36: data = 8'hD0; // $FFF6: BNE $FFD6
      6'h37: data = 8'hDE;
      6'h38: data = 8'hCD; // $FFF8: MOV X, #$00
      6'h39: data = 8'h00;
      6'h3A: data = 8'h1F; // $FFFA: JMP [!$0000+X]
      6'h3B: data = 8'h00;
      6'h3C: data = 8'h00;
      6'h3D: data = 8'h00; // $FFFD: NOP
      6'h3E: data = 8'hC0; // $FFFE: reset vector ($FFC0)
      6'h3F: data = 8'hFF;
    endcase
  end
endmodule
