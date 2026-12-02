; boot.asm - the program of the boot ROM (phase F4, step S7, docs/design/memory.md). It reads a
; ROM from an SD card into the cartridge memory, turns the boot ROM off, and starts the ROM as the
; reset of the console does. sim/gen_boot_rom.py puts it into rtl/boot_rom.v; the registers are in
; rtl/boot_unit.v.
; The card: SDHC or SDXC. Sector 0 holds "65816X", a version (1), and the size code (the ROM has
; 32 KB << code); the ROM starts at sector 1 (sim/card_image.py).
; The screen: blue while the card loads. It stays red without a card that answers, yellow without an
; image of a ROM, magenta after a sector that cannot be read.
; WRAM: $0010 a command; $0020 the sector; $0022 the speed bit of $5F09; $0026 the sectors left;
; $0028 a colour; $0200 sector 0; $0400 the last instructions.

        .org $F000
reset:  SEI
        CLC
        XCE
        REP #$10                ; X and Y of 16 bits, A of 8
        LDA #$01
        STA $5F01               ; accelerated
        LDA #$00                ; a blue screen
        STA $2121
        STA $2122
        LDA #$7C
        STA $2122
        LDA #$0F
        STA $2100

        LDX #$1000              ; the card needs 1 ms after its power: this loop takes 2 ms
pause:  DEX
        BNE pause
        LDA #$00
        STA $0022               ; the slow clock
        STA $5F09               ; the card is not selected
        LDY #$0010              ; 128 clocks without a selection start its SPI mode
wake:   JSR get
        DEY
        BNE wake

        LDY #$0010              ; CMD0: go to the idle state
idle:   PHY
        LDX #cmd0
        JSR command
        PLY
        CMP #$01
        BEQ isidle
        DEY
        BNE idle
lost:   JMP nocard
isidle: LDX #cmd8               ; CMD8: the voltage, and the pattern $AA back
        JSR command
        CMP #$01
        BNE lost
        JSR get
        JSR get
        JSR get
        JSR get
        CMP #$AA
        BNE lost
        LDY #$2000              ; ACMD41 until the card is ready: some seconds at most
begin:  PHY
        LDX #cmd55
        JSR command
        LDX #cmd41
        JSR command
        PLY
        CMP #$00
        BEQ ready
        DEY
        BNE begin
lost2:  JMP nocard
ready:  LDX #cmd58              ; CMD58: the card must take sector numbers (bit 30 of the register)
        JSR command
        CMP #$00
        BNE lost2
        JSR get
        AND #$40
        BEQ lost2
        JSR get
        JSR get
        JSR get
        JSR deselect
        LDA #$02
        STA $0022               ; the fast clock

        LDA #$00                ; sector 0
        STA $0020
        STA $0021
        JSR open
        LDX #$0200
        LDY #$0200
head:   JSR get
        STA $0000,X
        INX
        DEY
        BNE head
        JSR close
        LDA $0200
        CMP #$36                ; "65816X"
        BNE none
        LDA $0201
        CMP #$35
        BNE none
        LDA $0202
        CMP #$38
        BNE none
        LDA $0203
        CMP #$31
        BNE none
        LDA $0204
        CMP #$36
        BNE none
        LDA $0205
        CMP #$58
        BNE none
        LDA $0206               ; the version
        CMP #$01
        BNE none
        LDA $0207               ; bits 3:0 = size (0..8), bits 5:4 = mapper (0..2), bits 7:6 = 0
        AND #$C0
        BNE none
        LDA $0207
        AND #$30
        CMP #$30
        BEQ none
        LDA $0207
        AND #$0F
        CMP #$09
        BCC sizeok
none:   JMP noimage
sizeok: LDA $0207
        STA $5F05
        REP #$20
        LDA $0207
        AND #$000F
        TAX
        LDA #$0040              ; 32 KB are 64 sectors
double: DEX
        BMI counted
        STA $0026
        CLC
        ADC $0026
        BRA double
counted:
        STA $0026
        LDA #$0001              ; the ROM starts at sector 1
        STA $0020
        SEP #$20
        LDA #$00                ; and at byte 0 of the memory
        STA $5F10
        STA $5F11
        STA $5F12

sector: JSR open
        STA $5F14               ; the 512 bytes go to the memory
copy:   LDA $5F14
        BMI copy
        JSR close
        REP #$20
        LDA $0020
        INC A
        STA $0020
        LDA $0026
        DEC A
        STA $0026
        SEP #$20                ; keeps the zero flag of the count
        BNE sector

        LDX #$003F              ; the last instructions run in the WRAM
move:   LDA leave,X
        STA $0400,X
        DEX
        BPL move
        JMP $0400

; open: asks for the sector in $0020 and waits for the start of its data. close: takes the check
; bytes and ends the command.
open:   LDA #$51                ; CMD17: read one sector
        STA $0010
        LDA #$00
        STA $0011
        STA $0012
        LDA $0021
        STA $0013
        LDA $0020
        STA $0014
        LDA #$FF
        STA $0015
        LDX #$0010
        JSR command
        CMP #$00
        BNE failed
        LDY #$0000              ; 65536 bytes at most
token:  JSR get
        CMP #$FE
        BEQ opened
        DEY
        BNE token
failed: JMP readerr
opened: RTS
close:  JSR get
        JSR get
        JMP deselect

; command: sends the 6 bytes at X and returns the first byte of the answer in A ($FF: none). The
; card stays selected.
command:
        JSR deselect
        LDA $0022
        ORA #$01
        STA $5F09
        JSR get
        LDY #$0006
send:   LDA $0000,X
        JSR xfer
        INX
        DEY
        BNE send
        LDY #$0010
answer: JSR get
        BPL answered
        DEY
        BNE answer
        LDA #$FF
answered:
        RTS

; deselect: ends the selection, and gives the card 8 clocks. get: takes one byte. xfer: sends A and
; takes one byte.
deselect:
        LDA $0022
        STA $5F09
get:    LDA #$FF
xfer:   STA $5F08
busy:   LDA $5F09
        BMI busy
        LDA $5F08
        RTS

cmd0:   .byte $40, $00, $00, $00, $00, $95
cmd8:   .byte $48, $00, $00, $01, $AA, $87
cmd55:  .byte $77, $00, $00, $00, $00, $FF
cmd41:  .byte $69, $40, $00, $00, $00, $FF
cmd58:  .byte $7A, $00, $00, $00, $00, $FF

nocard: REP #$20
        LDA #$001F              ; red
        JMP show
noimage:
        REP #$20
        LDA #$03FF              ; yellow
        JMP show
readerr:
        REP #$20
        LDA #$7C1F              ; magenta
show:   STA $0028
        SEP #$20
        LDA #$00
        STA $2121
        LDA $0028
        STA $2122
        LDA $0029
        STA $2122
        LDA #$0F
        STA $2100
halt:   BRA halt

; leave: 64 bytes at most, copied to $0400: no jump into itself
leave:  LDA #$80                ; the screen off, and colour 0 black
        STA $2100
        LDA #$00
        STA $2121
        STA $2122
        STA $2122
        STA $5F09
        STA $5F01               ; the speed of the console
        SEP #$30
        LDA #$01
        STA $5F04               ; the cartridge takes the place of the boot ROM
        LDX #$00
        LDY #$00
        LDA #$00
        SEC
        XCE                     ; the mode of the reset
        .byte $6C, $FC, $FF     ; JMP ($FFFC): the reset vector of the ROM

        .org $FFE0
        .word reset, reset, reset, reset, reset, reset, reset, reset
        .word reset, reset, reset, reset, reset, reset, reset, reset
