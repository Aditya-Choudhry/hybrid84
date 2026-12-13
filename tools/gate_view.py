"""Draw four levels of the synthesized logic driving PE(0,0)'s result bit zero."""
from pathlib import Path
import json
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "build/hybrid84-gates.v").read_text()
module = next(part.split("endmodule", 1)[0] for part in source.split("\nmodule ")
              if "hybrid_pe" in part.split(" (", 1)[0] and "SCALAR=1'1" in part.split(" (", 1)[0])
drivers = {}
for kind, cell, body in re.findall(r"\\\$_(\w+)_\s+(\w+)\s+\((.*?)\);", module, re.S):
    ports = dict(re.findall(r"\.(\w+)\(([^()]*)\)", body))
    if "Y" in ports:
        drivers[ports.pop("Y")] = (kind,cell,ports)

lines = ['digraph G {', 'rankdir=LR;', 'bgcolor="white";',
         'node [fontname="Helvetica" shape=box style="rounded,filled" fillcolor="#d9eef0"];',
         'edge [fontname="Helvetica" fontsize=9 color="#526877"];']
seen = set()


def visit(net, depth):
    node = json.dumps(f"{depth}_{net}")
    if node in seen:
        return node
    seen.add(node)
    if depth == 0 or net not in drivers:
        lines.append(f'{node} [label={json.dumps(net)} shape=ellipse fillcolor="#edf0f2"];')
        return node
    kind, cell, inputs = drivers[net]
    lines.append(f'{node} [label={json.dumps(kind + "  " + cell)}];')
    for port, sig in inputs.items():
        lines.append(f'{visit(sig,depth-1)} -> {node} [label={json.dumps(port)}];')
    return node


if "value[0]" not in drivers:
    raise RuntimeError("Output driver missing from synthesized module")
result = visit("value[0]",4)
lines.extend(['output_bit [label="PE(0,0) result bit 0" fillcolor="#efd8aa"];',
              result+' -> output_bit;', '}'])
target = ROOT / "physical/layout/hybrid84-gates.svg"
subprocess.run(["dot","-Tsvg","-o",str(target)],input="\n".join(lines),text=True,check=True)
print(target)
