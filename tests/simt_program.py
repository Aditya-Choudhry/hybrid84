from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"tools"))
from encoding import pack
from simt_encoding import simt, Op

words = [
    simt(Op.GID, rd=1),
    simt(Op.LI, rd=2, imm=(1<<40)+2),
    simt(Op.LD, rd=3, ra=1, write_bar=0, give_way=True),
    simt(Op.LD, rd=4, ra=1, imm=64, write_bar=1),
    simt(Op.ADD, rd=5, ra=2, rb=2, reuse=3, stall=2),
    simt(Op.ADD, rd=2, ra=2, rb=2, reuse=3, read_bar=1),
    simt(Op.ADD, rd=5, ra=2, rb=2),
    simt(Op.ADD, rd=6, ra=3, rb=4),  # hazard protection even without a wait bit
    simt(Op.ST, ra=1, rb=6, imm=128, wait=3),
    simt(Op.LI, rd=7, imm=3),
    simt(Op.SETLT, rd=0, ra=1, rb=7),
    simt(Op.ST, ra=1, rb=5, imm=256, guard=0),
    simt(Op.ST, ra=1, rb=7, imm=256, guard=0, invert=True),
    simt(Op.END),
]
Path(sys.argv[1]).write_bytes(pack(words))
