; ============================================================================
; GRAFBAS Keyword Table, Tokenizer & Detokenizer
; ============================================================================

; Keyword table: each entry is [token_byte, uppercase ASCII..., 00H], terminated by 00H.
; Longer prefixes MUST appear before shorter prefixes (e.g., DEFINT before DEF,
; STRING$ before STR$, PRESET before PSET, GOSUB before GOTO, etc.)!
KW_TABLE:
    DB TOK_RANDOMIZE,"RANDOMIZ", 'E' + 80H

    DB TOK_RESTORE,  "RESTOR", 'E' + 80H

    DB TOK_STRING,   "STRING", '$' + 80H

    DB TOK_DEFINT,   "DEFIN", 'T' + 80H

    DB TOK_DEFSNG,   "DEFSN", 'G' + 80H

    DB TOK_DEFSTR,   "DEFST", 'R' + 80H

    DB TOK_RETURN,   "RETUR", 'N' + 80H

    DB TOK_PRESET,   "PRESE", 'T' + 80H

    DB TOK_CIRCLE,   "CIRCL", 'E' + 80H

    DB TOK_GPRINT,   "GPRIN", 'T' + 80H

    DB TOK_WINDOW,   "WINDO", 'W' + 80H

    DB TOK_LOCATE,   "LOCAT", 'E' + 80H

    DB TOK_SCREEN,   "SCREE", 'N' + 80H

    DB TOK_DELETE,   "DELET", 'E' + 80H

    DB TOK_SYSTEM,   "SYSTE", 'M' + 80H

    DB TOK_SPACE,    "SPACE", '$' + 80H

    DB TOK_RIGHT,    "RIGHT", '$' + 80H

    DB TOK_INKEY,    "INKEY", '$' + 80H

    DB TOK_INPUT_S,  "INPUT", '$' + 80H

    DB TOK_LPRINT,   "LPRIN", 'T' + 80H

    DB TOK_OPTION,   "OPTIO", 'N' + 80H

    DB TOK_RESUME,   "RESUM", 'E' + 80H

    DB TOK_VARPTR,   "VARPT", 'R' + 80H

    DB TOK_PRINT,    "PRIN", 'T' + 80H

    DB TOK_GOSUB,    "GOSU", 'B' + 80H

    DB TOK_WHILE,    "WHIL", 'E' + 80H

    DB TOK_CLEAR,    "CLEA", 'R' + 80H

    DB TOK_INPUT,    "INPU", 'T' + 80H

    DB TOK_SOUND,    "SOUN", 'D' + 80H

    DB TOK_PAUSE,    "PAUS", 'E' + 80H

    DB TOK_COLOR,    "COLO", 'R' + 80H

    DB TOK_PAINT,    "PAIN", 'T' + 80H

    DB TOK_BPLOT,    "BPLO", 'T' + 80H

    DB TOK_FILES,    "FILE", 'S' + 80H

    DB TOK_LEFT,     "LEFT", '$' + 80H

    DB TOK_INSTR,    "INST", 'R' + 80H

    DB TOK_POINT,    "POIN", 'T' + 80H

    DB TOK_WIDTH,    "WIDT", 'H' + 80H

    DB TOK_WRITE,    "WRIT", 'E' + 80H

    DB TOK_LLIST,    "LLIS", 'T' + 80H

    DB TOK_TROFF,    "TROF", 'F' + 80H

    DB TOK_ERASE,    "ERAS", 'E' + 80H

    DB TOK_ERROR,    "ERRO", 'R' + 80H

    DB TOK_USING,    "USIN", 'G' + 80H

    DB TOK_THEN,     "THE", 'N' + 80H

    DB TOK_ELSE,     "ELS", 'E' + 80H

    DB TOK_GOTO,     "GOT", 'O' + 80H

    DB TOK_STEP,     "STE", 'P' + 80H

    DB TOK_NEXT,     "NEX", 'T' + 80H

    DB TOK_WEND,     "WEN", 'D' + 80H

    DB TOK_STOP,     "STO", 'P' + 80H

    DB TOK_CONT,     "CON", 'T' + 80H

    DB TOK_LINE,     "LIN", 'E' + 80H

    DB TOK_DATA,     "DAT", 'A' + 80H

    DB TOK_READ,     "REA", 'D' + 80H

    DB TOK_SWAP,     "SWA", 'P' + 80H

    DB TOK_POKE,     "POK", 'E' + 80H

    DB TOK_BEEP,     "BEE", 'P' + 80H

    DB TOK_PSET,     "PSE", 'T' + 80H

    DB TOK_LIST,     "LIS", 'T' + 80H

    DB TOK_LOAD,     "LOA", 'D' + 80H

    DB TOK_SAVE,     "SAV", 'E' + 80H

    DB TOK_KILL,     "KIL", 'L' + 80H

    DB TOK_CINT,     "CIN", 'T' + 80H

    DB TOK_CSNG,     "CSN", 'G' + 80H

    DB TOK_CHR,      "CHR", '$' + 80H

    DB TOK_MID,      "MID", '$' + 80H

    DB TOK_STR,      "STR", '$' + 80H

    DB TOK_HEX,      "HEX", '$' + 80H

    DB TOK_OCT,      "OCT", '$' + 80H

    DB TOK_MKI,      "MKI", '$' + 80H

    DB TOK_MKS,      "MKS", '$' + 80H

    DB TOK_PEEK,     "PEE", 'K' + 80H

    DB TOK_LSET,     "LSE", 'T' + 80H

    DB TOK_RSET,     "RSE", 'T' + 80H

    DB TOK_BASE,     "BAS", 'E' + 80H

    DB TOK_TRON,     "TRO", 'N' + 80H

    DB TOK_WAIT,     "WAI", 'T' + 80H

    DB TOK_CALL,     "CAL", 'L' + 80H

    DB TOK_LPOS,     "LPO", 'S' + 80H

    DB TOK_LET,      "LE", 'T' + 80H

    DB TOK_FOR,      "FO", 'R' + 80H

    DB TOK_REM,      "RE", 'M' + 80H

    DB TOK_END,      "EN", 'D' + 80H

    DB TOK_DIM,      "DI", 'M' + 80H

    DB TOK_DEF,      "DE", 'F' + 80H

    DB TOK_OUT,      "OU", 'T' + 80H

    DB TOK_CLS,      "CL", 'S' + 80H

    DB TOK_NEW,      "NE", 'W' + 80H

    DB TOK_RUN,      "RU", 'N' + 80H

    DB TOK_AND,      "AN", 'D' + 80H

    DB TOK_XOR,      "XO", 'R' + 80H

    DB TOK_EQV,      "EQ", 'V' + 80H

    DB TOK_IMP,      "IM", 'P' + 80H

    DB TOK_NOT,      "NO", 'T' + 80H

    DB TOK_MOD,      "MO", 'D' + 80H

    DB TOK_TAB,      "TA", 'B' + 80H

    DB TOK_SPC,      "SP", 'C' + 80H

    DB TOK_ABS,      "AB", 'S' + 80H

    DB TOK_SGN,      "SG", 'N' + 80H

    DB TOK_INT,      "IN", 'T' + 80H

    DB TOK_FIX,      "FI", 'X' + 80H

    DB TOK_SQR,      "SQ", 'R' + 80H

    DB TOK_SIN,      "SI", 'N' + 80H

    DB TOK_COS,      "CO", 'S' + 80H

    DB TOK_TAN,      "TA", 'N' + 80H

    DB TOK_ATN,      "AT", 'N' + 80H

    DB TOK_LOG,      "LO", 'G' + 80H

    DB TOK_EXP,      "EX", 'P' + 80H

    DB TOK_RND,      "RN", 'D' + 80H

    DB TOK_LEN,      "LE", 'N' + 80H

    DB TOK_ASC,      "AS", 'C' + 80H

    DB TOK_VAL,      "VA", 'L' + 80H

    DB TOK_INP,      "IN", 'P' + 80H

    DB TOK_FRE,      "FR", 'E' + 80H

    DB TOK_POS,      "PO", 'S' + 80H

    DB TOK_USR,      "US", 'R' + 80H

    DB TOK_CVI,      "CV", 'I' + 80H

    DB TOK_CVS,      "CV", 'S' + 80H

    DB TOK_ERR,      "ER", 'R' + 80H

    DB TOK_ERL,      "ER", 'L' + 80H

    DB TOK_IF,       "I", 'F' + 80H

    DB TOK_TO,       "T", 'O' + 80H

    DB TOK_ON,       "O", 'N' + 80H

    DB TOK_FN,       "F", 'N' + 80H

    DB TOK_OR,       "O", 'R' + 80H

    DB 0

; Extended 2-byte keyword table (prefix TOK_EXT_PREFIX = 0FEH + subtoken)
XKW_TABLE:
    DB XTOK_KEYBEEP, "KEYBEE", 'P' + 80H

    DB XTOK_RENUM,   "RENU", 'M' + 80H

    DB XTOK_MERGE,   "MERG", 'E' + 80H

    DB XTOK_RESET,   "RESE", 'T' + 80H

    DB XTOK_CLOSE,   "CLOS", 'E' + 80H

    DB XTOK_FIELD,   "FIEL", 'D' + 80H

    DB XTOK_AUTO,    "AUT", 'O' + 80H

    DB XTOK_EDIT,    "EDI", 'T' + 80H

    DB XTOK_NULL,    "NUL", 'L' + 80H

    DB XTOK_NAME,    "NAM", 'E' + 80H

    DB XTOK_OPEN,    "OPE", 'N' + 80H

    DB XTOK_GET,     "GE", 'T' + 80H

    DB XTOK_PUT,     "PU", 'T' + 80H

    DB XTOK_EOF,     "EO", 'F' + 80H

    DB XTOK_LOC,     "LO", 'C' + 80H

    DB XTOK_LOF,     "LO", 'F' + 80H

    DB XTOK_AS,      "A", 'S' + 80H

    DB 0

; ----------------------------------------------------------------------------
; IS_IDENT_CHAR: Sets CY=1 if A is A-Z, a-z, 0-9, or '_'; else CY=0.
; Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_IDENT_CHAR:
    PUSH PSW
    CALL RT_TOUPPER
    CPI '0'
    JC .NO
    CPI '9' + 1
    JC .YES
    CPI 'A'
    JC .NO
    CPI 'Z' + 1
    JC .YES
    CPI '_'
    JZ .YES
.NO:
    POP PSW
    ORA A                       ; CY = 0
    RET
.YES:
    POP PSW
    STC                         ; CY = 1
    RET

; ----------------------------------------------------------------------------
; IS_ALPHA: Sets CY=1 if A is A-Z or a-z. Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_ALPHA:
    PUSH PSW
    CALL RT_TOUPPER
    CPI 'A'
    JC .NO
    CPI 'Z' + 1
    JC .YES
.NO:
    POP PSW
    ORA A
    RET
.YES:
    POP PSW
    STC
    RET

; ----------------------------------------------------------------------------
; IS_DIGIT: Sets CY=1 if A is '0'..'9'. Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_DIGIT:
    CPI '0'
    JC .NO
    CPI '9' + 1
    RC
.NO:
    ORA A
    RET

; ----------------------------------------------------------------------------
; TOKENIZE_LINE: Tokenize NUL-terminated ASCII text at (HL) into buffer at (DE).
; Returns: C = tokenized byte length (excluding trailing NUL).
; ----------------------------------------------------------------------------
TOKENIZE_LINE:
    PUSH D                      ; Save output start
    MVI B, 0                    ; B = in_rem flag (1 = copy rest raw)
.LOOP:
    MOV A, M
    ORA A
    JZ .DONE
    ; If inside REM/comment, copy raw to end of line
    MOV A, B
    ORA A
    JNZ .COPY_RAW
    MOV A, M
    ; String literal "..." -> copy verbatim including quotes
    CPI '"'
    JZ .COPY_STR
    ; Single quote comment ' -> emit TOK_REM and copy rest raw
    CPI 27H                     ; '\''
    JNZ .CHK_QMARK
    MVI A, TOK_REM
    STAX D
    INX D
    INX H
    MVI B, 1
    JMP .LOOP
.CHK_QMARK:
    ; '?' shorthand -> TOK_PRINT
    CPI '?'
    JNZ .CHK_ALPHA
    MVI A, TOK_PRINT
    STAX D
    INX D
    INX H
    JMP .LOOP
.CHK_ALPHA:
    CALL IS_ALPHA
    JNC .COPY_UP
    ; Try to match a keyword from KW_TABLE (or XKW_TABLE -> TOK_EXT_PREFIX + subtoken in C)
    CALL MATCH_KW
    JNC .COPY_IDENT             ; No keyword match -> copy entire identifier!
    ; Matched keyword token in A (and subtoken in C if A == TOK_EXT_PREFIX), HL advanced!
    STAX D
    INX D
    CPI TOK_EXT_PREFIX
    JNZ .NOT_EXT
    MOV A, C
    STAX D
    INX D
    JMP .LOOP
.NOT_EXT:
    CPI TOK_REM
    JNZ .LOOP
    MVI B, 1                    ; REM: copy rest of line raw!
    JMP .LOOP
.COPY_IDENT:
    ; Copy whole identifier (letters/digits/_ + optional suffix % ! $) uppercase
    ; so a keyword inside an identifier like "PRINTX" or "FOR1" is NOT split!
.ID_L:
    MOV A, M
    CALL IS_IDENT_CHAR
    JNC .ID_SUF
    CALL RT_TOUPPER
    STAX D
    INX D
    INX H
    JMP .ID_L
.ID_SUF:
    CPI '%'
    JZ .ID_TAKE_SUF
    CPI '!'
    JZ .ID_TAKE_SUF
    CPI '$'
    JNZ .LOOP
.ID_TAKE_SUF:
    STAX D
    INX D
    INX H
    JMP .LOOP
.COPY_STR:
    STAX D
    INX D
    INX H
.STR_L:
    MOV A, M
    ORA A
    JZ .DONE
    STAX D
    INX D
    INX H
    CPI '"'
    JNZ .STR_L
    JMP .LOOP
.COPY_UP:
    CALL RT_TOUPPER
.COPY_RAW:
    MOV A, M
    ; If B==0, uppercase non-string chars; if B==1, preserve case
    MOV C, A
    MOV A, B
    ORA A
    MOV A, C
    JNZ .ST_RAW
    CALL RT_TOUPPER
.ST_RAW:
    STAX D
    INX D
    INX H
    JMP .LOOP
.DONE:
    XRA A
    STAX D                      ; NUL terminate
    POP H                       ; HL = output start
    MOV A, E
    SUB L
    MOV C, A
    RET

; ----------------------------------------------------------------------------
; MATCH_KW: Try matching a keyword from KW_TABLE at (HL).
; Word boundary rule: if keyword does NOT end in '$', the next character in (HL)
; must NOT be an identifier character (so "FOR1" or "TOTAL" doesn't match FOR/TO!).
; Exception: FN can be immediately followed by identifier char (e.g. FNX(1))!
; Returns: CY=1, A=token, HL advanced past keyword; or CY=0, HL unchanged.
; Preserves B, DE.
; ----------------------------------------------------------------------------
MATCH_KW:
    PUSH B
    PUSH D
    LXI D, KW_TABLE
    CALL MATCH_KW_TBL
    JC .MK_DONE
    LXI D, XKW_TABLE
    CALL MATCH_KW_TBL
    JNC .MK_NO
    ; Extended token matched (subtoken in A): restore D and B, return A=0FEH, C=subtoken!
    POP D
    POP B
    MOV C, A
    MVI A, TOK_EXT_PREFIX
    STC
    RET
.MK_DONE:
    POP D
    POP B
    STC
    RET
.MK_NO:
    POP D
    POP B
    ORA A
    RET

MATCH_KW_TBL:
    ; Searches keyword table at DE for match at HL. Returns CY=1, A=token, HL advanced.
.NEXT_KW:
    LDAX D
    ORA A
    JZ .NO_MATCH                ; End of table
    MOV C, A                    ; C = candidate token
    INX D                       ; DE -> keyword text
    PUSH H                      ; Save input position
.CMP_L:
    LDAX D
    ANI 7FH
    MOV B, A                    ; B = expected uppercase char
    MOV A, M
    CALL RT_TOUPPER
    CMP B
    JNZ .MISMATCH
    INX H
    LDAX D
    INX D
    ORA A
    JP .CMP_L                   ; Bit 7 == 0 -> more chars in keyword
.KW_END:
    ; Check boundary: allow FN followed by alpha (e.g. FNA), allow USR followed by digit,
    ; allow '$' suffix (last matched char is in B!), else next char must NOT be ident/suffix
    MOV A, C
    CPI TOK_FN
    JZ .MATCHED
    CPI TOK_USR
    JNZ .CHK_DOL_KW
    MOV A, M
    CALL IS_DIGIT
    JC .MATCHED                 ; Allow USR0..USR9 -> TOK_USR + '0'..'9'
.CHK_DOL_KW:
    MOV A, B
    CPI '$'
    JZ .MATCHED
    MOV A, M
    CALL IS_IDENT_CHAR
    JC .MISMATCH
    CPI '$'
    JZ .MISMATCH
    CPI '%'
    JZ .MISMATCH
    CPI '!'
    JZ .MISMATCH
.MATCHED:
    ; Discard saved HL (keep advanced HL!), return A = C, CY = 1
    POP D                       ; Discard saved HL
    MOV A, C
    STC
    RET
.MISMATCH:
    POP H                       ; Restore input HL
    ; Advance DE past remaining chars of this keyword (ends with bit 7 set!)
.SKIP_KW:
    LDAX D
    INX D
    ORA A
    JP .SKIP_KW
    JMP .NEXT_KW
.NO_MATCH:
    ORA A                       ; CY = 0
    RET

; ----------------------------------------------------------------------------
; FIND_KW_STR: Find token A in bit-7-packed table HL.
; Output: CY=1 and HL -> packed keyword bytes; or CY=0 if not found.
; ----------------------------------------------------------------------------
FIND_KW_STR:
    MOV C, A
.F:
    MOV A, M
    ORA A
    RZ                          ; CY=0 (not found)
    INX H
    CMP C
    JZ .HIT
.SK:
    MOV A, M
    INX H
    ORA A
    JP .SK
    JMP .F
.HIT:
    STC
    RET

; ----------------------------------------------------------------------------
; DETOKENIZE_PRINT: Print tokenized line at (HL) (NUL-terminated) to console.
; Preserves DE.
; ----------------------------------------------------------------------------
DETOKENIZE_PRINT:
    PUSH D
.LOOP:
    MOV A, M
    ORA A
    JZ .DONE
    INX H
    ORA A
    JP .PRINT_ASCII
    CPI TOK_EXT_PREFIX
    JZ .PRINT_EXT
    ; Token >= 80H: find in KW_TABLE and print
    LXI D, KW_TABLE
    CALL PRINT_TOKEN_TBL
    JMP .LOOP
.PRINT_EXT:
    MOV A, M
    INX H
    LXI D, XKW_TABLE
    CALL PRINT_TOKEN_TBL
    JMP .LOOP
.PRINT_ASCII:
    CALL RT_PUTCH
    JMP .LOOP
.DONE:
    POP D
    RET

; Print keyword text for token in A from table at DE
PRINT_TOKEN_TBL:
    PUSH H
    XCHG                        ; HL = table
    CALL FIND_KW_STR
    JNC .DONE
.OUT:
    MOV A, M
    INX H
    PUSH PSW
    ANI 7FH
    CALL RT_PUTCH
    POP PSW
    ORA A
    JP .OUT
.DONE:
    POP H
    RET

; ----------------------------------------------------------------------------
; DETOKENIZE_TO_BUF: Detokenize tokenized line at (HL) into ASCII buffer at (DE)
; (max 126 chars + NUL). Returns B = ASCII length, DE = buffer start.
; ----------------------------------------------------------------------------
DETOKENIZE_TO_BUF:
    PUSH D                      ; Save buffer start
    MVI B, 0
.DLOOP:
    MOV A, M
    ORA A
    JZ .DDONE
    INX H
    ORA A
    JP .DCH
    CPI TOK_EXT_PREFIX
    JZ .DEXT
    PUSH H
    LXI H, KW_TABLE
    CALL .DCOPY_KW
    POP H
    JMP .DLOOP
.DEXT:
    MOV A, M
    INX H
    PUSH H
    LXI H, XKW_TABLE
    CALL .DCOPY_KW
    POP H
    JMP .DLOOP
.DCH:
    MOV C, A
    MOV A, B
    CPI 126
    JNC .DLOOP
    MOV A, C
    STAX D
    INX D
    INR B
    JMP .DLOOP
.DDONE:
    XRA A
    STAX D
    POP D                       ; Restore buffer start
    RET
.DCOPY_KW:
    CALL FIND_KW_STR
    RNC
.DKM:
    MOV A, M
    INX H
    MOV C, A                    ; Keep bit 7 in C!
    MOV A, B
    CPI 126
    JNC .DK_CHK
    MOV A, C
    ANI 7FH
    STAX D
    INX D
    INR B
.DK_CHK:
    MOV A, C
    ORA A
    JP .DKM
    RET
