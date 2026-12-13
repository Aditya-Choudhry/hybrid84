"""Draw the saved GDS regions at the same scale for all tiers."""
import sys
from pathlib import Path

local_dependencies = Path(__file__).resolve().parents[1] / "build/preview-deps"
if local_dependencies.is_dir():
    sys.path.append(str(local_dependencies))
from PIL import Image, ImageDraw, ImageFont
import klayout.db as db
from stack import ROOT, TIERS, SIDE, STACK

layout = db.Layout()
out = ROOT / "physical/layout"
layout.read(str(out / "hybrid84-stack.gds"))
img = Image.new("RGB", (1470, 690), "#f6f7f8")
draw = ImageDraw.Draw(img)


def font(size):
    for name in ("DejaVuSans.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default(size=size)


def line(x, y, message, size, color="#1d3040"):
    draw.text((x,y),message,font=font(size),fill=color)


line(40,26,"Hybrid84   /   Three-tier floorplan",37)
line(42,86,"Each square shows the same 1 mm × 1 mm footprint. The tiers align vertically in the stack model.",21)
colors = [["#a9d7cf","#c2dfc2","#eee2ab"], ["#b4cdeb","#b9dce7","#c3c4e2"], ["#c0d8b6","#e6c5cd","#ebcaa6"]]
for i,tier in enumerate(TIERS):
    cell = layout.cell(tier["cell"])
    x0,top,scale = 42+i*482,204,0.423
    line(x0,150,["Tier 1   Compute","Tier 2   Control","Tier 3   Memory and I/O"][i],25)
    for j,block in enumerate(tier["blocks"]):
        li = layout.find_layer(10*(i+1)+j,0)
        shape = next(cell.shapes(li).each())
        box = shape.dbbox()
        x1,y1 = x0+box.left*scale,top+(SIDE-box.top)*scale
        x2,y2 = x0+box.right*scale,top+(SIDE-box.bottom)*scale
        draw.rectangle((x1,y1,x2,y2), fill=colors[i][j],outline="#263a44",width=2)
        name = block["name"].replace("_"," ")
        size = 19
        while draw.textlength(name,font=font(size))>x2-x1-10 and size>10:
            size-=1
        if block["name"] != "AI_ARRAY":
            draw.text(((x1+x2)/2,(y1+y2)/2),name,font=font(size),fill="#172e36",anchor="mm")
    if i==0:
        for tile in STACK["mx_plan"]:
            x,y,w,h=tile["tile_um"]
            bounds=(x0+x*scale,top+(SIDE-y-h)*scale,x0+(x+w)*scale,top+(SIDE-y)*scale)
            draw.rectangle(bounds,outline="#2e6461",width=2)
            draw.text(((bounds[0]+bounds[2])/2,(bounds[1]+bounds[3])/2),
                      tile["tile"]+"   16×16",font=font(16),fill="#132e36",anchor="mm")
        line(x0+5,top+(SIDE-60)*scale,"Shared scalar / matrix array",14)
    for zone in cell.shapes(layout.find_layer(81,0)).each():
        box=zone.dbbox()
        draw.rectangle((x0+box.left*scale,top+(SIDE-box.top)*scale,
                        x0+box.right*scale,top+(SIDE-box.bottom)*scale),
                       fill="#d99d22",outline="#66501f",width=1)
line(42,651,"Gold rectangles mark proposed vertical RAM link regions. Pad geometry, metallurgy and routing require a packaging process.",17)
img.save(out / "hybrid84-floorplan.png")
