; Programma di collaudo per il sistema SNES+ (LoROM, banco 0)
        .org $8000
reset:  CLC
        XCE                 ; modalita' nativa
        REP #$30            ; A, X, Y a 16 bit

; T1: aritmetica a 16 bit
        LDA #$1234
        CLC
        ADC #$0001
        STA $7E0000         ; 35 12

; T2: 8 bit e propagazione del carry
        SEP #$20
        LDA #$FF
        CLC
        ADC #$01            ; A=00, C=1
        STA $7E0002         ; 00
        LDA #$00
        ADC #$00            ; A=01
        STA $7E0003         ; 01

; T3: ciclo con BNE all'indietro
        REP #$30
        LDY #$0005
        LDA #$0000
loop:   CLC
        ADC #$0003
        DEY
        BNE loop
        STA $7E0004         ; 0F 00

; T4: JSR / RTS (il byte alto di 'sub' e' $E8 = INX: se RTS tornasse un byte prima, X cambierebbe)
        REP #$30
        LDX #$0000
        JSR sub
        STA $7E0006         ; EF BE
        TXA
        STA $7E0026         ; 00 00

; T16: il moltiplicatore impiega 8 cicli: letto subito il prodotto e' ancora parziale
        SEP #$20
        LDA #$FF
        STA $4202
        LDA #$09
        STA $4203           ; 255 * 9 = $08F7
        LDA $4216           ; dopo 3 passi: 7 * 9 = $3F
        STA $7E0040         ; 3F
        NOP
        NOP
        LDA $4216
        STA $7E0041         ; F7
        LDA $4217
        STA $7E0042         ; 08

; T5: moltiplicatore e divisore hardware del 5A22 (si attendono i risultati)
        SEP #$20
        LDA #$07
        STA $4202
        LDA #$09
        STA $4203
        NOP
        NOP
        NOP
        LDA $4216
        STA $7E0008         ; 3F
        LDA $4217
        STA $7E0009         ; 00
        LDA #$E8
        STA $4204
        LDA #$03
        STA $4205
        LDA #$07
        STA $4206           ; 1000 / 7, 16 cicli
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        LDA $4214
        STA $7E0020         ; 8E (142)
        LDA $4216
        STA $7E0021         ; 06 (resto)

; T6: DMA ROM -> VRAM (modo 1: $2118/$2119)
        LDA #$80
        STA $2115
        LDA #$00
        STA $2116
        STA $2117
        LDA #$01
        STA $4300
        LDA #$18
        STA $4301
        LDA #$00
        STA $4302
        LDA #$E9
        STA $4303
        LDA #$00
        STA $4304
        LDA #$04
        STA $4305
        LDA #$00
        STA $4306
        LDA #$01
        STA $420B

; T7: rilettura VRAM
        LDA #$00
        STA $2116
        STA $2117
        LDA $2139
        STA $7E001A         ; 11
        LDA $213A
        STA $7E001B         ; 22
        LDA $2139
        STA $7E001C         ; 33
        LDA $213A
        STA $7E001D         ; 22
        LDA $2139
        STA $7E006B         ; 33
        LDA $213A
        STA $7E006C         ; 44

; T22: durante l'immagine una scrittura in VRAM si perde; in blank no
        LDA #$0F
        STA $2100           ; immagine accesa (riga attiva)
        LDA #$00
        STA $2116
        STA $2117
        LDA #$AA
        STA $2118
        LDA #$BB
        STA $2119           ; persa
        LDA #$80
        STA $2100           ; di nuovo schermo nero
        LDA #$00
        STA $2116
        STA $2117
        LDA $2139
        STA $7E006D         ; 11
        LDA $213A
        STA $7E006E         ; 22

; T14: in modalita' SNES ($5F01 = 0) WDM non fa nulla
        REP #$30
        LDA #$1234
        LDX #$0010
        LDY #$5555
        WDM $01
        STA $7E0034         ; 34 12
        TYA
        STA $7E0036         ; 55 55

; T15: anche in modalita' accelerata ($5F01 = 1) WDM non fa nulla
        SEP #$20
        LDA #$01
        STA $5F01
        REP #$30
        LDA #$4321
        WDM $01
        STA $7E0038         ; 21 43

; modalita' estesa: $5F01 = 2
        SEP #$20
        LDA #$02
        STA $5F01
        LDA $5F01
        STA $7E003A         ; 02

; T8: estensioni enhanced WDM (MUL, DIV, MAC)
        REP #$30
        LDA #$1234
        LDX #$0010
        WDM $01             ; A=2340, Y=0001
        STA $7E000A         ; 40 23
        TYA
        STA $7E000C         ; 01 00
        LDA #$1000
        LDX #$0007
        WDM $02             ; A=0249, Y=0001
        STA $7E000E         ; 49 02
        TYA
        STA $7E0010         ; 01 00
        WDM $05
        LDA #$0100
        LDX #$0100
        WDM $03
        WDM $03
        WDM $04             ; A=0000, Y=0002
        STA $7E0012         ; 00 00
        TYA
        STA $7E0014         ; 02 00

; T17: WDM DIV per zero: A = $FFFF, Y = vecchio A
        REP #$30
        LDA #$1111
        LDX #$0000
        WDM $02
        STA $7E003C         ; FF FF
        TYA
        STA $7E003E         ; 11 11

; T18: moltiplicazione con segno (i due segni, uno per volta e insieme)
        REP #$30
        LDA #$FFFE
        LDX #$0003
        WDM $06             ; -2 * 3 = $FFFFFFFA
        STA $7E0044         ; FA FF
        TYA
        STA $7E0046         ; FF FF
        LDA #$0005
        LDX #$FFF9
        WDM $06             ; 5 * -7 = $FFFFFFDD
        STA $7E0048         ; DD FF
        TYA
        STA $7E004A         ; FF FF
        LDA #$FFF0
        LDX #$FFF0
        WDM $06             ; -16 * -16 = $00000100
        STA $7E004C         ; 00 01
        TYA
        STA $7E004E         ; 00 00

; T19: divisione con segno; V = 1 solo per -32768 / -1 e per lo zero
        LDA #$FF9C
        LDX #$0007
        WDM $07             ; -100 / 7 = -14, resto -2
        STA $7E0050         ; F2 FF
        TYA
        STA $7E0052         ; FE FF
        LDA #$0064
        LDX #$FFF9
        WDM $07             ; 100 / -7 = -14, resto 2
        STA $7E0054         ; F2 FF
        TYA
        STA $7E0056         ; 02 00
        LDA #$8000
        LDX #$FFFF
        WDM $07             ; -32768 / -1: A = $8000, V = 1
        BVS ovf
        LDA #$0000
ovf:    STA $7E0058         ; 00 80
        TYA
        STA $7E005A         ; 00 00
        LDA #$0009
        LDX #$0002
        WDM $07             ; 9 / 2: V = 0
        BVC nov
        LDA #$FFFF
nov:    STA $7E005C         ; 04 00

; T20: somma di prodotti con segno e caricamento del totale
        WDM $05
        LDA #$FFFF
        LDX #$0005
        WDM $08
        WDM $08             ; -5 - 5 = $FFFFFFF6
        WDM $04
        STA $7E005E         ; F6 FF
        TYA
        STA $7E0060         ; FF FF
        LDY #$0001
        LDA #$2340
        WDM $09             ; totale = $00012340
        LDA #$0002
        LDX #$FFFF
        WDM $08             ; totale - 2 = $0001233E
        LDA #$0000
        TAY
        WDM $04
        STA $7E0062         ; 3E 23
        TYA
        STA $7E0064         ; 01 00
        SEP #$20
        LDA $5F03
        STA $7E0066         ; 02

; T9: registri enhanced, porte APU (handshake reale IPL), pila
        SEP #$20
        LDA $5F00
        STA $7E0016         ; 58
apu_aa: LDA $2140
        CMP #$AA
        BNE apu_aa
        STA $7E0017         ; AA
apu_bb: LDA $2141
        CMP #$BB
        BNE apu_bb
        STA $7E0018         ; BB
        LDA #$CC
        STA $2140
apu_cc: LDA $2140
        CMP #$CC
        BNE apu_cc
        STA $7E0019         ; CC
        REP #$20
        LDA #$A55A
        PHA
        LDA #$0000
        PLA
        STA $7E001E         ; 5A A5

; T10: abs,X e mirror della WRAM
        REP #$30
        LDX #$0002
        LDA #$ABCD
        STA $0100,X
        LDA $0102
        STA $7E0022         ; CD AB

; T11: CMP e BEQ
        SEP #$20
        LDA #$05
        CMP #$05
        BEQ eqok
        LDA #$00
        BRA eqend
eqok:   LDA #$77
eqend:  STA $7E0024         ; 77

; T12: porta WRAM $2180-$2183 con auto-incremento
        SEP #$20
        LDA #$30
        STA $2181
        LDA #$00
        STA $2182
        STA $2183
        LDA #$AA
        STA $2180
        LDA #$BB
        STA $2180           ; WRAM[30]=AA, WRAM[31]=BB

; T13: lettura dalla porta WRAM $2180 con auto-incremento
        LDA #$30
        STA $2181           ; WMADD = $00030 ($2182 e $2183 sono gia' 0)
        LDA $2180           ; AA (WRAM[30]), WMADD -> $00031
        STA $7E0032
        LDA $2180           ; BB (WRAM[31])
        STA $7E0033

; T21: in modalita' di emulazione WDM non fa nulla, anche in modalita' estesa
        REP #$30
        LDA #$1234
        LDX #$0010
        LDY #$5555
        SEC
        XCE                 ; emulazione: A, X, Y a 8 bit
        WDM $01
        STA $7E0067         ; 34
        TYA
        STA $7E0068         ; 55
        CLC
        XCE
        REP #$30
        STA $7E0069         ; 55 12: anche la parte alta di A (B) e' intatta

; T23: R0-R7, DOT3, CROSS3
        REP #$30
        LDA #$0002
        LDY #$FFFD          ; A=(2, -3, 4)
        WDM $20
        LDA #$0004
        LDY #$0000
        WDM $21
        LDA #$0005
        LDY #$FFFC          ; B=(5, -4, -2)
        WDM $22
        LDA #$FFFE
        LDY #$0000
        WDM $23
        WDM $0A             ; DOT3 = 2*5 + (-3)*(-4) + 4*(-2) = 14 ($000E)
        WDM $04
        STA $7E006F
        WDM $0B             ; CROSS3 = (22, 24, 7) in R4, R5, R6
        WDM $2C
        STA $7E0071
        WDM $2D
        STA $7E0073
        WDM $2E
        STA $7E0075
        LDA #$1234
        LDY #$ABCD
        WDM $27
        LDA #$0000
        LDY #$0000
        WDM $2F
        STA $7E0077
        STY $7E0079

; T24: cartridge SRAM ($70:0000-$7FFF in LoROM)
        SEP #$20
        LDA #$A5
        STA $700000
        LDA #$5A
        STA $707FFF
        LDA $700000
        STA $7E007B
        LDA $717FFF         ; mirrored every 32 KB
        STA $7E007C

; T25: DMA WRAM -> $2180 must not overwrite WRAM
        LDA #$77
        STA $7E007D
        LDA #$99
        STA $7E007E
        LDA #$7D
        STA $2181
        LDA #$00
        STA $2182
        STA $2183
        STA $4300
        LDA #$80
        STA $4301
        LDA #$7E
        STA $4302
        LDA #$00
        STA $4303
        LDA #$7E
        STA $4304
        LDA #$01
        STA $4305
        LDA #$00
        STA $4306
        LDA #$01
        STA $420B

; T26: 32-bit WDM operations (MUL32, DIV32, ADD32, SUB32)
        REP #$30
        LDA #$0005
        LDY #$0004
        WDM $20             ; R0 = $00040005
        LDA #$0001
        LDY #$0001
        WDM $21             ; R1 = $00010001
        WDM $0C             ; MUL32 -> R2 = $00090005
        WDM $2A
        STA $7E007F         ; 05 00
        TYA
        STA $7E0081         ; 09 00
        WDM $0D             ; DIV32 -> R2 = $00000004
        WDM $2A
        STA $7E0083         ; 04 00
        WDM $0E             ; ADD32 -> R2 = $00050006
        WDM $2A
        STA $7E0085         ; 06 00
        WDM $0F             ; SUB32 -> R2 = $00030004
        WDM $2A
        STA $7E0087         ; 04 00

; MEMSEL: with bit 0 of $420D, the ROM of the upper banks takes 6 master clocks. The monitors of
; the benches check the length of each cycle, also in accelerated mode above
        SEP #$20
        LDA #$00
        STA $5F01           ; SNES mode
        LDA #$01
        STA $420D
        JML $80E820
back:   LDA #$00
        STA $420D
        REP #$30

done:   BRA done

        .org $E800
sub:    REP #$30
        LDA #$BEEF
        RTS

        .org $E820          ; runs in bank $80
        NOP
        NOP
        JML back

        .org $E900          ; dati del DMA
        .byte $11,$22,$33,$44

        .org $FFFC
        .word reset
