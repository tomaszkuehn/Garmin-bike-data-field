# BikeField — Connect IQ data field (FR245)

Full-screen bike data field for Garmin Forerunner 245 / 245m. Shows HR graph,
training effect, altitude profile, and climb-efficiency (CE) tracker with
GPS-based auto-start/end. Built on Connect IQ API 3.3.0.

## Build

```powershell
# WSL (monkeyc in ~/connect-iq-sdk)
$sdk = '/home/pantomas/connect-iq-sdk/bin/monkeyc'
# Device build (fr245 + fr245m):
wsl -e bash -lc "cd /mnt/d/kody/garmin-bike-field && $sdk -f monkey.jungle -d fr245 -o bin/BikeField-fr245.iq -e -y developer_key.der -w --disable-v2-opcodes"
# Release build (stripped, all devices):
wsl -e bash -lc "cd /mnt/d/kody/garmin-bike-field && $sdk -f monkey.jungle -o bin/BikeField.iq -e -r -y developer_key.der --disable-v2-opcodes"
```

Outputs: `bin/BikeField-fr245.iq` (device), `bin/BikeField.iq` (release).

## Screen layout (full-screen, round display)

```
  [timer]        [distance]
  [state]   [HR big]   [avg speed]
            [heart]    [grad ^N%]
   [aer X.X]   [TE arcs]   [ane X.X]
        [HR bar graph + altitude line]
        [r245.3 s243.1 g0.5]      <- debug (under graph)
       [P1 123^  or  ---]
     [P1*123^  P2--  ]
```

- **Top**: timer (left), distance (right), activity state marker (red=pause, green=run).
- **Center-top**: HR (large, pink-red) with heart icon; avg speed + gradient (right).
- **TE arcs**: 6-segment aerobic (left arc) + anaerobic (right arc), green→red by intensity.
- **Graph**: HR zone-colored bars (10 min, 10s/bucket, 30s screen refresh) + altitude overlay line (orange/black double-thickness, independently scaled Y).
- **Bottom**: big readout = active slot CE (or `---` if idle); compact line = both slots with last CE values, armed slot marked `*`.
- **Debug** (yellow, under graph): `r`=raw GPS alt, `s`=smoothed alt, `g`=gradient %.

## Climb Efficiency (CE)

CE = VAM / avgHR, where VAM = total ascent / climb duration (m/min). Higher CE =
more efficient climbing. Tracked per profile (P1/P2), persisted across sessions.

### GPS altitude

FR245 has **no barometer** — `info.altitude` is GPS-derived. A moving average
(`ALT_AVG_N = 10` samples) smooths the noise (~±3m instead of ±10m). CE and the
altitude graph use the smoothed value. Works best on climbs >50m ascent where
signal exceeds GPS noise.

## Climb profile registration & measurement

### Registration (first ride — defines a new profile)

| Gesture | Action |
|---------|--------|
| **4 presses** (+ wait 2s) | Register + start **P1**: save GPS START marker, clear P1 data, begin measuring |
| **6 presses** (4 + 2 within 2s) | Register + start **P2**: save GPS START marker, clear P2 data, begin measuring |
| **2 presses** (while measuring) | End climb: compute CE, save GPS END marker, store best CE |

Registration clears the slot's data (fresh profile). The GPS START marker is
saved for auto-start on future rides. No GPS fix → 2 short warning vibrations
(measurement still starts, but no marker saved).

### Auto-start / auto-end (future rides)

| Trigger | Action |
|---------|--------|
| GPS matches saved **START** marker (<50m) | Auto-start measuring (double vibration) — gradient ignored |
| GPS matches saved **END** marker (<50m, after 30s guard) | Auto-end: compute CE, compare to stored best (triple vibration) |
| 2 presses (while measuring) | Manual end (double vibration) |

No barometric end — a profile ends **only** via GPS END marker match or manual
2-press, regardless of gradient. The 30s guard prevents instant end if START
and END markers are close together.

### Best CE (keep-if-better)

On lock, CE is stored only if it's **better** (higher = more efficient) than the
previously stored best, or if there's no stored value yet. Trend arrow (`^`/`v`)
shows improvement vs previous best.

### Persistence

All profile data saved via `Application.setProperty` — survives activity end
and watch restart:

- `ce_slot_0` / `ce_slot_1` — best CE per slot
- `climb_lat_0` / `climb_lon_0` — GPS START marker per slot
- `climb_end_lat_0` / `climb_end_lon_0` — GPS END marker per slot

Loaded in `initialize()`.

## Training Effect (TE)

Computed from HR via Bannister TRIMP model (API 3.3.0 doesn't expose
`aerobicTrainingEffect`/`anaerobicTrainingEffect`):

- **Aerobic TE**: `dt × HRfrac × 0.64 × e^(1.92×HRfrac) × AER_K`
- **Anaerobic TE**: `dt × aFrac² × ANE_K` (only HR fraction > 0.9)
- `expApprox()` — Taylor series (Math.exp unavailable in API 3.3.0).
- HRmax = 171, HRrest = 50 (hardcoded — `mMaxHr`, `HR_REST`).

## Energy optimization

- Screen refresh frozen for 30s (`SCREEN_REFRESH_MS`): HR/timer/distance/graph/CE
  snapshots updated only every 30s, but the screen is redrawn every `onUpdate`
  (FR245 MIP blanks if skipped). Data (TE, climb, HR graph) updates every tick.

## Configurable constants

| Constant | Default | Purpose |
|----------|---------|---------|
| `GRAPH_BUCKET_SEC` | 10 | HR/alt graph time resolution |
| `GRAPH_BUCKETS` | 60 | 10 min window (60×10s) |
| `SCREEN_REFRESH_MS` | 30000 | Screen content refresh interval |
| `HR_REST` | 50 | Resting HR (Karvonen / TRIMP) |
| `CLIMB_SLOTS` | 2 | Number of climb profiles (P1/P2) |
| `CLIMB_START_GRAD` | 1.5 | Gradient % (unused now — GPS-only auto-start) |
| `CLIMB_END_GRAD` | 0.5 | Gradient % (unused now — no barometric end) |
| `CLIMB_TAP_MS` | 4000 | Max gap between consecutive START/STOP presses |
| `CLIMB_SLOT_WAIT_MS` | 2000 | Wait after 4 taps for P2 switch |
| `CLIMB_END_GUARD_MS` | 30000 | Ignore GPS auto-end for this long after start |
| `ALT_AVG_N` | 10 | Moving-average window for GPS altitude |
| `AER_K` / `ANE_K` | 0.001 / 0.0015 | TE calibration factors |

## Key files

- `source/BikeDataField.mc` — all logic (HR graph, TE, CE, GPS markers, display).
- `manifest.xml` — app manifest (type: datafield, permission: Positioning).
- `monkey.jungle` — build config.
- `bin/BikeField-fr245.iq` / `bin/BikeField.iq` — build outputs (gitignored).

## Limitations

- **No barometer** on FR245 — altitude is GPS-derived, noisy. Moving average helps
  but small climbs (<3m) may be invisible. Best results on climbs >50m.
- **LAP button** remapped to switch watch face on user's setup — cannot be used;
  START/STOP pause sequence is the only input.
- `Application.getProperty/setProperty` deprecated but functional (API 3.3.0).