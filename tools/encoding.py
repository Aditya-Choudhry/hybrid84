"""Little-endian 84-bit instructions. PC values count instruction slots."""
BITS = 84


def encode(op, rd=0, f3=0, rs1=0, rs2=0, f7=0, imm=0):
    for value, width in ((op, 7), (rd, 5), (f3, 3), (rs1, 5), (rs2, 5), (f7, 7)):
        if not 0 <= value < 1 << width:
            raise ValueError(f"{value} does not fit a {width}-bit field")
    if not -(1 << 51) <= imm < 1 << 51:
        raise ValueError("immediate exceeds signed 52-bit range")
    return (op | rd << 7 | f3 << 12 | rs1 << 15 | rs2 << 20 | f7 << 25 |
            (imm & ((1 << 52) - 1)) << 32)


def pack(words):
    data = bytearray()
    for i in range(0, len(words), 2):
        pair = words[i:i+2]
        if any(w < 0 or w >= 1 << BITS for w in pair):
            raise ValueError("invalid instruction")
        bits = pair[0] | ((pair[1] << BITS) if len(pair) == 2 else 0)
        data.extend(bits.to_bytes((len(pair) * BITS + 7) // 8, "little"))
    return bytes(data)
