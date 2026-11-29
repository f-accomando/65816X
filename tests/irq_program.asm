; irq_program.asm - the H and V timer IRQ of the 5A22 (tb/tb_snes_irq.v).
; One IRQ for each mode: V only (line 40), H only (dot 100), V and H (line 150, dot 200). The
; handler reads $4211, turns the timer off, and latches the counters. Then the program checks that
; a read and a write of $4200 clear the flag, and reads $4212.
; Results: $0101 = $A5 at the end; $0110-$0112 $4211 in the handler; $0140-$0142 the latched line;
; $0150-$0152 $4211 after the read; $0122 and $0123 the flag before and after the timer goes off;
; $0160 and $0161 the flag after two transfers; $0162-$0163 the line 260; $0164-$0166 the latch pin.
        .org $8000
reset:  CLC
        XCE
        SEP #$20
        REP #$10
        LDX #$0000          ; the number of the IRQ

        LDA #40             ; V only: line 40
        STA $4209
        LDA #0
        STA $420A
        LDA #$20
        STA $4200
        CLI
first:  TXA
        CMP #1
        BNE first

        LDA #100            ; H only: dot 100
        STA $4207
        LDA #0
        STA $4208
        LDA #$10
        STA $4200
second: TXA
        CMP #2
        BNE second

        LDA #150            ; V and H: line 150, dot 200
        STA $4209
        LDA #200
        STA $4207
        LDA #$30
        STA $4200
third:  TXA
        CMP #3
        BNE third
        SEI

        LDA #$10            ; H again (HTIME is still 200), with the IRQ off in the processor
        STA $4200
        LDY #$0100
wait1:  DEY
        BNE wait1
        LDA $4211
        STA $0122           ; $80: the flag is set
        LDY #$0100
wait2:  DEY
        BNE wait2
        LDA #$00
        STA $4200           ; timer off: the flag clears
        LDA $4211
        STA $0123           ; $00
        LDY #$0100
wait3:  LDA $4212           ; the blanks, in more than one line
        STA $0124
        DEY
        BNE wait3
        LDA #200            ; V and H: line 200, dot 200
        STA $4209
        LDA #$30
        STA $4200
        WAI
        STA $4200           ; a write that keeps the timer on keeps the flag
        LDA #$80            ; a transfer cannot write $4200: from $2134 (0) to $004200
        STA $4300
        LDA #$34
        STA $4301
        LDY #$4200
        STY $4302
        LDA #$00
        STA $4304
        LDY #$0001
        STY $4305
        LDA #$01
        STA $420B
        NOP
        LDA #$00            ; a transfer cannot read $4211: from $004211 to $2121
        STA $4300
        LDA #$21
        STA $4301
        LDY #$4211
        STY $4302
        LDY #$0001
        STY $4305
        LDA #$01
        STA $420B
        NOP
        LDA $4211
        STA $0160           ; $80
        LDA $4211
        STA $0161           ; $00

        LDY #260            ; both counters above 255: line 260, dot 300
        STY $4209
        LDY #300
        STY $4207
        WAI
        LDA $213F
        LDA $2137
        LDA $213D
        STA $0162           ; 4: line 260
        LDA $213D
        AND #$01
        STA $0163           ; 1
        LDA $4211

        LDY #20             ; the latch pin, in line 20
        STY $4209
        LDY #10
        STY $4207
        WAI
        LDA $213F
        LDA #$00
        STA $4201           ; the fall of bit 7 latches the counters
        LDA $213D
        STA $0164           ; 20
        LDY #$0200
wait4:  DEY
        BNE wait4
        LDA $213F
        LDA $2137           ; no latch while the pin is 0
        LDA $213D
        STA $0165           ; 20
        LDA #$80
        STA $4201
        LDA $213F
        LDA $2137
        LDA $213D
        STA $0166           ; a later line
        LDA #$00
        STA $4200
        LDA #$A5
        STA $0101
        STP

irq:    PHA
        LDA $4211           ; the flag, which the read clears
        STA $0110,X
        LDA $4211
        STA $0150,X         ; $00: the read clears the flag
        LDA #$00
        STA $4200           ; one IRQ for each mode
        LDA $213F           ; the next read of a counter gives its low byte
        LDA $2137           ; latch the counters
        LDA $213D
        STA $0140,X         ; the line, low byte
        INX
        PLA
        RTI

        .org $FFEE
        .word irq
        .org $FFFC
        .word reset
