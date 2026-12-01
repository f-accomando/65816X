; bench.asm - the benchmark of one minute (docs/progress/system.md). It starts by itself and needs no
; controller. It runs on a SNES, an emulator, or the 65816X; on the first two it skips the parts of
; the 65816X. sim/bench_rom.py adds the font, the HDMA table, and the header, and makes the ROM.
;
; Each timed row runs one unit of work again and again for cfg_frames pictures. The value is
; units * work of one unit / pictures, for one second or for one picture.
;
; The score (version 1) of a column: 9 rows give the time for the same work, in thousandths of the
; time of a SNES (reference * 1000 / value). The score is 9,000,000 / the sum of the 9 times: a SNES
; gives 1000, and a machine twice as fast gives 2000. The references are in sim/bench_rom.py.
;
; WRAM:  $0000 pictures (the NMI counts them), $0002-$003F variables, $0100-$01B3 the results (15
;        rows of 3 columns of 4 bytes, $FFFFFFFF = no value), $01F0 = $A5 at the end, $01F1 = 1 on a
;        65816X, $0200-$09FF the text of the screen, $0A00 the loop in RAM, $0B00-$0D1F the sprites,
;        $0FFF the stack, $1000-$1FFF the buffers of the copies.
frames  = $0000
start   = $0002
count   = $0004             ; 4 bytes
value   = $0008             ; 4 bytes
divisor = $000C
rest    = $000E
factor  = $0010
temp    = $0012             ; 4 bytes
rowx    = $0016             ; the row, times 10
row     = $0018
column  = $001A             ; 0 SNES, 1 accelerated, 2 extended
found   = $001C
rate    = $001E             ; pictures in a second
field   = $0020             ; the place of a number in the text
position= $0022
done_count = $0024
lo      = $0026
hi      = $0028
mid     = $002A
big     = $002C
den     = $0030             ; 4 bytes
sum     = $0034             ; 4 bytes
sindex  = $0038
srow    = $003A
scolumn = $003C
sink    = $00F0             ; 4 bytes: results that nothing reads
loops   = $00F4

        .org $8000
reset:  SEI
        CLC
        XCE
        REP #$30            ; 16-bit A and X
        LDX #$0FFF
        TXS
        LDA #$0000
        TCD
        SEP #$20            ; 8-bit A
        PHK
        PLB

; ---------------------------------------------------------------- the start state of the registers
        LDA #$80
        STA $2100           ; the screen is off
        STZ $4200
        STZ $420B
        STZ $420C
        STZ $420D
        LDA #$FF
        STA $4201
        LDX #$0001
regs:   STZ $2100,X         ; twice: the registers of 2 bytes take 2 writes
        STZ $2100,X
        INX
        CPX #$0034
        BNE regs
        LDX #$0000
vars:   STZ $0000,X
        INX
        CPX #$0200
        BNE vars
        LDX #$0100
none:   LDA #$FF
        STA $0000,X         ; no result yet
        INX
        CPX #$01B4
        BNE none
        LDX #$0200
blank:  STZ $0000,X         ; tile 0 is the space
        INX
        CPX #$0A00
        BNE blank

; ---------------------------------------------------------------- the video memory
        LDA #$80
        STA $2115
        LDX #$0000
        STX $2116
        LDA #$09            ; a fixed source, 2 registers
        STA $4300
        LDA #$18
        STA $4301
        LDX #zero
        STX $4302
        STZ $4304
        LDX #$0000          ; 64 KB
        STX $4305
        LDA #$01
        STA $420B
        LDX #$0000
        STX $2116
        LDA #$01            ; 2 registers
        STA $4300
        LDX #font
        STX $4302
        LDX #$0400          ; 64 tiles of 16 bytes
        STX $4305
        LDA #$01
        STA $420B
        STZ $2121           ; colours: dark blue, then white
        STZ $2122
        LDA #$30
        STA $2122
        LDA #$FF
        STA $2122
        LDA #$7F
        STA $2122
        LDA #$04            ; mode 0: the map of layer 1 at word $0400, its tiles at word 0
        STA $2107
        LDA #$01
        STA $212C

; ---------------------------------------------------------------- the machine
        LDA $5F00           ; the identifier; a SNES gives the open bus ($5F) here
        CMP #$58
        BNE plain
        LDA #$01
        STA $5F01
        LDA $5F01
        CMP #$01
        BNE plain
        STZ $5F01
        LDA #$01
        STA found
        STA $01F1
plain:  LDX #$003C          ; 60 pictures in a second
        LDA $213F
        AND #$10
        BEQ ntsc
        LDX #$0032          ; PAL: 50
ntsc:   STX rate

        LDX #$0000          ; the loop that runs in RAM
ramcopy: LDA loopcode,X
        STA $0A00,X
        INX
        CPX #$0020
        BNE ramcopy

; ---------------------------------------------------------------- the fixed text
        LDX #t_title
        LDY #$0040          ; line 1
        JSR print
        LDX #t_snes
        LDA found
        BEQ machine
        LDX #t_x
machine: LDY #$0080         ; line 2
        JSR print
        LDX #t_head
        LDY #$0100          ; line 4
        JSR print
        LDX #t_video
        LDY #$0500          ; line 20
        JSR print
        LDX #t_na
        LDY #$0540          ; line 21
        JSR print
        LDX #t_units
        LDY #$05C0          ; line 23
        JSR print
        LDX #t_note
        LDY #$0600          ; line 24
        JSR print
        STZ row
        STZ $0019
names:  JSR set_row
        REP #$20
        LDA row             ; the name: names + row * 12
        ASL A
        ASL A
        STA temp
        ASL A
        CLC
        ADC temp
        ADC #t_names
        TAX
        LDA row             ; its line: 5 + row, 64 bytes each
        CLC
        ADC #$0005
        ASL A
        ASL A
        ASL A
        ASL A
        ASL A
        ASL A
        TAY
        SEP #$20
        JSR print
        INC row
        LDA row
        CMP #$0F            ; 15 rows
        BNE names

        LDA $4210
        LDA #$80
        STA $4200           ; the NMI counts the pictures
        JSR show
        LDA #$0F
        STA $2100           ; the screen is on

; ---------------------------------------------------------------- the timed rows
        LDA cfg_skip
        AND #$02
        BEQ timed
        JMP sprites
timed:  STZ row
        STZ done_count
rows:   JSR set_row
        REP #$20            ; the settings choose the rows
        LDA row
        ASL A
        TAX
        LDA rowbit,X
        AND cfg_rows
        SEP #$20
        BNE chosen
        JMP next_row
chosen: STZ column
cols:   LDX rowx
        LDA rowtab+9,X      ; the columns of the row
        LDX column
        AND bits,X
        AND cfg_cols
        BNE wanted
        LDX #t_dash
        JSR put_text
        BRA next_col
wanted: LDA column
        BEQ run             ; the SNES column runs on each machine
        LDA found
        BNE run
        LDX #t_no
        JSR put_text
        BRA next_col
run:    INC done_count
        JSR progress
        LDA found
        BEQ speed_set
        LDA column
        STA $5F01           ; 0 SNES, 1 accelerated, 2 extended
speed_set: JSR measure
        LDA found
        BEQ speed_back
        STZ $5F01
speed_back: JSR result
        JSR put_value
next_col: INC column
        LDA column
        CMP #$03
        BNE cols
next_row: INC row
        LDA row
        CMP #$0C            ; 12 timed rows
        BNE rows

; ---------------------------------------------------------------- the sprites on a line
sprites: LDA cfg_skip
        AND #$01
        BNE finish
        LDX #t_sprites
        LDY #$0580          ; line 22
        JSR print
        JSR show
        LDA #$0C            ; row 12: sprites of 8 x 8
        STA row
        STZ column
        STZ big
        LDA cfg_lines
        STA lo
        LDA cfg_lines+1
        STA hi
        JSR search
        JSR sprite_value
        LDA #$0D            ; row 13: sprites of 16 x 16, 2 tiles each
        STA row
        LDA #$01
        STA big
        LDA cfg_tiles
        STA lo
        LDA cfg_tiles+1
        STA hi
        JSR search
        JSR sprite_value
        LDA #$01
        STA $212C

finish: LDA #$01
        STA $212C
scoring: JSR score
        LDX #t_done
        LDY #$0580
        JSR print
        JSR show
        LDA #$A5
        STA $01F0
forever: BRA forever

; ---------------------------------------------------------------- one measurement
measure: JSR wait_frame
        LDX rowx
        JSR (rowtab+2,X)    ; prepare
        JSR wait_frame
        REP #$20
        LDA frames
        STA start
        STZ count
        STZ count+2
        SEP #$20
again:  LDX rowx
        JSR (rowtab,X)      ; one unit of work
        REP #$20
        INC count
        BNE counted
        INC count+2
counted: LDA frames
        SEC
        SBC start
        CMP cfg_frames
        SEP #$20
        BCC again
        LDX rowx
        JSR (rowtab+4,X)    ; restore
        RTS

; value = count * work [* rate] / pictures [/ 1024]
result: REP #$20
        LDA count
        STA value
        LDA count+2
        STA value+2
        LDX rowx
        LDA rowtab+6,X
        STA factor
        JSR multiply
        LDX rowx
        LDA rowtab+8,X
        AND #$0001          ; for one picture?
        BNE divide_now
        LDA rate
        STA factor
        JSR multiply
divide_now: LDA cfg_frames
        STA divisor
        JSR divide
        LDX rowx
        LDA rowtab+8,X
        AND #$0002          ; in KB?
        BEQ result_end
        LDY #$000A
kb:     LSR value+2
        ROR value
        DEY
        BNE kb
result_end: SEP #$20
        RTS

; value = value * factor (32 x 16 bits, the low 32 bits). A 16 bits on entry and exit
multiply: LDA value
        STA temp
        LDA value+2
        STA temp+2
        STZ value
        STZ value+2
        LDY #$0010
mul_bit: LSR factor
        BCC mul_next
        CLC
        LDA value
        ADC temp
        STA value
        LDA value+2
        ADC temp+2
        STA value+2
mul_next: ASL temp
        ROL temp+2
        DEY
        BNE mul_bit
        RTS

; value = value / divisor, rest = value % divisor (32 / 16 bits). A 16 bits on entry and exit
divide: STZ rest
        LDY #$0020
div_bit: ASL value
        ROL value+2
        ROL rest
        BCS div_sub
        LDA rest
        CMP divisor
        BCC div_next
div_sub: LDA rest
        SEC
        SBC divisor
        STA rest
        INC value
div_next: DEY
        BNE div_bit
        RTS

; ---------------------------------------------------------------- text and results
; rowx = row * 10
set_row: REP #$20
        LDA row
        AND #$00FF
        STA row
        ASL A
        STA temp
        ASL A
        ASL A
        CLC
        ADC temp
        STA rowx
        SEP #$20
        RTS

; the place of the field of this row and column: line 5 + row, character 11 + 7 * column
place:  REP #$20
        LDA column
        AND #$00FF
        ASL A               ; 2 bytes of a character, 7 characters
        STA temp
        ASL A
        ASL A
        ASL A
        SEC
        SBC temp
        CLC
        ADC #$0016
        STA field
        LDA row
        AND #$00FF
        CLC
        ADC #$0005
        ASL A
        ASL A
        ASL A
        ASL A
        ASL A
        ASL A
        CLC
        ADC field
        STA field
        SEP #$20
        RTS

; X = a text of 7 characters: put it into the field
put_text: PHX
        JSR place
        PLX
        LDY field
        JSR print
        JSR show
        RTS

; store value in the results table, and print it right-aligned in the field
put_value: REP #$20
        LDA row             ; results + row * 12 + column * 4
        AND #$00FF
        ASL A
        ASL A
        STA temp
        ASL A
        CLC
        ADC temp
        STA temp
        LDA column
        AND #$00FF
        ASL A
        ASL A
        CLC
        ADC temp
        TAX
        LDA value
        STA $0100,X
        LDA value+2
        STA $0102,X
        SEP #$20
        JSR place
        LDA #$07
        STA position
        REP #$20
        LDA field
        CLC
        ADC #$000C          ; the last character of the field
        STA field
digit:  LDA #$000A
        STA divisor
        JSR divide
        SEP #$20
        LDA rest
        CLC
        ADC #$10            ; tile of "0"
        LDY field
        STA $0200,Y
        LDA #$00
        STA $0201,Y
        REP #$20
        DEC field
        DEC field
        SEP #$20
        DEC position
        REP #$20
        LDA value
        ORA value+2
        BNE digit
        SEP #$20
spaces: LDA position
        BEQ written
        LDY field
        LDA #$00
        STA $0200,Y
        STA $0201,Y
        REP #$20
        DEC field
        DEC field
        SEP #$20
        DEC position
        BRA spaces
written: JSR show
        RTS

; "RUNNING nn" on line 22
progress: LDX #t_running
        LDY #$0580
        JSR print
        REP #$20
        LDA done_count
        AND #$00FF
        STA value
        STZ value+2
        LDA #$000A
        STA divisor
        JSR divide
        SEP #$20
        LDA value
        CLC
        ADC #$10
        STA $0790           ; line 22, characters 8 and 9
        LDA rest
        CLC
        ADC #$10
        STA $0792
        JSR show
        RTS

; X = a text that ends with $FF, Y = the place in the text of the screen (bytes). A 8 bits
print:  LDA $0000,X
        CMP #$FF
        BEQ printed
        STA $0200,Y
        LDA #$00
        STA $0201,Y
        INX
        INY
        INY
        BRA print
printed: RTS

wait_frame: REP #$20
        LDA frames
waiting: CMP frames
        BEQ waiting
        SEP #$20
        RTS

; the text goes to the video memory in the next vertical blank
show:   LDA cfg_skip        ; a short run keeps the screen as it is
        AND #$04
        BNE hidden
        JSR wait_frame
        LDA #$80
        STA $2115
        LDX #$0400
        STX $2116
        LDA #$01
        STA $4300
        LDA #$18
        STA $4301
        LDX #$0200
        STX $4302
        STZ $4304
        LDX #$0800
        STX $4305
        LDA #$01
        STA $420B
hidden: RTS

; ---------------------------------------------------------------- the score
; row 14 of each column: 9,000,000 / the sum of the 9 times; "N/A" if a value is missing
score:  LDA #$0E
        STA row
        STZ column
s_column: LDA column
        BEQ s_compute
        LDA found
        BNE s_compute
        JMP s_none
s_compute: REP #$20
        STZ sum
        STZ sum+2
        STZ sindex
s_item: LDA sindex
        ASL A
        ASL A
        ASL A
        TAX                 ; the entry of the table
        LDA scoretab,X
        AND #$00FF
        STA srow
        LDA column
        AND #$00FF
        STA scolumn
        CMP #$0002
        BNE s_read
        LDA scoretab+1,X    ; the row of the extended column
        AND #$00FF
        CMP srow
        BEQ s_fast          ; the same row: the extended mode is as fast as the fast one
        STA srow
        BRA s_read
s_fast: LDA #$0001
        STA scolumn
s_read: LDA srow            ; results + row * 12 + column * 4
        ASL A
        ASL A
        STA temp
        ASL A
        CLC
        ADC temp
        STA temp
        LDA scolumn
        ASL A
        ASL A
        CLC
        ADC temp
        TAY
        LDA $0100,Y
        STA value
        LDA $0102,Y
        STA value+2
        AND value
        CMP #$FFFF          ; no value
        BNE s_have
        JMP s_missing
s_have: LDA scoretab+2,X    ; a value for one picture: make it a value for one second
        AND #$00FF
        BEQ s_second
        LDA rate
        STA factor
        JSR multiply
s_second: LDA value
        STA den
        LDA value+2
        STA den+2
        LDA scoretab+4,X    ; the reference * 1000
        STA value
        LDA scoretab+6,X
        STA value+2
        LDA #$03E8
        STA factor
        JSR multiply
        JSR scale
        LDA den
        BNE s_time
        JMP s_missing
s_time: STA divisor
        JSR divide
        CLC
        LDA sum
        ADC value
        STA sum
        LDA sum+2
        ADC value+2
        STA sum+2
        INC sindex
        LDA sindex
        CMP #$0009
        BEQ s_total
        JMP s_item
s_total: LDA #$5440         ; 9,000,000
        STA value
        LDA #$0089
        STA value+2
        LDA sum
        STA den
        LDA sum+2
        STA den+2
        JSR scale
        LDA den
        BEQ s_missing
        STA divisor
        JSR divide
        SEP #$20
        JSR put_value
        BRA s_next
s_missing: SEP #$20
s_none: LDX #t_no
        JSR put_text
s_next: INC column
        LDA column
        CMP #$03
        BEQ s_end
        JMP s_column
s_end:  RTS

; halve den and value until den fits in 16 bits. A 16 bits on entry and exit. The REP and the SEP
; around it never run: the assembler follows the widths in the order of the file.
        REP #$20
scale:  LDA den+2
        BEQ scaled
        LSR den+2
        ROR den
        LSR value+2
        ROR value
        BRA scale
scaled: RTS
        SEP #$20

; ---------------------------------------------------------------- the sprite search
; the smallest count in lo..hi that sets the flag of $213E: bit 6 (sprites) or bit 7 (tiles)
search: LDA lo
        CMP hi
        BCS found_lo
        CLC
        ADC hi
        ROR A
        STA mid
        JSR probe
        BEQ more
        LDA mid
        STA hi
        BRA search
more:   LDA mid
        INC A
        STA lo
        BRA search
found_lo: LDA lo
        STA mid
        JSR probe           ; Z = 0 if the flag is set
        RTS

; the value of the row: the count before the flag; "N/A" if no count set the flag
sprite_value: BNE limit
        LDX #t_no
        JSR put_text
        RTS
limit:  LDA lo
        DEC A
        STA value
        STZ value+1
        STZ value+2
        STZ value+3
        LDA big
        BEQ limit_done
        ASL value           ; 2 tiles in each sprite of 16 x 16
limit_done: JSR put_value
        RTS

; draw mid sprites on one line, wait for the picture, and read the flag. Z = 0: set
probe:  LDX #$0000          ; all sprites below the picture
        LDY #$0000          ; x of the next one
hide:   LDA #$00
        STA $0B00,X
        LDA #$F0
        STA $0B01,X
        STZ $0B02,X
        STZ $0B03,X
        INX
        INX
        INX
        INX
        CPX #$0200
        BNE hide
        LDA big             ; the high table: size bit of each sprite
        BEQ small_size
        LDA #$AA
        BRA fill_high
small_size: LDA #$00
fill_high: STA $0B00,X
        INX
        CPX #$0220
        BNE fill_high
        LDX #$0000
        LDY #$0000
        LDA mid
        STA temp
        LDA #$00            ; x
line:   STA $0B00,X
        PHA
        LDA #$64            ; line 100
        STA $0B01,X
        PLA
        CLC
        ADC #$08
        INX
        INX
        INX
        INX
        DEC temp
        BNE line
        JSR wait_frame
        LDA #$80
        STA $2100
        STZ $2101           ; 8 x 8 and 16 x 16, tiles at word 0: tile 0 is empty
        LDX #$0000
        STX $2102
        STZ $4300
        LDA #$04
        STA $4301
        LDX #$0B00
        STX $4302
        STZ $4304
        LDX #$0220
        STX $4305
        LDA #$01
        STA $420B
        LDA #$11
        STA $212C
        LDA #$0F
        STA $2100
        JSR wait_frame      ; the picture with these sprites is over
        LDX #$0000
        LDA big
        BEQ range
        INX
range:  LDA $213E
        AND flags,X
        RTS

; ---------------------------------------------------------------- the units of work
; each one starts and ends with A 8 bits and X 16 bits
nothing: RTS

u_ram:  JMP $0A00
u_rom:  JMP loopcode
u_fast: .byte $22, <loopfar, >loopfar, $80      ; JSL $80:loopfar
        RTS

; 128 passes: the same bytes in RAM, in ROM, and in the fast ROM (with RTL)
loopcode: LDX #$0080
pass:   LDA $1000
        CLC
        ADC #$01
        STA $1000
        DEX
        BNE pass
        RTS
loopfar: LDX #$0080
pass2:  LDA $1000
        CLC
        ADC #$01
        STA $1000
        DEX
        BNE pass2
        RTL

p_fast: LDA #$01
        STA $420D
        RTS
r_fast: STZ $420D
        RTS

u_copy: REP #$20            ; 512 bytes with LDA and STA of 16 bits
        LDX #$01FE
word:   LDA $1000,X
        STA $1800,X
        DEX
        DEX
        BPL word
        SEP #$20
        RTS

u_mvn:  PHB                 ; 512 bytes with MVN
        REP #$20
        LDX #$1000
        LDY #$1800
        LDA #$01FF
        MVN $00,$00
        SEP #$20
        PLB
        RTS

u_mul:  LDX #$0040          ; 64 products of the 5A22
mul5:   LDA #$7B
        STA $4202
        LDA #$C3
        STA $4203
        NOP
        NOP
        NOP
        NOP
        LDA $4216
        STA sink
        LDA $4217
        STA sink+1
        DEX
        BNE mul5
        RTS

u_div:  LDY #$0020          ; 32 divisions of the 5A22
div5:   LDX #$FEDC
        STX $4204
        LDA #$7B
        STA $4206
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        LDA $4214
        STA sink
        LDA $4215
        STA sink+1
        DEY
        BNE div5
        RTS

u_wmul: REP #$30            ; 64 products of 16 x 16 bits with WDM
        LDA #$0040
        STA loops
        LDX #$C357
wmul:   LDA #$7BCD
        WDM $01
        STA sink
        STY sink+2
        DEC loops
        BNE wmul
        SEP #$20
        RTS

u_wdiv: REP #$30            ; 32 divisions of 16 / 16 bits with WDM
        LDA #$0020
        STA loops
        LDX #$007B
wdiv:   LDA #$FEDC
        WDM $02
        STA sink
        STY sink+2
        DEC loops
        BNE wdiv
        SEP #$20
        RTS

u_dma:  STZ $4300           ; 1024 bytes from the ROM to the WRAM port
        LDA #$80
        STA $4301
        LDX #$8000
        STX $4302
        STZ $4304
        LDX #$0400
        STX $4305
        LDX #$1000
        STX $2181
        STZ $2183
        LDA #$01
        STA $420B
        RTS

p_hdma: LDX #$0000          ; 8 channels, one byte on each line, to registers with no effect here
        LDY #$0000
channel: STZ $4300,X
        LDA targets,Y
        STA $4301,X
        REP #$20
        LDA #table
        STA $4302,X
        TXA
        CLC
        ADC #$0010
        PHA
        SEP #$20
        STZ $4304,X
        REP #$20
        PLX
        SEP #$20
        INY
        CPY #$0008
        BNE channel
        LDA #$FF
        STA $420C
        RTS
r_hdma: STZ $420C
        RTS

u_m7:   LDX #$0010          ; 16 changes of the matrix of mode 7: 8 writes each
matrix: STZ $211B
        LDA #$01
        STA $211B
        STZ $211C
        STZ $211C
        STZ $211D
        STZ $211D
        STZ $211E
        LDA #$01
        STA $211E
        DEX
        BNE matrix
        RTS

; ---------------------------------------------------------------- the NMI
nmi:    PHP
        SEP #$20
        PHA
        LDA $004210
        LDA $000000
        CLC
        ADC #$01
        STA $000000
        LDA $000001
        ADC #$00
        STA $000001
        PLA
        PLP
stray:  RTI

; ---------------------------------------------------------------- data
; each row: unit, prepare, restore, work of one unit, flags (1 = for one picture, 2 = in KB),
; columns (1 SNES, 2 accelerated, 4 extended)
rowtab: .word u_ram, nothing, nothing, 128
        .byte 0, 3
        .word u_rom, nothing, nothing, 128
        .byte 0, 3
        .word u_fast, p_fast, r_fast, 128
        .byte 0, 1
        .word u_copy, nothing, nothing, 512
        .byte 2, 3
        .word u_mvn, nothing, nothing, 512
        .byte 2, 3
        .word u_mul, nothing, nothing, 64
        .byte 0, 3
        .word u_div, nothing, nothing, 32
        .byte 0, 3
        .word u_wmul, nothing, nothing, 64
        .byte 0, 4
        .word u_wdiv, nothing, nothing, 32
        .byte 0, 4
        .word u_dma, nothing, nothing, 1024
        .byte 1, 3
        .word u_ram, p_hdma, r_hdma, 128
        .byte 0, 3
        .word u_m7, nothing, nothing, 16
        .byte 1, 3
        .word nothing, nothing, nothing, 0      ; row 12 and 13: the sprites
        .byte 0, 0
        .word nothing, nothing, nothing, 0
        .byte 0, 0
rowbit: .word $0001, $0002, $0004, $0008, $0010, $0020, $0040, $0080, $0100, $0200, $0400, $0800
bits:   .byte 1, 2, 4
flags:  .byte $40, $80
targets: .byte $26, $27, $28, $29, $32, $26, $27, $28
zero:   .byte 0, 0
; the settings: sim/bench_rom.py changes them for a short run
cfg_frames: .word 170
cfg_skip: .byte 0           ; 1 = no sprite test, 2 = no timed rows, 4 = no screen while it runs
cfg_rows: .word $0FFF       ; the timed rows that run
cfg_cols: .byte 7           ; the columns that run
cfg_lines: .byte 1, 128     ; the range of the sprite search
cfg_tiles: .byte 1, 32
