#!/usr/bin/env python3
# Symulacja wizualizacji obecnego layoutu BikeScreen data field (FR245, 240x240).
# Rysowanie zgodne z onUpdate() w source/BikeDataField.mc.
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle, Polygon
import numpy as np

W, H = 240, 240
fig, ax = plt.subplots(figsize=(W/100.0, H/100.0), dpi=100)
ax.set_xlim(0, W); ax.set_ylim(0, H); ax.invert_yaxis()
ax.add_patch(Rectangle((0,0), W, H, facecolor="black", edgecolor="none"))

WHITE = "#FFFFFF"
HRCOL = "#FFA0A0"   # bright near-white with slight red tint
GREEN = "#00FF00"
RED = "#FF0000"
FONT_SMALL_H = 15

def zone_color(hr, maxhr=190):
    pct = hr / maxhr
    if pct < 0.6: return "#0000FF"   # Z1 blue
    if pct < 0.7: return "#00FF00"   # Z2 green
    if pct < 0.8: return "#FFFF00"   # Z3 yellow
    if pct < 0.9: return "#FF8000"   # Z4 orange
    return "#FF0000"                 # Z5 red

def text(x, y, s, color, size, ha="left"):
    ax.text(x, y, s, color=color, fontsize=size, ha=ha, va="top",
            fontweight="bold")

# approximate font heights used for vertical placement
# FONT_SMALL ~15, FONT_LARGE ~22, FONT_XTINY ~10

# ---- Time (left) + distance (right) ----
text(6, 2+15, "00:42", WHITE, 15, "left")
text(W-6, 2+15, "12.3 km", WHITE, 15, "right")

# ---- Activity state marker under timer: green triangle (in progress) ----
# lowered by half the time-font height below the time row
box = 14; sy = 2 + FONT_SMALL_H + FONT_SMALL_H // 2
tri = Polygon([(6, sy), (6, sy+box), (6+box, sy+box/2)], closed=True)
tri.set_facecolor(GREEN); tri.set_edgecolor("none"); ax.add_patch(tri)

# ---- Current HR, top-aligned, HRCOL ----
text(W/2, 2+22, "152", HRCOL, 22, "center")
text(W/2, 30+10, "bpm", HRCOL, 10, "center")

# ---- Average speed only ----
text(W-6, 26+15, "avg 21 km/h", WHITE, 15, "right")

# ---- HR bar graph: last 10 min, 2x tall, centered, zone-colored bars ----
BUCKETS, BARW = 60, 3
gh = 120                      # 2x previous height
gw = BUCKETS * BARW          # 180
left = (W - gw) // 2         # centered horizontally
top = (H - gh) // 2          # centered vertically
ax.add_patch(Rectangle((left, top), gw, gh, facecolor="none",
             edgecolor=WHITE, linewidth=1))
# synthetic HR series (max-per-10s, 60 buckets)
rng = np.random.default_rng(7)
base = 150 + 25*np.sin(np.linspace(0, 3*np.pi, BUCKETS))
series = np.clip(base + rng.normal(0, 6, BUCKETS), 90, 195)
maxV = int(series.max()); minV = int(series.min())
if maxV == minV: minV = maxV - 1
offset = 0  # sub-step scroll offset (0..BARW), 0 at preview time
for i in range(BUCKETS):
    v = series[i]
    x = left + i*BARW - offset
    if x < left or x + BARW > left + gw:
        continue
    barH = (v-minV)/(maxV-minV)*(gh-1)
    if barH < 1: barH = 1
    ax.add_patch(Rectangle((x, top+gh-barH), BARW, barH,
                 facecolor=zone_color(v), edgecolor="none"))
# (max-HR number removed)

ax.set_xticks([]); ax.set_yticks([])
plt.subplots_adjust(left=0, right=1, top=1, bottom=0)
plt.savefig(r"D:\kody\garmin-bike-field\screen.pdf", dpi=100)
plt.savefig(r"D:\kody\garmin-bike-field\screen.png", dpi=100)
print("screen.pdf + screen.png written")
