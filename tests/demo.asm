; demo.asm - the program of the demo ROM (sim/demo_rom.py builds it).
; It copies the colours, the maps, and the tiles from ROM bank 1 with the DMA, and shows a
; picture in mode 1: coloured tiles on layer 1, and large letters on layer 3.
        .org $8000
reset:  SEI
        CLC
        XCE                 ; native mode
        REP #$10            ; X: 16 bits
        SEP #$20            ; A: 8 bits
        LDA #$80
        STA $2100           ; black screen: the video memories are free
        LDA #$09
        STA $2105           ; mode 1, layer 3 with priority in front
        LDA #$00
        STA $2107           ; map of layer 1 at word $0000
        LDA #$04
        STA $2109           ; map of layer 3 at word $0400
        LDA #$01
        STA $210B           ; tiles of layer 1 at word $1000
        LDA #$02
        STA $210C           ; tiles of layer 3 at word $2000
        LDA #$00
        STA $210D
        STA $210D           ; layer 1: scroll across 0
        STA $2111
        STA $2111           ; layer 3: scroll across 0
        LDA #$FF
        STA $210E
        LDA #$03
        STA $210E           ; layer 1: scroll down -1, so the first line shows row 0
        LDA #$FF
        STA $2112
        LDA #$03
        STA $2112           ; layer 3: the same

; colours: 512 bytes from $01:8000 to $2122
        LDA #$00
        STA $2121
        STA $4300           ; one byte to one register
        LDA #$22
        STA $4301
        LDA #$01
        STA $4304           ; source bank 1
        LDX #$8000
        STX $4302
        LDX #$0200
        STX $4305
        LDA #$01
        STA $420B

; video memory: words to $2118 and $2119
        LDA #$80
        STA $2115
        LDA #$01
        STA $4300           ; two bytes to two registers
        LDA #$18
        STA $4301

        LDX #$0000          ; map of layer 1
        STX $2116
        LDX #$8200
        STX $4302
        LDX #$0800
        STX $4305
        LDA #$01
        STA $420B

        LDX #$0400          ; map of layer 3
        STX $2116
        LDX #$8A00
        STX $4302
        LDX #$0800
        STX $4305
        LDA #$01
        STA $420B

        LDX #$1000          ; tiles of layer 1
        STX $2116
        LDX #$9200
        STX $4302
        LDX #$0060
        STX $4305
        LDA #$01
        STA $420B

        LDX #$2000          ; tiles of layer 3
        STX $2116
        LDX #$9400
        STX $4302
        LDX #$0020
        STX $4305
        LDA #$01
        STA $420B

        LDA #$05
        STA $212C           ; show the layers 1 and 3
        LDA #$0F
        STA $2100           ; screen on
done:   BRA done
