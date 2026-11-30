; speed_program.asm - one loop, counted for one picture in SNES mode and in accelerated mode
; (tb/tb_speed.v). Results: $0100-$0101 the passes in SNES mode, $0102-$0103 the passes in
; accelerated mode, $0104 = $A5 at the end.
        .org $8000
reset:  CLC
        XCE
        SEP #$20            ; 8-bit accumulator
        REP #$10            ; 16-bit X
        JSR count           ; SNES mode, as after reset
        STX $0100
        LDA #$01
        STA $5F01           ; accelerated mode
        JSR count
        STX $0102
        LDA #$00
        STA $5F01           ; SNES mode again
        LDA #$A5
        STA $0104
done:   BRA done

; count the passes of a loop from one vertical blank to the next. A 8 bits, X 16 bits
count:  LDA $4212
        BMI count           ; wait until the picture is drawn again
start:  LDA $4212
        BPL start           ; the start of a vertical blank
        LDX #$0000
blank:  INX
        LDA $4212
        BMI blank
view:   INX
        LDA $4212
        BPL view
        RTS

        .org $FFFC
        .word reset
