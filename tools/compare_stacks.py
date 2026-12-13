"""Compare equal block areas and powers with the compute tier nearest the lid."""
import argparse
import csv
import sys
from concurrent.futures import ThreadPoolExecutor
from stack import ROOT, SIDE, TIERS, layout, thermal


def moved(block, x):
    _, y, w, h = block["rect_um"]
    return dict(block, rect_um=[x, y, w, h])


def double_deck():
    compute, control, memory = [tier["blocks"] for tier in TIERS]
    by_name = {b["name"]: b for b in control}
    return [
        dict(cell="T1_COMPUTE_CONTROL", blocks=compute + [
            moved(by_name["CPU_CONTROL"],1000), moved(by_name["WARP_SCHED"],1000)]),
        dict(cell="T2_MEMORY_REGISTERS", blocks=memory + [
            moved(by_name["REGISTER_FILE"],1000),
            dict(name="SPARE",rect_um=[1400,0,200,1000],watts=[0,0])]),
    ]


def validate(tiers, width):
    original = {b["name"]: b for t in TIERS for b in t["blocks"]}
    seen = set()
    for tier in tiers:
        areas = []
        for b in tier["blocks"]:
            x,y,w,h = b["rect_um"]
            assert 0<=x<x+w<=width and 0<=y<y+h<=SIDE
            for a,c,u,v in areas:
                assert x+w<=a or a+u<=x or y+h<=c or c+v<=y
            areas.append((x,y,w,h))
            if b["name"]!="SPARE":
                ref=original[b["name"]]
                assert b["name"] not in seen and [w,h]==ref["rect_um"][2:] and b["watts"]==ref["watts"]
                seen.add(b["name"])
        assert sum(w*h for _,_,w,h in areas)==width*SIDE
    assert seen==set(original)


def silicon_peak(path, ntier):
    maxima = {}
    for line in path.read_text().splitlines():
        if line.startswith("Layer "):
            layer = int(line.removeprefix("Layer ").rstrip(":"))
        elif line.strip():
            _, temp = line.split()
            maxima[layer]=max(maxima.get(layer,0),float(temp))
    return max(maxima[layer] for layer in range(0,2*ntier,2))


def draw_comparison(cases):
    sys.path.append(str(ROOT/"build/preview-deps"))
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("RGB",(1280,520),"#f6f8f7")
    draw = ImageDraw.Draw(image)
    def label(pos, value, size, fill="#173738"):
        try:
            font=ImageFont.truetype("arial.ttf",size)
        except OSError:
            font=ImageFont.truetype("DejaVuSans.ttf",size)
        draw.text(pos,value,font=font,fill=fill)
    label((36,22),"Hybrid84   /   Stack cross-sections",38)
    label((36,82),"Widths use the same scale. Layer thicknesses are enlarged for readability.",22)
    for (name,tiers,width),left in zip(cases,(36,742)):
        span=round(width*0.38)
        label((left,145),f"{len(tiers)} tiers   ·   {width/1000:.2f} mm × 1.00 mm",25)
        draw.rectangle((left,207,left+span,241),fill="#384f57")
        label((left+12,211),"External heat spreader",17,"white")
        for i,tier in enumerate(tiers):
            top=251+52*i
            draw.rectangle((left,top,left+span,top+45),fill=("#a3d6cb","#c3cfeb","#d4dfbe")[i])
            block_label=tier["cell"].split("_",1)[1].replace("_"," + ").title().replace("Io","I/O")
            label((left+12,top+8),block_label,20)
    label((36,441),"Compute faces the spreader. The proposed heat path uses conduction to an external heatsink.",21)
    label((36,480),"Block reservations only. Package dimensions, bond tolerances and cooling capacity require validation.",17)
    image.save(ROOT/"physical/layout/stack-comparison.png")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action",choices=["layout","thermal"])
    args=parser.parse_args()
    cases=[("double", double_deck(),1600), ("triple",TIERS,SIDE)]
    for _,tiers,width in cases:
        validate(tiers,width)
    if args.action=="layout":
        layout(cases[0][1],1600,ROOT/"physical/layout/double-deck")
        draw_comparison(cases)
    else:
        base=ROOT/"build/stack-comparison"
        rows=[]
        jobs=[]
        with ThreadPoolExecutor(max_workers=4) as pool:
            for name,tiers,width in cases:
                for resistance in (10,30):
                    dest=base/f"{name}-{resistance}"
                    job=pool.submit(thermal,tiers,width,dest,resistance,("active",))
                    jobs.append((name,tiers,width,resistance,dest,job))
            for name,tiers,width,resistance,dest,job in jobs:
                job.result()
                power=sum(b["watts"][1] for t in tiers for b in t["blocks"])
                peak=silicon_peak(dest/"active.grid",len(tiers))
                rows.append([name,width*SIDE/1e6,round(power,6),resistance,peak,round(peak-273.15,2)])
        with (base/"comparison.csv").open("w",newline="") as f:
            writer=csv.writer(f)
            writer.writerow(["stack","footprint_mm2","assumed_active_W","sink_to_ambient_K_per_W","silicon_peak_K","silicon_peak_C"])
            writer.writerows(rows)
        for row in rows:
            print(*row)
