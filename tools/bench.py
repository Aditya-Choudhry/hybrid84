from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="hybrid84-bench-") as tmp:
    binary = Path(tmp) / "array_bench"
    subprocess.run(["iverilog", "-g2012", "-s", "array_bench", "-o", binary,
                    ROOT / "rtl/hybrid_array.sv", ROOT / "tests/array_bench.sv"], check=True)
    subprocess.run(["vvp", binary], check=True)
