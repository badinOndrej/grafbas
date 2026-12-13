#!/usr/bin/env python3
"""
Intel 8080 (MHB8080A) two-pass cross-assembler for GRAFBAS (PMD-85-3 / MIKROS 2.2).

Features:
- Complete Intel 8080 instruction set (standard Intel mnemonics)
- Directives: ORG, EQU, SET, DB/DEFB, DW/DEFW, DS/DEFS, INCLUDE, IF/ELSE/ENDIF, END
- Local labels starting with '.' scoped to the most recent global label
- Full expression evaluator: +, -, *, /, %, &, |, ^, <<, >>, ~, LOW(), HIGH(), $
- Number formats: decimal, 0xFF / $FF / 0FFH hex, 0b1010 / 1010B binary, 'A' char
- Outputs raw binary (.com/.bin), optional symbol table (.sym / .json), and listing (.lst)
"""

import argparse
import json
import os
import re
import sys

REG8 = {'B': 0, 'C': 1, 'D': 2, 'E': 3, 'H': 4, 'L': 5, 'M': 6, 'A': 7}
RP_STD = {'B': 0, 'BC': 0, 'D': 1, 'DE': 1, 'H': 2, 'HL': 2, 'SP': 3}
RP_PSW = {'B': 0, 'BC': 0, 'D': 1, 'DE': 1, 'H': 2, 'HL': 2, 'PSW': 3, 'AF': 3}
RP_BD = {'B': 0, 'BC': 0, 'D': 1, 'DE': 1}

ZERO_OP = {
    'NOP': 0x00, 'RLC': 0x07, 'RRC': 0x0F, 'RAL': 0x17, 'RAR': 0x1F,
    'DAA': 0x27, 'CMA': 0x2F, 'STC': 0x37, 'CMC': 0x3F, 'HLT': 0x76,
    'RNZ': 0xC0, 'RZ': 0xC8, 'RET': 0xC9, 'RNC': 0xD0, 'RC': 0xD8,
    'RPO': 0xE0, 'XTHL': 0xE3, 'RPE': 0xE8, 'PCHL': 0xE9, 'XCHG': 0xEB,
    'RP': 0xF0, 'DI': 0xF3, 'RM': 0xF8, 'SPHL': 0xF9, 'EI': 0xFB,
}

ALU_REG = {
    'ADD': 0x80, 'ADC': 0x88, 'SUB': 0x90, 'SBB': 0x98,
    'ANA': 0xA0, 'XRA': 0xA8, 'ORA': 0xB0, 'CMP': 0xB8,
}

ALU_IMM = {
    'ADI': 0xC6, 'ACI': 0xCE, 'SUI': 0xD6, 'SBI': 0xDE,
    'ANI': 0xE6, 'XRI': 0xEE, 'ORI': 0xF6, 'CPI': 0xFE,
    'OUT': 0xD3, 'IN': 0xDB,
}

ADDR16_OP = {
    'SHLD': 0x22, 'LHLD': 0x2A, 'STA': 0x32, 'LDA': 0x3A,
    'JNZ': 0xC2, 'JMP': 0xC3, 'CNZ': 0xC4, 'JZ': 0xCA, 'CZ': 0xCC, 'CALL': 0xCD,
    'JNC': 0xD2, 'CNC': 0xD4, 'JC': 0xDA, 'CC': 0xDC,
    'JPO': 0xE2, 'CPO': 0xE4, 'JPE': 0xEA, 'CPE': 0xEC,
    'JP': 0xF2, 'CP': 0xF4, 'JM': 0xFA, 'CM': 0xFC,
}


class AsmError(Exception):
    pass


def strip_comment(line: str) -> str:
    in_str = None
    i = 0
    while i < len(line):
        ch = line[i]
        if in_str:
            if ch == '\\' and i + 1 < len(line):
                i += 2
                continue
            if ch == in_str:
                in_str = None
        else:
            if ch in ('"', "'"):
                in_str = ch
            elif ch == ';':
                return line[:i]
        i += 1
    return line


def split_operands(text: str):
    parts = []
    cur = []
    in_str = None
    depth = 0
    i = 0
    while i < len(text):
        ch = text[i]
        if in_str:
            cur.append(ch)
            if ch == '\\' and i + 1 < len(text):
                i += 1
                cur.append(text[i])
            elif ch == in_str:
                in_str = None
        else:
            if ch in ('"', "'"):
                in_str = ch
                cur.append(ch)
            elif ch == '(':
                depth += 1
                cur.append(ch)
            elif ch == ')':
                depth -= 1
                cur.append(ch)
            elif ch == ',' and depth == 0:
                parts.append(''.join(cur).strip())
                cur = []
            else:
                cur.append(ch)
        i += 1
    tail = ''.join(cur).strip()
    if tail or parts:
        parts.append(tail)
    return parts


def unescape_string(s: str) -> bytes:
    out = bytearray()
    i = 0
    while i < len(s):
        ch = s[i]
        if ch == '\\' and i + 1 < len(s):
            nxt = s[i + 1]
            if nxt == 'n':
                out.append(10)
            elif nxt == 'r':
                out.append(13)
            elif nxt == 't':
                out.append(9)
            elif nxt == '0':
                out.append(0)
            elif nxt == '\\':
                out.append(ord('\\'))
            elif nxt == '"':
                out.append(ord('"'))
            elif nxt == "'":
                out.append(ord("'"))
            else:
                out.append(ord(nxt))
            i += 2
        else:
            out.append(ord(ch) & 0xFF)
            i += 1
    return bytes(out)


class ExprParser:
    TOKEN_RE = re.compile(
        r"""\s*(?:
            (?P<hex1>0[xX][0-9a-fA-F]+\b) |
            (?P<hex2>\$[0-9a-fA-F]+\b) |
            (?P<hex3>[0-9][0-9a-fA-F]*[hH]\b) |
            (?P<bin1>0[bB][01]+\b) |
            (?P<bin2>[01]+[bB]\b) |
            (?P<dec>[0-9]+\b) |
            (?P<chr>'(?:\\.|[^'\\])') |
            (?P<id>[A-Za-z_.][A-Za-z0-9_.]*) |
            (?P<pc>\$) |
            (?P<op><<|>>|<=|>=|==|!=|[+\-*/%&|^~(),<>])
        )""",
        re.VERBOSE,
    )

    def __init__(self, text, symbols, pc, scope, allow_undef=False):
        self.text = text
        self.symbols = symbols
        self.pc = pc
        self.scope = scope
        self.allow_undef = allow_undef
        self.tokens = self._tokenize(text)
        self.pos = 0

    def _tokenize(self, text):
        toks = []
        idx = 0
        n = len(text)
        while idx < n:
            if text[idx].isspace():
                idx += 1
                continue
            m = self.TOKEN_RE.match(text, idx)
            if not m:
                raise AsmError(f"Unexpected token in expression near: {text[idx:]!r}")
            kind = m.lastgroup
            val = m.group(kind)
            toks.append((kind, val))
            idx = m.end()
        return toks

    def peek(self):
        return self.tokens[self.pos] if self.pos < len(self.tokens) else (None, None)

    def eat(self, expected=None):
        tok = self.peek()
        if expected is not None and tok[1] != expected:
            raise AsmError(f"Expected {expected!r}, got {tok[1]!r} in {self.text!r}")
        self.pos += 1
        return tok

    def parse(self):
        val = self.parse_bitor()
        if self.pos != len(self.tokens):
            raise AsmError(f"Trailing tokens in expression: {self.text!r}")
        return val

    def parse_bitor(self):
        v = self.parse_bitxor()
        while self.peek()[1] == '|':
            self.eat()
            v |= self.parse_bitxor()
        return v

    def parse_bitxor(self):
        v = self.parse_bitand()
        while self.peek()[1] == '^':
            self.eat()
            v ^= self.parse_bitand()
        return v

    def parse_bitand(self):
        v = self.parse_cmp()
        while self.peek()[1] == '&':
            self.eat()
            v &= self.parse_cmp()
        return v

    def parse_cmp(self):
        v = self.parse_shift()
        while self.peek()[1] in ('==', '!=', '<', '>', '<=', '>='):
            op = self.eat()[1]
            r = self.parse_shift()
            if op == '==':
                v = 1 if v == r else 0
            elif op == '!=':
                v = 1 if v != r else 0
            elif op == '<':
                v = 1 if v < r else 0
            elif op == '>':
                v = 1 if v > r else 0
            elif op == '<=':
                v = 1 if v <= r else 0
            elif op == '>=':
                v = 1 if v >= r else 0
        return v

    def parse_shift(self):
        v = self.parse_add()
        while self.peek()[1] in ('<<', '>>'):
            op = self.eat()[1]
            r = self.parse_add()
            v = (v << r) if op == '<<' else (v >> r)
        return v

    def parse_add(self):
        v = self.parse_mul()
        while self.peek()[1] in ('+', '-'):
            op = self.eat()[1]
            r = self.parse_mul()
            v = (v + r) if op == '+' else (v - r)
        return v

    def parse_mul(self):
        v = self.parse_unary()
        while self.peek()[1] in ('*', '/', '%'):
            op = self.eat()[1]
            r = self.parse_unary()
            if op == '*':
                v = v * r
            elif op == '/':
                if r == 0:
                    v = 0 if self.allow_undef else (_ for _ in ()).throw(AsmError("Division by zero"))
                else:
                    v = v // r
            else:
                if r == 0:
                    v = 0 if self.allow_undef else (_ for _ in ()).throw(AsmError("Modulo by zero"))
                else:
                    v = v % r
        return v

    def parse_unary(self):
        kind, val = self.peek()
        if val == '+':
            self.eat()
            return self.parse_unary()
        if val == '-':
            self.eat()
            return -self.parse_unary()
        if val == '~':
            self.eat()
            return (~self.parse_unary()) & 0xFFFF
        if kind == 'id' and val.upper() in ('LOW', 'HIGH'):
            fn = val.upper()
            self.eat()
            if self.peek()[1] == '(':
                self.eat('(')
                arg = self.parse_bitor()
                self.eat(')')
            else:
                arg = self.parse_unary()
            return (arg & 0xFF) if fn == 'LOW' else ((arg >> 8) & 0xFF)
        return self.parse_atom()

    def parse_atom(self):
        kind, val = self.peek()
        if val == '(':
            self.eat('(')
            v = self.parse_bitor()
            self.eat(')')
            return v
        if kind == 'hex1':
            self.eat()
            return int(val[2:], 16)
        if kind == 'hex2':
            self.eat()
            return int(val[1:], 16)
        if kind == 'hex3':
            self.eat()
            return int(val[:-1], 16)
        if kind == 'bin1':
            self.eat()
            return int(val[2:], 2)
        if kind == 'bin2':
            self.eat()
            return int(val[:-1], 2)
        if kind == 'dec':
            self.eat()
            return int(val, 10)
        if kind == 'chr':
            self.eat()
            b = unescape_string(val[1:-1])
            if len(b) != 1:
                raise AsmError(f"Invalid char literal: {val}")
            return b[0]
        if kind == 'pc':
            self.eat()
            return self.pc
        if kind == 'id':
            self.eat()
            name = val.upper()
            if name.startswith('.'):
                name = f"{self.scope}{name}"
            if name in self.symbols:
                return self.symbols[name]
            if self.allow_undef:
                return 0
            raise AsmError(f"Undefined symbol: {val} (resolved: {name})")
        raise AsmError(f"Unexpected token {val!r} in expression {self.text!r}")


class Assembler:
    def __init__(self, include_dirs=None, defines=None):
        self.include_dirs = include_dirs or []
        self.symbols = {}
        if defines:
            for k, v in defines.items():
                self.symbols[k.upper()] = v
        self.lines = []  # (filename, lineno, raw_line)
        self.listing = []

    def _find_include(self, path, current_file):
        candidates = []
        if current_file:
            candidates.append(os.path.join(os.path.dirname(os.path.abspath(current_file)), path))
        for d in self.include_dirs:
            candidates.append(os.path.join(d, path))
        candidates.append(path)
        for c in candidates:
            if os.path.isfile(c):
                return os.path.abspath(c)
        raise AsmError(f"Include file not found: {path}")

    def load_file(self, filename, depth=0):
        if depth > 20:
            raise AsmError("Include recursion depth exceeded")
        abs_path = os.path.abspath(filename)
        with open(abs_path, 'r', encoding='utf-8') as f:
            for lineno, raw in enumerate(f, 1):
                stripped = strip_comment(raw).strip()
                m = re.match(r'^INCLUDE\s+["\']([^"\']+)["\']\s*$', stripped, re.IGNORECASE)
                if m:
                    inc_path = self._find_include(m.group(1), abs_path)
                    self.load_file(inc_path, depth + 1)
                else:
                    self.lines.append((abs_path, lineno, raw.rstrip('\r\n')))

    def eval_expr(self, text, pc, scope, allow_undef=False):
        return ExprParser(text, self.symbols, pc, scope, allow_undef=allow_undef).parse()

    def _parse_line(self, code):
        """Parse optional label, mnemonic, and operand string."""
        label = None
        rest = code.strip()
        if not rest:
            return None, None, ''

        # Check for label: ...
        m = re.match(r'^([A-Za-z_.][A-Za-z0-9_.]*):(?:\s*(.*))?$', rest)
        if m:
            label = m.group(1)
            rest = (m.group(2) or '').strip()
            if not rest:
                return label, None, ''

        # Check for "NAME EQU expr" or "NAME SET expr" without colon
        if label is None:
            m2 = re.match(r'^([A-Za-z_.][A-Za-z0-9_.]*)\s+(EQU|SET)\s+(.+)$', rest, re.IGNORECASE)
            if m2:
                return m2.group(1), m2.group(2).upper(), m2.group(3).strip()

        m3 = re.match(r'^([A-Za-z_.][A-Za-z0-9_.]*)(?:\s+(.*))?$', rest)
        if not m3:
            raise AsmError(f"Syntax error: {code!r}")
        return label, m3.group(1).upper(), (m3.group(2) or '').strip()

    def _assemble_pass(self, pass_num):
        pc = 0
        origin = None
        scope = ''
        output = bytearray()
        base_pc = None
        if_stack = []  # list of (active_now, parent_active, seen_else)
        self.listing = []

        for filename, lineno, raw in self.lines:
            code = strip_comment(raw).strip()
            try:
                label, op, ops_str = self._parse_line(code)
            except AsmError as e:
                raise AsmError(f"{filename}:{lineno}: {e}")

            active = all(x[0] for x in if_stack)

            # Handle conditional directives regardless of active state
            if op == 'IF':
                parent_active = active
                if parent_active:
                    cond = self.eval_expr(ops_str, pc, scope, allow_undef=(pass_num == 1))
                    if_stack.append([bool(cond), True, False])
                else:
                    if_stack.append([False, False, False])
                continue
            elif op == 'ELSE':
                if not if_stack or if_stack[-1][2]:
                    raise AsmError(f"{filename}:{lineno}: Misplaced ELSE")
                prev_active, parent_active, _ = if_stack[-1]
                if_stack[-1] = [(not prev_active) and parent_active, parent_active, True]
                continue
            elif op == 'ENDIF':
                if not if_stack:
                    raise AsmError(f"{filename}:{lineno}: Misplaced ENDIF")
                if_stack.pop()
                continue

            if not active:
                continue

            if op == 'END':
                break

            line_pc = pc
            emitted = bytearray()

            try:
                # Handle EQU / SET before regular label definition
                if op in ('EQU', 'SET'):
                    if not label:
                        raise AsmError(f"{op} requires a label")
                    sym = label.upper()
                    if sym.startswith('.'):
                        sym = f"{scope}{sym}"
                    val = self.eval_expr(ops_str, pc, scope, allow_undef=(pass_num == 1))
                    if op == 'EQU' and pass_num == 1 and sym in self.symbols and self.symbols[sym] != val:
                        raise AsmError(f"Duplicate EQU symbol: {sym}")
                    self.symbols[sym] = val
                    if pass_num == 2:
                        self.listing.append(f"      ={val:04X}            {raw}")
                    continue

                if label:
                    sym = label.upper()
                    if sym.startswith('.'):
                        if not scope:
                            raise AsmError(f"Local label {label} without global scope")
                        sym = f"{scope}{sym}"
                    else:
                        scope = sym
                    if pass_num == 1 and sym in self.symbols:
                        raise AsmError(f"Duplicate label: {sym}")
                    self.symbols[sym] = pc

                if op is None:
                    if pass_num == 2:
                        self.listing.append(f"{line_pc:04X}                    {raw}")
                    continue

                if op == 'ORG':
                    new_pc = self.eval_expr(ops_str, pc, scope, allow_undef=False) & 0xFFFF
                    if origin is None:
                        origin = new_pc
                        base_pc = new_pc
                    elif pass_num == 2:
                        target_off = new_pc - base_pc
                        if target_off < len(output):
                            raise AsmError(f"ORG {new_pc:04X} moves backwards below current PC {pc:04X}")
                        output.extend(b'\x00' * (target_off - len(output)))
                    pc = new_pc
                    if pass_num == 2:
                        self.listing.append(f"{line_pc:04X}                    {raw}")
                    continue

                if origin is None:
                    origin = 0
                    base_pc = 0

                if op in ('DB', 'DEFB'):
                    for item in split_operands(ops_str):
                        if not item:
                            raise AsmError("Empty operand in DB")
                        if (item.startswith('"') and item.endswith('"')) or (
                            item.startswith("'") and item.endswith("'") and len(item) > 3
                        ):
                            emitted.extend(unescape_string(item[1:-1]))
                        elif item.startswith("'") and item.endswith("'") and len(unescape_string(item[1:-1])) > 1:
                            emitted.extend(unescape_string(item[1:-1]))
                        else:
                            v = self.eval_expr(item, pc + len(emitted), scope, allow_undef=(pass_num == 1))
                            emitted.append(v & 0xFF)
                elif op in ('DW', 'DEFW'):
                    for item in split_operands(ops_str):
                        if not item:
                            raise AsmError("Empty operand in DW")
                        v = self.eval_expr(item, pc + len(emitted), scope, allow_undef=(pass_num == 1)) & 0xFFFF
                        emitted.append(v & 0xFF)
                        emitted.append((v >> 8) & 0xFF)
                elif op in ('DS', 'DEFS'):
                    parts = split_operands(ops_str)
                    if not (1 <= len(parts) <= 2):
                        raise AsmError("DS takes 1 or 2 operands")
                    count = self.eval_expr(parts[0], pc, scope, allow_undef=False)
                    if count < 0:
                        raise AsmError(f"Negative DS count: {count}")
                    fill = 0
                    if len(parts) == 2:
                        fill = self.eval_expr(parts[1], pc, scope, allow_undef=(pass_num == 1)) & 0xFF
                    emitted.extend(bytes([fill]) * count)
                else:
                    emitted.extend(self._encode_instr(op, ops_str, pc, scope, pass_num))

                pc = (pc + len(emitted)) & 0xFFFF
                if pass_num == 2:
                    output.extend(emitted)
                    hex_bytes = ' '.join(f'{b:02X}' for b in emitted[:4])
                    self.listing.append(f"{line_pc:04X}  {hex_bytes:<12}      {raw}")
                    if len(emitted) > 4:
                        for off in range(4, min(len(emitted), 16), 4):
                            hb = ' '.join(f'{b:02X}' for b in emitted[off:off+4])
                            self.listing.append(f"{(line_pc+off)&0xFFFF:04X}  {hb}")
            except AsmError as e:
                raise AsmError(f"{filename}:{lineno}: {e}")

        if if_stack:
            raise AsmError("Unterminated IF block")
        return origin or 0, bytes(output)

    def _encode_instr(self, op, ops_str, pc, scope, pass_num):
        allow_undef = (pass_num == 1)
        ops = split_operands(ops_str) if ops_str else []

        if op in ZERO_OP:
            if ops:
                raise AsmError(f"{op} takes no operands")
            return bytes([ZERO_OP[op]])

        if op in ALU_REG:
            if len(ops) != 1 or ops[0].upper() not in REG8:
                raise AsmError(f"{op} requires one 8-bit register operand")
            return bytes([ALU_REG[op] | REG8[ops[0].upper()]])

        if op in ALU_IMM:
            if len(ops) != 1:
                raise AsmError(f"{op} requires one 8-bit immediate operand")
            v = self.eval_expr(ops[0], pc, scope, allow_undef=allow_undef) & 0xFF
            return bytes([ALU_IMM[op], v])

        if op in ADDR16_OP:
            if len(ops) != 1:
                raise AsmError(f"{op} requires one 16-bit address operand")
            v = self.eval_expr(ops[0], pc, scope, allow_undef=allow_undef) & 0xFFFF
            return bytes([ADDR16_OP[op], v & 0xFF, (v >> 8) & 0xFF])

        if op == 'MOV':
            if len(ops) != 2:
                raise AsmError("MOV requires 2 register operands")
            dst, src = ops[0].upper(), ops[1].upper()
            if dst not in REG8 or src not in REG8:
                raise AsmError(f"Invalid MOV registers: {ops}")
            if dst == 'M' and src == 'M':
                raise AsmError("MOV M,M is HLT and not allowed")
            return bytes([0x40 | (REG8[dst] << 3) | REG8[src]])

        if op == 'MVI':
            if len(ops) != 2 or ops[0].upper() not in REG8:
                raise AsmError("MVI requires register and 8-bit immediate")
            v = self.eval_expr(ops[1], pc, scope, allow_undef=allow_undef) & 0xFF
            return bytes([0x06 | (REG8[ops[0].upper()] << 3), v])

        if op == 'LXI':
            if len(ops) != 2 or ops[0].upper() not in RP_STD:
                raise AsmError("LXI requires register pair (B/D/H/SP) and 16-bit immediate")
            v = self.eval_expr(ops[1], pc, scope, allow_undef=allow_undef) & 0xFFFF
            return bytes([0x01 | (RP_STD[ops[0].upper()] << 4), v & 0xFF, (v >> 8) & 0xFF])

        if op in ('INR', 'DCR'):
            if len(ops) != 1 or ops[0].upper() not in REG8:
                raise AsmError(f"{op} requires one 8-bit register")
            base = 0x04 if op == 'INR' else 0x05
            return bytes([base | (REG8[ops[0].upper()] << 3)])

        if op in ('INX', 'DCX', 'DAD'):
            if len(ops) != 1 or ops[0].upper() not in RP_STD:
                raise AsmError(f"{op} requires register pair (B/D/H/SP)")
            base = {'INX': 0x03, 'DCX': 0x0B, 'DAD': 0x09}[op]
            return bytes([base | (RP_STD[ops[0].upper()] << 4)])

        if op in ('PUSH', 'POP'):
            if len(ops) != 1 or ops[0].upper() not in RP_PSW:
                raise AsmError(f"{op} requires register pair (B/D/H/PSW)")
            base = 0xC5 if op == 'PUSH' else 0xC1
            return bytes([base | (RP_PSW[ops[0].upper()] << 4)])

        if op in ('STAX', 'LDAX'):
            if len(ops) != 1 or ops[0].upper() not in RP_BD:
                raise AsmError(f"{op} requires B or D register pair")
            base = 0x02 if op == 'STAX' else 0x0A
            return bytes([base | (RP_BD[ops[0].upper()] << 4)])

        if op == 'RST':
            if len(ops) != 1:
                raise AsmError("RST requires operand 0..7")
            n = self.eval_expr(ops[0], pc, scope, allow_undef=allow_undef)
            if not (0 <= n <= 7):
                raise AsmError(f"RST vector out of range: {n}")
            return bytes([0xC7 | (n << 3)])

        raise AsmError(f"Unknown instruction or directive: {op}")

    def assemble(self):
        self._assemble_pass(1)
        return self._assemble_pass(2)


def main():
    ap = argparse.ArgumentParser(description="Intel 8080 cross-assembler for GRAFBAS")
    ap.add_argument("input", help="Input .asm source file")
    ap.add_argument("-o", "--output", required=True, help="Output binary (.com/.bin)")
    ap.add_argument("-I", "--include", action="append", default=[], help="Include search directory")
    ap.add_argument("-D", "--define", action="append", default=[], help="Define symbol NAME=VAL")
    ap.add_argument("--sym", help="Write symbol table JSON to file")
    ap.add_argument("--lst", help="Write assembly listing to file")
    args = ap.parse_args()

    defines = {}
    for d in args.define:
        if '=' in d:
            k, v = d.split('=', 1)
            defines[k] = int(v, 0)
        else:
            defines[d] = 1

    asm = Assembler(include_dirs=args.include, defines=defines)
    try:
        asm.load_file(args.input)
        origin, data = asm.assemble()
    except AsmError as e:
        print(f"ASM ERROR: {e}", file=sys.stderr)
        sys.exit(1)

    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    with open(args.output, 'wb') as f:
        f.write(data)

    if args.sym:
        with open(args.sym, 'w', encoding='utf-8') as f:
            json.dump({"origin": origin, "size": len(data), "symbols": asm.symbols}, f, indent=2, sort_keys=True)

    if args.lst:
        with open(args.lst, 'w', encoding='utf-8') as f:
            f.write('\n'.join(asm.listing) + '\n')

    print(f"Assembled {args.input} -> {args.output} (ORG {origin:04X}H, {len(data)} bytes, end {origin+len(data):04X}H)")


if __name__ == "__main__":
    main()
