"""Check ngspice ensemble probabilities and seeded two-state samples."""
import math
import os
from pathlib import Path
import random
import re
import shutil
import subprocess
import tempfile

MODEL = Path(__file__).resolve().parents[1] / "models/pbit.lib"
KB = 1.380649e-23


def main():
    binary = (os.getenv("NGSPICE") or shutil.which("ngspice") or
              Path.home() / ".cache/hybrid-ngspice/pkg/usr/bin/ngspice")
    rng = random.Random(84)
    with tempfile.TemporaryDirectory() as tmp:
        cwd = Path(tmp)
        shutil.copy(MODEL, cwd)
        for temp, field in ((300, -0.001), (300, 0), (300, 0.001), (330, 0)):
            delta = 2e-18 * field
            up, down = [1e9 * math.exp(-(8 * KB * 300 + sign * delta) / (KB * temp))
                        for sign in (-1, 1)]
            eq = up / (up + down)
            tau = 1 / (up + down)
            net = (f"Two state p-bit\n.include pbit.lib\nXp p pbit tk={temp} field={field}\n"
                   ".tran 10n 30u uic\n.measure tran final find v(p) at=29u\n.end\n")
            (cwd / "test.cir").write_text(net)
            result = subprocess.run([binary, "-b", "test.cir"], cwd=cwd,
                                    check=True, capture_output=True, text=True)
            sim = float(re.search(r"(?im)^final\s*=\s*([\d.eE+-]+)", result.stdout)[1])
            assert abs(sim - eq * (1 - math.exp(-29e-6/tau))) < 1e-4
            state = 0
            ones = 0
            for _ in range(50000):
                state = int(rng.random() < eq + (state-eq)*math.exp(-1e-6/tau))
                ones += state
            assert abs(ones/50000-eq) < 0.015
            print(f"PASS {temp} K {field*1e3:+.1f} mT  ngspice P(1)={sim:.4f}  "
                  f"sample={ones/50000:.4f}  relaxation={tau*1e6:.3f} us")
    # An AND estimates a product only for independent unipolar bitstreams.
    count, shared = 0, 0
    for _ in range(100000):
        a, b = rng.random(), rng.random()
        count += (a < 0.4) and (b < 0.7)
        shared += (a < 0.4) and (a < 0.7)
    assert abs(count/100000-0.28)<0.01 and abs(shared/100000-0.4)<0.01
    print(f"PASS stochastic AND independent={count/100000:.4f} shared={shared/100000:.4f}")


if __name__ == "__main__":
    main()
