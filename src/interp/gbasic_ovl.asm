; ============================================================================
; GRAFBAS 1.1 - 256 kB RAM Expansion Overlay (GBASIC.OVL)
; Assembled at ORG 0C000H to execute inside PG04 (mapped to REG3 C000H..FFFFH)
; on TESLA PMD 85-3 with the 256 kB RAM expansion (port 6DH).
;
; Auto-loaded by GBASIC.COM at startup when 256 kB RAM is detected; frees
; ~15 kB of contiguous TPA (BANK1_BASE..PROG_MEM) for BASIC programs & data!
; ============================================================================

        INCLUDE "gbasic_res.inc"

        ORG 0C000H
        JMP TOKENIZE_LINE       ; 0C000H (B_TOKENIZE_LINE)
        JMP EXEC_RESET_STACKS   ; 0C003H (B_EXEC_RESET_STACKS)
        JMP RUN_LOOP            ; 0C006H (B_RUN_LOOP)
        JMP JUMP_TO_LINE        ; 0C009H (B_JUMP_TO_LINE)
        JMP LOAD_FROM_FCB       ; 0C00CH (B_LOAD_FROM_FCB)
        JMP EVAL_INT            ; 0C00FH (B_EVAL_INT)

        ; 8-byte build-match signature verified by GBASIC.COM autoloader (0C012H)
        DB "GB25"
        DW OVL_SIG_BASE
        DW OVL_SIG_PMEM

        INCLUDE "using.asm"
        INCLUDE "tokenizer.asm"
        INCLUDE "expr.asm"
        INCLUDE "exec.asm"
        INCLUDE "files.asm"
        INCLUDE "editor.asm"
OVL_END:
        END
