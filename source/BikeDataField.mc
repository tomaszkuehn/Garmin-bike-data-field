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
    const SCREEN_REFRESH_MS  = 30000;  // snapshot refresh interval (values frozen for 30s)
    const GRAPH_SHIFT_PX     = 3;      // graph scrolls left 3px every 30s (1 new reading)
    const HR_REST            = 50;     // resting HR (API 3.3 exposes no UserProfile); adjust to yours
    const TE_MAX             = 5.0;    // training-effect scale ceiling for bar length
    // TE accumulation: zone-weighted time integral with diminishing-returns
    // (saturating) mapping to 0..5.  Garmin's TE is driven by time-in-zone
    // (not raw TRIMP) and saturates, so we model it the same way.  Constants
    // below are calibrated against a reference 1h Z3 ride (avg HR ~150) that
    // yields aerobic 3.6 / anaerobic 2.2 on a real FR245.
    const AER_K              = 0.55;   // aerobic raw-impulse per second at Z3
    const ANE_K              = 0.10;   // anaerobic raw-impulse per second (linear above 0.72 HRR)
    const AER_SCALE          = 950.0;  // aerobic raw -> TE saturating scale
    const ANE_SCALE          = 240.0;  // anaerobic raw -> TE saturating scale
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
    var mAltBuckets as Array<Float or Null>;   // last altitude per 10s bucket (m)
    var mBucketStartMs as Number;
    var mLastBucketFlushMs as Number;
    var mMaxHr as Number;              // max HR for zone coloring
    var mAerobicTe as Float;           // accumulated aerobic training effect (computed)
    var mAnaerobicTe as Float;         // accumulated anaerobic training effect (computed)
    var mSimStartMs as Number;         // simulation start time (0 = not started)
    var mLastTeMs as Number;           // last time we added to the TE accumulators
    var mLastScreenMs as Number;       // last time the SCREEN (graph + HR number) refreshed
    var mShownHr as Number or Null;    // HR value shown on screen (frozen for 30s)
    var mShownTimer as Number or Null;  // timer snapshot (frozen for 30s, saves redraws)
    var mShownDist as Number or Null;   // distance snapshot (frozen for 30s)
    var mShownAvgSpeed as Number or Null; // average speed snapshot (frozen for 30s)
    var mShownGrad as Float;            // gradient snapshot (frozen for 30s)
    var mFontSmallH as Number;         // cached FONT_SMALL height
    var mFontLargeH as Number;         // cached FONT_LARGE height
    var mFontXtinyH as Number;         // cached FONT_XTINY height
    var mFontMedH as Number;           // cached FONT_MEDIUM height

    // ---- Climb Efficiency per climb slot (MTB, no power meter) ----------
    const CLIMB_SLOTS       = 2;       // 2 user climbs compared across sessions
    const CLIMB_START_GRAD  = 1.5;    // gradient (%) to start accumulating a climb
    const CLIMB_END_GRAD    = 0.5;    // gradient (%) held low to end a climb
    const CLIMB_END_HOLD_MS = 8000;   // must stay below END this long to finish
    const CLIMB_TAP_MS       = 4000;   // max gap (ms) between consecutive START/STOP taps
    const CLIMB_SLOT_WAIT_MS  = 2000;   // wait after 4 taps to see if user wants P2 (switch)
    const CLIMB_END_GUARD_MS  = 30000;  // ignore GPS auto-end for this long after start
    const CLIMB_DURATION_BUFFER = 1.5;  // anulacja: elapsed > storedDuration * 1.5
    const ALT_EMA_ALPHA        = 0.20;   // EMA coefficient for barometric altitude smoothing (FR245)
    var mAltEma as Float or Null;      // EMA of barometric altitude — stable, no jumps
    var mGpsStab as Number;            // GPS stability: 0=green (stable), 1=yellow, 2=red
    var mAltStart as Float or Null;    // smoothed alt at climb start (for 2-point VAM)
    var mSlotAltStart as Array<Float or Null>;  // persisted avg alt-start per slot
    var mSlotAltEnd as Array<Float or Null>;    // persisted avg alt-end per slot
    var mSlotAltN as Array<Number>;    // number of rides contributing to the avg per slot
    var mSlotArmed as Number;          // currently-measured / last-locked slot
    var mPrevTimerState as Number or Null; // previous timerState (detect PAUSE)
    var mPauseT as Array<Number>;      // recent START/STOP timestamps (max 6)
    var mPauseN as Number;             // count in mPauseT
    var mMarkerLat as Array<Float or Null>;  // persisted climb-start lat per slot
    var mMarkerLon as Array<Float or Null>;  // persisted climb-start lon per slot
    var mMarkerEndLat as Array<Float or Null>; // persisted climb-END lat per slot
    var mMarkerEndLon as Array<Float or Null>; // persisted climb-END lon per slot
    var mSlotAscent as Array<Float>;   // accumulated ascent (m) per slot
    var mSlotHrSum as Array<Float>;    // HR sum per slot
    var mSlotHrN as Array<Number>;    // HR sample count per slot
    var mSlotCe as Array<Float or Null>;   // locked CE this session per slot
    var mSlotStored as Array<Float or Null>; // CE persisted from previous session
    var mSlotCeStab as Array<Number or Null>;     // GPS stability (0/1/2) of the stored best CE
    var mSlotPrev as Array<Float or Null>;   // previous-session value (for trend)
    var mSlotBeaten as Array<Boolean>;     // true if this session beat the stored best
    var mLastAlt as Float or Null;     // last altitude reading (raw)
    var mGradPct as Float;             // smoothed gradient %
    var mClimbActive as Boolean;       // currently accumulating into armed slot
    var mClimbStartMs as Number;       // climb start time
    var mClimbEndSince as Number;      // when gradient dropped below END (0 = none)
    var mLastClimbMs as Number;        // last altitude sample time
    var mPrevTimer as Number;          // previous timerTime (detect new session)
    var mEndArmed as Boolean;          // armed for END of a defined slot (P1/P2)
    var mWaitSlotMs as Number;         // >0 = waiting CLIMB_SLOT_WAIT_MS after 4 taps for P2
    var mClimbEndGuardMs as Number;    // ignore auto-end while < this after climb start
    var mLastClimbEndMs as Number;     // last climb-end timestamp (prevent instant auto-restart)
    var mClimbCancelled as Boolean;    // true po anulacji (suppresja auto-restart do konca sesji)
    var mClimbDurMs as Number;         // cached stored climb duration (ms) for armed slot, 0 = none
    var mCurPos as Position.Info or Null;  // Position.getInfo() cached ONCE per tick (avoid per-tick alloc)
    var mCurLat as Float or Null;   // current GPS lat, set once per tick (avoid per-tick toDegrees alloc)
    var mCurLon as Float or Null;   // current GPS lon, set once per tick
    var mLastPosDeg as Array<Float or Null>;  // [lat, lon] of last tick with a valid GPS fix (for bearing)
    var mLastBearing as Float or Null;  // last GPS bearing (deg) updated while moving; fallback when heading is null
    var mLastBearingMs as Number;       // timestamp of the last mLastBearing update (for 30s staleness cutoff)

    // Preallocated scratch buffers (avoid per-tick allocation -> heap fragmentation / crash).
    var mStoredT as Array<String>;        // CE storage text per slot
    var mBeaten as Array<Boolean>;        // CE beaten flag per slot

    // Persistent storage helpers: use Application.Storage (API 2.4+).
    function storeNum(key as String, val as Object or Null) as Void {
        try { Application.Storage.setValue(key, val); } catch (e) {}
    }
    // Read a numeric value from Storage. Accepts Number, Float and Long --
    // Monkey C treats them as DISTINCT types, and stored CE/GPS/alt values
    // are Floats, so checking only "instanceof Number" would return null
    // and silently lose all persisted data after a restart.
    function readNum(key as String) as Number or Float or Long or Null {
        var v = Application.Storage.getValue(key);
        if (v instanceof Number) { return v as Number; }
        if (v instanceof Float)  { return v as Float; }
        if (v instanceof Long)   { return v as Long; }
        return null;
    }

    function initialize() {
        DataField.initialize();
        mHrBuckets = new [GRAPH_BUCKETS];
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            mHrBuckets[i] = 0;
        }
        mAltBuckets = new [GRAPH_BUCKETS];
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            mAltBuckets[i] = 0.0f;
        }
        mBucketStartMs = 0;
        mLastBucketFlushMs = 0;
        mMaxHr = 171;   // API 3.3 does not expose UserProfile max HR; adjust to yours
        mAerobicTe = 0.0f;
        mAnaerobicTe = 0.0f;
        mRawAer = 0.0f;
        mRawAne = 0.0f;
        mLastTeMs = 0;
        mSimStartMs = 0;
        mLastScreenMs = 0;
        mShownHr = null;
        mShownTimer = null;
        mShownDist = null;
        mShownAvgSpeed = null;
        mShownGrad = 0.0;
        mFontSmallH = Graphics.getFontHeight(Graphics.FONT_SMALL);
        mFontLargeH = Graphics.getFontHeight(Graphics.FONT_LARGE);
        mFontXtinyH = Graphics.getFontHeight(Graphics.FONT_XTINY);
        mFontMedH   = Graphics.getFontHeight(Graphics.FONT_MEDIUM);

        mSlotArmed = 0;
        mPrevTimerState = null;
        mPauseT = [0, 0, 0, 0, 0, 0];
        mPauseN = 0;
        mEndArmed = false;
        mWaitSlotMs = 0;
        mClimbEndGuardMs = 0;
        mLastClimbEndMs = 0;
        mClimbCancelled = false;
        mClimbDurMs = 0;
        mCurPos = null;
        mCurLat = null;
        mCurLon = null;
        mLastPosDeg = [null, null];
        mLastBearing = null;
        mLastBearingMs = 0;
        mSlotAscent = [0.0f, 0.0f];
        mSlotHrSum = [0.0f, 0.0f];
        mSlotHrN = [0, 0];
        mSlotCe = new [CLIMB_SLOTS];
        mSlotStored = new [CLIMB_SLOTS];
        mSlotCeStab = new [CLIMB_SLOTS];
        mSlotPrev = new [CLIMB_SLOTS];
        mSlotBeaten = [false, false];
        for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
            mSlotAscent[i] = 0.0f;
            mSlotHrSum[i] = 0.0f;
            mSlotHrN[i] = 0;
            mSlotCe[i] = null;
            mSlotCeStab[i] = 2;
            mSlotBeaten[i] = false;
            var sv = readNum("ce_slot_" + i.format("%d"));
            mSlotStored[i] = (sv != null) ? sv.toFloat() : null;
            mSlotPrev[i] = mSlotStored[i];
            var stv = readNum("ce_stab_" + i.format("%d"));
            mSlotCeStab[i] = (stv != null) ? stv.toNumber() : 2;
        }
        mMarkerLat = [null, null];
        mMarkerLon = [null, null];
        mMarkerEndLat = [null, null];
        mMarkerEndLon = [null, null];
        for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
            var la = readNum("climb_lat_" + i.format("%d"));
            var lo = readNum("climb_lon_" + i.format("%d"));
            mMarkerLat[i] = (la != null) ? la.toFloat() : null;
            mMarkerLon[i] = (lo != null) ? lo.toFloat() : null;
            var ela = readNum("climb_end_lat_" + i.format("%d"));
            var elo = readNum("climb_end_lon_" + i.format("%d"));
            mMarkerEndLat[i] = (ela != null) ? ela.toFloat() : null;
            mMarkerEndLon[i] = (elo != null) ? elo.toFloat() : null;
        }
        mLastAlt = null;
        mGradPct = 0.0;
        mAltEma = null;
        mGpsStab = 2;   // unknown until we have readings -> red
        mAltStart = null;
        mSlotAltStart = [null, null];
        mSlotAltEnd = [null, null];
        mSlotAltN = [0, 0];
        for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
            var asv = readNum("alt_start_" + i.format("%d"));
            mSlotAltStart[i] = (asv != null) ? asv.toFloat() : null;
            var aev = readNum("alt_end_" + i.format("%d"));
            mSlotAltEnd[i] = (aev != null) ? aev.toFloat() : null;
            var anv = readNum("alt_n_" + i.format("%d"));
            mSlotAltN[i] = (anv != null) ? anv.toNumber() : 0;
        }
        mClimbActive = false;
        mClimbStartMs = 0;
        mClimbEndSince = 0;
        mLastClimbMs = 0;
        mPrevTimer = 0;

        mStoredT = ["", ""];
        mBeaten = [false, false];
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
    // Sample HR (max per 10s bucket) and altitude (last per 10s bucket) into
    // parallel ring buffers. HR and altitude share the same time axis:
    // one bucket = GRAPH_BUCKET_SEC seconds, advanced together.
    function updateHrGraph(nowMs as Number, hr as Number or Null, alt as Float or Null) as Void {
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
        if (alt != null && alt > 0.0) {
            mAltBuckets[curIdx] = (mAltEma != null) ? mAltEma : alt.toFloat();
        }
        var elapsed = nowMs - mLastBucketFlushMs;
        var advance = (elapsed / (GRAPH_BUCKET_SEC * 1000)).toNumber();
        if (advance >= 1) {
            for (var i = 0; i < GRAPH_BUCKETS - 1; i = i + 1) {
                mHrBuckets[i] = mHrBuckets[i + 1];
                mAltBuckets[i] = mAltBuckets[i + 1];
            }
            mHrBuckets[GRAPH_BUCKETS - 1] = 0;
            mAltBuckets[GRAPH_BUCKETS - 1] = 0.0f;
            mLastBucketFlushMs = mLastBucketFlushMs + (advance * GRAPH_BUCKET_SEC * 1000);
        }
    }

    // Raw aerobic / anaerobic impulse accumulators (pre-saturation).
    // Garmin's TE is driven by time-in-zone, not raw TRIMP, and saturates
    // near 5.0; we model both with a diminishing-returns (saturating) curve
    // TE = 5 * (1 - exp(-raw / scale)).  This prevents the unbounded linear
    // growth that made aerobic read 8.0, and weights the *time spent* in
    // each zone rather than a TRIMP exponential that over-rewards high HR.
    var mRawAer as Float;
    var mRawAne as Float;

    // Accumulate training effect from HR using a zone-weighted time model.
    // API 3.3.0 does not expose aerobic/anaerobicTrainingEffect, so we derive
    // them.  Aerobic TE is driven by time in Z2-Z4 (frac 0.50-0.86); anaerobic
    // TE by time above the anaerobic threshold (frac > 0.78), weighted
    // quadratically so short sharp efforts dominate.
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

        // Aerobic: time-in-zone weighting.
        //   Z2 (0.50-0.70): light contribution
        //   Z3 (0.70-0.82): full contribution (sweet spot)
        //   Z4 (0.82-0.86): full contribution (still aerobic-dominant)
        //   Z5+ (>0.86):   aerobic contribution tapers (shift to anaerobic)
        var aWeight = 0.0;
        if (frac >= 0.50 && frac < 0.70) {
            aWeight = 0.4;
        } else if (frac >= 0.70 && frac < 0.86) {
            aWeight = 1.0;
        } else if (frac >= 0.86) {
            aWeight = 0.5;   // high intensity: aerobic still benefits but less
        }
        mRawAer = mRawAer + (dt * aWeight * AER_K).toFloat();

        // Anaerobic: linear weighting above the anaerobic threshold
        // (~72% HRR, low Z4).  Garmin credits Z4/Z5 time toward anaerobic TE
        // with a near-linear ramp; the previous quadratic damping starved the
        // accumulator for typical threshold efforts, reading several times low.
        var aneThresh = 0.72;
        if (frac > aneThresh) {
            var aFrac = (frac - aneThresh) / (1.0 - aneThresh);   // 0..1
            mRawAne = mRawAne + (dt * aFrac * ANE_K).toFloat();
        }

        // Map raw accumulators to saturated TE in 0..5 (diminishing returns).
        mAerobicTe   = 5.0 * (1.0 - expApprox(-mRawAer / AER_SCALE));
        mAnaerobicTe = 5.0 * (1.0 - expApprox(-mRawAne / ANE_SCALE));
    }

    // Taylor-series approximation of e^x for small |x| (0..2). Math.exp is not
    // available in API 3.3.0.  Works for negative x too (alternating series).
    function expApprox(x as Float) as Float {
        var term = 1.0;
        var sum = 1.0;
        for (var n = 1; n <= 12; n = n + 1) {
            term = term * (x / n.toFloat());
            sum = sum + term;
        }
        return sum;
    }

    // Per-sample climb detection + accumulation into the armed slot.
    // Apply exponential moving average to barometric altitude (FR245).
    // Barometric data is already firmware-smoothed; EMA with alpha=0.20
    // adds gentle smoothing that damps remaining jitter while tracking
    // real elevation changes quickly enough for cycling climbs.
    function pushAltAvg(alt as Float) as Float {
        if (mAltEma == null) {
            mAltEma = alt;
        } else {
            mAltEma = mAltEma.toFloat() * (1.0 - ALT_EMA_ALPHA) + alt * ALT_EMA_ALPHA;
        }
        // GPS stability: on barometric device altitude is stable; green.
        // Rendering sets gray when alt==null and red only at initialization.
        mGpsStab = 0;
        return mAltEma;
    }

    // Per-sample climb detection + accumulation into the armed slot.
    // Altitude bookkeeping (EMA, gradient, mLastAlt) runs EVERY tick so the
    // gradient stays continuous; measurement itself only runs while the
    // activity timer is ON -- registration ends in PAUSED state by design,
    // and paused/resting HR must not pollute the climb's average HR.
    function accumulateClimbSlots(nowMs as Number, hr as Number or Null, alt as Float or Null, timerOn as Boolean) as Void {
        if (alt == null) { return; }

        // Cache GPS position ONCE per tick (shared by auto-start, cross-slot,
        // auto-end checks) instead of allocating a fresh Position.getInfo() per
        // call -- per-tick allocation fragments the FR245 data-field heap.
        mCurPos = Position.getInfo();
        mCurLat = null;
        mCurLon = null;
        if (mCurPos != null && (mCurPos has :position) && mCurPos.position != null) {
            var deg = mCurPos.position.toDegrees();   // single allocation per tick
            mCurLat = deg[0].toFloat();
            mCurLon = deg[1].toFloat();
        }

        // Update mLastBearing (fallback heading) from consecutive GPS positions.
        // Position.heading is null when stopped; a bearing computed from two
        // recent fixes survives a brief stop at the climb-start marker.
        // Only update while moving (speed available and > ~1.4 m/s = 5 km/h);
        // when stopped we keep the last good bearing so the auto-start direction
        // check still works after a short pause to tap the start sequence.
        if (mCurLat != null && mCurLon != null) {
            var lat = mCurLat.toFloat();
            var lon = mCurLon.toFloat();
            var speedOk = false;
            if ((mCurPos has :speed) && mCurPos.speed != null) {
                speedOk = (mCurPos.speed.toFloat() > 1.4);
            } else if (mLastPosDeg[0] != null && mLastPosDeg[1] != null) {
                // No speed field: approximate by distance moved between ticks.
                var dLat = (lat - mLastPosDeg[0].toFloat()) * 111000.0;
                var dLon = (lon - mLastPosDeg[1].toFloat()) * 111000.0 * Math.cos(lat * 3.14159265 / 180.0);
                speedOk = ((dLat * dLat + dLon * dLon) > 4.0);   // >2 m between ticks
            }
            if (speedOk && mLastPosDeg[0] != null && mLastPosDeg[1] != null) {
                var lat1 = mLastPosDeg[0].toFloat() * 3.14159265 / 180.0;
                var lon1 = mLastPosDeg[1].toFloat() * 3.14159265 / 180.0;
                var lat2 = lat * 3.14159265 / 180.0;
                var lon2 = lon * 3.14159265 / 180.0;
                var dLon = lon2 - lon1;
                var y = Math.sin(dLon) * Math.cos(lat2);
                var x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon);
                var b = Math.atan2(y, x) * 180.0 / 3.14159265;
                if (b < 0.0) { b = b + 360.0; }
                mLastBearing = b;
                mLastBearingMs = nowMs;
            }
            mLastPosDeg[0] = lat;
            mLastPosDeg[1] = lon;
        }

        // Smooth the barometric altitude (EMA) to cut jitter.
        var sAlt = pushAltAvg(alt.toFloat());
        mAltEma = sAlt;

        var dAlt = 0.0;
        if (mLastAlt != null && mLastClimbMs > 0) {
            dAlt = sAlt - mLastAlt;
            var dMs = nowMs - mLastClimbMs;
            if (dMs > 0) {
                var rate = dAlt / (dMs / 1000.0);   // m/s vertical
                mGradPct = (mGradPct * 0.6 + rate * 60.0 * 0.4).toFloat();  // m/min smoothed
            }
        }
        mLastAlt = sAlt;      // always tracked (no gaps after cooldowns)
        mLastClimbMs = nowMs;

        if (!timerOn) { return; }   // paused/stopped: display only, no measuring

        if (!mClimbActive) {
            // Auto-start: begins when GPS matches a SAVED START marker (<50 m).
            // Skip if we just ended a climb (<5 s cooldown) or if a previous
            // auto-start was cancelled this session (droga powrotna / zly kierunek).
            if (nowMs - mLastClimbEndMs >= 5000 && !mClimbCancelled) {
                var slot = matchClimbMarker();
                if (slot >= 0) {
                    // Kierunek check: jezeli heading dostepny, auto-start tylko gdy
                    // jedziemy w kierunku END. Jezeli heading niedostepny -> start
                    // (anulacja przez timeout 1.5x lub cross-slot, gdy zly kierunek).
                    var hdgOk = headingOkForSlot(slot);
                    if (hdgOk != null && !hdgOk) {
                        // Jedziemy w odwrotnym kierunku (droga powrotna) - nie startuj.
                        // Kratka wibracja = odrzucenie auto-startu.
                        if (Attention has :vibrate) {
                            try { Attention.vibrate([new Attention.VibeProfile(40, 60)]); } catch (e) {}
                        }
                    } else {
                        mSlotArmed = slot;
                        mClimbActive = true;
                        mClimbEndSince = 0;
                        mSlotAscent[mSlotArmed] = 0.0f;
                        mSlotHrSum[mSlotArmed] = 0.0f;
                        mSlotHrN[mSlotArmed] = 0;
                        mSlotCe[mSlotArmed] = null;              // clear live CE
                        mSlotPrev[mSlotArmed] = mSlotStored[mSlotArmed]; // trend base = stored best
                        mClimbStartMs = nowMs;
                        mClimbEndGuardMs = nowMs;   // ignore auto-end for the first 30s
                        mAltStart = sAlt;           // capture smoothed alt at climb start
                        // Cache the stored climb duration for the 1.5x timeout check
                        // (load ONCE here; never Storage-get per tick).
                        var cdv = readNum("climb_dur_" + mSlotArmed.format("%d"));
                        mClimbDurMs = (cdv != null) ? cdv.toNumber() : 0;
                        // Double vibration to confirm auto-start (GPS match).
                        if (Attention has :vibrate) {
                            Attention.vibrate([
                                new Attention.VibeProfile(100, 100),
                                new Attention.VibeProfile(0, 120),
                                new Attention.VibeProfile(100, 100)
                            ]);
                        }
                    }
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

            // ---- Anulacje pomiaru (timeout + cross-slot) ----

            var elapsed = nowMs - mClimbStartMs;

            // (1) Timeout: elapsed > 1.5 * zapisany czas podjazdu -> anuluj
            //     (jedziemy za wolno / wracamy tym samym profilem).
            if (mClimbDurMs > 0
                && elapsed > (mClimbDurMs.toFloat() * CLIMB_DURATION_BUFFER).toNumber()) {
                cancelClimb(nowMs);
            } else {
                // (2) Cross-slot: dotarcie do markera START/END innego slotu
                //     oznacza, ze przejezdzamy przez inny zapisany profil - anuluj.
                for (var s2 = 0; s2 < CLIMB_SLOTS; s2 = s2 + 1) {
                    if (s2 == mSlotArmed) { continue; }
                    // START marker innego slotu (blizej niz 50m)
                    if (mMarkerLat[s2] != null && mMarkerLon[s2] != null
                        && mCurLat != null && mCurLon != null) {
                        var dLat2 = (mCurLat.toFloat() - mMarkerLat[s2].toFloat()) * 111000.0;
                        var dLon2 = (mCurLon.toFloat() - mMarkerLon[s2].toFloat()) * 111000.0
                                    * Math.cos(mCurLat.toFloat() * 3.14159265 / 180.0);
                        var d2 = Math.sqrt(dLat2 * dLat2 + dLon2 * dLon2);
                        if (d2 < 50.0) {
                            cancelClimb(nowMs);
                            break;
                        }
                    }
                    // END marker innego slotu (blizej niz 50m)
                    if (mClimbActive && mMarkerEndLat[s2] != null && mMarkerEndLon[s2] != null
                        && mCurLat != null && mCurLon != null) {
                        var dLat3 = (mCurLat.toFloat() - mMarkerEndLat[s2].toFloat()) * 111000.0;
                        var dLon3 = (mCurLon.toFloat() - mMarkerEndLon[s2].toFloat()) * 111000.0
                                    * Math.cos(mCurLat.toFloat() * 3.14159265 / 180.0);
                        var d3 = Math.sqrt(dLat3 * dLat3 + dLon3 * dLon3);
                        if (d3 < 50.0) {
                            cancelClimb(nowMs);
                            break;
                        }
                    }
                }
            }

            // Auto-end: GPS matches the saved END marker for this slot
            // (but not within the first CLIMB_END_GUARD_MS after start, so a
            // START marker that is near the END marker doesn't end instantly).
            if (mClimbActive && mMarkerEndLat[mSlotArmed] != null && mMarkerEndLon[mSlotArmed] != null) {
                if (nowMs - mClimbEndGuardMs >= CLIMB_END_GUARD_MS) {
                    if (matchClimbEndMarker() == mSlotArmed) {
                        lockClimb(nowMs, true);   // auto-end (double vibration)
                    }
                }
            }
            // No gradient-based end: a registered profile ends only via 2 taps
            // (manual) or GPS END marker match, regardless of gradient.
        }
    }

    // Find a persisted climb marker (GPS start) near the current position.
    // Returns the matching slot index, or -1 if none / GPS unavailable.
    function matchClimbMarker() as Number {
        if (mCurLat == null || mCurLon == null) { return -1; }
        var lat = mCurLat;
        var lon = mCurLon;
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

    // Find a persisted climb-END marker near the current position.
    // Returns the matching slot index, or -1 if none / GPS unavailable.
    function matchClimbEndMarker() as Number {
        if (mCurLat == null || mCurLon == null) { return -1; }
        var lat = mCurLat;
        var lon = mCurLon;
        for (var s = 0; s < CLIMB_SLOTS; s = s + 1) {
            if (mMarkerEndLat[s] != null && mMarkerEndLon[s] != null) {
                var dLat = (lat - mMarkerEndLat[s]) * 111000.0;
                var dLon = (lon - mMarkerEndLon[s]) * 111000.0 * Math.cos(lat * 3.14159265 / 180.0);
                var d = Math.sqrt(dLat * dLat + dLon * dLon);
                if (d < 50.0) { return s; }
            }
        }
        return -1;
    }

    // Sprawdza, czy aktualny kierunek jazdy (heading z GPS) jest zgodny
    // z wektorem START -> END zapisanego profilu dla slotu s.
    // Zwraca true jezeli kat miedzy heading a wektorem START->END < 90 stopni
    // (jedziemy "wlasciwym" kierunkiem), lub false gdy jedziemy w odwrotnym.
    // Zwraca null gdy heading niedostepny (wolna jazda / brak GPS fix) -
    // wtedy wywolujacy stosuje probation (opozniona decyzja).
    function headingOkForSlot(s as Number) as Boolean or Null {
        if (s < 0 || s >= CLIMB_SLOTS) { return null; }
        if (mMarkerLat[s] == null || mMarkerLon[s] == null) { return null; }
        if (mMarkerEndLat[s] == null || mMarkerEndLon[s] == null) { return null; }
        if (mCurLat == null || mCurLon == null) { return null; }
        // Position.Info nie zawsze ma heading; sprawdzamy has :heading.
        // Gdy heading == null (zatrzymany przy starcie podjazdu), fallback do
        // mLastBearing (ostatni bearing z dwu pozycji GPS, zapamietany gdy
        // jedzlismy) -- tak auto-start moze sprawdzic kierunek po krotkim
        // postoju na inicjacje przyciskami. Bearing wygasa po 30s stania.
        var heading = null;
        if ((mCurPos has :heading) && mCurPos.heading != null) {
            heading = mCurPos.heading.toFloat();
        } else if (mLastBearing != null && mLastBearingMs > 0
                   && (System.getTimer() - mLastBearingMs) <= 30000) {
            heading = mLastBearing;
        }
        if (heading == null) { return null; }
        // Wektor START -> END w stopniach (bearing).
        var lat1 = mMarkerLat[s].toFloat() * 3.14159265 / 180.0;
        var lon1 = mMarkerLon[s].toFloat() * 3.14159265 / 180.0;
        var lat2 = mMarkerEndLat[s].toFloat() * 3.14159265 / 180.0;
        var lon2 = mMarkerEndLon[s].toFloat() * 3.14159265 / 180.0;
        var dLon = lon2 - lon1;
        var y = Math.sin(dLon) * Math.cos(lat2);
        var x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon);
        var bearing = Math.atan2(y, x) * 180.0 / 3.14159265;
        if (bearing < 0.0) { bearing = bearing + 360.0; }
        // Roznica katow, sprowadzona do 0..180.
        var diff = (heading - bearing).toFloat();
        if (diff < 0.0) { diff = diff + 360.0; }
        if (diff > 180.0) { diff = diff - 360.0; }
        if (diff < 0.0) { diff = -diff; }
        // < 90 stopni = jedziemy w kierunku END (wlasciwy kierunek).
        return (diff < 90.0);
    }

    // Anuluje aktualny pomiar podjazdu (timeout / cross-slot).
    // Nie zapisuje CE, nie czysci zapisanego profilu, tylko resetuje stan
    // climb i oznacza mClimbCancelled aby zapobiec natychmiastowemu re-trigger.
    function cancelClimb(nowMs as Number) as Void {
        mClimbActive = false;
        mClimbEndSince = 0;
        mClimbEndGuardMs = 0;
        mEndArmed = false;
        mLastClimbEndMs = nowMs;
        mClimbCancelled = true;   // suppress auto-restart do restartu sesji
        if (Attention has :vibrate) {
            // Trzy krotkie wibracje = anulacja pomiaru.
            try {
                Attention.vibrate([
                    new Attention.VibeProfile(60, 80),
                    new Attention.VibeProfile(0, 80),
                    new Attention.VibeProfile(60, 80),
                    new Attention.VibeProfile(0, 80),
                    new Attention.VibeProfile(60, 80)
                ]);
            } catch (e) {}
        }
    }

    // REGISTER a slot: start measuring NOW and save the GPS START marker
    // (used by the pause sequence: 4 taps -> slot 0, 6 taps -> slot 1).
    // Clears that slot's accumulated data + persisted CE (fresh profile),
    // then immediately begins the climb so it shows on screen. The GPS END
    // marker is saved later when the user ends the climb (2 taps).
    function redefineSlot(s as Number, nowMs as Number) as Void {
        mSlotArmed = s;
        mClimbActive = true;
        mClimbEndSince = 0;
        mClimbCancelled = false;   // reczny start -> resetuj flage anulacji
        // Wipe this slot's session data + persisted CE (fresh registration).
        mSlotAscent[s] = 0.0f;
        mSlotHrSum[s] = 0.0f;
        mSlotHrN[s] = 0;
        mSlotCe[s] = null;
        mSlotPrev[s] = null;
        mSlotStored[s] = null;
        storeNum("ce_slot_" + s.format("%d"), null);
        mClimbStartMs = nowMs;
        mClimbEndGuardMs = nowMs;   // ignore auto-end for the first 30s
        mAltStart = mAltEma;        // capture smoothed alt at climb start (may be null first)
        var cdv2 = readNum("climb_dur_" + s.format("%d"));
        mClimbDurMs = (cdv2 != null) ? cdv2.toNumber() : 0;
        // Save the GPS START marker (for auto-start on future rides).
        var pos = Position.getInfo();
        if (pos != null && (pos has :position) && pos.position != null) {
            var deg = pos.position.toDegrees();
            mMarkerLat[s] = deg[0].toFloat();
            mMarkerLon[s] = deg[1].toFloat();
            storeNum("climb_lat_" + s.format("%d"), mMarkerLat[s]);
            storeNum("climb_lon_" + s.format("%d"), mMarkerLon[s]);
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(100, 100)]);  // registered + started
            }
        } else {
            // No GPS fix -- start marker not saved; warn with two short vibes.
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(80, 60), new Attention.VibeProfile(80, 60)]);
            }
        }
    }

    // Compute VAM (m/min) from 2-point altitude: (altEnd - altStart) / time.
    // altStart captured at climb start (mAltStart); altEnd = current mAltEma.
    function computeVam2pt(nowMs as Number) as Float {
        if (mAltStart == null || mAltEma == null) { return 0.0; }
        var winMin = (nowMs - mClimbStartMs) / 60000.0;
        if (winMin <= 0.0) { return 0.0; }
        var vam = (mAltEma.toFloat() - mAltStart.toFloat()) / winMin;
        if (vam < 0.0) { vam = 0.0; }
        return vam;
    }

    // Lock the climb: record its END GPS position (persisted + in-memory),
    // compute CE from 2-point VAM, apply GPS-stability penalty, average
    // alt-start/alt-end across rides, and store the BEST CE.
    function lockClimb(nowMs as Number, autoEnd as Boolean) as Void {
        var a = mSlotArmed;
        // End the climb state before CE work so the UI updates even on exceptions.
        mClimbActive = false;
        mClimbEndSince = 0;
        mClimbEndGuardMs = 0;
        mEndArmed = false;
        mLastClimbEndMs = nowMs;

        var epos = Position.getInfo();
        if (epos != null && (epos has :position) && epos.position != null) {
            var edeg = epos.position.toDegrees();
            mMarkerEndLat[a] = edeg[0].toFloat();
            mMarkerEndLon[a] = edeg[1].toFloat();
            storeNum("climb_end_lat_" + a.format("%d"), mMarkerEndLat[a]);
            storeNum("climb_end_lon_" + a.format("%d"), mMarkerEndLon[a]);
        }
        var vam = computeVam2pt(nowMs);
        if (mSlotHrN[a] > 0 && mSlotHrSum[a] > 0.0 && vam > 0.0) {
            var avgHr = mSlotHrSum[a] / mSlotHrN[a].toFloat();
            if (avgHr > 0.0) {
                var ce = (vam / avgHr).toFloat();
                // GPS stability penalty: red -> subtract 5% before comparison.
                if (mGpsStab == 2) { ce = ce * 0.95; }
                mSlotCe[a] = ce;
                mSlotCeStab[a] = mGpsStab;   // store stability with this CE
                // Average alt-start / alt-end across rides for this slot.
                var altEnd = (mAltEma != null) ? mAltEma.toFloat() : 0.0;
                var altStart = (mAltStart != null) ? mAltStart.toFloat() : 0.0;
                var n = mSlotAltN[a];
                if (n == 0) {
                    mSlotAltStart[a] = altStart;
                    mSlotAltEnd[a] = altEnd;
                } else {
                    var prevS = (mSlotAltStart[a] != null) ? mSlotAltStart[a].toFloat() : altStart;
                    var prevE = (mSlotAltEnd[a] != null) ? mSlotAltEnd[a].toFloat() : altEnd;
                    mSlotAltStart[a] = ((prevS * n.toFloat()) + altStart) / (n.toFloat() + 1.0);
                    mSlotAltEnd[a] = ((prevE * n.toFloat()) + altEnd) / (n.toFloat() + 1.0);
                }
                mSlotAltN[a] = n + 1;
                storeNum("alt_start_" + a.format("%d"), mSlotAltStart[a]);
                storeNum("alt_end_" + a.format("%d"), mSlotAltEnd[a]);
                storeNum("alt_n_" + a.format("%d"), mSlotAltN[a]);
                // Zapisz czas trwania podjazdu (do anulacji 1.5x w accumulateClimbSlots).
                var durMs = nowMs - mClimbStartMs;
                storeNum("climb_dur_" + a.format("%d"), durMs);
                // Recompute stored CE from averaged altitudes (more stable over time).
                var avgWinMin = (nowMs - mClimbStartMs) / 60000.0;
                if (avgWinMin > 0.0 && mSlotAltStart[a] != null && mSlotAltEnd[a] != null && avgHr > 0.0) {
                    var avgVam = (mSlotAltEnd[a].toFloat() - mSlotAltStart[a].toFloat()) / avgWinMin;
                    if (avgVam > 0.0) {
                        var avgCe = (avgVam / avgHr).toFloat();
                        if (mGpsStab == 2) { avgCe = avgCe * 0.95; }
                        ce = avgCe;   // use the averaged-altitude CE for comparison
                        mSlotCe[a] = ce;
                    }
                }
                // Keep the BEST CE.
                var prevStored = mSlotStored[a];
                if (prevStored == null || ce > prevStored.toFloat()) {
                    mSlotPrev[a] = prevStored;
                    mSlotStored[a] = ce;
                    mSlotBeaten[a] = true;   // this session beat the stored best
                    storeNum("ce_slot_" + a.format("%d"), ce);
                    storeNum("ce_stab_" + a.format("%d"), mGpsStab);
                } else {
                    mSlotPrev[a] = prevStored;
                }
                // Vibration: double for auto-end, single-pair for manual end.
                if (Attention has :vibrate) {
                    if (autoEnd) {
                        Attention.vibrate([
                            new Attention.VibeProfile(100, 100),
                            new Attention.VibeProfile(0, 120),
                            new Attention.VibeProfile(100, 100),
                            new Attention.VibeProfile(0, 120),
                            new Attention.VibeProfile(100, 100)
                        ]);
                    } else {
                        Attention.vibrate([
                            new Attention.VibeProfile(100, 100),
                            new Attention.VibeProfile(0, 120),
                            new Attention.VibeProfile(100, 100)
                        ]);
                    }
                }
            }
        }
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

        // altitude (barometric) -- used by HR/alt graph + climb tracking
        var alt = (info != null) ? info.altitude : null;

        // Sample HR + altitude into the graph buckets every 10s.
        updateHrGraph(nowMs, hr, alt);
        // Accumulate computed training effect from HR (API 3.3.0 has no TE field).
        // Skip in simulation mode, where TE is set directly above.
        if (!SIM_MODE) {
            accumulateTe(nowMs, hr);
        }

        // Climb Efficiency (MTB, no power meter): 2 slots (P1/P2).

        // Detect a brand-new session (timer wrapped) and reset in-session slots.
        // mSlotStored is kept purely in-memory — loaded once in initialize(),
        // saved in lockClimb(), never reloaded mid-session to avoid overwriting
        // valid data with stale/null Storage reads.
        if (info != null && info.timerTime != null) {
            var tt = info.timerTime;
            if (tt < mPrevTimer - 10000 && mPrevTimer > 0) {
                for (var i = 0; i < CLIMB_SLOTS; i = i + 1) {
                    mSlotAscent[i] = 0.0f;
                    mSlotHrSum[i] = 0.0f;
                    mSlotHrN[i] = 0;
                    mSlotCe[i] = null;
                    mSlotBeaten[i] = false;
                }
                mClimbActive = false;
                mClimbEndSince = 0;
                mClimbEndGuardMs = 0;
                mLastClimbEndMs = 0;
                mClimbCancelled = false;   // nowa sesja -> pozwól na auto-start
                mAltStart = null;
                mLastBearing = null;        // nowa sesja -> pelen reset GPS bearing
                mLastBearingMs = 0;
                mLastPosDeg = [null, null];
            }
            mPrevTimer = tt;
        }

        // Manual slot REGISTRATION via START/STOP presses. timerState is
        // readable in a data field; every RUNNING<->PAUSED transition = 1 tap.
        // Taps form a SEQUENCE with a true inter-tap gap budget: a gap
        // > CLIMB_TAP_MS since the PREVIOUS tap resets the count. (Not a
        // total window -- 6 taps at realistic ~1.2s spacing span >6s and
        // must still all count.)
        //   4 taps, then no tap for CLIMB_SLOT_WAIT_MS -> register + START P1.
        //      The commit deadline SLIDES with every further tap, so taps
        //      5/6 can still arrive within their own gap budget.
        //   6 taps -> register + START P2 (immediately, no wait).
        //   2 taps while a climb is measuring -> END it (lock CE + END GPS).
        //   4/6 taps ALWAYS override an active (auto or manual) climb:
        //      redefineSlot() invalidates the slot's saved data mid-flight
        //      and restarts it as a fresh manual registration.
        // Starting from timer-stopped, 4/6 taps both end in PAUSED state.
        if (info != null && info.timerState != null) {
            var ts = info.timerState;
            if (mPrevTimerState != null && ts != mPrevTimerState) {
                // Count this tap: reset the sequence on a long gap, else append.
                if (mPauseN == 0 || nowMs - mPauseT[mPauseN - 1] > CLIMB_TAP_MS) {
                    mPauseT[0] = nowMs;
                    mPauseN = 1;
                    mWaitSlotMs = 0;   // long gap abandons any pending P1 commit
                } else if (mPauseN < 6) {
                    mPauseT[mPauseN] = nowMs;
                    mPauseN = mPauseN + 1;
                }

                if (mPauseN >= 6) {
                    // 6 taps ALWAYS registers P2, overriding any active climb
                    // (auto or manual) and invalidating its saved data mid-flight.
                    redefineSlot(1, nowMs);   // register + start P2
                    mPauseN = 0;
                    mWaitSlotMs = 0;
                } else if (mClimbActive) {
                    // 2 taps while measuring -> END the climb (save END GPS).
                    if (mPauseN == 2) {
                        lockClimb(nowMs, false);   // manual end
                        mPauseN = 0;
                        mWaitSlotMs = 0;
                    }
                } else if (mPauseN >= 4) {
                    // 4th/5th tap: P1 candidate; deadline slides per tap so a
                    // 5th/6th tap can still switch the registration to P2.
                    mWaitSlotMs = nowMs;
                }
            }
            mPrevTimerState = ts;
        }
        // Commit P1 once no further tap arrives within CLIMB_SLOT_WAIT_MS.
        // Works whether or not a climb is active: redefineSlot() wipes the
        // slot's accumulated + saved data and (re)starts it, so a manual
        // 4-tap sequence overrides an in-progress auto-started climb.
        if (mWaitSlotMs > 0) {
            if (nowMs - mWaitSlotMs >= CLIMB_SLOT_WAIT_MS) {
                redefineSlot(0, nowMs);   // register P1 (GPS marker + wipe)
                mPauseN = 0;
                mWaitSlotMs = 0;
            }
        }

        var timerOn = (info != null && info.timerState != null &&
                       info.timerState == Activity.TIMER_STATE_ON);
        accumulateClimbSlots(nowMs, hr, alt, timerOn);

        // Refresh what is SHOWN only every 30s. HR, timer, distance, avg speed,
        // gradient and the HR/alt graph are frozen between refreshes; the display
        // keeps the last frame (MIP) and we skip ALL drawing in between to save
        // power. Data underneath (TE, climb, lap) still updates every onUpdate tick.
        var refreshDue = (mLastScreenMs == 0) || ((nowMs - mLastScreenMs) >= SCREEN_REFRESH_MS);
        if (refreshDue) {
            mShownHr = hr;
            mShownTimer = (info != null) ? info.timerTime : null;
            mShownDist = (info != null) ? info.elapsedDistance : null;
            mShownAvgSpeed = (info != null) ? info.averageSpeed : null;
            mShownGrad = mGradPct;
            mLastScreenMs = nowMs;
        }

        // ---- Drawing ----
        // DataField host repaints the field background (white) before every
        // onUpdate, so MIP-persistence / dirty-rectangle tricks do NOT work
        // here -- any area we don't repaint comes back white. We therefore do
        // a FULL redraw every tick (clear to black + paint everything).
        // The 30s snapshot still freezes the *values* (HR/timer/graph/CE) so
        // the displayed numbers don't flicker every second; only the screen
        // repaint is unconditional.
        var w = dc.getWidth();
        var h = dc.getHeight();
        var fullScreen = true;
        var yOff = fullScreen ? 80 : 0;
        var ghAdd = fullScreen ? 40 : 0;

        drawFull(dc, w, h, yOff, ghAdd, info, alt, nowMs);
    }

    // Full redraw: clear screen and paint everything from current values.
    // Called every SCREEN_REFRESH_MS (30s) and on the first tick.
    function drawFull(dc as Dc, w as Number, h as Number, yOff as Number, ghAdd as Number,
                      info as Activity.Info or Null, alt as Float or Null, nowMs as Number) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        // ---- Time (left) + distance (right), white ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(10, 1 + yOff - 10, Graphics.FONT_SMALL, fmtTimer(mShownTimer), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(w - 10, 1 + yOff - 10, Graphics.FONT_SMALL, fmtDistance(mShownDist), Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- Activity state marker under the timer ----
        var tState = (info != null) ? info.timerState : null;
        drawStateMarker(dc, w, h, yOff, tState);

        // ---- Training effect indicators (aerobic / anaerobic) ----
        var teY = yOff - 40;
        if (teY < 0) { teY = 0; }
        var aerobic = (mAerobicTe > 0.0) ? mAerobicTe : null;
        var anaerobic = (mAnaerobicTe > 0.0) ? mAnaerobicTe : null;
        var gw = GRAPH_BUCKETS * GRAPH_SHIFT_PX;
        var left = ((w - gw) / 2).toNumber();
        var aerLit = (aerobic != null) ? (aerobic + 0.5).toNumber() : 0;
        if (aerLit > TE_SEGS) { aerLit = TE_SEGS; }
        var aneLit = (anaerobic != null) ? (anaerobic + 0.5).toNumber() : 0;
        if (aneLit > TE_SEGS) { aneLit = TE_SEGS; }

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left, teY, Graphics.FONT_TINY, "aer " + fmt1(aerobic), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(left + gw, teY, Graphics.FONT_TINY, "ane " + fmt1(anaerobic), Graphics.TEXT_JUSTIFY_RIGHT);
        drawTePair(dc, w, h, left, gw, teY, aerLit, aneLit);

        // ---- Current HR (frozen snapshot) ----
        dc.setColor(0xFFA0A0, Graphics.COLOR_TRANSPARENT);
        var hrStr = (mShownHr != null) ? mShownHr.format("%d") : "--";
        dc.drawText(w / 2, 10 + yOff, Graphics.FONT_LARGE, hrStr, Graphics.TEXT_JUSTIFY_CENTER);
        var hrW = dc.getTextWidthInPixels(hrStr, Graphics.FONT_LARGE);
        var heartX = (w / 2) - (hrW / 2).toNumber() - 18;
        var heartY = (mFontLargeH / 2).toNumber() + 10 + yOff;
        drawHeart(dc, heartX, heartY, 8);

        // ---- Average speed + gradient (frozen snapshots) ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w - 6, 13 + yOff, Graphics.FONT_XTINY, "avg " + fmtSpeed(mShownAvgSpeed), Graphics.TEXT_JUSTIFY_RIGHT);
        var xtinyH = mFontXtinyH;
        var gradStr = (mShownGrad >= CLIMB_START_GRAD) ? " ^" + mShownGrad.format("%d") + "%" : "";
        dc.drawText(w - 6, 13 + yOff + xtinyH, Graphics.FONT_XTINY, "grad" + gradStr, Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- Bottom: Climb Efficiency (P1 / live / P2) ----
        var medH = mFontMedH;
        var a = mSlotArmed;
        var storedT = mStoredT;
        var beaten = mBeaten;
        for (var s = 0; s < CLIMB_SLOTS; s = s + 1) {
            beaten[s] = mSlotBeaten[s];
            if (mSlotCe[s] != null) {
                var ar = "";
                if (mSlotPrev[s] != null && mSlotCe[s] > mSlotPrev[s] + 0.05) { ar = "^"; }
                else if (mSlotPrev[s] != null && mSlotCe[s] < mSlotPrev[s] - 0.05) { ar = "v"; }
                storedT[s] = (mSlotCe[s] * 100.0).toFloat().format("%.1f") + ar;
                if (mSlotStored[s] != null && mSlotCe[s] > mSlotStored[s].toFloat()) {
                    beaten[s] = true;
                }
            } else if (mSlotStored[s] != null) {
                storedT[s] = (mSlotStored[s] * 100.0).toFloat().format("%.1f");
            } else {
                storedT[s] = "--";
            }
        }
        var centerT = computeCenterT(nowMs, a);
        var col0 = slotColor(0, beaten[0]);
        var col1 = slotColor(1, beaten[1]);

        dc.setColor(col0, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 4, h - medH - 22, Graphics.FONT_TINY, "1: " + storedT[0], Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h - medH - 22, Graphics.FONT_MEDIUM, centerT, Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(col1, Graphics.COLOR_TRANSPARENT);
        dc.drawText((3 * w) / 4, h - medH - 22, Graphics.FONT_TINY, "2: " + storedT[1], Graphics.TEXT_JUSTIFY_CENTER);

        // ---- Wall clock ----
        var mom = Time.now();
        var ginfo = Time.Gregorian.info(mom, Time.FORMAT_SHORT);
        var clkStr = (ginfo.hour as Number).format("%02d") + ":" + (ginfo.min as Number).format("%02d");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h - 12, Graphics.FONT_XTINY, clkStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // ---- GPS stability label ----
        var stabColor = gpsStabColor(alt);
        dc.setColor(stabColor, Graphics.COLOR_TRANSPARENT);
        var gpsY = (10 + yOff) - 3 - mFontSmallH;
        if (gpsY < 0) { gpsY = 0; }
        dc.drawText(w / 2, gpsY, Graphics.FONT_XTINY, "GPS", Graphics.TEXT_JUSTIFY_CENTER);

        // ---- HR bar graph ----
        var gh = ((42 + ghAdd) * 0.7).toNumber();
        var top = (50 + yOff).toNumber();
        drawHrGraph(dc, w, h, top, gh);
    }

    // Draw the activity-state marker (red square = paused, green triangle = on).
    // Triangle is drawn with horizontal scanlines (fillRectangle) instead of
    // fillPolygon to avoid per-tick array allocation on the 32 KB data-field
    // heap.
    function drawStateMarker(dc as Dc, w as Number, h as Number, yOff as Number, tState as Number or Null) as Void {
        var box = 14;
        var sy = 2 + mFontSmallH + yOff - 8;
        if (tState == Activity.TIMER_STATE_PAUSED) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(6, sy, box, box);
        } else if (tState == Activity.TIMER_STATE_ON) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            var x0 = 6;
            var yTop = sy;
            var yBot = sy + box;
            var xTip = 6 + box;
            var yMid = sy + (box / 2).toNumber();
            // Right triangle: left edge vertical at x0 from yTop..yBot,
            // tip at (xTip, yMid). Width per scanline grows then shrinks.
            for (var y = yTop; y < yBot; y = y + 1) {
                var halfH = (y < yMid) ? (y - yTop) : (yBot - 1 - y);
                if (halfH < 0) { halfH = 0; }
                var width = ((halfH * (xTip - x0)) / ((box / 2).toFloat())).toNumber();
                if (width > 0) {
                    dc.fillRectangle(x0, y, width, 1);
                }
            }
        }
    }

    // Live center CE text ("~" while a climb is active, "---" otherwise).
    function computeCenterT(nowMs as Number, a as Number) as String {
        if (!mClimbActive) { return "---"; }
        var wMin = (nowMs - mClimbStartMs) / 60000.0;
        if (wMin > 0.0 && mSlotHrN[a] > 0 && mSlotAscent[a] > 0.0) {
            var vam = mSlotAscent[a] / wMin;
            var aHr = mSlotHrSum[a] / mSlotHrN[a].toFloat();
            if (aHr > 0.0) {
                return ((vam / aHr) * 100.0).toFloat().format("%.1f") + "~";
            }
        }
        return "---";
    }

    // Slot label color: YELLOW for the profile being initialized/active,
    // GREEN if its CE beat the stored best, WHITE otherwise.
    function slotColor(s as Number, beaten as Boolean) as Number {
        if (mWaitSlotMs > 0 && s == 0) { return Graphics.COLOR_YELLOW; }
        if (mClimbActive && mSlotArmed == s) { return Graphics.COLOR_YELLOW; }
        if (beaten) { return Graphics.COLOR_GREEN; }
        return Graphics.COLOR_WHITE;
    }

    // GPS stability label color from the current altitude/GPS-stab state.
    function gpsStabColor(alt as Float or Null) as Number {
        if (alt == null) { return Graphics.COLOR_DK_GRAY; }
        if (mGpsStab == 1) { return Graphics.COLOR_YELLOW; }
        if (mGpsStab == 2) { return Graphics.COLOR_RED; }
        return Graphics.COLOR_GREEN;
    }

    // Small filled red heart centered at (cx, cy), where s is the half-width.
    // Bottom triangle drawn with scanlines (fillRectangle) to avoid per-tick
    // fillPolygon array allocation.
    function drawHeart(dc as Dc, cx as Number, cy as Number, s as Number) as Void {
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        var r = (s / 2).toNumber();
        if (r < 2) { r = 2; }
        var topY = cy - (r / 2).toNumber();
        // Two lobes.
        dc.fillCircle(cx - r, topY, r);
        dc.fillCircle(cx + r, topY, r);
        // Bottom point: triangle (cx-2r, topY) -> (cx+2r, topY) -> (cx, cy+s).
        var yT = topY;
        var yB = cy + s;
        var halfW = 2 * r;   // half width at the top (xR - xL = 4r, half = 2r)
        for (var y = yT; y < yB; y = y + 1) {
            var frac = (y - yT).toFloat() / (yB - yT).toFloat();
            var w = (halfW * (1.0 - frac)).toNumber();
            if (w > 0) {
                dc.fillRectangle(cx - w, y, (2 * w), 1);
            }
        }
    }

    function drawHrGraph(dc as Dc, w as Number, h as Number, top as Number, height as Number) as Void {
        // Bars are GRAPH_SHIFT_PX px wide; the whole plot steps left GRAPH_SHIFT_PX
        // every 30s (one bucket). Graph is painted straight from the live buckets
        // (only redrawn during the 30s full refresh), so no snapshot copy is needed.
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
            var v = mHrBuckets[i];
            if (v != null && v > 0) {
                if (v > maxV) { maxV = v; }
                if (v < minV) { minV = v; }
            }
        }
        if (maxV == 0) { maxV = 190; }
        if (minV == 999) { minV = 60; }
        var range = maxV - minV;
        if (range <= 0) { range = 1; }

        // Zone-colored bars.
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            var v = mHrBuckets[i];
            if (v == null || v <= 0) { continue; }
            var x = left + (i * barW);
            var norm = (v - minV).toFloat() / range.toFloat();
            var barH = (norm * (gh - 1)).toNumber();
            if (barH < 1) { barH = 1; }
            dc.setColor(zoneColor(zoneForHr(v)), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x, top + gh - barH, barW, barH);
        }

        // Altitude line overlay, scaled independently to fill the Y axis.
        // Same time axis as HR (one point per 10s bucket).
        // Drawn incrementally (prevX/prevY scalars) instead of buffering all
        // points in an array, to avoid the large per-tick / persistent buffer
        // that fragmented the FR245 data-field heap.
        var altMax = 0.0f;
        var altMin = 99999.0f;
        var haveAlt = false;
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            var av = mAltBuckets[i];
            if (av != null && av > 0.0) {
                haveAlt = true;
                if (av > altMax) { altMax = av; }
                if (av < altMin) { altMin = av; }
            }
        }
        if (haveAlt) {
            var altRange = altMax - altMin;
            if (altRange <= 0.0) { altRange = 1.0; }
            var prevX = 0;
            var prevY = 0;
            var havePrev = false;
            for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
                var av = mAltBuckets[i];
                if (av == null || av <= 0.0) { continue; }
                var x = left + (i * barW) + (barW / 2);
                var norm = (av - altMin) / altRange;
                var y = (top + gh - 1 - (norm * (gh - 2))).toNumber();
                if (havePrev) {
                    // 4px-thick line: three orange pixels + black shadow below.
                    dc.setColor(Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(prevX, prevY - 1, x, y - 1);
                    dc.drawLine(prevX, prevY, x, y);
                    dc.drawLine(prevX, prevY + 1, x, y + 1);
                    dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(prevX, prevY + 2, x, y + 2);
                }
                prevX = x;
                prevY = y;
                havePrev = true;
            }
        }
        // (max-HR number removed per req 2)
    }
}
