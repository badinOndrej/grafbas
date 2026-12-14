# GRAFBAS pro TESLA PMD 85-3 / MIKROS 2.2 (CP/M 2.2)

**GRAFBAS** je ucelený grafický BASIC pro československý 8bitový mikropočítač **TESLA PMD 85-3** (procesor **MHB8080A / Intel 8080 @ 2 MHz**) provozovaný pod operačním systémem **MIKROS 2.2** (port CP/M 2.2).

Projekt obsahuje:
1. **`GBASIC.COM` (+ volitelný `GBASIC.OVL`)** – interaktivní interpret jazyka BASIC (dialekt typu **MBASIC-80 / GW-BASIC**) s přímým ukládáním/načítáním ASCII `.BAS` souborů přes CP/M 2.2 BDOS, rychlou přímou grafikou do videopaměti PMD 85-3 a automatickou podporou **rozšíření 256 kB RAM** (port `6DH` – při přítomnosti `GBASIC.OVL` uvolní dalších **+15.3 kB** volné paměti).
2. **`GBASC.COM` + `GRT.BIN`** – **nativní kompilátor** běžící přímo na PMD 85-3 pod MIKROS 2.2, který překládá zdrojové `.BAS` soubory přímo do samostatně spustitelných nativních `.COM` programů ve strojovém kódu Intel 8080 (běhovou knihovnu `GRT.BIN` při linkování proudově připojuje z disku, takže samotný kompilátor zabírá jen ~16.4 kB RAM a ponechává přes 17 kB pro překládaný kód).
3. **`tools/asm8080.py` a `tools/pmd_sim.py`** – vlastní čistý dvoupřechodový cross-assembler pro Intel 8080 a hardwarový simulátor PMD 85-3 + MIKROS 2.2 (včetně emulace překryvu Monitor ROM / VideoRAM na `E000H–FFFFH` přes `PC4` obvodu 8255 a exportu obrazovky 288×256 do PNG).
4. **`docs/GRAFBAS_Manual.pdf`** – kompletní referenční příručka v angličtině (47 stran, A–Z reference všech příkazů a funkcí, grafika/blitter, diskové I/O, kompilátor i rozhraní strojového kódu 8080; generovaná přes `make manual` z `docs/grafbas_manual.tex`).

---

## Proč přímý přístup do VideoRAM místo podprogramů MONITORu?

Vestavěný MONITOR v PMD 85-3 (`E000H–FFFFH`) nabízí základní podprogramy (`DPOINT`, `INPOL`, `DCHAR1`, `DCHAR2`), ty jsou však pro hry, fraktály a interaktivní grafiku pomalé. **GRAFBAS** proto používá vlastní optimalizované rutiny v čistém assembleru 8080 (`src/common/vram_gfx.asm`):

- **Přímá adresace VideoRAM (`C000H–FFFFH`, 288×256 px, 48 viditelných bajtů na řádek, krok 64 B):**
  - Kompaktní posuvně-odečítací výpočet buňky a bitové masky (`GFX_X_TO_COL_BIT`, 54 B) a bitové posuvy adresy řádku (`H = 0C0H | (y >> 2)`, `L = ((y & 3) << 6) | col`) bez drahého 16bitového dělení i bez velkých tabulek.
- **Bezpečné stránkování AllRAM na PMD 85-3 (`E000H–FFFFH`):**
  - Na PMD 85-3 se dolní polovina VideoRAM (`y = 128..255`, adresy `E000H–FFFFH`) překrývá s 8 kB ROM MONITORu. Čtení této oblasti při připojené ROM čte kód MONITORu místo pixelů.
  - Rutiny `GFX_ENTER_VRAM` / `GFX_LEAVE_VRAM` bezpečně uloží stav bitu `PC4` systémového obvodu 8255 (`0F6H`), přepnou do režimu AllRAM pomocí BSR (`08H -> OUT 0F7H`) jednou na začátku grafické operace a po skončení obnoví původní stav (`09H -> OUT 0F7H`).
- **Ochrana systémového zápisníku MONITORu / MIKROSu:**
  - Každý řádek VideoRAM má 48 viditelných bajtů (`xx00H..xx2FH`) a 16 skrytých bajtů (`xx30H..xx3FH`), kde sídlí proměnné MONITORu a systému (`C030H–C1FFH`).
  - `CLS` maže obrazovku přes terminálovou sekvenci MIKROS 2.2 / MONITORu (`BDOS 9`: `01H 1AH 1FH '$'`), čímž vyčistí všech 256 řádků bez poškození skrytých bajtů a čistě vrátí kurzor MIKROSu na počátek bez „přilepených“ kurzorových artefaktů.
- **Rychlé grafické algoritmy:**
  - **Bresenhamův celočíselný algoritmus** pro `LINE` + speciální bajtový rychlý režim pro vodorovné úsečky a vyplněné obdélníky `LINE ..., BF` (**6 pixelů jedním zápisem do paměti**).
  - **Midpoint algoritmus** pro kružnice `CIRCLE` (8násobná symetrie).
  - **Iterativní scanline flood-fill** pro `PAINT` (využívá dedikovaný zásobník, nepřeteče zásobník procesoru).
  - **Nativní 6pixelový blit `BPLOT`** (přímý zápis 6bitových rastrů + barevných atributů do VRAM pro sprity).
  - **Vlastní 6×8 bitmapový font** (`GPRINT` a přímý textový režim `SCREEN 1`).
- **Zvuk přes 8255 BSR (`PC2`):**
  - `SOUND freq, dur` a `BEEP` ovládají přímo reproduktor přes `04H`/`05H -> OUT 0F7H`, aniž by ovlivnily ostatní bity portu C (`PC4` AllRAM apod.).

---

## Jazyk GRAFBAS (MBASIC-80 + grafika PMD 85-3)

### Datové typy (stejně jako MBASIC-80)
- **16bitové celé číslo se znaménkem (`%`)**: `-32768..32767` (rychlá nativní 8080 aritmetika).
- **32bitové číslo v plovoucí řádové čárce (`!`, výchozí)**: formát **MBF32** (Microsoft Binary Format, 24bitová mantisa ≈ 7 platných cifer, rozsah ±10⁻³⁸ až ±10⁺³⁸).
- **Řetězce (`$`)**: dynamická alokace v řetězcovém poolu (0..255 znaků) s automatickým **mark-compact garbage collectorem** (`RT_STR_GC`, spouští se automaticky při zaplnění poolu i přes `FRE("")` v interpretu i v kompilovaných `.COM`).
- **Deklarace výchozích typů a literály**: `DEFINT A-Z`, `DEFSNG A-Z`, `DEFSTR A-Z`, hexadecimální `&Hxxxx` a osmičkové `&Oxxxx` / `&xxxx` konstanty.
- **Pole**: 1D i 2D pole (`DIM A(100)`, `DIM M%(10, 10)`, `DIM S$(20)`), `OPTION BASE 0|1`, `ERASE` (v interpretu).
- **Operátory**: aritmetické (`^`, `*`, `/`, `\`, `MOD`, `+`, `-`), relační (`=`, `<>`, `<`, `>`, `<=`, `>=`), bitové/logické (`NOT`, `AND`, `OR`, `XOR`, `EQV`, `IMP`).

### Příkazy a řízení toku
- `LET` (volitelné), `REM` / `'`, více příkazů na řádku oddělených `:`
- `GOTO`, `GOSUB`, `RETURN`, `ON expr GOTO ...`, `ON expr GOSUB ...`
- `IF cond THEN ... [ELSE ...]`
- `FOR var = start TO end [STEP step]` ... `NEXT [var, ...]` (celočíselná i float varianta)
- `WHILE cond` ... `WEND`
- `DEF FNx(arg) = expr` (v interpretu), `DEF USR[0..9] = addr`, `CALL var [(args...)]`
- `ON ERROR GOTO line`, `ERROR n`, `RESUME [0|NEXT|line]` (včetně `ERR` a `ERL`)
- `TRON`, `TROFF`, `OPTION BASE 0|1`, `ERASE` (interpret)
- `DATA`, `READ`, `RESTORE`, `DIM`, `CLEAR`, `SWAP`, `END`, `STOP`, `CONT`
- `PRINT` / `?` (`,`, `;`, `TAB(n)`, `SPC(n)`), **`PRINT USING fmt$; ...`**, **`WRITE ...`**, **`WIDTH [LPRINT] n`** (výchozí 48 pro PMD 85-3, 132 pro tiskárnu, 255 = neomezeno)
- **`LPRINT`**, **`LPRINT USING`**, **`LLIST`** (tisk přes CP/M BDOS 5)
- `MID$(s$, n [, m]) = expr$`, `LSET s$ = expr$`, `RSET s$ = expr$`
- **Diskové datové soubory (sekvenční i přímý přístup, až 3 soubory `#1..#3`, CP/M BDOS 15–22, 33–35)**:
  - `OPEN "I"|"O"|"R", [#]n, filename$ [, reclen]`, `CLOSE [[#]n, ...]`
  - `PRINT #n, [USING fmt$;] ...`, `WRITE #n, ...`, `INPUT #n, ...`, `LINE INPUT #n, s$`, `INPUT$(k, [#]n)`
  - `FIELD [#]n, w AS s$, ...` (s přímým in-place zápisem `LSET`/`RSET` + `MKI$`/`MKS$`/`CVI`/`CVS`), `GET [#]n [, rec]`, `PUT [#]n [, rec]`
  - `EOF(n)`, `LOC(n)`, `LOF(n)`, `KILL filename$`, `NAME old$ AS new$`, `RESET`
- `INPUT`, `LINE INPUT`, `LOCATE row, col`, `SCREEN 0|1`
- `POKE addr, val`, `OUT port, val`, `WAIT port, mask [, xor]`, `SOUND freq, dur`, `BEEP`, `PAUSE ticks`, `RANDOMIZE [seed]`

### Grafické příkazy pro PMD 85-3
| Příkaz | Popis |
|---|---|
| `CLS` | Rychlé smazání 288×256 VRAM bez narušení systémových bajtů `xx30H–xx3FH` |
| `COLOR fg [, mode]` | Barva `0..3` (bity 6–7 VRAM bajtu), režim `0`=SET, `1`=XOR, `2`=RESET |
| `PSET (x, y) [, c]` | Vykreslení bodu `(x, y)` (respektuje aktivní `WINDOW`) |
| `PRESET (x, y)` | Zhasnutí bodu `(x, y)` |
| `LINE [(x1,y1)]-(x2,y2) [, c] [, B\|BF]` | Úsečka (Bresenham), rámeček (`B`) nebo vyplněný obdélník (`BF`) |
| `CIRCLE (cx, cy), r [, c]` | Kružnice (Midpoint celočíselný algoritmus) |
| `PAINT (x, y) [, c]` | Vyplnění uzavřené oblasti (scanline flood-fill) |
| `BPLOT col, y, s$ [, width]` | Rychlý zápis nativních 6pixelových buněk PMD 85-3 (`col = 0..47`) |
| `GET (x1,y1)-(x2,y2), arr` | Zachycení výřezu obrazovky do číselného pole (včetně barev při zarovnání na 6 px) |
| `PUT (x,y), arr [, op]` | Vykreslení spritu z pole (`XOR` výchozí, `PSET`, `PRESET`, `AND`, `OR`), rychlá bajtová cesta při `x MOD 6 = 0` |
| `GPRINT col, y, s$` | Rychlý grafický výpis textu 6×8 fontem na pozici `(col, y)` |
| `WINDOW [(x1,y1)-(x2,y2)]` | Přepnutí na reálné souřadnice světa (bez parametrů vrátí pixely 0..287×0..255) |

### Funkce
- **Matematické**: `ABS`, `SGN`, `INT`, `FIX`, `CINT`, `CSNG`, `SQR`, `SIN`, `COS`, `TAN`, `ATN`, `LOG`, `EXP`, `RND`
- **Řetězcové a binární**: `LEN`, `ASC`, `CHR$`, `LEFT$`, `RIGHT$`, `MID$`, `STR$`, `VAL`, `HEX$`, `OCT$`, `SPACE$`, `STRING$`, `INSTR`, `INPUT$(n [, [#]f])`, `MKI$`, `MKS$`, `CVI`, `CVS`
- **Souborové, systémové a grafické**: `EOF`, `LOC`, `LOF`, `PEEK`, `INP`, `FRE`, `POS`, `LPOS`, `POINT(x, y)`, `INKEY$`, `USR[0..9]`, `VARPTR`, `ERR`, `ERL`

### Interaktivní a CP/M 2.2 (MIKROS 2.2) příkazy v `GBASIC.COM`
- `NEW`, `RUN [line | "file" [, R]]`, `LIST [start[-end]]`, `LLIST [start[-end]]`, `DELETE [start][-end]` (podporují `.` jako aktuální řádek)
- `AUTO [start[,inc]]`, `RENUM [[new][,[old][,inc]]]`, `EDIT <line | .>` (plný řádkový editor MBASIC-80: `Space`, `BS`, `I`, `X`, `D`, `H`, `S`, `K`, `C`, `L`, `A`, `E`, `Q`, `CR`)
- `LOAD "file" [, R]`, `SAVE "file" [, A]`, `MERGE "file"`, `NAME "old" AS "new"`, `RESET`, `NULL n`
- `FILES ["mask"]`, `KILL "file"`, `SYSTEM` (návrat do MIKROS 2.2)

---

## Použití pod MIKROS 2.2 na PMD 85-3

### 1. Interaktivní interpret (`GBASIC.COM`)
```text
A>GBASIC
GRAFBAS 1.1 (PMD 85-3 / MIKROS 2.2)
19426 Bytes free
Ok
10 CLS: CIRCLE (144, 128), 60, 1: PAINT (144, 128), 1
20 GPRINT 17, 124, "AHOJ PMD 85-3!"
SAVE "AHOJ"
RUN
SYSTEM
```
Přímé spuštění programu z příkazové řádky MIKROSu:
```text
A>GBASIC AHOJ.BAS
```

### 2. Nativní kompilátor (`GBASC.COM`)
Kompilátor běží přímo pod MIKROS 2.2 na PMD 85-3 a vytvoří samostatný `.COM` program:
```text
A>GBASC DEMOGFX.BAS
GBASC 1.1 (PMD 85-3 / MIKROS 2.2)
Compiled 41 lines -> 15761 bytes (.COM), code=1458B vars=42B

A>DEMOGFX
```

### Paměťové nároky (TPA `0100H..A000H`+ pod MIKROS 2.2)
- `GBASIC.COM` (standardní 64 kB PMD 85-3): **~32.1 kB** rezidentně (`32 081 B` po uvolnění startovacího kódu v `PROG_MEM`, **~12 kB** volné RAM na reálném PMD 85-3 / MIKROS 2.2; s přepínačem `GBASIC /F:0` dalších **+528 B** volné RAM; zásobník pro `PAINT` se alokuje dynamicky a řetězcový GC průběžně kompaktuje paměť).
- `GBASIC.COM` + `GBASIC.OVL` (**256 kB RAM rozšíření**, port `6DH`): při startu automaticky detekuje 256 kB RAM, načte 15.7 kB overlay `GBASIC.OVL` do stránky `PG04` (spouštěný v `REG3` `C000H–FFFFH` bez ovlivnění zobrazení) a uvolní **+15.3 kB** spojité TPA (`PROG_START_PTR = 40ECH` → **~27 kB** volné RAM, resp. **~27.5 kB** s `/F:0`!). Bez 256 kB RAM nebo bez `GBASIC.OVL` bezchybně běží v klasickém 64 kB režimu.
- `GBASC.COM`: **~16.6 kB** (`16 617 B`, při linkování proudově načítá `GRT.BIN` z aktuálního disku nebo `A:` → přes **17 kB** volné RAM pro generovaný kód na 64 kB; na **256 kB PMD 85-3** automaticky přesune rozšířené tabulky kompilátoru do `PG04` — až 256 symbolů, 512 řádků, 512 skoků, 2 048 odkazů, 3.5 kB `DATA` — a uvolní dalších **+7.25 kB** v TPA pro generovaný kód!).
- Výsledný kompilovaný `.COM`: **~19.5 kB** běhová knihovna `GRT.BIN` (`19 525 B` včetně kompaktní relokační tabulky) + nativní strojový kód uživatele (~53× rychlejší smyčky než v interpretu!). Jeden a týž `.COM` je 100% zpětně kompatibilní se 64 kB PMD 85-3 a na **256 kB PMD 85-3** při startu automaticky přerelokuje horní část knihovny (`float32`, `math32`, `fileio`, `using`) do `PG04` a uvolní **+8.5 kB** pro `DIM` pole (`RT_LO_HEAP` → i zkompilovaný `BOING256.COM` běží 7× rychleji!).

---

## Sestavení a testování na PC (Linux)

Vyžaduje pouze standardní `python3` a `make` (žádné externí závislosti):

```bash
# Sestavení GBASIC.COM a GBASC.COM
make all

# Spuštění kompletní sady automatických testů (assembler, matematika, MBF32, grafika, interpret, kompilátor)
make test

# Nativní kompilace ukázkových programů přes GBASC.COM a vygenerování PNG náhledů VRAM
make demos
```

### Struktura repozitáře
```text
grafbas/
├── Makefile
├── tools/
│   ├── asm8080.py         # Dvoupřechodový cross-assembler pro Intel 8080
│   ├── bin2inc.py         # Export GRT.BIN + symbolů pro vložení do GBASC.COM
│   └── pmd_sim.py         # Simulátor MHB8080A + PMD 85-3 (VRAM/AllRAM) + MIKROS 2.2 (BDOS)
├── src/
│   ├── common/            # Sdílený 8080 runtime (CP/M I/O, int16, MBF32, math, strings, sound, VRAM)
│   ├── runtime/           # Samostatný runtime GRT.BIN pro kompilované .COM programy
│   ├── interp/            # Interaktivní interpret GBASIC.COM
│   └── compiler/          # Nativní kompilátor GBASC.COM (běží přímo na PMD 85-3 / MIKROS 2.2)
├── examples/              # Ukázkové programy (boing256.bas, demogfx.bas, donkey.bas, sine.bas, mandel.bas, bench.bas)
└── tests/                 # Automatické jednotkové a integrační testy
```
