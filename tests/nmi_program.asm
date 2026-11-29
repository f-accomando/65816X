; nmi_program.asm - the NMI of the 5A22 (tb/tb_snes_nmi.v).
; Results: $0101 = $A5 at the end; $0110 = 1 after the first handler; $0111 the number of handlers;
; $0120 and $0121 two reads of $4210 in the handler; $0122 the number after a blank with the NMI
; off; $0123 the number after a second enable; $0124 $4210 after a blank without a read; $0113 = 1
; before the loop of part D; $0125 the read that ends that loop.
        .org $8000
reset:  CLC
        XCE
        SEP #$20
        LDA #$80
        STA $4200           ; NMI on
        WAI
        LDA #$01
        STA $0110           ; after the handler

        LDA #$00            ; part B: the NMI off at the start of a blank
        STA $4200
vis1:   LDA $4212
        BMI vis1
blank1: LDA $4212
        BPL blank1
        NOP
        NOP
        LDA $0111
        STA $0122           ; 1: no NMI while off
        LDA #$80
        STA $4200           ; the flag is still set: the NMI comes now
        NOP
        NOP
        LDA #$00
        STA $4200
        LDA #$80
        STA $4200           ; the handler read the flag: no second NMI
        NOP
        NOP
        LDA $0111
        STA $0123           ; 2

        LDA #$00            ; part C: a blank without a read
        STA $4200
vis2:   LDA $4212
        BMI vis2
blank2: LDA $4212
        BPL blank2
vis3:   LDA $4212
        BMI vis3
        LDA $4210
        STA $0124           ; $02: the flag ended with the blank

        LDA #$01            ; part D: the bench starts a blank in the clk of a read
        STA $0113
race:   LDA $4210
        BPL race
        STA $0125           ; $82
        LDA #$A5
        STA $0101
        STP

nmi:    PHA
        LDA $4210           ; the flag, which the read clears
        STA $0120
        LDA $4210
        STA $0121           ; $02
        LDA $0111
        CLC
        ADC #$01
        STA $0111
        PLA
        RTI

        .org $FFEA
        .word nmi
        .org $FFFC
        .word reset
