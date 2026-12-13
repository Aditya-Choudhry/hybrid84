"""Emit the actual packed instruction image used by the RTL testbench."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from encoding import encode, pack


def image(n):
    words = []
    def emit(op, **fields):
        words.append(encode(op, **fields))
    def li(rd, value):
        emit(0x13, rd=rd, imm=value)
    def store(rs, offset, width=2):
        emit(0x23, rs2=rs, imm=offset, f3=width)
    # Bit 80, a high immediate bit, and negative values all cross half-byte
    # instruction boundaries. Store/load through a deliberately stalled bus.
    li(1, 1)
    emit(0x13, rd=2, rs1=1, f3=1, imm=80)
    li(3, (1 << 48) + 7)
    emit(0x33, rd=4, rs1=2, rs2=3)
    store(4, 0, 3)
    emit(0x03, rd=5, f3=3)
    emit(0x33, rd=6, rs1=5, rs2=3, f7=0x20)
    store(6, 12, 3)
    li(7, -7)
    store(7, 24, 0)
    emit(0x03, rd=8, f3=0, imm=24)
    emit(0x63, f3=0, rs1=7, rs2=8, imm=2)
    emit(0x73)  # must be squashed
    # One physical weight byte holds either an INT8 or two signed nibbles.
    for index in range(n*n):
        li(9, index)
        li(10, (index * 67 + 0x87) & 255)
        emit(0x0b, rs1=9, rs2=10)
    li(12, 7)
    for mode, address in ((1, 28), (5, 32)):
        emit(0x0b, rd=13, rs1=12, f3=mode)
        store(13, address)
    emit(0x0b, rd=13, rs1=0, f3=5)
    store(13, 36)
    emit(0x0b, rd=14, f3=2)
    store(14, 40)
    li(17, 4)
    emit(0x0b, f3=3, rd=18, rs2=17)
    store(18, 48)
    emit(0x0b,rd=18,rs1=1,f3=4,imm=3)
    store(18,52)
    emit(0x0b,rd=18,f3=4,imm=7)
    store(18,56)
    # JAL's link is a slot index. JALR returns to the saved slot.
    emit(0x6f, rd=15, imm=3)
    store(16, 44)
    emit(0x73, imm=1)
    li(16, 99)
    emit(0x67, rs1=15)
    return pack(words)


if __name__ == "__main__":
    Path(sys.argv[2]).write_bytes(image(int(sys.argv[1])))
