; ppu_demo.asm - the whole picture path on the system (PPU step P15): DMA loads the video
; memories, then mode 1 with sprites, windows, colour math, and HDMA shows them.
; The data are not in this file: sim/ppu_sys.py puts them at these places of the cartridge.
;   $01:8000  video memory, 32 KB          $00:C000  colours, 512 bytes
;   $00:C200  sprite memory, 544 bytes     $00:9000  HDMA table of the window (two bytes)
;   $00:9800  HDMA table of the fixed colour       $00:A000  HDMA table of the scroll
        .org $8000
reset:  CLC
        XCE
        SEP #$20
        REP #$10
        LDA #$80
        STA $2100           ; black screen: the memories are free

        LDA #$80            ; video memory: 32 KB from word 0, channel 7, mode 1
        STA $2115
        LDX #$0000
        STX $2116
        LDA #$01
        STA $4370
        LDA #$18
        STA $4371
        LDX #$8000
        STX $4372
        LDA #$01
        STA $4374
        LDX #$8000
        STX $4375
        LDA #$80
        STA $420B

        LDA #$00            ; colours: 512 bytes to $2122
        STA $2121
        STA $4370
        STA $4374
        LDA #$22
        STA $4371
        LDX #$C000
        STX $4372
        LDX #$0200
        STX $4375
        LDA #$80
        STA $420B

        LDX #$0000          ; sprite memory: 544 bytes to $2104
        STX $2102
        LDA #$04
        STA $4371
        LDX #$C200
        STX $4372
        LDX #$0220
        STX $4375
        LDA #$80
        STA $420B

        LDA #$01            ; sprites 8 x 8 and 16 x 16, tiles at word $2000
        STA $2101
        LDA #$09            ; mode 1, layer 3 in front
        STA $2105
        LDA #$38            ; maps at words $3800, $3C00, and $3400
        STA $2107
        LDA #$3C
        STA $2108
        LDA #$34
        STA $2109
        LDA #$10            ; tiles of layers 1 and 2 at words 0 and $1000
        STA $210B
        LDA #$03            ; tiles of layer 3 at word $3000
        STA $210C
        LDA #$00            ; scroll
        STA $210D
        STA $210D
        STA $210F
        STA $210F
        LDA #$07
        STA $2110
        LDA #$00
        STA $2110
        STA $2111
        STA $2111
        STA $2112
        STA $2112
        LDA #$17            ; main screen: layers 1, 2, 3 and sprites
        STA $212C
        LDA #$02            ; sub screen: layer 2
        STA $212D
        LDA #$03            ; layer 1: window 1, inverted, so the layer stays inside it
        STA $2123
        LDA #$20            ; window 1 is the colour window
        STA $2125
        LDA #$01
        STA $212E
        LDA #$10            ; math with the fixed colour, inside the colour window
        STA $2130
        LDA #$21            ; add, on layer 1 and colour 0
        STA $2131
        LDA #$E0
        STA $2132

        LDA #$01            ; channel 1: the window, two registers, direct
        STA $4310
        LDA #$26
        STA $4311
        LDX #$9000
        STX $4312
        LDA #$00
        STA $4314
        STA $4320           ; channel 2: the fixed colour, one register
        LDA #$32
        STA $4321
        LDX #$9800
        STX $4322
        LDA #$00
        STA $4324
        LDA #$02            ; channel 3: the scroll of layer 2, one register two times
        STA $4330
        LDA #$0F
        STA $4331
        LDX #$A000
        STX $4332
        LDA #$00
        STA $4334

wait:   LDA $4212
        BPL wait            ; the vertical blank
        LDA #$0E
        STA $420C
        LDA #$0F
        STA $2100           ; screen on
        STP

        .org $FFFC
        .word reset
