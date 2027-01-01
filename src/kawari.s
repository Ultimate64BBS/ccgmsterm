; CCGMS Terminal
;
; This project is licensed under the BSD 3-Clause License.
;
; VIC-II Kawari: hardware 80 column text for the ANSI 80 mode
;
; With the Kawari option on (F7 menu) and the chip present, ansi80.s draws
; into Kawari's 80x25 text screen instead of the soft-80 bitmap: 8x8 pixel
; characters, and the chip scrolls, erases, blinks and underlines.
;
; * kawari_init looks for the chip once at startup and loads the font into
;   video memory, in CP437 order, so that a character needs no translation.
; * ansi80.s jumps to the kawari_* drawing routines if kawari_active is set.
; * 80columns.s calls kawari_hw_on/off when it shows or hides its screen.
;
; A cell has one color. The background is $D021, black here; a blank with a
; colored background is a reversed blank in that color, and black text on a
; color is reversed text. Any other text on a color gets a black background.
;
; Registers: doc/REGISTERS.md in the vicii-kawari repository. Between calls,
; the port functions and index registers are 0.

KV_IDX1		= $d035	; port 1 index; DMA: count lo
KV_IDX2		= $d036	; port 2 index; DMA: count hi
KV_MODE1	= $d037
KV_MODE2	= $d038
KV_LO1		= $d039	; port 1 address; DMA: destination
KV_HI1		= $d03a
KV_VAL1		= $d03b	; port 1 data; DMA: start
KV_LO2		= $d03c	; port 2 address; DMA: source, or the byte to fill with
KV_HI2		= $d03d
KV_VAL2		= $d03e	; port 2 data
KV_FLAGS	= $d03f

; KV_FLAGS
KVF_INC1	= $01	; port 1 counts up
KVF_DMA		= $0f
KVF_OVERLAY	= $20	; port 1 reaches the extra registers
KVF_LOCK	= $80	; hide all of this again
; extra registers
KVX_CAP_LO	= $87	; bit 7: has the hires modes
; DMA functions
KVD_UP		= 1	; copy, first byte first
KVD_DOWN	= 2	; copy, last byte first
KVD_FILL	= 4
; color byte
KVC_BLINK	= $10
KVC_UNDERLINE	= $20
KVC_REVERSE	= $40

; video memory
KV_CHARS	= $1000	; 2 * 256 characters
KV_MATRIX	= $2000
KV_COLOR	= $2800
KV_TO_COLOR	= $08	; what to set in the high byte to get from one to the other
.assert KV_COLOR = KV_MATRIX + KV_TO_COLOR*256, error

.export kawari_hw_on, kawari_hw_off

;----------------------------------------------------------------------
kawari_found:	.byte 0	; $80: there is a Kawari with the hires modes
kawari_active:	.byte 0	; $80: the ANSI mode draws with it
kv_shown:	.byte 0	; its picture is on
kv_bg:		.byte 0	; $D021 before that
kv_cnt:		.word 0
kv_row:		.byte 0
kv_op:		.byte 0

;----------------------------------------------------------------------
; make the registers visible. C=0: done, all port functions off;
; C=1: there is no Kawari
kv_unlock:
	ldy #2		; firmware before 1.20 can miss the first time
@try:	ldx #3
:	lda @key,x
	sta KV_FLAGS
	dex
	bpl :-
	inx
	stx KV_FLAGS
	clc
	lda KV_FLAGS
	beq @rts
	dey
	bne @try
	sec
@rts:	rts
@key:	.byte $32,$43,$49,$56	; "VIC2" backwards

;----------------------------------------------------------------------
; called by ansi80_enter, before it clears the screen
kawari_enter:
	jsr kawari_leave
	lda kawari_opt
	beq kv_rts
	bit kawari_found
	bpl kv_rts
	jsr kv_unlock
	bcs kv_rts
	lda #$80
	sta kawari_active
	bit col80_active	; not while a 40 column menu is shown
	bpl kv_rts
; runs into kawari_hw_on

; show the picture (also after a pause)
kawari_hw_on:
	bit kawari_active
	bpl kv_rts
	lda $d021
	sta kv_bg
	lda #0
	sta $d021
	lda #(KV_COLOR/2048)*16 + KV_MATRIX/2048
	sta KV_MODE2
	lda #$10 + KV_CHARS/4096	; hires, mode 0: 80 column text
	sta KV_MODE1
	sta kv_shown
kv_rts:	rts

; called by ansi80_leave
kawari_leave:
	bit kawari_active
	bpl kv_rts
	jsr kawari_hw_off
	lda #0
	sta kawari_active
	lda #KVF_LOCK
	sta KV_FLAGS
	rts

; hide the picture
kawari_hw_off:
	lda kv_shown
	beq kv_rts
	lda kv_bg
	sta $d021
	lda #0
	sta kv_shown
	sta KV_MODE1
	rts

; the option may have changed (F7 menu): an ANSI screen that is now drawn
; the other way starts again, empty
kawari_changed:
	bit ansi80_active
	bpl kv_rts
	lda kawari_opt
	beq :+
	lda kawari_found
:	cmp kawari_active
	beq kv_rts
	jmp ansi80_enter

;----------------------------------------------------------------------
; row * 80; the last one is the end of the screen
kv_row_lo:
	.repeat A80_ROWS+1, i
	.byte <(i*A80_COLS)
	.endrepeat
kv_row_hi:
	.repeat A80_ROWS+1, i
	.byte >(KV_MATRIX+i*A80_COLS)
	.endrepeat

; port 1 -> character, port 2 -> color of cell a80_gx/a80_gy. Keeps X;
; returns the high byte of the color's address
kv_point:
	ldy a80_gy
	lda a80_gx
	clc
	adc kv_row_lo,y
	sta KV_LO1
	sta KV_LO2
	lda kv_row_hi,y
	adc #0
	sta KV_HI1
	ora #KV_TO_COLOR
	sta KV_HI2
	rts

; color byte of a blank
kv_blank_color:
	lda a80_bgc
	beq :+
	ora #KVC_REVERSE
	rts
:	lda a80_fgc	; (only the cursor shows it)
	rts

;----------------------------------------------------------------------
; draw character A at a80_gx/a80_gy
kawari_draw:
	tax
	jsr kv_point
	stx KV_VAL1
	lda a80_ul	; an underlined blank isn't blank
	bne @fg
	txa
	beq @blank
	cmp #' '
	beq @blank
	cmp #$ff
	bne @fg
@blank:	jsr kv_blank_color
	sta KV_VAL2
	rts
@fg:	lda a80_fgc
	bne :+
	lda a80_bgc
	beq :+
	ora #KVC_REVERSE
:	ldx a80_blink
	beq :+
	ldx a80_ice
	bne :+
	ora #KVC_BLINK
:	ldx a80_ul
	beq :+
	ora #KVC_UNDERLINE
:	sta KV_VAL2
	rts

; invert the cell at the cursor
kawari_csr_xor:
	lda a80_x
	sta a80_gx
	lda a80_y
	sta a80_gy
	jsr kv_point
	lda KV_VAL2
	eor #KVC_REVERSE
	sta KV_VAL2
	rts

; move the character in column X to column A on row a80_y
kawari_move_char:
	pha
	stx a80_gx
	lda a80_y
	sta a80_gy
	jsr kv_point
	ldx KV_VAL1
	pla
	sta a80_gx
	lda KV_VAL2
	pha
	jsr kv_point
	stx KV_VAL1
	pla
	sta KV_VAL2
	rts

; erase columns A..X (inclusive) on row Y
kawari_erase:
	sty a80_gy
	sta a80_gx
	txa
	sec
	sbc a80_gx
	bcc @rts
	adc #0		; (+1)
	sta kv_cnt
	lda #0
	sta kv_cnt+1
	beq kv_erase	; always
@rts:	rts

; erase rows A..X (inclusive)
kawari_erase_rows:
	sta a80_gy
	tay
	sec
	lda kv_row_lo+1,x
	sbc kv_row_lo,y
	sta kv_cnt
	lda kv_row_hi+1,x
	sbc kv_row_hi,y
	sta kv_cnt+1
	lda #0
	sta a80_gx
; runs into kv_erase

; erase kv_cnt cells from a80_gx/a80_gy
kv_erase:
	jsr kv_point
	lda #' '
	jsr @fill
	jsr kv_point
	sta KV_HI1
	jsr kv_blank_color
@fill:	sta KV_LO2
	lda #KVD_FILL
; runs into kv_dma

; DMA function A on kv_cnt bytes (not 0); the chip moves 8 bytes a cycle
kv_dma:
	ldx #KVF_DMA
	stx KV_FLAGS
	ldx kv_cnt
	stx KV_IDX1
	ldx kv_cnt+1
	stx KV_IDX2
	sta KV_VAL1
:	lda KV_IDX1	; both are 0 when it's done
	ora KV_IDX2
	bne :-
	sta KV_FLAGS
	rts

;----------------------------------------------------------------------
; scroll rows A..24 up by one; row 24 is cleared
kawari_scroll_up:
	ldx #KVD_UP
	bne kv_scroll	; always
; scroll rows A..24 down by one; row A is cleared
kawari_scroll_down:
	ldx #KVD_DOWN
kv_scroll:
	stx kv_op
	sta kv_row
	lda #A80_ROWS-1
	sec
	sbc kv_row
	beq @clear
	tax
	lda kv_row_lo,x
	sta kv_cnt
	lda kv_row_hi,x
	sec
	sbc #>KV_MATRIX
	sta kv_cnt+1
	lda #0
	jsr @plane
	lda #KV_TO_COLOR
	jsr @plane
@clear:	lda kv_row
	ldx kv_op
	cpx #KVD_DOWN
	beq :+
	lda #A80_ROWS-1
:	tax
	jmp kawari_erase_rows

@plane:	sta a80_t0
	ldx kv_row	; X: from
	ldy kv_row	; Y: to
	lda kv_op
	cmp #KVD_DOWN
	beq @down
	inx
	bne @go		; always
@down:	iny
@go:	lda kv_row_lo,y
	sta KV_LO1
	lda kv_row_hi,y
	ora a80_t0
	sta KV_HI1
	lda kv_row_lo,x
	sta KV_LO2
	lda kv_row_hi,x
	ora a80_t0
	sta KV_HI2
	lda kv_op
	jmp kv_dma

;----------------------------------------------------------------------
; At startup, with interrupts off and before the modem driver runs: the
; character ROM hides the I/O area, which an NMI would need.
kawari_init:
	jsr kv_unlock
	bcs @rts
	lda #KVF_OVERLAY
	sta KV_FLAGS
	lda #KVX_CAP_LO
	sta KV_LO1
	lda #0
	sta KV_HI1
	lda KV_VAL1
	and #$80
	sta kawari_found
	beq @lock
	lda #$36	; the loader is under the BASIC ROM
	sta $01
	jsr kv_load_font
	lda #$37
	sta $01
@lock:	lda #KVF_LOCK
	sta KV_FLAGS
@rts:	rts

.segment "CHARSET"	; purgeable: the buffer overwrites this later

; The font. ASCII comes from the C64's lower/upper case set, the characters
; it lacks from kv_glyphs, all others from the 4x8 font, twice as wide.
kv_src		= $fb	; 2 bytes
kv_n		= $fd

kv_load_font:
	lda #KVF_INC1
	sta KV_FLAGS
	lda #0
	sta KV_IDX1
	sta KV_IDX2
	sta KV_LO1
	lda #>KV_CHARS
	sta KV_HI1
	ldx #0
@char:	txa
	cmp #$20
	bcc @wide
	cmp #$7f
	bcs @wide
	cmp #$40
	bcc @rom	; $20-$3F: the same
	cmp #$5b
	bcc :+
	cmp #$60
	bcc @sub40
	sbc #$60	; a-z
	jmp @rom
:	cmp #$41
	bcs @rom	; A-Z: the same
@sub40:	and #$1f	; @ [ ]
; character A of the ROM, at $D800 + 8 * A
@rom:	sta kv_src
	lda #$d800/2048
	.repeat 3
	asl kv_src
	rol
	.endrepeat
	sta kv_src+1
	ldy #0
:	lda #$32	; character ROM, no BASIC
	sta $01
	lda (kv_src),y
	pha
	lda #$36
	sta $01
	pla
	sta KV_VAL1
	iny
	cpy #8
	bne :-
	beq @next	; always

; character X of the 4x8 font
@wide:	txa
	lsr		; C=1: the low nibble
	php
	clc
	adc #<ansi80_font_0
	sta kv_src
	lda #>ansi80_font_0
	adc #0
	sta kv_src+1
	lda #8
	sta kv_n
@row:	ldy #0
	lda (kv_src),y
	plp
	php
	bcs :+
	lsr
	lsr
	lsr
	lsr
:	and #$0f
	tay
	lda @double,y
	sta KV_VAL1
	lda kv_src	; the next row is 128 bytes on
	eor #$80
	sta kv_src
	bmi :+
	inc kv_src+1
:	dec kv_n
	bne @row
	plp
@next:	inx
	bne @char

; what the ROM lacks. Y counts on through kv_glyphs
	ldy #0
	ldx #kv_glyphs-kv_codes-1
@glyph:	lda kv_codes,x
	sta kv_src
	lda #KV_CHARS/2048
	.repeat 3
	asl kv_src
	rol
	.endrepeat
	sta KV_HI1
	lda kv_src
	sta KV_LO1
	lda #8
	sta kv_n
:	lda kv_glyphs,y
	sta KV_VAL1
	iny
	dec kv_n
	bne :-
	dex
	bpl @glyph

; the same again for the other character set ($D018 bit 1)
	lda #0
	sta KV_LO1
	sta KV_LO2
	sta kv_cnt
	lda #>KV_CHARS+8
	sta KV_HI1
	lda #>KV_CHARS
	sta KV_HI2
	lda #8
	sta kv_cnt+1
	lda #KVD_UP
	jmp kv_dma

@double:
	.byte $00,$03,$0c,$0f,$30,$33,$3c,$3f,$c0,$c3,$cc,$cf,$f0,$f3,$fc,$ff

kv_codes:		; backwards
	.byte $7e,$7d,$7c,$7b,$60,$5f,$5e,$5c
kv_glyphs:
	.byte $00,$40,$20,$10,$08,$04,$02,$00	; \
	.byte $10,$28,$44,$00,$00,$00,$00,$00	; ^
	.byte $00,$00,$00,$00,$00,$00,$00,$ff	; _
	.byte $20,$10,$08,$00,$00,$00,$00,$00	; `
	.byte $0c,$10,$10,$20,$10,$10,$0c,$00	; {
	.byte $18,$18,$18,$18,$18,$18,$18,$00	; |
	.byte $30,$08,$08,$04,$08,$08,$30,$00	; }
	.byte $00,$00,$32,$4c,$00,$00,$00,$00	; ~

.segment "CODE"
