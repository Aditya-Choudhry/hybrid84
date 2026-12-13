"""Encoder for fixed-width Hybrid84 SIMT kernels. Uses the scalar image packer."""
from enum import IntEnum


class Op(IntEnum):
    END = 0
    LI = 1
    GID = 2
    ADD = 3
    LD = 4
    ST = 5
    SETLT = 6


def simt(op, rd=0, ra=0, rb=0, *, guard=7, invert=False, stall=0,
         give_way=False, write_bar=7, read_bar=7, wait=0, reuse=0, imm=0):
    op = Op(op)
    if op == Op.LD and write_bar not in range(6):
        raise ValueError("loads require a completion barrier 0..5")
    if read_bar == 6 or (op == Op.SETLT and rd >= 7):
        raise ValueError("reserved barrier or predicate")
    if not -(1 << 42) <= imm < 1 << 42:
        raise ValueError("signed immediate exceeds 43 bits")
    word = (imm & ((1 << 43)-1)) << 41
    for value, shift, width in ((op,0,6),(rd,6,4),(ra,10,4),(rb,14,4),(guard,18,3),
                                (invert,21,1),(stall,22,4),(give_way,26,1),(write_bar,27,3),
                                (read_bar,30,3),(wait,33,6),(reuse,39,2)):
        if not 0 <= value < (1 << width):
            raise ValueError(f"field at bit {shift} exceeds {width} bits")
        word |= value << shift
    return word
