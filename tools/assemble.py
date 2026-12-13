"""Emit packed pairs of native 84-bit scalar or SIMT instructions from a JSON array."""
import argparse
import json
from pathlib import Path
from encoding import pack, encode
from simt_encoding import Op, simt

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("isa",choices=["scalar","simt"])
parser.add_argument("source",type=Path)
parser.add_argument("binary",type=Path)
args = parser.parse_args()
words = []
for line, fields in enumerate(json.loads(args.source.read_text()), start=1):
    try:
        if args.isa == "simt":
            words.append(simt(Op[fields.pop("op")], **fields))
        else:
            words.append(encode(**fields))
    except (KeyError,TypeError,ValueError) as exc:
        parser.error(f"instruction {line}: {exc}")
args.binary.write_bytes(pack(words))
