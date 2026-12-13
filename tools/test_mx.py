"""Run independent numeric checks and matched bank-to-bank RTL benchmarks."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT / "tests"))
from mx_reference import generate


def simulate(work, top, params, args):
    exe = work / top
    command = ["iverilog", "-g2012", "-s", top, "-o", exe,
               *(f"-P{top}.{k}={v}" for k,v in params.items()),
               ROOT/"rtl/mx_dot.sv", ROOT/"rtl/mx_cluster.sv", ROOT/f"tests/{top}.sv"]
    subprocess.run(command,check=True)
    subprocess.run(["vvp",exe,*args],check=True)
    if top=="mx_mesh_tb":
        subprocess.run(["vvp",exe,"+link_bytes=16"],check=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="hybrid84-mx-") as tmp:
        work = Path(tmp)
        vectors = work / "vectors.txt"
        generate(vectors)
        simulate(work,"mx_dot_tb",{},[f"+file={vectors}"])
        baseline = work/"stream"
        subprocess.run(["iverilog","-g2012","-s","array_bench","-Parray_bench.MATCHED=1",
                        "-o",baseline,ROOT/"rtl/hybrid_array.sv",ROOT/"tests/array_bench.sv"],check=True)
        subprocess.run(["vvp",baseline],check=True)
        for side,x,y in ((4,1,1),(16,1,1),(16,2,2),(32,1,1)):
            simulate(work,"mx_mesh_tb",{"N":side,"X":x,"Y":y},[])
