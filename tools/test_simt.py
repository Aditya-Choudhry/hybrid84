from pathlib import Path
import sys
import tempfile
import subprocess
import shutil

ROOT = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="hybrid84-simt-") as tmp:
    work = Path(tmp)
    image = work / "kernel.bin"
    subprocess.run([sys.executable, ROOT/"tests/simt_program.py", image],check=True)
    for source in (ROOT/"rtl/simt84.sv", ROOT/"tests/simt_tb.sv"):
        shutil.copy2(source, work/source.name)
    subprocess.run(["verilator","--binary","--timing","--assert","-j","3",
                    "--top-module","simt_tb","simt84.sv","simt_tb.sv"],
                   cwd=work, check=True, stdout=subprocess.DEVNULL)
    for seed in (0, 1, 7, 19, 53):
        subprocess.run([work/"obj_dir/Vsimt_tb",f"+image={image}",f"+seed={seed}"],check=True)
