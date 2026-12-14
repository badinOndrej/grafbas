# ============================================================================
# GRAFBAS Makefile - TESLA PMD 85-3 / MIKROS 2.2 (CP/M 2.2)
# Builds:
#   build/GBASIC.COM - Interactive BASIC interpreter with fast direct-VRAM GFX
#   build/GBASC.COM  - Native PMD-85-3 BASIC compiler (.BAS -> standalone .COM)
#   build/GRT.BIN    - Standalone 8080 runtime library embedded in GBASC.COM
# ============================================================================

PYTHON   := python3
ASM      := $(PYTHON) tools/asm8080.py
BIN2INC  := $(PYTHON) tools/bin2inc.py
GENOVL   := $(PYTHON) tools/gen_ovl_equ.py
SIM      := $(PYTHON) tools/pmd_sim.py

INC_COMMON := -I src/common
INC_INTERP := $(INC_COMMON) -I src/interp
INC_OVL    := $(INC_INTERP) -I build
INC_COMP   := $(INC_COMMON) -I src/interp -I src/compiler -I build

COMMON_DEPS := $(wildcard src/common/*.asm src/common/*.inc)
INTERP_DEPS := $(filter-out src/interp/gbasic_ovl.asm,$(wildcard src/interp/*.asm src/interp/*.inc))
COMP_DEPS   := $(wildcard src/compiler/*.asm)

.PHONY: all test demos manual clean

all: build/GBASIC.COM build/GBASIC.OVL build/GRT.BIN build/GBASC.COM

build/GRT.BIN build/grt_equ.inc: src/runtime/grt_main.asm src/runtime/grt_bank1.asm tools/build_grt_b1.py $(COMMON_DEPS)
	$(PYTHON) tools/build_grt_b1.py
	$(BIN2INC) --bin build/GRT.BIN --sym build/GRT.sym \
		--out-equ build/grt_equ.inc --out-blob build/grt_blob.inc \
		--prefix "RT_,GFX_,FAC,FARG,RND_,FP_"

build/GBASIC.COM build/GBASIC.sym: $(INTERP_DEPS) $(COMMON_DEPS)
	$(ASM) src/interp/gbasic.asm $(INC_INTERP) -o build/GBASIC.COM --sym build/GBASIC.sym

build/GBASIC.OVL: src/interp/gbasic_ovl.asm build/GBASIC.sym $(INTERP_DEPS) $(COMMON_DEPS)
	$(GENOVL) --sym build/GBASIC.sym --out build/gbasic_res.inc
	$(ASM) src/interp/gbasic_ovl.asm $(INC_OVL) -o build/GBASIC.OVL --sym build/GBASIC_OVL.sym
	$(PYTHON) -c 'import os; sz=os.path.getsize("build/GBASIC.OVL"); assert sz<=16384, f"GBASIC.OVL too large: {sz} > 16384"; print(f"GBASIC.OVL verified: {sz} / 16384 bytes ({16384-sz} B headroom)")'

build/GBASC.COM: $(COMP_DEPS) $(COMMON_DEPS) src/interp/tokens.inc src/interp/tokenizer.asm build/grt_equ.inc
	$(ASM) src/compiler/gbasc.asm $(INC_COMP) -o build/GBASC.COM --sym build/GBASC.sym

test: all
	$(PYTHON) tests/test_asm8080.py
	$(PYTHON) tests/test_math.py
	$(PYTHON) tests/test_gfx.py
	$(PYTHON) tests/test_interp.py
	$(PYTHON) tests/test_compiler.py

demos: all
	cp examples/demogfx.bas build/DEMOGFX.BAS
	cp examples/sine.bas build/SINE.BAS
	cp examples/mandel.bas build/MANDEL.BAS
	cp examples/bench.bas build/BENCH.BAS
	cp examples/donkey.bas build/DONKEY.BAS
	$(SIM) build/GBASC.COM DEMOGFX.BAS --disk build
	$(SIM) build/DEMOGFX.COM --disk build --vram-png build/demogfx.png --stats
	$(SIM) build/GBASC.COM SINE.BAS --disk build
	$(SIM) build/SINE.COM --disk build --vram-png build/sine.png --stats
	$(SIM) build/GBASC.COM MANDEL.BAS --disk build
	$(SIM) build/MANDEL.COM --disk build --vram-png build/mandel.png --max-steps 50000000 --stats
	$(SIM) build/GBASC.COM BENCH.BAS --disk build
	$(SIM) build/BENCH.COM --disk build --vram-png build/bench.png --stats
	$(SIM) build/GBASC.COM DONKEY.BAS --disk build

manual: docs/GRAFBAS_Manual.pdf

docs/GRAFBAS_Manual.pdf: docs/grafbas_manual.tex $(wildcard docs/chapters/*.tex) $(wildcard docs/images/*.png)
	cd docs && pdflatex -interaction=nonstopmode -halt-on-error -jobname=GRAFBAS_Manual grafbas_manual.tex
	cd docs && pdflatex -interaction=nonstopmode -halt-on-error -jobname=GRAFBAS_Manual grafbas_manual.tex
	rm -f docs/GRAFBAS_Manual.aux docs/GRAFBAS_Manual.log docs/GRAFBAS_Manual.out docs/GRAFBAS_Manual.toc

clean:
	rm -rf build/*
