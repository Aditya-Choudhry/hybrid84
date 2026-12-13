"""Independent exact-rational dot and FP32 nearest-even oracle."""
from fractions import Fraction
import random


def value(bits, mode):
    if mode < 2:
        width = (8,4)[mode]
        return Fraction(((bits+(1<<(width-1))) % (1<<width)) - (1<<(width-1)))
    e,m = {2:(2,1),3:(4,3),4:(5,2),5:(2,3),6:(3,2),7:(5,10)}[mode]
    s = -1 if bits & (1<<(e+m)) else 1
    exp = (bits>>m) % (1<<e)
    frac = bits % (1<<m)
    if mode==3 and (exp,frac)==(15,7):
        return float("nan")
    if mode in (4,7) and exp==31:
        return float("nan") if frac else s*float("inf")
    bias = (1<<(e-1))-1
    return s * Fraction(frac + ((1<<m) if exp else 0)) * Fraction(2)**(max(exp,1)-bias-m)


def unpack(data,mode):
    width = 4 if mode in (1,2) else 16 if mode==7 else 8
    bits = int.from_bytes(data,"little")
    return [value((bits>>i) % (1<<width),mode) for i in range(0,len(data)*8,width)]


def round32(x):
    if isinstance(x,float):
        if x!=x: return 0x7fc00000
        return 0xff800000 if x<0 else 0x7f800000
    sign = int(x<0)<<31
    mag = abs(x)
    if not mag: return 0
    e = mag.numerator.bit_length()-mag.denominator.bit_length()
    if mag<Fraction(2)**e: e-=1
    p = max(e,-126)
    mant = round(mag*Fraction(2)**(23-p))
    if mant==(1<<24):
        mant>>=1
        p+=1
    if p>127: return sign | 0x7f800000
    if mant<(1<<23): return sign | mant
    return sign | ((p+127)<<23) | (mant-(1<<23))


def expected(a,b,mode,sa,sb):
    pairs = zip(unpack(a,mode),unpack(b,mode))
    # Keep finite products exact even when an earlier product was infinite.
    total = sum((x*y for x,y in pairs),Fraction(0))
    if mode<2: return int(total) & 0xffffffff
    if 255 in (sa,sb): return 0x7fc00000
    return round32(total * Fraction(2)**(sa+sb-254))


def generate(path):
    rng=random.Random(4184)
    with path.open("w") as f:
        def emit(mode,a,b,sa=127,sb=127):
            result=expected(a,b,mode,sa,sb)
            print(f"{mode:x} {a[::-1].hex()} {b[::-1].hex()} {sa:02x} {sb:02x} {result:08x}",file=f)
        for mode in range(8):
            for _ in range(200):
                a,b=rng.randbytes(16),rng.randbytes(16)
                sa,sb=rng.choice([(127,127),(rng.randrange(256),rng.randrange(256)),(255,127)])
                emit(mode,a,b,sa,sb)
        # Exhaust each byte code against a nonzero finite operand, and include
        # FP8 infinities times zero, opposite infinities, and signed cancellation.
        for m,one in ((2,0x22),(3,0x38),(4,0x3c),(5,0x08),(6,0x0c)):
            for x in range(256):
                emit(m,bytes([x])+bytes(15),bytes([one])+bytes(15))
        emit(4,bytes([0x7c])+bytes(15),bytes(16))
        emit(4,bytes([0x7c,0xfc])+bytes(14),bytes([0x3c,0x3c])+bytes(14))
        # Binary16 products exercise nearest-even at 1.0, a half-ulp above
        # an odd significand, and the bottom subnormal boundary.
        def halves(*vals):
            return b"".join(x.to_bytes(2,"little") for x in vals).ljust(16,b"\0")
        for a,b in [(halves(0x3c00,1),halves(0x3c00,0x3c00)),
                    (halves(0x3c00,3),halves(0x3c00,0x3c00))]:
            emit(7,a,b)
        for tiny in [1,2,3,4]:
            emit(7,halves(tiny),halves(1),76,76)
        emit(7,halves(0x7bff,0xfbff),halves(0x7bff,0x7bff))
