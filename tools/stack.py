"""Generate the KLayout overview and run HotSpot with the same floorplan."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
STACK = json.loads((ROOT / "physical/stack.json").read_text())
TIERS = STACK["tiers"]
SIDE = STACK["side_um"]


def layout(tiers=TIERS, width=SIDE, output=None):
    import klayout.db as db
    output = output or ROOT / "physical/layout"
    output.mkdir(parents=True, exist_ok=True)
    design = db.Layout()
    design.dbu = 0.001
    overview = design.create_cell("HYBRID84_TIER_OVERVIEW")
    labels = design.layer(99, 0)
    for i, tier in enumerate(tiers):
        cell = design.create_cell(tier["cell"])
        for j, block in enumerate(tier["blocks"]):
            x, y, w, h = block["rect_um"]
            layer = design.layer(10*(i+1)+j, 0)
            cell.shapes(layer).insert(db.DBox(x, y, x+w, y+h))
            label = db.DText(block["name"], x+w*0.1, y+h*0.5)
            label.size = 25
            if block["name"] != "AI_ARRAY":
                cell.shapes(labels).insert(label)
        for tile in STACK["mx_plan"]:
            if i == 0:
                x,y,w,h = tile["tile_um"]
                cell.shapes(design.layer(80,0)).insert(db.DBox(x,y,x+w,y+h))
                cell.shapes(labels).insert(db.DText(tile["tile"]+" 16x16",x+w/3,y+h/2))
            x,y,w,h = tile["link_um"]
            cell.shapes(design.layer(81,0)).insert(db.DBox(x,y,x+w,y+h))
            cell.shapes(labels).insert(db.DText("RAM_LINK_"+tile["tile"],x,y))
        cell.write(str(output / (tier["cell"] + ".gds")))
        offset = db.DVector((width+200)*i, 0)
        overview.insert(db.DCellInstArray(cell.cell_index(), db.DTrans(offset)))
        title = db.DText(tier["cell"], (width+200)*i, SIDE+35)
        title.size = 40
        overview.shapes(labels).insert(title)
    target = output / "hybrid84-stack.gds"
    design.write(str(target))
    check = db.Layout()
    check.read(str(target))
    assert check.top_cell().name == overview.name and check.cells() == len(tiers)+1
    positions = {inst.cell.name: inst.dbbox() for inst in check.top_cell().each_inst()}
    for i, tier in enumerate(tiers):
        cell = check.cell(tier["cell"])
        rect = cell.dbbox()
        assert abs(rect.width()-width) < 0.01 and abs(rect.height()-SIDE) < 0.01
        x = (width+200)*i
        assert positions[tier["cell"]] == db.DBox(x, 0, x+width, SIDE)
        zones = {str(s.dbbox()) for s in cell.shapes(check.find_layer(81,0)).each()}
        if i == 0:
            links = zones
        assert len(zones)==len(STACK["mx_plan"]) and zones==links
    print(target)


def thermal(tiers=TIERS, width=SIDE, out=None, r_convec=None, profiles=("idle","active")):
    out = out or ROOT / "build/thermal"
    out.mkdir(parents=True, exist_ok=True)
    binary = (os.getenv("HOTSPOT") or shutil.which("hotspot") or
              Path.home() / ".cache/hybrid-core4-tools/HotSpot/hotspot")
    materials = []
    blocks = []
    for tier in reversed(tiers):
        flp = tier["cell"]+".flp"
        lines = []
        for block in tier["blocks"]:
            x,y,w,h = block["rect_um"]
            lines.append(block["name"] + " " + " ".join(f"{v*1e-6:.9f}" for v in (w,h,x,y)))
            blocks.append(block)
        (out/flp).write_text("\n".join(lines)+"\n")
        materials.extend([("silicon",flp),("interface","interface.flp")])
    (out/"interface.flp").write_text(f"TIM {width*1e-6} {SIDE*1e-6} 0 0\n")
    layers = []
    for i,(material,flp) in enumerate(materials):
        props = STACK[material]
        layers.extend([str(i),"Y","Y" if material=="silicon" else "N",
                       str(props["capacity_J_m3K"]),str(props["resistivity_mK_W"]),
                       str(props["thickness_um"]*1e-6),flp,""])
    (out/"stack.lcf").write_text("\n".join(layers)+"\n")
    for i,name in enumerate(("idle","active")):
        if name not in profiles:
            continue
        trace = name + ".ptrace"
        (out/trace).write_text(" ".join(b["name"] for b in blocks)+"\n"+
                                      " ".join(str(b["watts"][i]) for b in blocks)+"\n")
        cmd = [binary,"-p",trace,"-grid_layer_file","stack.lcf","-model_type","grid",
               "-detailed_3D","on","-grid_rows","16","-grid_cols","16","-ambient","300",
               "-init_temp","300","-grid_steady_file",name+".grid","-steady_file",name+".steady"]
        if r_convec is not None:
            cmd.extend(["-r_convec", str(r_convec)])
        run = subprocess.run(cmd,cwd=out,capture_output=True,text=True)
        if run.returncode:
            raise RuntimeError(run.stderr+run.stdout)
        result = (out/(name+".steady")).read_text().splitlines()
        for block in blocks:
            matches = [line.split() for line in result if line.split() and
                       line.split()[0].split("_", 2)[-1] == block["name"]]
            if len(matches) != 1:
                raise ValueError(f"Unrecognized HotSpot block format: {result[:4]}")
            print(f"{name} {block['name']:15s} {float(matches[0][1]):.2f} K")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["layout","thermal"])
    action = parser.parse_args().action
    (layout if action == "layout" else thermal)()
