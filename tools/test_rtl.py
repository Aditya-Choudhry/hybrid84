"""Compile in a space-free directory; run packed binary images at two sizes."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RTL = [ROOT / "rtl" / name for name in
       ("hybrid_array.sv", "simt84.sv", "mx_dot.sv", "mx_cluster.sv", "hybrid_core.sv")]


def main():
    with tempfile.TemporaryDirectory(prefix="hybrid84-") as tmp:
        work = Path(tmp)
        # Relative source paths also support workspaces with spaces.
        import shutil
        for f in [*RTL, ROOT / "tests/core_tb.sv"]:
            shutil.copy2(f, work / f.name)
        for n in (2, 4):
            image = work / f"program{n}.bin"
            subprocess.run([sys.executable, ROOT / "tests/program.py", str(n), image], check=True)
            obj = work / f"obj{n}"
            subprocess.run(["verilator", "--binary", "--timing", "--assert", "-j", "3",
                            "--top-module", "core_tb", f"-GN={n}", "--Mdir", obj,
                            *(f.name for f in RTL), "core_tb.sv"],
                           cwd=work, check=True, stdout=subprocess.DEVNULL)
            for fault in range(7):
                subprocess.run([obj / "Vcore_tb", f"+image={image}", f"+fault={fault}"], check=True)


if __name__ == "__main__":
    main()
