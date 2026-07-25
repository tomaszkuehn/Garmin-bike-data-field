# BikeField — Connect IQ data field (FR245)

Full-screen bike data field for Garmin Forerunner 245 / 245m. Shows HR graph,
training effect, altitude profile, and climb-efficiency (CE) tracker with
GPS-based auto-start/end. Built on Connect IQ API 3.3.0.

## Build

Primary: `./_build.sh` (WSL; SDK at `~/ciq84`, JDK at `~/jdk17`) — builds
`bin/BikeField-fr245.iq` for fr245 + fr245m. Manual equivalent:

```powershell
wsl bash /mnt/d/kody/garmin-bike-field/_build.sh
# Release build (stripped, all devices):
wsl -e bash -lc "cd /mnt/d/kody/garmin-bike-field && ~/ciq84/bin/monkeyc -f monkey.jungle -o bin/BikeField.iq -e -r -y developer_key.der --disable-v2-opcodes"
```

Outputs: `bin/BikeField-fr245.iq` (device), `bin/BikeField.iq` (release).

## Screen layout (full-screen, round display)

```
  [timer]        [distance]
  [state]   [HR big]   [avg speed]
            [heart]    [grad ^N%]
    [aer X.X]   [TE arcs]   [ane X.X]
        [HR bar graph + altitude line]
      [1: 85-]  [92~]  [2: --]
```

- **Top**: timer (left), distance (right), activity state marker (red=pause, green=run).
- **Center-top**: HR (large, pink-red) with heart icon; avg speed + gradient (right);
  GPS label (green = fix, gray = no fix).
- **TE arcs**: 6-segment aerobic (left arc) + anaerobic (right arc), green→red by intensity.
- **Graph**: HR zone-colored bars (10 min, 10s/bucket, 30s screen refresh) + altitude overlay line (orange/black double-thickness, independently scaled Y).
- **Bottom**: P1 stored best CE (left, `1:`), live CE while measuring (center, `~` suffix), P2 stored best CE (right, `2:`). Green slot color = this session beat the stored best.

## Climb Efficiency (CE)

CE = VAM / avgHR, where VAM = total ascent / climb duration (m/min). Higher CE =
more efficient climbing. Tracked per profile (P1/P2), persisted across sessions.

### Altitude (barometric)

FR245 **has a barometric altimeter** — `info.altitude` is the firmware-filtered
barometric altitude (GPS-calibrated), already quite stable (~1 m). The field
adds gentle **EMA smoothing** (`ALT_EMA_ALPHA = 0.20`): `ema = ema*0.8 + alt*0.2`.
The smoothed value (`mAltEma`) feeds the altitude graph and all climb math
(VAM/CE), so neither the graph line nor the computed profiles jump around.

## Climb profile registration & measurement

### Registration (first ride — defines a new profile)

Presses = START/STOP toggles (RUNNING<->PAUSED transitions). Presses form a
sequence with an **inter-tap gap budget**: a gap > `CLIMB_TAP_MS` (4 s) since
the *previous* press resets the count — the whole sequence does NOT need to fit
in one time window, so 6 presses at realistic ~1.2 s spacing (>6 s total) still
count. From timer-stopped, 4/6 presses both end in PAUSED state; measurement
accumulates only while the timer is ON (paused HR never pollutes the average).

| Gesture | Action |
|---------|--------|
| **4 presses**, then no press for 2 s | Register + start **P1**: save GPS START marker, clear P1 data, begin measuring. The 2 s commit deadline **slides** with every further press, so presses 5/6 can still switch to P2 |
| **6 presses** | Register + start **P2** (immediately on the 6th press, no wait) |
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

### Persistence (survives activity end + watch restart)

All profile data is stored via **`Application.Storage.setValue/getValue`**
(API 2.4+; NOT the deprecated `setProperty/getProperty`). Stored keys per slot
(0 = P1, 1 = P2):

| Key | Type stored | Content |
|-----|-------------|---------|
| `ce_slot_0/1` | Float | best CE (only overwritten when beaten) |
| `ce_stab_0/1` | Number | GPS stability (0-2) of the stored best CE |
| `climb_lat_0/1`, `climb_lon_0/1` | Float | GPS START marker |
| `climb_end_lat_0/1`, `climb_end_lon_0/1` | Float | GPS END marker |
| `alt_start_0/1`, `alt_end_0/1` | Float | averaged start/end altitude |
| `alt_n_0/1` | Number | ride count contributing to the averages |

All keys are loaded once in `initialize()` into in-memory arrays
(`mSlotStored`, `mMarkerLat/Lon`, ...). During a session only **writes** happen
(best CE beaten, marker saved at registration/end); nothing is reloaded
mid-session, so a stale read can never clobber valid in-memory data.

#### The Float/Number bug (why profiles "disappeared" after restart)

Monkey C treats `Number`, `Float` and `Long` as **three distinct,
non-interchangeable types**. CE, GPS markers and averaged altitudes are all
stored as **Floats** (e.g. `storeNum("ce_slot_0", ce)` where `ce = (vam/avgHr).toFloat()`),
but the read helper was:

```monkeyc
function readNum(key) {
    var v = Application.Storage.getValue(key);
    return (v instanceof Number) ? v : null;   // BUG: Float -> false -> null!
}
```

`v instanceof Number` is **false** for a Float, so every Float key read back as
`null`. Result: data was written correctly to flash, but after a restart
`initialize()` loaded `mSlotStored[i] = null` → the screen showed `--` and GPS
markers (auto-start/end) were gone too. Only the two keys stored as Number
(`alt_n_*`, `ce_stab_*`) survived.

**Fix:** `readNum` accepts all three numeric types
(`v instanceof Number / Float / Long`) and returns them; callers use
`.toFloat()` / `.toNumber()` which all three types provide. Data written by the
broken version is still in flash as Floats and is read correctly by the fixed
version — no re-registration needed.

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
| `CLIMB_TAP_MS` | 4000 | Max gap between CONSECUTIVE presses (sequence resets on longer gap) |
| `CLIMB_SLOT_WAIT_MS` | 2000 | Commit P1 if no press for this long after 4 taps (deadline slides per press) |
| `CLIMB_END_GUARD_MS` | 30000 | Ignore GPS auto-end for this long after start |
| `ALT_EMA_ALPHA` | 0.20 | EMA coefficient for barometric altitude smoothing |
| `AER_K` / `ANE_K` | 0.001 / 0.0015 | TE calibration factors |

## Key files

- `source/BikeDataField.mc` — all logic (HR graph, TE, CE, GPS markers, display).
- `manifest.xml` — app manifest (type: datafield, permission: Positioning).
- `monkey.jungle` — build config.
- `bin/BikeField-fr245.iq` / `bin/BikeField.iq` — build outputs (gitignored).

## Limitations

- **Barometric altitude** on FR245 is firmware-filtered; the EMA on top damps
  the remaining jitter. Very small bumps (<2-3 m) are below the noise floor.
- **LAP button** remapped to switch watch face on user's setup — cannot be used;
  START/STOP pause sequence is the only input.
- Persistent storage uses `Application.Storage` (API 2.4+); on `StorageFull`
  the write is skipped silently (try/catch) and data lives in memory for the
  rest of the session.