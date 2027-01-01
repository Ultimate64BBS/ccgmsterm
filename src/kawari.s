; CCGMS Terminal
;
; This project is licensed under the BSD 3-Clause License.
;
; VIC-II Kawari: two more ways to show the ANSI 80 mode
;
; With the Kawari option on (F7 menu) and the chip present, ansi80.s draws
; into video memory instead of the soft-80 bitmap, and the chip scrolls and
; erases. kawari_opt:
;
; 1: the 80x25 text screen. 8x8 pixel characters in one color each; the chip
;    blinks and underlines.
; 2: the 320x200 bitmap with 16 colors. 4x8 pixel characters, each with its
;    own text and background color, drawn by the kg_* routines below.
;
; * kawari_init looks for the chip once at startup and loads the font into
;   video memory, in CP437 order, so that a character needs no translation.
; * ansi80.s jumps to the kawari_* drawing routines if kawari_active is set.
;   V is still set there for the bitmap, from its "bit kawari_active".
; * 80columns.s calls kawari_hw_on/off when it shows or hides its screen.
;
; Text: a cell has one color. The background is $D021, black here; a blank with a
; colored background is a reversed blank in that color, and black text on a
; color is reversed text. Any other text on a color gets a black background.
;
; Bitmap: the character, colors and flags of each cell are kept in video
; memory as well, in the place of the text screen, and a cell is always drawn
; from them: for the cursor, for blinking, and when it moves.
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
KVF_INC2	= $04	; port 2 counts up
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

; for the bitmap
KG_FLAG		= $3000	; flags of each cell
KG_TO_FLAG	= $10	; (from KV_MATRIX)
KG_FONT		= $4000	; 256 * 16 bytes: for each byte of the cell, an index
			; to kg_pair
KG_BITMAP	= $8000	; 160 bytes per line
KG_LINE		= 160
KG_ROW		= 5	; 8 lines are 5 pages
.assert KG_FLAG = KV_MATRIX + KG_TO_FLAG*256, error
.assert KG_ROW*256 = KG_LINE*8, error
KGF_BLINK	= $80
KGF_REVERSE	= $40	; the cursor is here
KGF_UNDERLINE	= $01

.export kawari_hw_on, kawari_hw_off

;----------------------------------------------------------------------
kawari_found:	.byte 0	; $80: there is a Kawari with the hires modes
kawari_active:	.byte 0	; the ANSI mode draws with it: $80 text, $C0 bitmap
kv_shown:	.byte 0	; its picture is on
kv_bg:		.byte 0	; $D021 before that
kv_cnt:		.word 0
kv_row:		.byte 0
kv_op:		.byte 0
kg_ch:		.byte 0	; a cell: its character,
kg_col:		.byte 0	; (background << 4) | foreground,
kg_fl:		.byte 0	; and flags
kg_pair:	.byte 0,0,0,0	; two pixels: bb, bf, fb, ff
kg_brow:	.byte A80_ROWS	; next row to blink
kg_to:		.word 0
kg_n:		.byte 0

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
; what kawari_active should be
kv_want:
	lda kawari_opt
	beq @rts
	cmp #2
	lda kawari_found
	beq @rts
	bcc @rts
	ora #$40
@rts:	rts

; called by ansi80_enter, before it clears the screen
kawari_enter:
	jsr kawari_leave
	jsr kv_want
	beq kv_rts
	jsr kv_unlock
	bcs kv_rts
	jsr kv_want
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
	ldx #(KV_COLOR/2048)*16 + KV_MATRIX/2048
	lda #$10 + KV_CHARS/4096	; hires, mode 0: 80 column text
	bit kawari_active
	bvc :+
	ldx #KG_BITMAP/$8000
	lda #$50	; hires, mode 2: 320x200, 16 colors
:	stx KV_MODE2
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
	jsr kv_want
	cmp kawari_active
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
	jvs kg_draw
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
	bvs kg_csr_xor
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
	bvs kg_move_char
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

;----------------------------------------------------------------------
; The bitmap

; invert the cell at a80_gx/a80_gy
kg_csr_xor:
	jsr kg_point_flags
	lda KV_VAL1
	eor #KGF_REVERSE
	sta KV_VAL1
; runs into kg_show

; draw the cell at a80_gx/a80_gy again
kg_show:
	jsr kg_load
	jmp kg_render

; the cell at a80_gx/a80_gy -> kg_ch, kg_col, kg_fl and A
kg_load:
	jsr kv_point
	ldx KV_VAL1
	stx kg_ch
	ldx KV_VAL2
	stx kg_col
	eor #KV_TO_COLOR^KG_TO_FLAG
	sta KV_HI1
	lda KV_VAL1
	sta kg_fl
	rts

; port 1 -> flags of cell a80_gx/a80_gy. Keeps X
kg_point_flags:
	jsr kv_point
	eor #KV_TO_COLOR^KG_TO_FLAG
	sta KV_HI1
	rts

; kawari_move_char from a80_gx/a80_gy to the column on the stack
kg_move_char:
	jsr kg_load
	pla
	sta a80_gx
	jmp kg_store

; draw character A at a80_gx/a80_gy
kg_draw:
	sta kg_ch
	lda a80_cellsw
	sta kg_col
	lda a80_ul
	beq :+
	lda #KGF_UNDERLINE
:	ldx a80_blink
	beq :+
	ldx a80_ice
	bne :+
	ora #KGF_BLINK
	sta a80_anyblink
:	sta kg_fl
; runs into kg_store

; put a cell at a80_gx/a80_gy
kg_store:
	jsr kv_point
	ldx kg_ch
	stx KV_VAL1
	ldx kg_col
	stx KV_VAL2
	eor #KV_TO_COLOR^KG_TO_FLAG
	sta KV_HI1
	lda kg_fl
	sta KV_VAL1
; runs into kg_render

; draw the cell kg_ch, kg_col, kg_fl at a80_gx/a80_gy
kg_render:
	lda kg_col
	bit kg_fl
	bvc :+
	asl		; swap the colors
	adc #$80
	rol
	asl
	adc #$80
	rol
:	bit kg_fl
	bpl :+
	ldx a80_phase
	beq :+
	lsr		; hidden: background only
	lsr
	lsr
	lsr
	tax
	lda a80_x17,x
:	cmp kg_pair+1
	beq @colors_ok
	sta kg_pair+1
	tay
	and #$0f
	tax
	lda a80_x17,x
	sta kg_pair+3
	tya
	lsr
	lsr
	lsr
	lsr
	tax
	lda a80_x17,x
	sta kg_pair
	eor kg_pair+3
	eor kg_pair+1
	sta kg_pair+2
@colors_ok:
	lda a80_gx
	asl
	sta KV_LO1
	jsr kg_row_hi
	sta KV_HI1
	lda kg_ch
	asl
	asl
	asl
	asl
	sta KV_LO2
	lda kg_ch
	lsr
	lsr
	lsr
	lsr
	ora #>KG_FONT
	sta KV_HI2
	lda #KVF_INC1+KVF_INC2
	sta KV_FLAGS
	ldx #8
	lda kg_fl
	lsr
	bcc @line
	dex		; underlined: the last line is different
@line:	ldy KV_VAL2
	lda kg_pair,y
	sta KV_VAL1
	ldy KV_VAL2
	lda kg_pair,y
	sta KV_VAL1
	lda KV_LO1	; (it has counted to the next cell)
	clc
	adc #KG_LINE-2
	sta KV_LO1
	bcc :+
	inc KV_HI1
:	dex
	bne @line
	lda kg_fl
	lsr
	bcc :+
	lda kg_pair+3
	sta KV_VAL1
	sta KV_VAL1
:	stx KV_FLAGS
	rts

; high byte of the bitmap address of row a80_gy; the low byte is 0
kg_row_hi:
	lda a80_gy
	asl
	asl
	adc a80_gy
	adc #>KG_BITMAP
	rts

; blinking: draw the blinking cells of row kg_brow again. ansi80_tick calls
; this once for each row, so that the keyboard doesn't have to wait for a
; whole screen
kg_blink_row:
	lda kg_brow
	sta a80_gy
	ldx #0
@set:	stx a80_gx
	jsr kg_point_flags
	lda #KVF_INC1
	sta KV_FLAGS
@cell:	lda KV_VAL1
	bmi @blink
	inx
	cpx #A80_COLS
	bne @cell
@end:	inc kg_brow
	lda #0
	sta KV_FLAGS
	rts
@blink:	lda #0
	sta KV_FLAGS
	stx a80_gx
	jsr kg_show
	ldx a80_gx
	inx
	cpx #A80_COLS
	bne @set
	beq @end	; always

; the rest of kv_erase: port 1 is at the colors
kg_erase:
	lda a80_cellsw
	jsr kv_fill
	jsr kg_point_flags
	lda #0
	jsr kv_fill
	lda a80_gx
	asl
	sta kg_to
	jsr kg_row_hi
	sta kg_to+1
	ldy #8		; 8 lines of 2 bytes per cell...
	ldx #1
	lda kv_cnt+1
	bne @rows
	lda kv_cnt
	cmp #A80_COLS
	bcc @shift
@rows:	ldy #1		; ...or whole rows, 16 bytes per cell
	ldx #4
@shift:	sty kg_n
	jsr kg_shift
@line:	lda kg_to
	sta KV_LO1
	lda kg_to+1
	sta KV_HI1
	ldx a80_bgc
	lda a80_x17,x
	jsr kv_fill
	lda kg_to
	clc
	adc #KG_LINE
	sta kg_to
	bcc :+
	inc kg_to+1
:	dec kg_n
	bne @line
	rts

; kv_cnt = kv_cnt << X
kg_shift:
	asl kv_cnt
	rol kv_cnt+1
	dex
	bne kg_shift
	rts

; the rest of kv_scroll: kv_cnt cells, from or to row kv_row
kg_scroll:
	lda #KG_TO_FLAG
	jsr kv_scroll_plane
	ldx #4
	jsr kg_shift
	stx KV_LO1
	stx KV_LO2
	lda kv_row
	sta a80_gy
	jsr kg_row_hi
	tax
	clc
	adc #KG_ROW
	ldy kv_op
	cpy #KVD_DOWN
	beq :+
	stx KV_HI1
	sta KV_HI2
	tya
	jmp kv_dma
:	sta KV_HI1
	stx KV_HI2
	tya
	jmp kv_dma

;----------------------------------------------------------------------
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
	cpx a80_gy	; ESC[J on the last row: there are none, and to the
	bcc @rts	; chip, a count of 0 is 64 KB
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
	beq kv_erase	; always
@rts:	rts

; erase kv_cnt cells from a80_gx/a80_gy
kv_erase:
	jsr kv_point
	lda #' '
	jsr kv_fill
	jsr kv_point
	sta KV_HI1
	bit kawari_active
	jvs kg_erase
	jsr kv_blank_color
; runs into kv_fill

; fill kv_cnt bytes at port 1 with A
kv_fill:
	sta KV_LO2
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
	jsr kv_scroll_plane
	lda #KV_TO_COLOR
	jsr kv_scroll_plane
	bit kawari_active
	bvc @clear
	jsr kg_scroll
@clear:	lda kv_row
	ldx kv_op
	cpx #KVD_DOWN
	beq :+
	lda #A80_ROWS-1
:	tax
	jmp kawari_erase_rows

kv_scroll_plane:
	sta a80_t0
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
@wide:	jsr kv_narrow
@row:	jsr kv_narrow_row
	tay
	lda @double,y
	sta KV_VAL1
	dec kv_n
	bne @row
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

; the 4x8 font for the bitmap: two bytes per line
	lda #0
	sta KV_LO1
	lda #>KG_FONT
	sta KV_HI1
	ldx #0
@char4:	jsr kv_narrow
@row4:	jsr kv_narrow_row
	pha
	lsr
	lsr
	sta KV_VAL1
	pla
	and #3
	sta KV_VAL1
	dec kv_n
	bne @row4
	inx
	bne @char4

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

; get character X of the 4x8 font: 8 * kv_narrow_row, counted by the caller
kv_narrow:
	lda #8
	sta kv_n
	txa
	lsr
	ldy #0		; the low nibble
	bcs :+
	dey		; the high one
:	sty kv_high
	clc
	adc #<ansi80_font_0
	sta kv_src
	lda #>ansi80_font_0
	adc #0
	sta kv_src+1
	rts

; its next row -> A. Keeps X
kv_narrow_row:
	ldy #0
	lda (kv_src),y
	bit kv_high
	bpl :+
	lsr
	lsr
	lsr
	lsr
:	and #$0f
	pha
	lda kv_src	; the next one is 128 bytes on
	clc
	adc #$80
	sta kv_src
	bcc :+
	inc kv_src+1
:	pla
	rts
kv_high:	.byte 0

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
