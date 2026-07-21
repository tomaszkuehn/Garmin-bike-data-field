import Toybox.Activity;
import Toybox.Application;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Position;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class BikeDataField extends WatchUi.DataField {

    // ---- Configurable constants -------------------------------------------
    const GRAPH_BUCKET_SEC   = 10;     // 10s resolution
    const GRAPH_BUCKETS      = 60;     // (10*60)/10  -> 10 minutes
    const SCREEN_REFRESH_MS  = 30000;  // shift graph / heavy refresh every 30s
    const GRAPH_SHIFT_PX     = 3;      // graph scrolls left 3px every 30s (1 new reading)
    const HR_REST            = 50;     // resting HR (API 3.3 exposes no UserProfile); adjust to yours
    const TE_MAX             = 5.0;    // training-effect scale ceiling for bar length
    const AER_K              = 0.001;  // aerobic TE calibration factor (raw TRIMP -> TE)
    const ANE_K              = 0.0015; // anaerobic TE calibration factor
    const TE_SEGS            = 6;      // number of segments in the TE bar indicators
    const TE_BAR_H_MIN       = 4;      // height of the shortest (1st) segment (px)
    const TE_BAR_H_MAX       = 12;     // height of the tallest (6th) segment = 3x
    const TE_OFF             = 0x66555555; // dim color for inactive segments
    const SIM_MODE            = false; // simulation mode: TE/HR ramp to max in 5 min
    const SIM_DURATION_MS     = 300000; // 5 minutes to reach maximum values
    const SIM_AER_MAX         = 10.0;  // simulated aerobic TE ceiling (no Garmin limit)
    const SIM_ANE_MAX         = 6.0;   // simulated anaerobic TE ceiling min

    // ---- State ------------------------------------------------------------
    var mHrBuckets as Array<BikeDataField or Number or Null>;  // max HR per 10s bucket
    var mBucketStartMs as Number;
    var mLastBucketFlushMs as Number;
    var mMaxHr as Number;              // max HR for zone coloring
    var mAerobicTe as Float;           // accumulated aerobic training effect (computed)
    var mAnaerobicTe as Float;         // accumulated anaerobic training effect (computed)
    var mSimStartMs as Number;         // simulation start time (0 = not started)
    var mLastTeMs as Number;           // last time we added to the TE accumulators
    var mLastScreenMs as Number;       // last time the SCREEN (graph + HR number) refreshed
    var mShownHr as Number or Null;    // HR value shown on screen (frozen for 30s)
    var mShownBuckets as Array<BikeDataField or Number or Null>;  // graph snapshot shown for 30s
    var mShownTimer as Number or Null;  // timer snapshot (frozen for 30s, saves redraws)
    var mShownDist as Number or Null;   // distance snapshot (frozen for 30s)
    var mFontSmallH as Number;         // cached FONT_SMALL height
    var mFontLargeH as Number;         // cached FONT_LARGE height

    // ---- Climb Efficiency per climb slot (MTB, no power meter) ----------
    const CLIMB_SLOTS       = 2;       // 2 user climbs compared across sessions
    const CLIMB_START_GRAD  = 1.5;    // gradient (%) to start accumulating a climb
    const CLIMB_END_GRAD    = 0.5;    // gradient (%) held low to end a climb
    const CLIMB_END_HOLD_MS = 8000;   // must stay below END this long to finish
    const LAP_SEQ_MS        = 800;    // window to group LAP presses into a sequence
    const CLIMB_TAP_MS       = 4000;   // max gap (ms) allowed between consecutive START/STOP taps
    var mSlotArmed as Number;          // currently-measured / last-locked slot
    var mPrevTimerState as Number or Null; // previous timerState (detect PAUSE)
    var mPauseT as Array<Number>;      // recent START/STOP timestamps (max 6)
    var mPauseN as Number;             // count in mPauseT
    var mPausePending as Boolean;      // awaiting pause-sequence settle
    var mEndArmed as Boolean;          // a 2/3-pause define is active; next lone pause = end climb
    var mMarkerLat as Array<Float or Null>;  // persisted climb-start lat per slot
    var mMarkerLon as Array<Float or Null>;  // persisted climb-start lon per slot
    var mSlotAscent as Array<Float>;   // accumulated ascent (m) per slot
    var mSlotHrSum as Array<Float>;    // HR sum per slot
    var mSlotHrN as Array<Number>;    // HR sample count per slot
    var mSlotCe as Array<Float or Null>;   // locked CE this session per slot
    var mSlotStored as Array<Float or Null>; // CE persisted from previous session
    var mSlotPrev as Array<Float or Null>;   // previous-session value (for trend)
    var mLastAlt as Float or Null;     // last altitude reading
    var mGradPct as Float;             // smoothed gradient %
    var mClimbActive as Boolean;       // currently accumulating into armed slot
    var mClimbStartMs as Number;       // climb start time
    var mClimbEndSince as Number;      // when gradient dropped below END (0 = none)
    var mLastClimbMs as Number;        // last altitude sample time
    var mPrevLap as Number or Null;    // previous lapNumber (detect LAP press)
    var mPressT as Array<Number>;      // recent LAP press timestamps (max 3)
    var mPressN as Number;             // count in mPressT
    var mPressPending as Boolean;      // awaiting sequence settle
    var mPrevTimer as Number;          // previous timerTime (detect new session)

    function initialize() {
        DataField.initialize();
        mHrBuckets = new [GRAPH_BUCKETS];
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            mHrBuckets[i] = 0;
        }
        mBucketStartMs = 0;
        mLastBucketFlushMs = 0;
        mMaxHr = 171;   // API 3.3 does not expose UserProfile max HR; adjust to yours
        mAerobicTe = 0.0f;
        mAnaerobicTe = 0.0f;
        mLastTeMs = 0;
        mSimStartMs = 0;
        mLastScreenMs = 0;
        mShownHr = null;
        mShownBuckets = new [GRAPH_BUCKETS];
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            mShownBuckets[i] = 0;
        }
        mShownTimer = null;
        mShownDist = null;
        mFontSmallH = Graphics.getFontHeight(Graphics.FONT_SMALL);
        mFontLargeH = Graphics.getFontHeight(Graphics.FONT_LARGE);

        mSlotArmed = 0;
        mPrevTimerState = null;
        mPauseT = [0, 0, 0, 0, 0, 0];
        mPauseN = 0;
        mPausePending = false;
        mEndArmed = false;
        mSlotAscent = [0.0f, 0.0f];
        mSlotHrSum = [0.0f, 0.0f];
        mSlotHrN = [0, 0];
        mSlotCe = new [CLIMB_SLOTS];
        mSlotStored = new [CLIMB_SLOTS];
        mSlotPrev = new [CLIMB_SLOTS];
        for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
            mSlotAscent[i] = 0.0f;
            mSlotHrSum[i] = 0.0f;
            mSlotHrN[i] = 0;
            mSlotCe[i] = null;
            var sv = Application.getApp().getProperty("ce_slot_" + i.format("%d"));
            mSlotStored[i] = (sv instanceof Number) ? (sv as Number).toFloat() : null;
                mSlotPrev[i] = mSlotStored[i];
        }
        mMarkerLat = [null, null];
        mMarkerLon = [null, null];
        for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
            var la = Application.getApp().getProperty("climb_lat_" + i.format("%d"));
            var lo = Application.getApp().getProperty("climb_lon_" + i.format("%d"));
            mMarkerLat[i] = (la instanceof Number) ? (la as Number).toFloat() : null;
            mMarkerLon[i] = (lo instanceof Number) ? (lo as Number).toFloat() : null;
        }
        mLastAlt = null;
        mGradPct = 0.0;
        mClimbActive = false;
        mClimbStartMs = 0;
        mClimbEndSince = 0;
        mLastClimbMs = 0;
        mPrevLap = null;
        mPressT = [0, 0, 0];
        mPressN = 0;
        mPressPending = false;
        mPrevTimer = 0;
    }

    // HR zone (1..5) from a given heart rate.
    function zoneForHr(hr as Number) as Number {
        var pct = hr.toFloat() / mMaxHr.toFloat();
        if (pct < 0.6) { return 1; }
        if (pct < 0.7) { return 2; }
        if (pct < 0.8) { return 3; }
        if (pct < 0.9) { return 4; }
        return 5;
    }

    // Bar color reflecting the HR zone (Z1 blue -> Z5 red).
    function zoneColor(zone as Number) as Number {
        if (zone == 1) { return Graphics.COLOR_BLUE; }
        if (zone == 2) { return Graphics.COLOR_GREEN; }
        if (zone == 3) { return Graphics.COLOR_YELLOW; }
        if (zone == 4) { return Graphics.COLOR_ORANGE; }
        return Graphics.COLOR_RED;
    }

    // Color for a training-effect value: green (low) -> red (above 4.5).
    function teColor(v as Float) as Number {
        if (v < 2.0) { return Graphics.COLOR_GREEN; }
        if (v < 3.0) { return Graphics.COLOR_GREEN; }   // green up to 3.0
        if (v < 4.0) { return Graphics.COLOR_YELLOW; }
        if (v < 4.5) { return Graphics.COLOR_ORANGE; }
        return Graphics.COLOR_RED;                       // red above 4.5
    }

    // Draw two 6-segment TE indicators along the top arc of the round screen,
    // meeting at the center top with a gap. Aerobic spans the left arc
    // (180deg -> 90deg), anaerobic the right arc (90deg -> 0deg). Segments ride
    // the arc; their width tapers slightly toward the rim but stays visible.
    // Segment height ramps from TE_BAR_H_MIN (1st) to TE_BAR_H_MAX (6th = 3x).
    function drawTePair(dc as Dc, w as Number, h as Number, left as Number, gw as Number, teY as Number, aerLit as Number, aneLit as Number) as Void {
    var cx = (w / 2).toNumber();
    var topMargin = 6;
    var maxSegH = TE_BAR_H_MAX.toNumber();
    // Keep the arc within the field width so endpoints stay on-screen.
    var R = (w / 2).toNumber();
    if (R < 8) { R = 8; }
    var cy = (R + topMargin + maxSegH).toNumber();
    var segW = (gw / (TE_SEGS * 2)).toNumber();
    if (segW < 2) { segW = 2; }
    var rightEnd = left + gw;

    // Aerobic: left arc from 124deg (just above the value text) to 94deg
    // (small gap before the top center).
    for (var i = 0; i < TE_SEGS; i += 1) {
        var ang = 124.0 - (30.0 * i.toFloat() / (TE_SEGS - 1).toFloat());
        var rad = (ang * 3.14159265 / 180.0);

        var px = (cx + R * Math.cos(rad)).toNumber();
        var py = (cy - R * Math.sin(rad)).toNumber();

        var frac = (TE_SEGS > 1) ? (i.toFloat() / (TE_SEGS - 1).toFloat()) : 0.0;
        var segH = (TE_BAR_H_MIN + frac * (TE_BAR_H_MAX - TE_BAR_H_MIN)).toNumber();

        var visW = (segW * (0.7 + 0.3 * Math.sin(rad))).toNumber();
        if (visW < 2) { visW = 2; }

        // First segment starts at the midpoint of the second segment; later
        // segments ride the arc up toward the top.
        var rx = (px - visW / 2).toNumber();
        var ry = (py - segH).toNumber();
        if (i == 0) {
            rx = left + (segW * 2.25).toNumber();
            ry = teY - segH - 2;
        }

        if (rx < 2) { rx = 2; }
        if (ry < 0) { ry = 0; }
        if (rx + visW > w - 2) { visW = w - 2 - rx; }
        if (ry + segH > h) { segH = h - ry; }

        if (visW > 0 && segH > 0) {
            dc.setColor(i < aerLit ? teColor((aerLit.toFloat() / TE_SEGS.toFloat()) * TE_MAX) : TE_OFF,
                        Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(rx, ry, visW, segH);
        }
    }

    // Anaerobic: mirror of aerobic across the vertical axis. Aerobic uses
    // 124deg -> 94deg (left, small segment near text -> tall at top); the mirror
    // is 56deg -> 86deg (right, small near text -> tall at top).
    for (var j = 0; j < TE_SEGS; j += 1) {
        var ang2 = 56.0 + (30.0 * j.toFloat() / (TE_SEGS - 1).toFloat());
        var rad2 = (ang2 * 3.14159265 / 180.0);

        var px2 = (cx + R * Math.cos(rad2)).toNumber();
        var py2 = (cy - R * Math.sin(rad2)).toNumber();

        var frac2 = (TE_SEGS > 1) ? (j.toFloat() / (TE_SEGS - 1).toFloat()) : 0.0;
        var segH2 = (TE_BAR_H_MIN + frac2 * (TE_BAR_H_MAX - TE_BAR_H_MIN)).toNumber();

        var visW2 = (segW * (0.7 + 0.3 * Math.sin(rad2))).toNumber();
        if (visW2 < 2) { visW2 = 2; }

        var rx2 = (px2 - visW2 / 2).toNumber();
        var ry2 = (py2 - segH2).toNumber();
        if (j == 0) {
            rx2 = rightEnd - visW2 - (segW * 2.25).toNumber();
            ry2 = teY - segH2 - 2;
        }

        if (rx2 < 2) { rx2 = 2; }
        if (ry2 < 0) { ry2 = 0; }
        if (rx2 + visW2 > w - 2) { visW2 = w - 2 - rx2; }
        if (ry2 + segH2 > h) { segH2 = h - ry2; }

        if (visW2 > 0 && segH2 > 0) {
            dc.setColor(j < aneLit ? teColor((aneLit.toFloat() / TE_SEGS.toFloat()) * TE_MAX) : TE_OFF,
                        Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(rx2, ry2, visW2, segH2);
        }
    }
}

    // ---- Data maintenance -------------------------------------------------
    function updateHrGraph(nowMs as Number, hr as Number or Null) as Void {
        if (mBucketStartMs == 0) {
            mBucketStartMs = nowMs;
            mLastBucketFlushMs = nowMs;
        }
        var curIdx = GRAPH_BUCKETS - 1;
        if (hr != null && hr > 0) {
            if (mHrBuckets[curIdx] == null || hr > mHrBuckets[curIdx]) {
                mHrBuckets[curIdx] = hr;
            }
        }
        var elapsed = nowMs - mLastBucketFlushMs;
        var advance = (elapsed / (GRAPH_BUCKET_SEC * 1000)).toNumber();
        if (advance >= 1) {
            for (var i = 0; i < GRAPH_BUCKETS - 1; i = i + 1) {
                mHrBuckets[i] = mHrBuckets[i + 1];
            }
            mHrBuckets[GRAPH_BUCKETS - 1] = 0;
            mLastBucketFlushMs = mLastBucketFlushMs + (advance * GRAPH_BUCKET_SEC * 1000);
        }
    }

    // Accumulate training effect from HR using a Bannister-style TRIMP model.
    // API 3.3.0 does not expose aerobic/anaerobicTrainingEffect, so we derive
    // them. Aerobic TE uses the standard exponential TRIMP; anaerobic TE weights
    // only high-intensity time (HR fraction > 0.9) more heavily.
    function accumulateTe(nowMs as Number, hr as Number or Null) as Void {
        if (hr == null || hr <= 0) {
            mLastTeMs = nowMs;
            return;
        }
        if (mLastTeMs == 0) {
            mLastTeMs = nowMs;
            return;
        }
        var dt = (nowMs - mLastTeMs) / 1000.0;   // seconds since last sample
        mLastTeMs = nowMs;
        if (dt <= 0.0) { return; }

        var hrReserve = mMaxHr.toFloat() - HR_REST.toFloat();
        if (hrReserve <= 0.0) { hrReserve = 1.0; }
        var frac = (hr.toFloat() - HR_REST.toFloat()) / hrReserve;
        if (frac < 0.0) { frac = 0.0; }
        if (frac > 1.0) { frac = 1.0; }

        // Bannister TRIMP: dt * HRfrac * 0.64 * e^(1.92 * HRfrac), scaled down.
        // Math.exp is unavailable in API 3.3.0, use a Taylor-series approximation.
        var ex = expApprox(1.92 * frac);
        var trimp = dt * frac * 0.64 * ex;
        // Calibration: raw TRIMP is ~1.7/s at frac~0.7; real TE gains ~0.1/min
        // there, so scale by ~0.001 to land in the 0..5 range.
        mAerobicTe = mAerobicTe + (trimp * AER_K).toFloat();

        // Anaerobic: only meaningful above ~90% HRR, steeper weighting.
        if (frac > 0.9) {
            var aFrac = (frac - 0.9) / 0.1;       // 0..1 within the top band
            mAnaerobicTe = mAnaerobicTe + (dt * aFrac * aFrac * ANE_K).toFloat();
        }
    }

    // Taylor-series approximation of e^x for small x (0..2). Math.exp is not
    // available in API 3.3.0.
    function expApprox(x as Float) as Float {
        var term = 1.0;
        var sum = 1.0;
        for (var n = 1; n <= 10; n = n + 1) {
            term = term * (x / n.toFloat());
            sum = sum + term;
        }
        return sum;
    }

    // Detect LAP presses via lapNumber change and buffer them into a sequence.
    // Single press  -> start measurement for armed slot (settles after LAP_SEQ_MS).
    // Double press  -> switch armed slot.
    // Triple press  -> zero armed slot AND its persisted result.
    // NOTE: auto-lap in the fitness app also advances lapNumber, so disable
    // auto-lap (or accept that auto-laps also trigger sequences).
    function handleLap(info as Activity.Info or Null, nowMs as Number) as Void {
        if (info == null || !(info has :lapNumber)) { return; }
        var lap = info.lapNumber;
        if (lap == null) { return; }
        if (mPrevLap == null) { mPrevLap = lap; return; }
        if (lap != mPrevLap) {
            mPrevLap = lap;
            // prune presses older than the sequence window
            var k = 0;
            for (var i = 0; i < mPressN; i = i + 1) {
                if (nowMs - mPressT[i] <= LAP_SEQ_MS) {
                    mPressT[k] = mPressT[i];
                    k = k + 1;
                }
            }
            mPressN = k;
            if (mPressN < 3) {
                mPressT[mPressN] = nowMs;
                mPressN = mPressN + 1;
            }
            if (mPressN >= 3) {
                // triple: zero armed slot + persisted value
                zeroSlot(mSlotArmed);
                mPressN = 0;
                mPressPending = false;
            } else {
                mPressPending = true;
            }
        }
    }

    // Zero one slot completely (session + persisted value).
    function zeroSlot(a as Number) as Void {
        mSlotAscent[a] = 0.0f;
        mSlotHrSum[a] = 0.0f;
        mSlotHrN[a] = 0;
        mSlotCe[a] = null;
        mSlotPrev[a] = null;
        mSlotStored[a] = null;
        Application.getApp().setProperty("ce_slot_" + a.format("%d"), null);
        mClimbActive = false;
        mClimbEndSince = 0;
    }

    // Settle a buffered LAP sequence once the window has elapsed.
    function processLapSequence(nowMs as Number) as Void {
        if (!mPressPending) { return; }
        var last = mPressT[mPressN - 1];
        if (nowMs - last < LAP_SEQ_MS) { return; }
        if (mPressN == 1) {
            // single: start measurement for the armed slot
            mClimbActive = true;
            mClimbEndSince = 0;
            mSlotAscent[mSlotArmed] = 0.0f;
            mSlotHrSum[mSlotArmed] = 0.0f;
            mSlotHrN[mSlotArmed] = 0;
            mClimbStartMs = nowMs;
        } else if (mPressN == 2) {
            // double: switch armed slot
            mSlotArmed = (mSlotArmed + 1) % CLIMB_SLOTS;
        }
        mPressN = 0;
        mPressPending = false;
    }

    // Per-sample climb detection + accumulation into the armed slot.
    // Start when smoothed gradient >= START; accumulate positive ascent + HR.
    // End when gradient stays below END for END_HOLD_MS, then lock CE.
    function accumulateClimbSlots(nowMs as Number, hr as Number or Null, alt as Float or Null) as Void {
        if (alt == null) { return; }

        var dAlt = 0.0;
        if (mLastAlt != null && mLastClimbMs > 0) {
            dAlt = alt - mLastAlt;
            var dMs = nowMs - mLastClimbMs;
            if (dMs > 0) {
                var rate = dAlt / (dMs / 1000.0);   // m/s vertical
                mGradPct = (mGradPct * 0.6 + rate * 60.0 * 0.4).toFloat();  // m/min smoothed
            }
        }

        if (mGradPct >= CLIMB_START_GRAD && !mClimbActive) {
            // Only record a climb if it matches a SAVED GPS marker (<50 m).
            // No GPS match => ignore it entirely (no fallback, no auto-cycle).
            var slot = matchClimbMarker();
            if (slot >= 0) {
                mSlotArmed = slot;
                mClimbActive = true;
                mEndArmed = true;
                mClimbEndSince = 0;
                mSlotAscent[mSlotArmed] = 0.0f;
                mSlotHrSum[mSlotArmed] = 0.0f;
                mSlotHrN[mSlotArmed] = 0;
                mClimbStartMs = nowMs;
                // One short vibration to confirm climb registration started.
                if (Attention has :vibrate) {
                    Attention.vibrate([new Attention.VibeProfile(100, 100)]);
                }
            }
        }

        if (mClimbActive) {
            if (dAlt > 0.0) {
                mSlotAscent[mSlotArmed] = mSlotAscent[mSlotArmed] + dAlt;
            }
            if (hr != null && hr > 0) {
                mSlotHrSum[mSlotArmed] = mSlotHrSum[mSlotArmed] + hr.toFloat();
                mSlotHrN[mSlotArmed] = mSlotHrN[mSlotArmed] + 1;
            }
            if (mGradPct < CLIMB_END_GRAD) {
                if (mClimbEndSince == 0) { mClimbEndSince = nowMs; }
                else if (nowMs - mClimbEndSince >= CLIMB_END_HOLD_MS) {
                    lockClimb(nowMs);
                }
            } else {
                mClimbEndSince = 0;
            }
        }

        mLastAlt = alt;
        mLastClimbMs = nowMs;
    }

    // Find a persisted climb marker (GPS start) near the current position.
    // Returns the matching slot index, or -1 if none / GPS unavailable.
    // Uses a simple equirectangular distance with a ~150 m tolerance.
    function matchClimbMarker() as Number {
        var pos = Position.getInfo();
        if (pos == null || !(pos has :position) || pos.position == null) { return -1; }
        var deg = pos.position.toDegrees();
        var lat = deg[0];
        var lon = deg[1];
        for (var s = 0; s < CLIMB_SLOTS; s = s + 1) {
            if (mMarkerLat[s] != null && mMarkerLon[s] != null) {
                var dLat = (lat - mMarkerLat[s]) * 111000.0;
                var dLon = (lon - mMarkerLon[s]) * 111000.0 * Math.cos(lat * 3.14159265 / 180.0);
                var d = Math.sqrt(dLat * dLat + dLon * dLon);
                if (d < 50.0) { return s; }
            }
        }
        return -1;
    }

    // Redefine a slot's GPS marker from the current position (used by the
    // pause sequence: 2 pauses -> slot 0, 3 pauses -> slot 1). Persisted.
    // Also ARMS the slot (mSlotArmed) and STARTS measuring it from here,
    // so the 2/3-pause gesture both defines and begins the climb.
    function redefineSlot(s as Number, nowMs as Number) as Void {
        mSlotArmed = s;
        mEndArmed = true;
        mClimbActive = true;
        mClimbEndSince = 0;
        mSlotAscent[s] = 0.0f;
        mSlotHrSum[s] = 0.0f;
        mSlotHrN[s] = 0;
        mClimbStartMs = nowMs;
        var pos = Position.getInfo();
        if (pos != null && (pos has :position) && pos.position != null) {
            var deg = pos.position.toDegrees();
            mMarkerLat[s] = deg[0].toFloat();
            mMarkerLon[s] = deg[1].toFloat();
            Application.getApp().setProperty("climb_lat_" + s.format("%d"), mMarkerLat[s]);
            Application.getApp().setProperty("climb_lon_" + s.format("%d"), mMarkerLon[s]);
        }
        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(100, 100)]);  // start confirm
        }
    }

    // Lock the climb: record its END GPS position (persisted), compute
    // CE = (VAM / avgHR) for the armed slot, store it (persisted), and keep
    // the previous-session value for trend display.
    function lockClimb(nowMs as Number) as Void {
        var a = mSlotArmed;
        var epos = Position.getInfo();
        if (epos != null && (epos has :position) && epos.position != null) {
            var edeg = epos.position.toDegrees();
            Application.getApp().setProperty("climb_end_lat_" + a.format("%d"), edeg[0].toFloat());
            Application.getApp().setProperty("climb_end_lon_" + a.format("%d"), edeg[1].toFloat());
        }
        var winMin = (nowMs - mClimbStartMs) / 60000.0;
        var vam = 0.0;
        if (winMin > 0.0) { vam = mSlotAscent[a] / winMin; }
        if (mSlotHrN[a] > 0 && mSlotHrSum[a] > 0.0 && vam > 0.0) {
            var avgHr = mSlotHrSum[a] / mSlotHrN[a].toFloat();
            if (avgHr > 0.0) {
                var ce = (vam / avgHr).toFloat();
                mSlotPrev[a] = mSlotStored[a];   // previous session (before overwrite)
                mSlotCe[a] = ce;                 // this session (locked)
                mSlotStored[a] = ce;             // now current
                Application.getApp().setProperty("ce_slot_" + a.format("%d"), ce);
                // Two short vibrations to confirm the climb was recorded.
                if (Attention has :vibrate) {
                    Attention.vibrate([
                        new Attention.VibeProfile(100, 100),
                        new Attention.VibeProfile(80, 0),
                        new Attention.VibeProfile(100, 100)
                    ]);
                }
            }
        }
        mClimbActive = false;
        mClimbEndSince = 0;
        mEndArmed = false;
    }

    // ---- Formatting -------------------------------------------------------
    function fmtDistance(meters as Number or Null) as String {
        if (meters == null) { return "--.- km"; }
        var rounded = (meters / 100.0).toNumber() * 100;
        var km = rounded / 1000.0;
        return km.format("%2.1f") + " km";
    }

    function fmtTimer(ms as Number or Null) as String {
        if (ms == null) { return "00:00"; }
        var totalMin = (ms / 60000.0).toNumber();
        var h = (totalMin / 60).toNumber();
        var m = (totalMin % 60).toNumber();
        if (h > 0) {
            return h.format("%02d") + ":" + m.format("%02d");
        }
        return "00:" + m.format("%02d");
    }

    function fmtSpeed(mps as Number or Null) as String {
        if (mps == null || mps <= 0) { return "-"; }
        var kmh = (mps * 3.6).toNumber();
        if (kmh > 200) { return "-"; }
        return kmh.format("%d") + " km/h";
    }

    function fmtClock() as String {
        var mom = Time.now();
        var info = Time.Gregorian.info(mom, Time.FORMAT_SHORT);
        var hh = info.hour as Number;
        var mm = info.min as Number;
        return hh.format("%02d") + ":" + mm.format("%02d");
    }

    // Format a Float to 1 decimal place (e.g. 2.7).
    function fmt1(v as Float or Null) as String {
        if (v == null) { return "0.0"; }
        return v.toFloat().format("%.1f");
    }

    // HR reserve % (Karvonen): (HR - HRrest) / (HRmax - HRrest), clamped 0..100.
    function fmtHrReserve(hr as Number or Null) as String {
        if (hr == null || hr <= 0) { return "--%"; }
        var reserve = mMaxHr.toFloat() - HR_REST.toFloat();
        if (reserve <= 0.0) { return "--%"; }
        var pct = ((hr.toFloat() - HR_REST.toFloat()) / reserve) * 100.0;
        if (pct < 0.0) { pct = 0.0; }
        if (pct > 100.0) { pct = 100.0; }
        return pct.format("%d") + "%";
    }

    // ---- Drawing ----------------------------------------------------------
    function onUpdate(dc as Dc) as Void {
        var nowMs = System.getTimer();

        var info = Activity.getActivityInfo();
        var hr = (info != null) ? info.currentHeartRate : null;

        // ---- Simulation mode: ramp HR and training effect to max within 5 min ----
        if (SIM_MODE) {
            if (mSimStartMs == 0) { mSimStartMs = nowMs; }
            var elapsed = nowMs - mSimStartMs;
            var p = elapsed.toFloat() / SIM_DURATION_MS.toFloat();   // 0..1 over 5 min
            if (p > 1.0) { p = 1.0; }
            hr = (90 + p * 90).toNumber();                            // 90 -> 180 bpm
            mAerobicTe = (p * SIM_AER_MAX).toFloat();                 // 0 -> 10.0 (no limit)
            // Anaerobic kicks in only in the second half.
            var ap = (p - 0.5) / 0.5;
            if (ap < 0.0) { ap = 0.0; }
            mAnaerobicTe = (ap * SIM_ANE_MAX).toFloat();
        }

        // Sample HR into the graph buckets every 10s (handled inside updateHrGraph).
        updateHrGraph(nowMs, hr);
        // Accumulate computed training effect from HR (API 3.3.0 has no TE field).
        // Skip in simulation mode, where TE is set directly above.
        if (!SIM_MODE) {
            accumulateTe(nowMs, hr);
        }

        // Climb Efficiency (MTB, no power meter): 2 slots (P1/P2).
        var alt = (info != null) ? info.altitude : null;

        // Detect a brand-new session (timer wrapped) and reset in-session slots
        // while KEEPING persisted previous-session values.
        if (info != null && info.timerTime != null) {
            var tt = info.timerTime;
            if (mPrevTimer > 60000 && tt < 2000) {
                for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
                    mSlotAscent[i] = 0.0f;
                    mSlotHrSum[i] = 0.0f;
                    mSlotHrN[i] = 0;
                    mSlotCe[i] = null;
                }
                mClimbActive = false;
                mClimbEndSince = 0;
                mPrevLap = null;
            }
            mPrevTimer = tt;
        }

        // Manual slot DEFINITION via START/STOP. timerState is readable in a
        // data field (unlike the remapped LAP button). Each BUTTON PRESS
        // (RUNNING<->PAUSED) is ONE tap -- a "pause" and its "resume"
        // are two presses = two taps, which is what "2 pauses" means.
        // We act AS SOON AS the expected tap count is reached, because on
        // FR245 onUpdate stops firing while the timer is paused.
        //   4 presses -> define P1 (slot 0) and start measuring
        //   6 presses -> define P2 (slot 1) and start measuring
        // A 2-press AFTER a 4/6 define ends the climb (locks + saves
        // end GPS). So: 4 presses at the base, climb, 2 presses at the top.
        if (info != null && info.timerState != null) {
            var ts = info.timerState;
            if (mPrevTimerState != null && ts != mPrevTimerState) {
                // keep only taps within the inter-tap window
                var k = 0;
                for (var pi = 0; pi < mPauseN; pi = pi + 1) {
                    if (nowMs - mPauseT[pi] <= CLIMB_TAP_MS) {
                        mPauseT[k] = mPauseT[pi];
                        k = k + 1;
                    }
                }
                mPauseN = k;
                if (mPauseN < 6) {
                    mPauseT[mPauseN] = nowMs;
                    mPauseN = mPauseN + 1;
                }
                if (mPauseN == 4) {
                    redefineSlot(0, nowMs);   // P1 defined + started
                    mPausePending = true;    // keep pending to accumulate toward 2 presses to END
                    mPauseN = 0;             // reset for 2-press END
                } else if (mPauseN == 6) {
                    redefineSlot(1, nowMs);   // P2 defined + started
                    mPausePending = true;    // keep pending to accumulate toward 2 presses to END
                    mPauseN = 0;             // reset for 2-press END
                } else if (mPauseN == 2) {
                    if (mEndArmed) {
                        lockClimb(nowMs);     // END of climb (manual)
                        mEndArmed = false;
                        mPauseN = 0;
                        mPausePending = false;
                    } else {
                        mPausePending = true;  // lone 2 => waiting for more (toward 4/6)
                    }
                } else {
                    mPausePending = true;   // accumulating toward 4/6
                }
            }
            mPrevTimerState = ts;
        }
        // Drop an incomplete (non-armed) sequence once its window expires.
        if (mPausePending && !mEndArmed) {
            if (nowMs - mPauseT[0] >= CLIMB_TAP_MS) {
                mPauseN = 0;
                mPausePending = false;
            }
        }

        handleLap(info, nowMs);
        processLapSequence(nowMs);
        accumulateClimbSlots(nowMs, hr, alt);

        // Refresh what is SHOWN only every 30s. Everything (HR, graph, timer,
        // distance, CE, gradients) is frozen between refreshes: the display keeps
        // the last frame (MIP) and we skip ALL drawing in between to save power.
        // Data underneath (TE, climb, lap) still updates every onUpdate tick.
        var refreshDue = (mLastScreenMs == 0) || ((nowMs - mLastScreenMs) >= SCREEN_REFRESH_MS);
        if (refreshDue) {
            mShownHr = hr;
            mShownTimer = (info != null) ? info.timerTime : null;
            mShownDist = (info != null) ? info.elapsedDistance : null;
            for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
                mShownBuckets[i] = mHrBuckets[i];
            }
            mLastScreenMs = nowMs;
        }

        // Always redraw every onUpdate: the FR245 MIP screen blanks/fades if a
        // data field skips drawing, so we must paint each tick. Power is saved by
        // drawing FROZEN snapshot values (HR/timer/distance/graph/CE) that only
        // change every SCREEN_REFRESH_MS -- the visible content still refreshes
        // just once per 30s, which is the intended gap.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var w = dc.getWidth();
        var h = dc.getHeight();
        var fullScreen = true;

        // Full-screen layout shifts the existing content down to row ~80 and
        // grows the HR graph by 40px; otherwise render exactly as before.
        var yOff = fullScreen ? 80 : 0;
        var ghAdd = fullScreen ? 40 : 0;

        // ---- Time (left) + distance (right), white ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(10, 1 + yOff-10, Graphics.FONT_SMALL, fmtTimer(mShownTimer), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(w - 10, 1 + yOff-10, Graphics.FONT_SMALL, fmtDistance(mShownDist), Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- Activity state marker under the timer (req 4) ----
        // red square = paused, green triangle = in progress
        var tState = (info != null) ? info.timerState : null;
        var box = 14;  // square side == approx time text height
        // Lower the marker by half the time-font height below the time row.
        var sy = 2 + mFontSmallH + yOff-8;
        if (tState == Activity.TIMER_STATE_PAUSED) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(6, sy, box, box);
        } else if (tState == Activity.TIMER_STATE_ON) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon([[6, sy], [6, sy + box], [6 + box, sy + (box / 2).toNumber()]]);
        }

        // ---- Training effect indicators (aerobic / anaerobic) ----
        var teY = yOff - 40;                       // above the HR number
        if (teY < 0) { teY = 0; }
        var aerobic = (mAerobicTe > 0.0) ? mAerobicTe : null;
        var anaerobic = (mAnaerobicTe > 0.0) ? mAnaerobicTe : null;
        var gw = GRAPH_BUCKETS * GRAPH_SHIFT_PX;  // same width as the HR graph
        var left = ((w - gw) / 2).toNumber();
        var aerLit = (aerobic != null) ? (aerobic + 0.5).toNumber() : 0;  // round up
        if (aerLit > TE_SEGS) { aerLit = TE_SEGS; }
        var aneLit = (anaerobic != null) ? (anaerobic + 0.5).toNumber() : 0;
        if (aneLit > TE_SEGS) { aneLit = TE_SEGS; }

        // Aerobic + anaerobic labels (bigger font).
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left, teY, Graphics.FONT_TINY, "aer " + fmt1(aerobic), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(left + gw, teY, Graphics.FONT_TINY, "ane " + fmt1(anaerobic), Graphics.TEXT_JUSTIFY_RIGHT);

        // Two segment indicators along the top arc, meeting at the center.
        drawTePair(dc, w, h, left, gw, teY, aerLit, aneLit);

        // ---- Current HR, top-aligned with time, +10% (uses largest font),
        //      bright near-white with a slight red tint (req 1) ----
        dc.setColor(0xFFA0A0, Graphics.COLOR_TRANSPARENT);
        var hrStr = (mShownHr != null) ? mShownHr.format("%d") : "--";
        dc.drawText(w / 2, 10 + yOff, Graphics.FONT_LARGE, hrStr, Graphics.TEXT_JUSTIFY_CENTER);
        // Small red heart just after the HR number.
        var hrW = dc.getTextWidthInPixels(hrStr, Graphics.FONT_LARGE);
        var heartX = (w / 2) - (hrW / 2).toNumber() - 18;
        var heartY = (mFontLargeH / 2).toNumber() + 10+yOff;
        drawHeart(dc, heartX, heartY, 8);

        // ---- Average speed only, in place of the old speed (req 3) ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w - 6, 13 + yOff, Graphics.FONT_XTINY, "avg " + fmtSpeed(info != null ? info.averageSpeed : null), Graphics.TEXT_JUSTIFY_RIGHT);
        // ---- Gradient (when climbing), top-right ----
        var xtinyH = Graphics.getFontHeight(Graphics.FONT_XTINY);
        var gradStr = (mGradPct >= CLIMB_START_GRAD) ? " ^" + mGradPct.format("%d") + "%" : "";
        dc.drawText(w - 6, 13 + yOff + xtinyH, Graphics.FONT_XTINY,
                    "grad" + gradStr, Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- Bottom: Climb Efficiency (replaces the clock) ----
        // Big readout = the ACTIVELY MEASURED slot (or "---" if none active).
        // Compact line below = BOTH slots with their last (persisted) values;
        // the pause-selected slot is marked with "*".
        var medH = Graphics.getFontHeight(Graphics.FONT_MEDIUM);
        var a = mSlotArmed;
        var big = "---";
        var arrow = "";
        if (mClimbActive) {
            var wMin = (nowMs - mClimbStartMs) / 60000.0;
            if (wMin > 0.0 && mSlotHrN[a] > 0 && mSlotAscent[a] > 0.0) {
                var vam = mSlotAscent[a] / wMin;
                var aHr = mSlotHrSum[a] / mSlotHrN[a].toFloat();
                if (aHr > 0.0) {
                    big = ((vam / aHr) * 100.0).toFloat().format("%d");
                    arrow = "~";
                }
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (mClimbActive) {
            dc.drawText(w / 2, h - medH - 22, Graphics.FONT_MEDIUM,
                        "P" + (a + 1).format("%d") + " " + big + arrow, Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            dc.drawText(w / 2, h - medH - 22, Graphics.FONT_MEDIUM,
                        "---", Graphics.TEXT_JUSTIFY_CENTER);
        }

        // Compact 2-slot line at the very bottom (centered, X-limited).
        var line = "";
        for (var s = 0; s < CLIMB_SLOTS; s = s + 1) {
            var mark = (s == mSlotArmed) ? "*" : " ";
            var t = "--";
            if (mSlotCe[s] != null) {
                var ar = "";
                if (mSlotPrev[s] != null && mSlotCe[s] > mSlotPrev[s] + 0.05) { ar = "^"; }
                else if (mSlotPrev[s] != null && mSlotCe[s] < mSlotPrev[s] - 0.05) { ar = "v"; }
                t = (mSlotCe[s] * 100.0).toFloat().format("%d") + ar;
            } else if (mSlotStored[s] != null) {
                t = (mSlotStored[s] * 100.0).toFloat().format("%d") + "-";
            }
            line = line + "P" + (s + 1).format("%d") + mark + t + "  ";
        }
        dc.drawText(w / 2, h - xtinyH - 4, Graphics.FONT_XTINY, line, Graphics.TEXT_JUSTIFY_CENTER);

        // ---- HR bar graph: last 10 min, zone-colored bars (req 2) ----
        var gh = ((42 + ghAdd) * 0.7).toNumber();   // 15% shorter
        var top = (50 + yOff).toNumber();         // shifted down on full screen
        drawHrGraph(dc, w, h, top, gh);

        // ---- Full-screen: CE now occupies the bottom (replaces the clock) ----
    }

    // Small filled red heart centered at (cx, cy), where s is the half-width.
    function drawHeart(dc as Dc, cx as Number, cy as Number, s as Number) as Void {
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        var r = (s / 2).toNumber();
        if (r < 2) { r = 2; }
        var topY = cy - (r / 2).toNumber();
        // Two lobes.
        dc.fillCircle(cx - r, topY, r);
        dc.fillCircle(cx + r, topY, r);
        // Bottom point.
        dc.fillPolygon([
            [cx - (2 * r), topY],
            [cx + (2 * r), topY],
            [cx, cy + s]
        ]);
    }

    function drawHrGraph(dc as Dc, w as Number, h as Number, top as Number, height as Number) as Void {
        // Bars are GRAPH_SHIFT_PX px wide; the whole plot steps left GRAPH_SHIFT_PX
        // every 30s (one snapshot) when mShownBuckets is refreshed in onUpdate.
        var barW = GRAPH_SHIFT_PX;
        var gw = GRAPH_BUCKETS * barW;
        var left = ((w - gw) / 2).toNumber();
        var gh = height;

        // White bounding rectangle
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(left, top, gw, gh);

        var maxV = 0;
        var minV = 999;
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            var v = mShownBuckets[i];
            if (v != null && v > 0) {
                if (v > maxV) { maxV = v; }
                if (v < minV) { minV = v; }
            }
        }
        if (maxV == 0) { maxV = 190; }
        if (minV == 999) { minV = 60; }
        var range = maxV - minV;
        if (range <= 0) { range = 1; }

        // Zone-colored bars drawn from the 30s snapshot.
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            var v = mShownBuckets[i];
            if (v == null || v <= 0) { continue; }
            var x = left + (i * barW);
            var norm = (v - minV).toFloat() / range.toFloat();
            var barH = (norm * (gh - 1)).toNumber();
            if (barH < 1) { barH = 1; }
            dc.setColor(zoneColor(zoneForHr(v)), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x, top + gh - barH, barW, barH);
        }
        // (max-HR number removed per req 2)
    }
}
