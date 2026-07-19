import Toybox.Activity;
import Toybox.Graphics;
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
    const HR_REST            = 60;     // resting HR (API 3.3 exposes no UserProfile); adjust to yours
    const TE_MAX             = 5.0;    // training-effect scale ceiling for bar length
    const AER_K              = 0.001;  // aerobic TE calibration factor (raw TRIMP -> TE)
    const ANE_K              = 0.0015; // anaerobic TE calibration factor
    const TE_SEGS            = 6;      // number of segments in the TE bar indicators
    const TE_BAR_H_MIN       = 4;      // height of the shortest (1st) segment (px)
    const TE_BAR_H_MAX       = 12;     // height of the tallest (6th) segment = 3x
    const TE_OFF             = 0x66555555; // dim color for inactive segments
    const SIM_MODE            = true;  // simulation mode: TE/HR ramp to max in 5 min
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
    var mFontSmallH as Number;         // cached FONT_SMALL height
    var mFontLargeH as Number;         // cached FONT_LARGE height

    function initialize() {
        DataField.initialize();
        mHrBuckets = new [GRAPH_BUCKETS];
        for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
            mHrBuckets[i] = 0;
        }
        mBucketStartMs = 0;
        mLastBucketFlushMs = 0;
        mMaxHr = 190;   // API 3.3 does not expose UserProfile max HR; adjust to yours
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
        mFontSmallH = Graphics.getFontHeight(Graphics.FONT_SMALL);
        mFontLargeH = Graphics.getFontHeight(Graphics.FONT_LARGE);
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

        // Refresh what is SHOWN (HR number + graph) only every 30s. The value is
        // frozen between refreshes so the display updates once per 30s while data
        // keeps being sampled every 10s underneath.
        if (mLastScreenMs == 0 || (nowMs - mLastScreenMs) >= SCREEN_REFRESH_MS) {
            mShownHr = hr;
            for (var i = 0; i < GRAPH_BUCKETS; i = i + 1) {
                mShownBuckets[i] = mHrBuckets[i];
            }
            mLastScreenMs = nowMs;
        }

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
        dc.drawText(10, 1 + yOff-10, Graphics.FONT_SMALL, fmtTimer(info != null ? info.timerTime : null), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(w - 10, 1 + yOff-10, Graphics.FONT_SMALL, fmtDistance(info != null ? info.elapsedDistance : null), Graphics.TEXT_JUSTIFY_RIGHT);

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

        // ---- HR bar graph: last 10 min, zone-colored bars (req 2) ----
        var gh = ((42 + ghAdd) * 0.7).toNumber();   // 15% shorter
        var top = (50 + yOff).toNumber();         // shifted down on full screen
        drawHrGraph(dc, w, h, top, gh);

        // ---- Full-screen extra: large white clock at the bottom ----
        if (fullScreen) {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h - mFontLargeH - 6, Graphics.FONT_LARGE, fmtClock(), Graphics.TEXT_JUSTIFY_CENTER);
        }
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
