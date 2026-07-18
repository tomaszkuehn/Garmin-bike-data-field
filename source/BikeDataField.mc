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

    // ---- State ------------------------------------------------------------
    var mHrBuckets as Array<BikeDataField or Number or Null>;  // max HR per 10s bucket
    var mBucketStartMs as Number;
    var mLastBucketFlushMs as Number;
    var mMaxHr as Number;              // max HR for zone coloring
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

    // ---- Drawing ----------------------------------------------------------
    function onUpdate(dc as Dc) as Void {
        var nowMs = System.getTimer();

        var info = Activity.getActivityInfo();
        var hr = (info != null) ? info.currentHeartRate : null;

        // Sample HR into the graph buckets every 10s (handled inside updateHrGraph).
        updateHrGraph(nowMs, hr);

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

        // ---- Time (left) + distance (right), white ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(6, 1, Graphics.FONT_SMALL, fmtTimer(info != null ? info.timerTime : null), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(w - 6, 1, Graphics.FONT_SMALL, fmtDistance(info != null ? info.elapsedDistance : null), Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- Activity state marker under the timer (req 4) ----
        // red square = paused, green triangle = in progress
        var tState = (info != null) ? info.timerState : null;
        var box = 14;  // square side == approx time text height
        // Lower the marker by half the time-font height below the time row.
        var sy = 2 + mFontSmallH;
        if (tState == Activity.TIMER_STATE_PAUSED) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(6, sy, box, box);
        } else if (tState == Activity.TIMER_STATE_ON) {
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon([[6, sy], [6, sy + box], [6 + box, sy + (box / 2).toNumber()]]);
        }

        // ---- Current HR, top-aligned with time, +10% (uses largest font),
        //      bright near-white with a slight red tint (req 1) ----
        dc.setColor(0xFFA0A0, Graphics.COLOR_TRANSPARENT);
        var hrStr = (mShownHr != null) ? mShownHr.format("%d") : "--";
        dc.drawText(w / 2, 0, Graphics.FONT_LARGE, hrStr, Graphics.TEXT_JUSTIFY_CENTER);
        // Small red heart just after the HR number.
        var hrW = dc.getTextWidthInPixels(hrStr, Graphics.FONT_LARGE);
        var heartX = (w / 2) - (hrW / 2).toNumber() - 18;
        var heartY = (mFontLargeH / 2).toNumber();
        drawHeart(dc, heartX, heartY, 8);

        // ---- Average speed only, in place of the old speed (req 3) ----
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w - 6, 23, Graphics.FONT_XTINY, "avg " + fmtSpeed(info != null ? info.averageSpeed : null), Graphics.TEXT_JUSTIFY_RIGHT);

        // ---- HR bar graph: last 10 min, 2x tall, centered, zone-colored bars (req 2) ----
        var gh = 42;                              // 2x the previous height (60 -> 120)
        //var top = ((h - gh) / 2).toNumber();       // vertically centered on the screen
        var top = (40).toNumber();
        drawHrGraph(dc, w, h, top, gh);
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
