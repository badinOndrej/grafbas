; ============================================================================
; GRAFBAS Compiled Runtime Bank 1 (float32, float32_fmt, math32, fileio, using)
; Assembled twice by tools/build_grt_b1.py:
;   1. At ORG GRT_B1_BASE (64 kB embedded copy inside GRT.BIN)
;   2. At ORG 0C000H      (256 kB PG04 relocated image for PRL diffing)
; ============================================================================

        INCLUDE "grt_res_equ.inc"
        INCLUDE "grt_b1_org.inc"

        INCLUDE "float32.asm"
        INCLUDE "float32_fmt.asm"
        INCLUDE "math32.asm"
        INCLUDE "fileio.asm"
        INCLUDE "using.asm"
        END
