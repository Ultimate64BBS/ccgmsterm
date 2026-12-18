; CCGMS Terminal
;
; ANSI music: the strings of ESC [ M, ESC [ N and ESC [ | (up to CTRL-N), in the PLAY syntax of BASIC, played on voice 1 of the SID.
; Only the ANSI 80 mode feeds it (ansi80.s: a80_music, a80_music_on).
;
; A string is collected while it arrives (mu_put) and committed at its end (mu_commit); the player (mu_tick, called from the
; terminal loop, so there is no interrupt of its own and no conflict with the serial drivers) reads committed strings in turn,
; one note or rest at a time. The strings play in the background: the terminal goes on while a song plays, and a string that
; arrives while another one plays waits for it (a ring of 255 bytes; what does not fit is dropped).
;
; PLAY syntax: A-G (+ # sharp, - flat), then a length 1-64 and dots; N0-84 a note number (N0 a rest); P a rest; O0-6 an octave,
; < and > one octave down and up; L1-64 the length of the notes that have none; T32-255 the tempo (quarter notes a minute);
; MN MS ML articulation (normal 7/8, staccato 3/4, legato all of it); MF MB foreground and background (both play in the
; background here). Every string starts with the defaults: octave 4, length 4, tempo 120, normal. O3 C = N37 = 523.25 Hz (the pitch SyncTERM plays).
;
; Time is kept as 24 bit fixed point (8 bits of a jiffy, then the jiffy clock): a note ends at the exact time it should, so the
; rounding of short notes to jiffies does not add up. A jiffy is taken as 1/60 s.

MU_VOL		= $d418
MU_FL		= $d400		; voice 1: frequency low, high, pulse width low, high, control, attack/decay, sustain/release
MU_FH		= $d401
MU_PWL		= $d402
MU_PWH		= $d403
MU_CTL		= $d404
MU_AD		= $d405
MU_SR		= $d406

MU_LATE		= 30		; jiffies behind the clock after which the song does not try to catch up

;----------------------------------------------------------------------
; state
mu_rd:		.byte 0		; the committed bytes are mu_rd .. mu_wr-1 of the ring (the index wraps at 256)
mu_wr:		.byte 0
mu_st:		.byte 0		; the end of the string that is still arriving
mu_on:		.byte 0		; 1: a song is being played
mu_busy:	.byte 0		; 1: a note or rest is going on
mu_phase:	.byte 0		; 0: sounding, 1: the silent end of the note
mu_oct:		.byte 4
mu_len:		.byte 4
mu_tempo:	.byte 120
mu_art:		.byte 0		; 0 normal, 1 staccato, 2 legato
mu_n:		.byte 0		; number just read
mu_nd:		.byte 0		; digits read
mu_note:	.byte 0		; note number 0-84
mu_dots:	.byte 0
mu_lenv:	.byte 0		; length of this note
mu_d:		.byte 0
mu_lo:		.byte 0
mu_x:		.byte 0
mu_base:	.res 3		; ideal start of the next note: fraction, jiffies low, high
mu_t:		.res 3		; end of the sounding part of the note
mu_tn:		.res 3		; end of the note
mu_nw:		.res 3		; now
mu_q:		.res 3		; the duration (24/16 bit division: dividend, then quotient)
mu_tl:		.res 3		; the tail (silent part) of the note
mu_sh:		.res 3		; a dot's share
mu_dv:		.res 2		; divisor
mu_r:		.res 2		; remainder
mu_fr:		.res 2		; SID frequency
mu_ring:	.res 256

;----------------------------------------------------------------------
; a string starts: what arrives next is staged behind the committed bytes
mu_begin:
	lda mu_wr
	sta mu_st
	rts

; A = a byte of the string
mu_put:
	ldy mu_st
	iny
	cpy mu_rd
	beq @rts	; full: the byte is dropped
	dey
	sta mu_ring,y
	iny
	sty mu_st
@rts:	rts

; the string is complete (^N, or cut short): it is queued and the player starts if it is idle
mu_commit:
	lda #$0e
	jsr mu_put
	lda mu_st
	sta mu_wr
	lda mu_on
	bne @rts
	lda #1
	sta mu_on
	lda #0
	sta mu_busy
	jsr mu_defaults
	jsr mu_now
	lda #0
	sta mu_base
	lda mu_nw+1
	sta mu_base+1
	lda mu_nw+2
	sta mu_base+2
@rts:	rts

; the PLAY state of a new string
mu_defaults:
	lda #4
	sta mu_oct
	sta mu_len
	lda #120
	sta mu_tempo
	lda #0
	sta mu_art
	rts

; everything stops (the mode is left)
mu_stop:
	lda #0
	sta mu_on
	sta mu_busy
	sta mu_rd
	sta mu_wr
	sta mu_st
	sta MU_CTL
	rts

; mu_nw = the jiffy clock (the high byte is read again: the clock may carry between the two reads)
mu_now:
@r:	lda JIFFIES-1
	sta mu_nw+2
	lda JIFFIES
	sta mu_nw+1
	lda JIFFIES-1
	cmp mu_nw+2
	bne @r
	lda #0
	sta mu_nw
	rts

; C=1 when now (mu_nw) has reached mu_t (X = 0) or mu_tn (X = 3)
mu_ge:
	lda mu_nw
	cmp mu_t,x
	lda mu_nw+1
	sbc mu_t+1,x
	lda mu_nw+2
	sbc mu_t+2,x
	rts

;----------------------------------------------------------------------
; the player: called from the terminal loop
mu_tick:
	lda mu_on
	beq @out
	jsr mu_now
@loop:	lda mu_busy
	beq @fetch
	lda mu_phase
	bne @tail
	ldx #0
	jsr mu_ge
	bcc @out	; still sounding
	lda mu_tl	; a tail: the key goes up and the silence goes on until the end of the note
	ora mu_tl+1
	ora mu_tl+2
	beq @next	; legato: no tail
	lda #$40
	sta MU_CTL
	lda #1
	sta mu_phase
	jmp @loop
@tail:	ldx #3
	jsr mu_ge
	bcc @out
@next:	lda #0
	sta mu_busy
	sta mu_phase
	lda mu_tn	; the next note starts where this one ended
	sta mu_base
	lda mu_tn+1
	sta mu_base+1
	lda mu_tn+2
	sta mu_base+2
@fetch:	lda mu_rd
	cmp mu_wr
	beq @end	; nothing left
	jsr mu_get
	jsr mu_cmd
	jmp @loop
@end:	lda #0		; the song is over
	sta mu_on
	sta MU_CTL
@out:	rts

; A = the next byte of the string (one that is not committed reads as the end of the string)
mu_peek:
	ldx mu_rd
	cpx mu_wr
	beq @e
	lda mu_ring,x
	rts
@e:	lda #$0e
	rts

mu_get:
	ldx mu_rd
	lda mu_ring,x
	inc mu_rd
	rts

; read a decimal number: mu_n (255 at most), mu_nd = the digits read
mu_num:
	lda #0
	sta mu_n
	sta mu_nd
@l:	jsr mu_peek
	sec
	sbc #'0'
	cmp #10
	bcs @done
	sta mu_d
	lda mu_n
	cmp #26
	bcs @sat
	asl a
	sta mu_lo
	asl a
	asl a
	clc
	adc mu_lo
	bcs @sat
	adc mu_d
	bcc @s
@sat:	lda #255
@s:	sta mu_n
	inc mu_nd
	jsr mu_get
	jmp @l
@done:	lda mu_nd
	rts

; count the dots after a note
mu_dotc:
	lda #0
	sta mu_dots
@l:	jsr mu_peek
	cmp #'.'
	bne @rts
	jsr mu_get
	inc mu_dots
	jmp @l
@rts:	rts

; A = a command byte: the notes and rests start something (mu_busy), the rest only change the state
mu_cmd:
	cmp #'a'
	bcc @u
	cmp #'z'+1
	bcs @u
	and #$df
@u:	cmp #$0e
	bne @nz
	jmp mu_defaults	; the end of a string: the next one starts with the defaults
@nz:
	cmp #'A'
	bcc @o
	cmp #'G'+1
	bcs @o
	jmp mu_letter
@o:	cmp #'N'
	bne :+
	jmp mu_numnote
:	cmp #'P'
	bne :+
	jmp mu_rest
:	cmp #'O'
	bne :+
	jsr mu_num
	beq @rts
	lda mu_n
	cmp #7
	bcs @rts
	sta mu_oct
@rts:	rts
:	cmp #'<'
	bne :+
	lda mu_oct
	beq @rts
	dec mu_oct
	rts
:	cmp #'>'
	bne :+
	lda mu_oct
	cmp #6
	bcs @rts
	inc mu_oct
	rts
:	cmp #'L'
	bne :+
	jsr mu_num
	beq @rts
	lda mu_n
	beq @rts
	cmp #65
	bcs @rts
	sta mu_len
	rts
:	cmp #'T'
	bne :+
	jsr mu_num
	beq @rts
	lda mu_n
	cmp #32
	bcc @rts
	sta mu_tempo
	rts
:	cmp #'M'
	bne @rts
	jsr mu_get	; MN ML MS MF MB: one more letter
	and #$df
	ldx #0		; MN
	cmp #'N'
	beq @art
	inx		; MS
	cmp #'S'
	beq @art
	inx		; ML
	cmp #'L'
	bne @rts
@art:	stx mu_art
	rts

; A-G: the note, then # + - and a length and dots
mu_letter:
	sec
	sbc #'A'
	tax
	lda mu_semi,x
	sta mu_note
	lda mu_oct
	asl a		; 12 * the octave
	asl a
	sta mu_d
	asl a
	clc
	adc mu_d
	clc
	adc mu_note	; + the semitone (C = 1, D = 3, ...)
	sta mu_note
	jsr mu_peek
	cmp #'#'
	beq @sh
	cmp #'+'
	beq @sh
	cmp #'-'
	bne @len
	jsr mu_get
	dec mu_note
	jmp @len
@sh:	jsr mu_get
	inc mu_note
@len:	lda mu_note	; (a flat C0 would be a rest, a sharp B6 is past the end)
	bne :+
	lda #1
:	cmp #85
	bcc :+
	lda #84
:	sta mu_note
	jmp mu_notelen

; N0-84
mu_numnote:
	jsr mu_num
	beq @rts
	lda mu_n
	cmp #85
	bcs @rts
	sta mu_note
	jmp mu_notelen
@rts:	rts

; P: a rest
mu_rest:
	lda #0
	sta mu_note
	; (falls through)

; the length and dots of a note or rest, then it starts
mu_notelen:
	jsr mu_num
	ldx mu_nd
	beq @def
	lda mu_n
	beq @def	; length 0: the default
	cmp #65
	bcc @set
@def:	lda mu_len
@set:	sta mu_lenv
	jsr mu_dotc
	jsr mu_duration
	lda mu_note
	bne :+
	jmp mu_silent
:	jmp mu_sound

;----------------------------------------------------------------------
; the duration of the note: mu_q = 14400 * 256 / (tempo * length) in 1/256 jiffies, and the dots
mu_duration:
	lda mu_lenv	; tempo * length
	sta mu_lo
	lda #0
	ldx #8
	lsr mu_lo
@m:	bcc @n
	clc
	adc mu_tempo
@n:	ror a
	ror mu_lo
	dex
	bne @m
	sta mu_dv+1
	lda mu_lo
	sta mu_dv
	lda #<(14400*256)	; the dividend
	sta mu_q
	lda #>(14400*256)
	sta mu_q+1
	lda #^(14400*256)
	sta mu_q+2
	lda #0
	sta mu_r
	sta mu_r+1
	ldx #24
@d:	asl mu_q
	rol mu_q+1
	rol mu_q+2
	rol mu_r
	rol mu_r+1
	lda mu_r
	sec
	sbc mu_dv
	tay
	lda mu_r+1
	sbc mu_dv+1
	bcc @no
	sta mu_r+1
	sty mu_r
	inc mu_q
@no:	dex
	bne @d
	lda mu_q	; the dots: each adds half of what the one before added
	sta mu_sh
	lda mu_q+1
	sta mu_sh+1
	lda mu_q+2
	sta mu_sh+2
	ldx mu_dots
@dot:	beq @tail
	lsr mu_sh+2
	ror mu_sh+1
	ror mu_sh
	clc
	lda mu_q
	adc mu_sh
	sta mu_q
	lda mu_q+1
	adc mu_sh+1
	sta mu_q+1
	lda mu_q+2
	adc mu_sh+2
	sta mu_q+2
	dex
	jmp @dot
@tail:	lda #0		; the silent end of the note: 1/8 (normal), 1/4 (staccato), none (legato)
	sta mu_tl
	sta mu_tl+1
	sta mu_tl+2
	ldx mu_art
	cpx #2
	beq @rts
	lda mu_q
	sta mu_tl
	lda mu_q+1
	sta mu_tl+1
	lda mu_q+2
	sta mu_tl+2
	ldy #3
	cpx #1
	bne :+
	ldy #2
:	lsr mu_tl+2
	ror mu_tl+1
	ror mu_tl
	dey
	bne :-
@rts:	rts

; the schedule: mu_base is when the note starts (it never runs more than MU_LATE jiffies behind the clock)
mu_sched:
	lda mu_nw+1	; late? (now - base) > MU_LATE
	sec
	sbc mu_base+1
	tax
	lda mu_nw+2
	sbc mu_base+2
	bcc @ok		; base is in the future
	bne @late
	cpx #MU_LATE
	bcc @ok
@late:	lda #0
	sta mu_base
	lda mu_nw+1
	sta mu_base+1
	lda mu_nw+2
	sta mu_base+2
@ok:	clc		; mu_tn = base + the duration
	lda mu_base
	adc mu_q
	sta mu_tn
	lda mu_base+1
	adc mu_q+1
	sta mu_tn+1
	lda mu_base+2
	adc mu_q+2
	sta mu_tn+2
	sec		; mu_t = mu_tn - the tail
	lda mu_tn
	sbc mu_tl
	sta mu_t
	lda mu_tn+1
	sbc mu_tl+1
	sta mu_t+1
	lda mu_tn+2
	sbc mu_tl+2
	sta mu_t+2
	lda #1
	sta mu_busy
	lda #0
	sta mu_phase
	rts

; a rest
mu_silent:
	jsr mu_sched
	lda #$40
	sta MU_CTL
	lda #1
	sta mu_phase	; (all of it is silence: the tail phase, to the end of the note)
	rts

; a note: set the frequency and the key goes down
mu_sound:
	jsr mu_sched
	lda mu_note	; the note number 1-84: octave = (n - 1) / 12, index = (n - 1) mod 12
	sec
	sbc #1
	ldx #0
:	cmp #12
	bcc :+
	sbc #12
	inx
	bne :-
:	stx mu_x	; the octave 0-6
	asl a
	tay
	lda is_pal_system
	beq @ntsc
	lda mu_pal,y
	sta mu_fr
	lda mu_pal+1,y
	sta mu_fr+1
	jmp @scale
@ntsc:	lda mu_ntsc,y
	sta mu_fr
	lda mu_ntsc+1,y
	sta mu_fr+1
@scale:	lda mu_x	; the table is the octave 5 (N61-N72) an octave down: SyncTERM plays O3 C at 523.25 Hz
	cmp #4
	beq @set
	bcs @up
	ldx #4		; lower: shift right
	txa
	sec
	sbc mu_x
	tax
:	lsr mu_fr+1
	ror mu_fr
	dex
	bne :-
	jmp @set
@up:	sec		; higher: shift left (octaves 5 and 6), the SID tops out at $ffff
	sbc #4
	tax
:	asl mu_fr
	rol mu_fr+1
	bcs @max
	dex
	bne :-
	beq @set
@max:	lda #$ff
	sta mu_fr
	sta mu_fr+1
@set:	lda mu_fr
	sta MU_FL
	lda mu_fr+1
	sta MU_FH
	lda #0
	sta MU_PWL
	lda #5
	sta MU_PWH	; a narrow pulse (31 %): thinner and less harsh than the square
	lda #$07
	sta MU_AD	; no attack (a click-free 2 ms), decay 114 ms
	lda #$a3
	sta MU_SR	; sustain 10/15, release 72 ms: the note rings out instead of stopping dead
	lda #$0f
	sta MU_VOL
	lda #$41	; pulse, key down (a legato note changes the pitch with the key down: no new attack)
	sta MU_CTL
	rts

; the semitone of the letters A-G (C = 1)
mu_semi:
	.byte 10, 12, 1, 3, 5, 6, 8

; SID frequency of the octave 5 (N61-N72), PAL and NTSC clock
mu_pal:
	.word 17820, 18880, 20003, 21192, 22452, 23787, 25202, 26700, 28288, 29970, 31752, 33640
mu_ntsc:
	.word 17167, 18188, 19270, 20415, 21629, 22916, 24278, 25722, 27251, 28872, 30589, 32407
