param(
    [switch]$ValidateOnly,
    [switch]$RenderPreview,
    [string]$PreviewState,
    [string]$PreviewOutput,
    [string]$Language
)
$ErrorActionPreference = 'Stop'
$runtime = Join-Path (Split-Path -Parent $PSScriptRoot) 'data'
$env:TEMP = Join-Path $runtime 'temp'
$env:TMP = $env:TEMP
$env:PYTHONDONTWRITEBYTECODE = '1'
[void][IO.Directory]::CreateDirectory($runtime)
trap {
    ($_ | Out-String) | Set-Content -LiteralPath (Join-Path $runtime 'overlay-error.txt') -Encoding UTF8
    exit 1
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, UIAutomationClient, UIAutomationTypes
Add-Type -ReferencedAssemblies WindowsBase, PresentationCore, PresentationFramework, System.Xaml, UIAutomationClient, UIAutomationTypes -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace ContextMeter {
    public class ContextRing : FrameworkElement {
        private double percent = double.NaN;
        private bool isDark = false;
        public double Percent { get { return percent; } set { percent = value; InvalidateVisual(); } }
        public bool IsDark { get { return isDark; } set { isDark = value; InvalidateVisual(); } }

        protected override void OnRender(DrawingContext dc) {
            double size = Math.Min(ActualWidth, ActualHeight);
            if (size <= 2) return;
            double stroke = 2.3;
            double radius = Math.Max(1, size / 2.0 - stroke / 2.0 - 0.5);
            Point center = new Point(ActualWidth / 2.0, ActualHeight / 2.0);
            Color track = isDark ? Color.FromRgb(63, 63, 70) : Color.FromRgb(226, 228, 233);
            dc.DrawEllipse(null, new Pen(new SolidColorBrush(track), stroke), center, radius, radius);
            if (double.IsNaN(percent) || percent <= 0) return;
            double fraction = Math.Min(percent, 99.999) / 100.0;
            Color fg;
            if (percent >= 92) fg = Color.FromRgb(220, 38, 38);
            else if (percent >= 80) fg = Color.FromRgb(217, 119, 6);
            else fg = isDark ? Color.FromRgb(185, 190, 200) : Color.FromRgb(95, 99, 104);
            var pen = new Pen(new SolidColorBrush(fg), stroke) {
                StartLineCap = PenLineCap.Round,
                EndLineCap = PenLineCap.Round
            };
            if (percent >= 99.9) {
                dc.DrawEllipse(null, pen, center, radius, radius);
                return;
            }
            double angle = fraction * 2.0 * Math.PI - Math.PI / 2.0;
            var geometry = new StreamGeometry();
            using (var ctx = geometry.Open()) {
                ctx.BeginFigure(new Point(center.X, center.Y - radius), false, false);
                ctx.ArcTo(
                    new Point(center.X + radius * Math.Cos(angle), center.Y + radius * Math.Sin(angle)),
                    new Size(radius, radius),
                    0,
                    fraction > 0.5,
                    SweepDirection.Clockwise,
                    true,
                    false
                );
            }
            dc.DrawGeometry(null, pen, geometry);
        }
    }

    public class SpeedGaugeIcon : FrameworkElement {
        private bool active = false;
        private bool isDark = false;
        public bool Active { get { return active; } set { active = value; InvalidateVisual(); } }
        public bool IsDark { get { return isDark; } set { isDark = value; InvalidateVisual(); } }

        protected override void OnRender(DrawingContext dc) {
            double size = Math.Min(ActualWidth, ActualHeight);
            if (size <= 2) return;
            double cx = ActualWidth / 2.0;
            double cy = ActualHeight / 2.0;
            double rOuter = size / 2.0 - 1.1;
            Color outerCol = active
                ? (isDark ? Color.FromRgb(102, 187, 106) : Color.FromRgb(74, 142, 56))
                : Color.FromRgb(156, 163, 175);
            Color innerCol = active
                ? (isDark ? Color.FromRgb(56, 98, 60) : Color.FromRgb(183, 223, 172))
                : (isDark ? Color.FromRgb(75, 85, 99) : Color.FromRgb(220, 224, 230));
            Color needleCol = active
                ? (isDark ? Color.FromRgb(129, 199, 132) : Color.FromRgb(61, 122, 46))
                : Color.FromRgb(156, 163, 175);

            dc.DrawEllipse(null, new Pen(new SolidColorBrush(outerCol), 1.75), new Point(cx, cy), rOuter, rOuter);

            // Inner soft upper dome arc (160 deg -> 270 deg -> 20 deg clockwise = 220 deg)
            double rInner = rOuter - 2.7;
            double aStart = 160.0 * Math.PI / 180.0;
            double aEnd = 20.0 * Math.PI / 180.0;
            Point pStart = new Point(cx + rInner * Math.Cos(aStart), cy + rInner * Math.Sin(aStart));
            Point pEnd = new Point(cx + rInner * Math.Cos(aEnd), cy + rInner * Math.Sin(aEnd));
            var arcGeo = new StreamGeometry();
            using (var ctx = arcGeo.Open()) {
                ctx.BeginFigure(pStart, false, false);
                ctx.ArcTo(pEnd, new Size(rInner, rInner), 0, true, SweepDirection.Clockwise, true, false);
            }
            var arcPen = new Pen(new SolidColorBrush(innerCol), 1.5) {
                StartLineCap = PenLineCap.Round,
                EndLineCap = PenLineCap.Round
            };
            dc.DrawGeometry(null, arcPen, arcGeo);

            // Center dot and angled needle pointing upper-right
            double dotY = cy + 0.9;
            dc.DrawEllipse(new SolidColorBrush(needleCol), null, new Point(cx, dotY), 1.35, 1.35);
            double needleLen = rInner - 0.35;
            double nAngle = -28.0 * Math.PI / 180.0;
            Point nTip = new Point(cx + needleLen * Math.Cos(nAngle), dotY + needleLen * Math.Sin(nAngle));
            var needlePen = new Pen(new SolidColorBrush(needleCol), 1.6) {
                StartLineCap = PenLineCap.Round,
                EndLineCap = PenLineCap.Round
            };
            dc.DrawLine(needlePen, new Point(cx, dotY), nTip);
        }
    }

    public class QuotaRingIcon : FrameworkElement {
        private double percent = double.NaN;
        private bool isDark = false;
        public double Percent { get { return percent; } set { percent = value; InvalidateVisual(); } }
        public bool IsDark { get { return isDark; } set { isDark = value; InvalidateVisual(); } }

        protected override void OnRender(DrawingContext dc) {
            double size = Math.Min(ActualWidth, ActualHeight);
            if (size <= 2) return;
            double stroke = 2.2;
            double radius = Math.Max(1, size / 2.0 - stroke / 2.0 - 0.5);
            Point center = new Point(ActualWidth / 2.0, ActualHeight / 2.0);
            Color fg;
            Color track;
            if (double.IsNaN(percent)) {
                fg = Color.FromRgb(156, 163, 175);
                track = isDark ? Color.FromRgb(63, 63, 70) : Color.FromRgb(229, 231, 235);
            } else if (percent >= 50) {
                fg = isDark ? Color.FromRgb(102, 187, 106) : Color.FromRgb(61, 139, 55);
                track = isDark ? Color.FromRgb(42, 68, 45) : Color.FromRgb(226, 240, 222);
            } else if (percent >= 20) {
                fg = isDark ? Color.FromRgb(234, 179, 8) : Color.FromRgb(176, 125, 10);
                track = isDark ? Color.FromRgb(74, 62, 34) : Color.FromRgb(239, 230, 206);
            } else {
                fg = isDark ? Color.FromRgb(248, 113, 113) : Color.FromRgb(204, 51, 51);
                track = isDark ? Color.FromRgb(82, 42, 42) : Color.FromRgb(246, 220, 220);
            }

            dc.DrawEllipse(null, new Pen(new SolidColorBrush(track), stroke), center, radius, radius);

            if (!double.IsNaN(percent) && percent > 0) {
                var pen = new Pen(new SolidColorBrush(fg), stroke) {
                    StartLineCap = PenLineCap.Round,
                    EndLineCap = PenLineCap.Round
                };
                if (percent >= 99.9) {
                    dc.DrawEllipse(null, pen, center, radius, radius);
                } else {
                    double fraction = Math.Min(percent, 99.999) / 100.0;
                    double angle = fraction * 2.0 * Math.PI - Math.PI / 2.0;
                    var geometry = new StreamGeometry();
                    using (var ctx = geometry.Open()) {
                        ctx.BeginFigure(new Point(center.X, center.Y - radius), false, false);
                        ctx.ArcTo(
                            new Point(center.X + radius * Math.Cos(angle), center.Y + radius * Math.Sin(angle)),
                            new Size(radius, radius),
                            0,
                            fraction > 0.5,
                            SweepDirection.Clockwise,
                            true,
                            false
                        );
                    }
                    dc.DrawGeometry(null, pen, geometry);
                }
            }

            // Crisp vector lightning bolt in center
            double s = size / 16.0;
            var bolt = new StreamGeometry();
            using (var ctx = bolt.Open()) {
                ctx.BeginFigure(new Point(center.X + 0.55 * s, center.Y - 3.6 * s), true, true);
                ctx.LineTo(new Point(center.X - 2.35 * s, center.Y + 0.45 * s), true, false);
                ctx.LineTo(new Point(center.X - 0.15 * s, center.Y + 0.45 * s), true, false);
                ctx.LineTo(new Point(center.X - 0.65 * s, center.Y + 3.6 * s), true, false);
                ctx.LineTo(new Point(center.X + 2.35 * s, center.Y - 0.5 * s), true, false);
                ctx.LineTo(new Point(center.X + 0.15 * s, center.Y - 0.5 * s), true, false);
            }
            dc.DrawGeometry(new SolidColorBrush(fg), null, bolt);
        }
    }

    public class ThroughputChart : FrameworkElement {
        private double[] speeds = new double[0];
        private double[] caches = new double[0];
        private double[] prevSpeeds = new double[0];
        private double[] prevCaches = new double[0];
        private double avgSpeed = double.NaN;
        private double prevAvgSpeed = double.NaN;
        private bool isDark = false;
        private bool isRunning = false;
        private bool isPopupVisible = false;
        private string emptyText = "";
        private string chartFontFamily = "Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI";

        private int hoverIndex = -1;
        private double hoverDisplayX = double.NaN;
        private bool hoverGlideActive = false;

        private double morphT = 1.0;
        private long morphStartMs = 0;
        private double revealT = 1.0;
        private long revealStartMs = 0;
        private double pulsePhase = 0.0;
        private long lastPulseMs = 0;

        private readonly DispatcherTimer animTimer;
        public Action<int> OnHoverChanged;

        public bool IsDark { get { return isDark; } set { isDark = value; InvalidateVisual(); } }
        public string EmptyText { get { return emptyText; } set { emptyText = value ?? ""; InvalidateVisual(); } }
        public string ChartFontFamily {
            get { return chartFontFamily; }
            set {
                if (!string.IsNullOrEmpty(value) && chartFontFamily != value) {
                    chartFontFamily = value;
                    InvalidateVisual();
                }
            }
        }
        public int HoverIndex { get { return hoverIndex; } }
        public bool IsRunning {
            get { return isRunning; }
            set {
                if (isRunning != value) {
                    isRunning = value;
                    if (isRunning) lastPulseMs = NowMs();
                    UpdateAnimTimerState();
                    InvalidateVisual();
                }
            }
        }

        public ThroughputChart() {
            Cursor = Cursors.Hand;
            SnapsToDevicePixels = true;
            animTimer = new DispatcherTimer(DispatcherPriority.Render);
            animTimer.Interval = TimeSpan.FromMilliseconds(16);
            animTimer.Tick += OnAnimTick;
        }

        private static long NowMs() {
            return DateTime.UtcNow.Ticks / TimeSpan.TicksPerMillisecond;
        }

        private static double EaseOutCubic(double t) {
            if (t <= 0.0) return 0.0;
            if (t >= 1.0) return 1.0;
            double inv = 1.0 - t;
            return 1.0 - inv * inv * inv;
        }

        private static bool ArraysEqual(double[] a, double[] b) {
            if (a == null && b == null) return true;
            if (a == null || b == null || a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++) {
                if (Math.Abs(a[i] - b[i]) > 1e-6) return false;
            }
            return true;
        }

        private static double[] Resample(double[] src, int targetLen) {
            if (targetLen <= 0) return new double[0];
            double[] dst = new double[targetLen];
            if (src == null || src.Length == 0) return dst;
            if (src.Length == 1 || targetLen == 1) {
                for (int i = 0; i < targetLen; i++) dst[i] = src[src.Length - 1];
                return dst;
            }
            if (src.Length == targetLen) {
                Array.Copy(src, dst, targetLen);
                return dst;
            }
            for (int i = 0; i < targetLen; i++) {
                double pos = (double)i * (src.Length - 1.0) / (targetLen - 1.0);
                int lo = (int)Math.Floor(pos);
                int hi = Math.Min(src.Length - 1, lo + 1);
                double frac = pos - lo;
                dst[i] = src[lo] + (src[hi] - src[lo]) * frac;
            }
            return dst;
        }

        private double[] GetDisplayedArray(double[] fromArr, double[] toArr, double easedT) {
            if (easedT >= 0.999 || fromArr == null || fromArr.Length != toArr.Length) {
                return toArr;
            }
            double[] res = new double[toArr.Length];
            for (int i = 0; i < toArr.Length; i++) {
                res[i] = fromArr[i] + (toArr[i] - fromArr[i]) * easedT;
            }
            return res;
        }

        public void SetData(double[] speedValues, double[] cacheValues, double meanSpeed) {
            SetData(speedValues, cacheValues, meanSpeed, false);
        }

        public void SetData(double[] speedValues, double[] cacheValues, double meanSpeed, bool animate) {
            double[] newSpeeds = speedValues ?? new double[0];
            double[] newCaches = cacheValues ?? new double[0];
            bool avgSame = (double.IsNaN(avgSpeed) && double.IsNaN(meanSpeed)) || Math.Abs(avgSpeed - meanSpeed) <= 1e-6;
            if (ArraysEqual(speeds, newSpeeds) && ArraysEqual(caches, newCaches) && avgSame) {
                return;
            }

            if (animate && isPopupVisible && speeds.Length > 0 && newSpeeds.Length > 0) {
                double easedNow = EaseOutCubic(morphT);
                double[] curSpeeds = GetDisplayedArray(prevSpeeds, speeds, easedNow);
                double[] curCaches = GetDisplayedArray(prevCaches, caches, easedNow);
                prevSpeeds = Resample(curSpeeds, newSpeeds.Length);
                prevCaches = Resample(curCaches, newCaches.Length);
                prevAvgSpeed = double.IsNaN(avgSpeed) ? meanSpeed : (double.IsNaN(prevAvgSpeed) ? avgSpeed : (prevAvgSpeed + (avgSpeed - prevAvgSpeed) * easedNow));
                morphT = 0.0;
                morphStartMs = NowMs();
            } else {
                prevSpeeds = new double[0];
                prevCaches = new double[0];
                prevAvgSpeed = meanSpeed;
                morphT = 1.0;
            }

            speeds = newSpeeds;
            caches = newCaches;
            avgSpeed = meanSpeed;

            if (hoverIndex >= speeds.Length) {
                hoverIndex = speeds.Length - 1;
                if (OnHoverChanged != null) OnHoverChanged(hoverIndex);
            }
            UpdateAnimTimerState();
            InvalidateVisual();
        }

        public void SetPopupVisible(bool visible) {
            isPopupVisible = visible;
            if (!visible) {
                bool changed = (hoverIndex != -1);
                hoverIndex = -1;
                hoverGlideActive = false;
                hoverDisplayX = double.NaN;
                revealT = 1.0;
                morphT = 1.0;
                animTimer.Stop();
                if (changed && OnHoverChanged != null) OnHoverChanged(-1);
            } else {
                lastPulseMs = NowMs();
                UpdateAnimTimerState();
            }
            InvalidateVisual();
        }

        public void PlayReveal() {
            if (speeds.Length == 0) return;
            revealT = 0.0;
            revealStartMs = NowMs();
            UpdateAnimTimerState();
            InvalidateVisual();
        }

        public void SetHoverIndexForPreview(int idx) {
            if (speeds.Length == 0) {
                hoverIndex = -1;
            } else if (idx < 0) {
                hoverIndex = -1;
            } else {
                hoverIndex = Math.Min(speeds.Length - 1, idx);
            }
            hoverGlideActive = false;
            hoverDisplayX = double.NaN;
            revealT = 1.0;
            morphT = 1.0;
            InvalidateVisual();
        }

        public void StopAnimations() {
            animTimer.Stop();
        }

        private void EnsureAnimTimer(bool highFreq) {
            TimeSpan desired = TimeSpan.FromMilliseconds(highFreq ? 16 : 50);
            if (animTimer.Interval != desired) animTimer.Interval = desired;
            if (!animTimer.IsEnabled) animTimer.Start();
        }

        private void UpdateAnimTimerState() {
            bool needHighFreq = (morphT < 1.0) || (revealT < 1.0) || hoverGlideActive;
            bool needPulse = isPopupVisible && isRunning && hoverIndex < 0 && speeds.Length > 0;
            if (needHighFreq) {
                EnsureAnimTimer(true);
            } else if (needPulse) {
                EnsureAnimTimer(false);
            } else {
                animTimer.Stop();
            }
        }

        private double GetPointX(int idx, int count, double w) {
            double padX = 6.0;
            double plotW = Math.Max(1.0, w - padX * 2.0);
            return count <= 1 ? (padX + plotW * 0.5) : (padX + plotW * idx / (count - 1.0));
        }

        protected override void OnMouseMove(MouseEventArgs e) {
            base.OnMouseMove(e);
            if (speeds.Length == 0) return;
            Point pos = e.GetPosition(this);
            double padX = 6.0;
            double plotW = Math.Max(1.0, ActualWidth - padX * 2.0);
            int idx;
            if (speeds.Length == 1) {
                idx = 0;
            } else {
                double frac = (pos.X - padX) / plotW;
                if (frac < 0.0) frac = 0.0;
                if (frac > 1.0) frac = 1.0;
                idx = (int)Math.Round(frac * (speeds.Length - 1.0));
                if (idx < 0) idx = 0;
                if (idx >= speeds.Length) idx = speeds.Length - 1;
            }
            if (idx != hoverIndex) {
                hoverIndex = idx;
                double targetX = GetPointX(idx, speeds.Length, ActualWidth);
                if (double.IsNaN(hoverDisplayX)) {
                    hoverDisplayX = targetX;
                    hoverGlideActive = false;
                } else {
                    hoverGlideActive = true;
                }
                UpdateAnimTimerState();
                if (OnHoverChanged != null) OnHoverChanged(hoverIndex);
                InvalidateVisual();
            }
        }

        protected override void OnMouseLeave(MouseEventArgs e) {
            base.OnMouseLeave(e);
            if (hoverIndex != -1) {
                hoverIndex = -1;
                hoverGlideActive = false;
                hoverDisplayX = double.NaN;
                UpdateAnimTimerState();
                if (OnHoverChanged != null) OnHoverChanged(-1);
                InvalidateVisual();
            }
        }

        private void OnAnimTick(object sender, EventArgs e) {
            long now = NowMs();
            bool needRedraw = false;

            if (morphT < 1.0) {
                morphT = Math.Min(1.0, (now - morphStartMs) / 220.0);
                needRedraw = true;
            }
            if (revealT < 1.0) {
                revealT = Math.Min(1.0, (now - revealStartMs) / 220.0);
                needRedraw = true;
            }
            if (hoverGlideActive && hoverIndex >= 0 && speeds.Length > 0) {
                double targetX = GetPointX(hoverIndex, speeds.Length, ActualWidth);
                if (double.IsNaN(hoverDisplayX) || Math.Abs(targetX - hoverDisplayX) < 0.5) {
                    hoverDisplayX = targetX;
                    hoverGlideActive = false;
                } else {
                    hoverDisplayX += (targetX - hoverDisplayX) * 0.38;
                }
                needRedraw = true;
            }
            if (isPopupVisible && isRunning && hoverIndex < 0 && speeds.Length > 0) {
                double dt = lastPulseMs > 0 ? Math.Max(0.0, Math.Min(200.0, (now - lastPulseMs))) : 50.0;
                lastPulseMs = now;
                pulsePhase = (pulsePhase + dt / 1600.0) % 1.0;
                needRedraw = true;
            }

            UpdateAnimTimerState();
            if (needRedraw) InvalidateVisual();
        }

        private static StreamGeometry BuildSmoothPath(List<Point> pts, bool closeToBottom, double bottomY) {
            var geo = new StreamGeometry();
            if (pts.Count == 0) return geo;
            using (var ctx = geo.Open()) {
                if (closeToBottom) {
                    ctx.BeginFigure(new Point(pts[0].X, bottomY), true, true);
                    ctx.LineTo(pts[0], true, false);
                } else {
                    ctx.BeginFigure(pts[0], false, false);
                }
                if (pts.Count == 1) {
                    ctx.LineTo(pts[0], true, false);
                } else if (pts.Count == 2) {
                    ctx.LineTo(pts[1], true, false);
                } else {
                    double tension = 0.22;
                    for (int i = 0; i < pts.Count - 1; i++) {
                        Point p0 = i > 0 ? pts[i - 1] : pts[i];
                        Point p1 = pts[i];
                        Point p2 = pts[i + 1];
                        Point p3 = i + 2 < pts.Count ? pts[i + 2] : p2;
                        Point cp1 = new Point(p1.X + (p2.X - p0.X) * tension, p1.Y + (p2.Y - p0.Y) * tension);
                        Point cp2 = new Point(p2.X - (p3.X - p1.X) * tension, p2.Y - (p3.Y - p1.Y) * tension);
                        ctx.BezierTo(cp1, cp2, p2, true, false);
                    }
                }
                if (closeToBottom) {
                    ctx.LineTo(new Point(pts[pts.Count - 1].X, bottomY), true, false);
                }
            }
            return geo;
        }

        protected override void OnRender(DrawingContext dc) {
            double w = ActualWidth;
            double h = ActualHeight;
            if (w <= 10 || h <= 10) return;

            // Ensure entire chart area participates in mouse hit-testing
            dc.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, w, h));

            double dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
            Typeface tf = new Typeface(new FontFamily(chartFontFamily), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
            Typeface tfSemi = new Typeface(new FontFamily(chartFontFamily), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);

            if (speeds.Length == 0) {
                Color msgCol = isDark ? Color.FromRgb(148, 163, 184) : Color.FromRgb(156, 163, 175);
                var ft = new FormattedText(emptyText, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, tf, 11.5, new SolidColorBrush(msgCol), dpi);
                dc.DrawText(ft, new Point((w - ft.Width) / 2.0, (h - ft.Height) / 2.0));
                return;
            }

            double easedMorph = EaseOutCubic(morphT);
            double[] dispSpeeds = GetDisplayedArray(prevSpeeds, speeds, easedMorph);
            double[] dispCaches = GetDisplayedArray(prevCaches, caches, easedMorph);
            double dispAvg = (easedMorph >= 0.999 || double.IsNaN(prevAvgSpeed) || double.IsNaN(avgSpeed))
                ? avgSpeed
                : (prevAvgSpeed + (avgSpeed - prevAvgSpeed) * easedMorph);

            double padX = 6.0;
            double padTop = 9.0;
            double padBottom = 8.0;
            double plotW = w - padX * 2.0;
            double plotH = h - padTop - padBottom;
            double bottomY = h - padBottom;

            double maxS = 0;
            double minS = double.MaxValue;
            for (int i = 0; i < dispSpeeds.Length; i++) {
                if (dispSpeeds[i] > maxS) maxS = dispSpeeds[i];
                if (dispSpeeds[i] < minS) minS = dispSpeeds[i];
            }
            double sLow = Math.Max(0.0, minS * 0.72);
            double sHigh = Math.Max(sLow + 10.0, maxS * 1.15);
            if (!double.IsNaN(dispAvg)) {
                if (dispAvg * 1.15 > sHigh) sHigh = dispAvg * 1.15;
                if (dispAvg * 0.72 < sLow) sLow = Math.Max(0.0, dispAvg * 0.72);
            }

            // Speed points occupy lower ~78% of chart so high cache % floats cleanly above
            double speedBandTop = padTop + plotH * 0.20;
            double speedBandH = plotH * 0.78;

            // Average dashed reference line
            if (!double.IsNaN(dispAvg) && sHigh > sLow) {
                double norm = (dispAvg - sLow) / (sHigh - sLow);
                double avgY = speedBandTop + speedBandH * (1.0 - Math.Max(0.0, Math.Min(1.0, norm)));
                Color dashCol = isDark ? Color.FromRgb(75, 85, 99) : Color.FromRgb(203, 213, 225);
                var dashPen = new Pen(new SolidColorBrush(dashCol), 1.0);
                dashPen.DashStyle = new DashStyle(new double[] { 4, 3 }, 0);
                dc.DrawLine(dashPen, new Point(padX, avgY), new Point(w - padX, avgY));
            }

            List<Point> sPts = new List<Point>();
            List<Point> cPts = new List<Point>();
            int count = dispSpeeds.Length;
            for (int i = 0; i < count; i++) {
                double x = count == 1 ? (padX + plotW * 0.5) : (padX + plotW * i / (count - 1.0));
                double normS = (dispSpeeds[i] - sLow) / Math.Max(1.0, sHigh - sLow);
                double ys = speedBandTop + speedBandH * (1.0 - Math.Max(0.0, Math.Min(1.0, normS)));
                sPts.Add(new Point(x, ys));

                if (i < dispCaches.Length) {
                    double cv = Math.Max(0.0, Math.Min(100.0, dispCaches[i]));
                    double yc = padTop + plotH * (1.0 - cv / 100.0);
                    cPts.Add(new Point(x, yc));
                }
            }

            Color halo = isDark ? Color.FromRgb(28, 29, 33) : Color.FromRgb(250, 250, 251);
            Color blueLine = Color.FromRgb(37, 99, 235);
            Color greenLine = Color.FromRgb(74, 154, 58);

            // Optional horizontal left-to-right reveal clip when opening card
            bool clipped = revealT < 0.999;
            if (clipped) {
                double revW = Math.Max(1.0, w * EaseOutCubic(revealT));
                dc.PushClip(new RectangleGeometry(new Rect(0, 0, revW, h)));
            }

            if (sPts.Count >= 2) {
                var fillGeo = BuildSmoothPath(sPts, true, bottomY);
                var fillBrush = new LinearGradientBrush(
                    Color.FromArgb(46, 37, 99, 235),
                    Color.FromArgb(3, 37, 99, 235),
                    new Point(0.5, 0),
                    new Point(0.5, 1)
                );
                dc.DrawGeometry(fillBrush, null, fillGeo);
                dc.DrawGeometry(null, new Pen(new SolidColorBrush(blueLine), 2.0) { LineJoin = PenLineJoin.Round, EndLineCap = PenLineCap.Round, StartLineCap = PenLineCap.Round }, BuildSmoothPath(sPts, false, bottomY));
            } else {
                dc.DrawLine(new Pen(new SolidColorBrush(blueLine), 2.0), new Point(padX, sPts[0].Y), new Point(w - padX, sPts[0].Y));
            }

            if (cPts.Count >= 2) {
                dc.DrawGeometry(null, new Pen(new SolidColorBrush(greenLine), 1.8) { LineJoin = PenLineJoin.Round, EndLineCap = PenLineCap.Round, StartLineCap = PenLineCap.Round }, BuildSmoothPath(cPts, false, bottomY));
            } else if (cPts.Count == 1) {
                dc.DrawLine(new Pen(new SolidColorBrush(greenLine), 1.8), new Point(padX, cPts[0].Y), new Point(w - padX, cPts[0].Y));
            }

            if (clipped) {
                dc.Pop();
            }

            // Default end dots (when not hovering) or live-running pulse ring
            if (hoverIndex < 0) {
                if (!clipped || revealT >= 0.96) {
                    Point sLast = sPts[sPts.Count - 1];
                    if (isRunning && isPopupVisible && revealT >= 0.99) {
                        double pRadius = 4.0 + 7.5 * pulsePhase;
                        byte pAlpha = (byte)Math.Round(105.0 * (1.0 - pulsePhase));
                        dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(pAlpha, 37, 99, 235)), null, sLast, pRadius, pRadius);
                    }
                    dc.DrawEllipse(new SolidColorBrush(blueLine), new Pen(new SolidColorBrush(halo), 1.6), sLast, 3.6, 3.6);
                    if (cPts.Count > 0) {
                        Point cLast = cPts[cPts.Count - 1];
                        dc.DrawEllipse(new SolidColorBrush(greenLine), new Pen(new SolidColorBrush(halo), 1.6), cLast, 3.3, 3.3);
                    }
                }
                return;
            }

            // Active hover scrubbing: crosshair, glow dots, and frosted readout pill
            int hi = Math.Max(0, Math.Min(sPts.Count - 1, hoverIndex));
            double hx = double.IsNaN(hoverDisplayX) ? sPts[hi].X : hoverDisplayX;
            Color crossCol = isDark ? Color.FromRgb(75, 85, 99) : Color.FromRgb(203, 213, 225);
            var crossPen = new Pen(new SolidColorBrush(crossCol), 1.0);
            crossPen.DashStyle = new DashStyle(new double[] { 3, 2 }, 0);
            dc.DrawLine(crossPen, new Point(hx, padTop - 2.0), new Point(hx, bottomY));

            // Dimmed resting end dots
            Point sEnd = sPts[sPts.Count - 1];
            dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(120, 37, 99, 235)), null, sEnd, 2.5, 2.5);
            if (cPts.Count > 0) {
                Point cEnd = cPts[cPts.Count - 1];
                dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(120, 74, 154, 58)), null, cEnd, 2.3, 2.3);
            }

            // Hovered glowing points
            Point sCur = new Point(hx, sPts[hi].Y);
            dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(55, 37, 99, 235)), null, sCur, 8.0, 8.0);
            dc.DrawEllipse(new SolidColorBrush(blueLine), new Pen(new SolidColorBrush(halo), 1.8), sCur, 4.2, 4.2);

            bool hasCache = (hi < cPts.Count && hi < caches.Length);
            if (hasCache) {
                Point cCur = new Point(hx, cPts[hi].Y);
                dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(55, 74, 154, 58)), null, cCur, 7.5, 7.5);
                dc.DrawEllipse(new SolidColorBrush(greenLine), new Pen(new SolidColorBrush(halo), 1.6), cCur, 3.8, 3.8);
            }

            // Compact frosted floating readout pill
            string speedText = string.Format(CultureInfo.InvariantCulture, "{0:0.0} tok/s", speeds[hi]);
            string cacheText = hasCache ? string.Format(CultureInfo.InvariantCulture, "{0:0.0}%", caches[hi]) : "";
            Color textCol = isDark ? Color.FromRgb(243, 244, 246) : Color.FromRgb(17, 24, 39);
            Brush textBrush = new SolidColorBrush(textCol);

            var ftSpeed = new FormattedText(speedText, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, tfSemi, 10.5, textBrush, dpi);
            FormattedText ftCache = hasCache
                ? new FormattedText(cacheText, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, tfSemi, 10.5, textBrush, dpi)
                : null;

            double pillPadX = 7.0;
            double dotD = 5.6;
            double gapSmall = 4.0;
            double gapMid = 8.0;
            double pillW = pillPadX * 2.0 + dotD + gapSmall + ftSpeed.Width + (ftCache != null ? (gapMid + dotD + gapSmall + ftCache.Width) : 0.0);
            double pillH = 20.0;

            double pillX = (hx > w * 0.52) ? (hx - 8.0 - pillW) : (hx + 8.0);
            if (pillX < 4.0) pillX = 4.0;
            if (pillX + pillW > w - 4.0) pillX = w - 4.0 - pillW;
            double pillY = 2.0;

            Color pillBg = isDark ? Color.FromArgb(238, 36, 37, 41) : Color.FromArgb(238, 255, 255, 255);
            Color pillBorder = isDark ? Color.FromRgb(75, 85, 99) : Color.FromRgb(209, 213, 219);
            dc.DrawRoundedRectangle(new SolidColorBrush(pillBg), new Pen(new SolidColorBrush(pillBorder), 1.0), new Rect(pillX, pillY, pillW, pillH), 6.0, 6.0);

            double cx = pillX + pillPadX;
            double cy = pillY + pillH / 2.0;
            dc.DrawEllipse(new SolidColorBrush(blueLine), null, new Point(cx + dotD / 2.0, cy), dotD / 2.0, dotD / 2.0);
            cx += dotD + gapSmall;
            dc.DrawText(ftSpeed, new Point(cx, cy - ftSpeed.Height / 2.0));
            if (ftCache != null) {
                cx += ftSpeed.Width + gapMid;
                dc.DrawEllipse(new SolidColorBrush(greenLine), null, new Point(cx + dotD / 2.0, cy), dotD / 2.0, dotD / 2.0);
                cx += dotD + gapSmall;
                dc.DrawText(ftCache, new Point(cx, cy - ftCache.Height / 2.0));
            }
        }
    }

    public static class Native {
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
        public delegate bool EnumProc(IntPtr h, IntPtr l);
        public delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);
        public const int VK_LBUTTON = 0x01;
        public const int VK_RBUTTON = 0x02;
        public const uint SWP_NOSIZE = 0x0001;
        public const uint SWP_NOMOVE = 0x0002;
        public const uint SWP_NOZORDER = 0x0004;
        public const uint SWP_NOACTIVATE = 0x0010;
        public const uint SWP_NOOWNERZORDER = 0x0200;
        public const uint SWP_ASYNCWINDOWPOS = 0x4000;
        public const uint GW_HWNDPREV = 3;
        public const int GWL_EXSTYLE = -20;
        public const int WS_EX_TOPMOST = 0x00000008;
        public const uint SYNCHRONIZE = 0x00100000;
        public const uint EVENT_SYSTEM_FOREGROUND = 0x0003;
        public const uint EVENT_OBJECT_FOCUS = 0x8005;
        public const uint EVENT_OBJECT_LOCATIONCHANGE = 0x800B;
        public const uint EVENT_SYSTEM_MOVESIZESTART = 0x000A;
        public const uint EVENT_SYSTEM_MOVESIZEEND = 0x000B;
        public const uint EVENT_SYSTEM_MINIMIZESTART = 0x0016;
        public const uint EVENT_SYSTEM_MINIMIZEEND = 0x0017;
        public const uint WINEVENT_OUTOFCONTEXT = 0x0000;
        public const uint WINEVENT_SKIPOWNPROCESS = 0x0002;
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr OpenMutex(uint dwDesiredAccess, bool bInheritHandle, string lpName);
        [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr hObject);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT lpPoint);
        [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);
        [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
        [DllImport("kernel32.dll")] public static extern ushort GetUserDefaultUILanguage();
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumProc cb, IntPtr l);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll")] public static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);
        [DllImport("user32.dll")] public static extern bool UnhookWinEvent(IntPtr hWinEventHook);
        [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);
        [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
        public static bool IsAnyMouseButtonDown() {
            return ((GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0)
                || ((GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0);
        }
        public static bool PointInRect(POINT pt, RECT r) {
            return pt.X >= r.Left && pt.X <= r.Right && pt.Y >= r.Top && pt.Y <= r.Bottom;
        }
        public static bool IsMutexHeld(string name) {
            IntPtr h = OpenMutex(SYNCHRONIZE, false, name);
            if (h != IntPtr.Zero) {
                CloseHandle(h);
                return true;
            }
            return false;
        }
        public static bool IsWindowAbove(IntPtr topHwnd, IntPtr bottomHwnd) {
            if (topHwnd == IntPtr.Zero || bottomHwnd == IntPtr.Zero) return false;
            IntPtr cur = GetWindow(bottomHwnd, GW_HWNDPREV);
            int guard = 0;
            while (cur != IntPtr.Zero && guard < 512) {
                if (cur == topHwnd) return true;
                cur = GetWindow(cur, GW_HWNDPREV);
                guard++;
            }
            return false;
        }
        public static void EnsureAboveOwner(IntPtr ovHwnd, IntPtr ownerHwnd) {
            if (ovHwnd == IntPtr.Zero || ownerHwnd == IntPtr.Zero) return;
            if (!IsWindow(ovHwnd) || !IsWindow(ownerHwnd) || !IsWindowVisible(ovHwnd)) return;
            if (IsIconic(ownerHwnd) || !IsWindowVisible(ownerHwnd)) return;
            if (IsWindowAbove(ovHwnd, ownerHwnd)) return;
            IntPtr prev = GetWindow(ownerHwnd, GW_HWNDPREV);
            IntPtr insertAfter = IntPtr.Zero; // HWND_TOP of normal (non-topmost) band
            if (prev != IntPtr.Zero && prev != ovHwnd && (GetWindowLong(prev, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0) {
                insertAfter = prev;
            }
            SetWindowPos(ovHwnd, insertAfter, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            if (!IsWindowAbove(ovHwnd, ownerHwnd)) {
                SetWindowPos(ovHwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
            }
        }
        public static void EnableDpiAwareness() {
            try {
                if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
            } catch { }
            try { SetProcessDPIAware(); } catch { }
        }
    }

    public static class WindowTracker {
        private static IntPtr hookLoc = IntPtr.Zero;
        private static IntPtr hookSys = IntPtr.Zero;
        private static IntPtr hookFg = IntPtr.Zero;
        private static IntPtr hookFocus = IntPtr.Zero;
        private static IntPtr trackedHwnd = IntPtr.Zero;
        // Keep delegates pinned in static fields so GC never collects them while hooked
        private static Native.WinEventDelegate locDelegate = null;
        private static Native.WinEventDelegate sysDelegate = null;
        private static Native.WinEventDelegate fgDelegate = null;
        private static Native.WinEventDelegate focusDelegate = null;
        private static Action cbLoc = null;
        private static Action cbMoveStart = null;
        private static Action cbMoveEnd = null;
        private static Action cbMinChanged = null;

        public static IntPtr TrackedHandle { get { return trackedHwnd; } }

        public static void Attach(IntPtr ownerHwnd, Action onLocationChanged, Action onMoveSizeStart, Action onMoveSizeEnd, Action onMinimizeChanged) {
            if (trackedHwnd == ownerHwnd && hookLoc != IntPtr.Zero) return;
            Detach();
            if (ownerHwnd == IntPtr.Zero || !Native.IsWindow(ownerHwnd)) return;
            uint pid;
            uint tid = Native.GetWindowThreadProcessId(ownerHwnd, out pid);
            if (pid == 0 || tid == 0) return;
            trackedHwnd = ownerHwnd;
            cbLoc = onLocationChanged;
            cbMoveStart = onMoveSizeStart;
            cbMoveEnd = onMoveSizeEnd;
            cbMinChanged = onMinimizeChanged;

            locDelegate = delegate (IntPtr hHook, uint evType, IntPtr hwnd, int idObject, int idChild, uint evThread, uint evTime) {
                if (hwnd == trackedHwnd && idObject == 0 && idChild == 0) {
                    // Hot path: pure C# instant SetWindowPos (<0.02 ms), zero PowerShell!
                    if (CodexAnchor.IsAutoAnchorActive()) {
                        CodexAnchor.ApplyFastPosition(trackedHwnd, false);
                        if (CodexAnchor.NeedsResizeRefresh(trackedHwnd)) {
                            CodexAnchor.WakeTrackingLoop();
                        }
                        if (!CodexAnchor.IsPopupOpen()) return;
                    }
                    Action fn = cbLoc;
                    if (fn != null) fn();
                }
            };
            sysDelegate = delegate (IntPtr hHook, uint evType, IntPtr hwnd, int idObject, int idChild, uint evThread, uint evTime) {
                if (hwnd != trackedHwnd) return;
                if (evType == Native.EVENT_SYSTEM_MOVESIZESTART) {
                    CodexAnchor.SetInMoveSize(true);
                    Action fn = cbMoveStart;
                    if (fn != null) fn();
                } else if (evType == Native.EVENT_SYSTEM_MOVESIZEEND) {
                    CodexAnchor.SetInMoveSize(false);
                    CodexAnchor.WakeTrackingLoop();
                    Action fn = cbMoveEnd;
                    if (fn != null) fn();
                } else if (evType == Native.EVENT_SYSTEM_MINIMIZESTART || evType == Native.EVENT_SYSTEM_MINIMIZEEND) {
                    if (evType == Native.EVENT_SYSTEM_MINIMIZEEND) {
                        CodexAnchor.MarkForegroundActivity();
                        CodexAnchor.EnsureOverlayAboveOwner(trackedHwnd);
                    }
                    CodexAnchor.WakeTrackingLoop();
                    Action fn = cbMinChanged;
                    if (fn != null) fn();
                }
            };

            fgDelegate = delegate (IntPtr hHook, uint evType, IntPtr hwnd, int idObject, int idChild, uint evThread, uint evTime) {
                if (hwnd == trackedHwnd) {
                    CodexAnchor.MarkForegroundActivity();
                    CodexAnchor.EnsureOverlayAboveOwner(trackedHwnd);
                }
            };

            focusDelegate = delegate (IntPtr hHook, uint evType, IntPtr hwnd, int idObject, int idChild, uint evThread, uint evTime) {
                CodexAnchor.MarkForegroundActivity();
                CodexAnchor.EnsureOverlayAboveOwner(trackedHwnd);
            };

            uint flags = Native.WINEVENT_OUTOFCONTEXT | Native.WINEVENT_SKIPOWNPROCESS;
            hookLoc = Native.SetWinEventHook(Native.EVENT_OBJECT_LOCATIONCHANGE, Native.EVENT_OBJECT_LOCATIONCHANGE, IntPtr.Zero, locDelegate, pid, tid, flags);
            hookSys = Native.SetWinEventHook(Native.EVENT_SYSTEM_MOVESIZESTART, Native.EVENT_SYSTEM_MINIMIZEEND, IntPtr.Zero, sysDelegate, pid, tid, flags);
            hookFg = Native.SetWinEventHook(Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, fgDelegate, 0, 0, flags);
            hookFocus = Native.SetWinEventHook(Native.EVENT_OBJECT_FOCUS, Native.EVENT_OBJECT_FOCUS, IntPtr.Zero, focusDelegate, pid, tid, flags);
        }

        public static void Detach() {
            if (hookLoc != IntPtr.Zero) {
                Native.UnhookWinEvent(hookLoc);
                hookLoc = IntPtr.Zero;
            }
            if (hookSys != IntPtr.Zero) {
                Native.UnhookWinEvent(hookSys);
                hookSys = IntPtr.Zero;
            }
            if (hookFg != IntPtr.Zero) {
                Native.UnhookWinEvent(hookFg);
                hookFg = IntPtr.Zero;
            }
            if (hookFocus != IntPtr.Zero) {
                Native.UnhookWinEvent(hookFocus);
                hookFocus = IntPtr.Zero;
            }
            trackedHwnd = IntPtr.Zero;
            locDelegate = null;
            sysDelegate = null;
            fgDelegate = null;
            focusDelegate = null;
            cbLoc = null;
            cbMoveStart = null;
            cbMoveEnd = null;
            cbMinChanged = null;
        }
    }

    public static class CodexAnchor {
        private static readonly object Sync = new object();
        private static int busy = 0;
        private static long lastDiscoveryMs = 0;
        private static long lastReadMs = 0;
        private static IntPtr cachedMainHwnd = IntPtr.Zero;
        private static IntPtr cachedRenderHwnd = IntPtr.Zero;
        private static AutomationElement cachedAnchor = null;
        private static AutomationElement cachedRightGuard = null;
        private static bool isFallbackAddButton = false;

        private static Rect lastAnchorRect = Rect.Empty;
        private static Native.RECT lastSampleMainRect;
        private static double relGapLeftPx = 0;
        private static double relCenterFromBottomPx = 0;
        private static double lastAnchorHeightPx = 0;
        private static double lastRightGuardLeft = 0;
        private static double relRightGuardFromRightPx = 0;
        private static bool lastFound = false;
        private static bool lastDiscoveryCompleted = false;
        private static bool routeSuppressed = false;
        private static int consecutiveMisses = 0;
        private static long lastAnchorSeenMs = 0;
        private static IntPtr lastResultMainHwnd = IntPtr.Zero;
        private static System.Windows.Threading.Dispatcher uiDispatcher = null;
        private static Action onAnchorUpdated = null;

        // Pure-C# fast-path overlay metrics (no WPF DependencyObject access from worker thread)
        private static IntPtr overlayHwnd = IntPtr.Zero;
        private static double overlayWpx = 0;
        private static double overlayHpx = 0;
        private static bool autoAnchorEnabled = true;
        private static bool overlayVisible = false;
        private static bool popupOpenState = false;
        private static int lastAppliedLeftPx = int.MinValue;
        private static int lastAppliedTopPx = int.MinValue;
        private static double lastReportedAnchorHpx = 0;
        private static double lastReportedAvailWpx = 0;
        private static bool inMoveSize = false;
        private static long lastMotionMs = 0;
        private static int steadyTickCounter = 0;

        // Dedicated high-frequency tracking thread
        private static Thread trackThread = null;
        private static IntPtr trackOwnerHwnd = IntPtr.Zero;
        private static readonly AutoResetEvent wakeSignal = new AutoResetEvent(false);
        private static volatile bool stopLoop = false;

        public static void SetOverlayMetrics(IntPtr ovHwnd, double wPx, double hPx, bool autoAnchor, bool isVisible, bool isPopupOpen) {
            lock (Sync) {
                bool resetApplied = (ovHwnd != overlayHwnd)
                    || (Math.Abs(wPx - overlayWpx) >= 0.5)
                    || (Math.Abs(hPx - overlayHpx) >= 0.5)
                    || (autoAnchor != autoAnchorEnabled)
                    || (isVisible != overlayVisible);
                overlayHwnd = ovHwnd;
                overlayWpx = wPx;
                overlayHpx = hPx;
                autoAnchorEnabled = autoAnchor;
                overlayVisible = isVisible;
                popupOpenState = isPopupOpen;
                if (resetApplied || !isVisible) {
                    lastAppliedLeftPx = int.MinValue;
                    lastAppliedTopPx = int.MinValue;
                }
            }
            if (isVisible && autoAnchor) wakeSignal.Set();
        }

        public static bool IsAutoAnchorActive() {
            lock (Sync) { return autoAnchorEnabled; }
        }

        public static void SetRouteSuppressed(bool suppressed) {
            bool changed;
            lock (Sync) {
                changed = (routeSuppressed != suppressed);
                routeSuppressed = suppressed;
                if (suppressed) {
                    cachedAnchor = null;
                    cachedRightGuard = null;
                    lastFound = false;
                    lastDiscoveryCompleted = true;
                }
            }
            if (changed) wakeSignal.Set();
        }

        public static bool IsPopupOpen() {
            lock (Sync) { return popupOpenState; }
        }

        public static void SetInMoveSize(bool active) {
            lock (Sync) {
                inMoveSize = active;
                if (active) lastMotionMs = NowMs();
            }
            if (active) wakeSignal.Set();
        }

        public static void WakeTrackingLoop() {
            wakeSignal.Set();
        }

        public static void MarkForegroundActivity() {
            lock (Sync) {
                lastMotionMs = NowMs();
            }
            wakeSignal.Set();
        }

        public static void StartTrackingLoop(IntPtr mainHwnd) {
            lock (Sync) {
                trackOwnerHwnd = mainHwnd;
                if (trackThread != null && trackThread.IsAlive) {
                    wakeSignal.Set();
                    return;
                }
                stopLoop = false;
                trackThread = new Thread(TrackingLoopMain);
                trackThread.IsBackground = true;
                trackThread.Priority = ThreadPriority.AboveNormal;
                trackThread.Start();
            }
        }

        public static void StopTrackingLoop() {
            stopLoop = true;
            wakeSignal.Set();
            Thread t;
            lock (Sync) {
                t = trackThread;
                trackThread = null;
            }
            if (t != null && t.IsAlive) {
                try { t.Join(300); } catch { }
            }
        }

        public static void EnsureOverlayAboveOwner(IntPtr mainHwnd) {
            IntPtr ovHwnd;
            bool vis;
            lock (Sync) {
                ovHwnd = overlayHwnd;
                vis = overlayVisible;
            }
            if (!vis || ovHwnd == IntPtr.Zero || mainHwnd == IntPtr.Zero) return;
            Native.EnsureAboveOwner(ovHwnd, mainHwnd);
        }

        public static void ApplyFastPosition(IntPtr mainHwnd, bool asyncMove) {
            IntPtr ovHwnd;
            double wPx;
            double hPx;
            lock (Sync) {
                if (!autoAnchorEnabled || !overlayVisible || overlayHwnd == IntPtr.Zero || mainHwnd == IntPtr.Zero) return;
                ovHwnd = overlayHwnd;
                wPx = overlayWpx;
                hPx = overlayHpx;
            }
            if (Native.IsIconic(mainHwnd) || !Native.IsWindowVisible(mainHwnd)) return;
            Native.EnsureAboveOwner(ovHwnd, mainHwnd);
            int lx;
            int ty;
            double availW;
            double anchorH;
            bool hide;
            if (!ComputeAnchoredPosition(mainHwnd, wPx, hPx, out lx, out ty, out availW, out anchorH, out hide)) return;
            lock (Sync) {
                if (lx == lastAppliedLeftPx && ty == lastAppliedTopPx) return;
                lastAppliedLeftPx = lx;
                lastAppliedTopPx = ty;
            }
            uint flags = Native.SWP_NOSIZE | Native.SWP_NOZORDER | Native.SWP_NOACTIVATE;
            if (asyncMove) flags |= Native.SWP_ASYNCWINDOWPOS;
            Native.SetWindowPos(ovHwnd, IntPtr.Zero, lx, ty, 0, 0, flags);
        }

        private static void TrackingLoopMain() {
            long hiddenSinceMs = 0;
            long lastHiddenFreshMs = 0;
            while (!stopLoop) {
                int sleepMs = 150;
                try {
                    IntPtr owner;
                    bool autoOn;
                    bool hasCached;
                    bool moveActive;
                    bool isVis;
                    bool isFound;
                    bool suppressed;
                    int misses;
                    lock (Sync) {
                        owner = trackOwnerHwnd;
                        autoOn = autoAnchorEnabled;
                        hasCached = (cachedMainHwnd == owner && cachedAnchor != null);
                        moveActive = inMoveSize;
                        isVis = overlayVisible;
                        isFound = lastFound;
                        suppressed = routeSuppressed;
                        misses = consecutiveMisses;
                    }
                    if (!autoOn || suppressed || owner == IntPtr.Zero || !Native.IsWindow(owner) || !Native.IsWindowVisible(owner) || Native.IsIconic(owner)) {
                        hiddenSinceMs = 0;
                        sleepMs = 500;
                    } else {
                        long loopNow = NowMs();
                        if (isVis) {
                            hiddenSinceMs = 0;
                        } else {
                            if (hiddenSinceMs == 0) hiddenSinceMs = loopNow;
                            if ((loopNow - hiddenSinceMs) >= 1500 && (loopNow - lastHiddenFreshMs) >= 1500) {
                                lastHiddenFreshMs = loopNow;
                                lock (Sync) {
                                    cachedAnchor = null;
                                    cachedRightGuard = null;
                                }
                                hasCached = false;
                                DoRefresh(owner, true, true, true);
                                sleepMs = 350;
                                if (stopLoop) break;
                                wakeSignal.WaitOne(sleepMs);
                                continue;
                            }
                        }
                        bool isFg = (Native.GetForegroundWindow() == owner);
                        if (hasCached) {
                            if (isVis) { EnsureOverlayAboveOwner(owner); }
                            if (!isFg && !moveActive) {
                                // Heal visibility desync if Codex restored on a secondary monitor without focus
                                if (!isVis && isFound) {
                                    bool dummyLost;
                                    DoFastCachedPoll(owner, out dummyLost);
                                    if (dummyLost) {
                                        DoRefresh(owner, true, true, true);
                                    } else {
                                        NotifyUpdated();
                                    }
                                }
                                sleepMs = 500;
                            } else {
                                bool anchorLost;
                                bool moved = DoFastCachedPoll(owner, out anchorLost);
                                long now = NowMs();
                                if (anchorLost) {
                                    // Anchor disappeared: rediscover immediately in the same tick
                                    DoRefresh(owner, true, true, true);
                                    sleepMs = 60;
                                } else {
                                    if (moved) {
                                        lock (Sync) { lastMotionMs = now; }
                                        ApplyFastPosition(owner, true);
                                    }
                                    long sinceMotion;
                                    lock (Sync) { sinceMotion = now - lastMotionMs; }
                                    if (moveActive || sinceMotion < 600) sleepMs = 16;       // 60 FPS during drag/resize/animation
                                    else if (sinceMotion < 2500) sleepMs = 50;               // 20 FPS settle window
                                    else sleepMs = 150;                                      // Low-power stationary foreground
                                }
                            }
                        } else {
                            DoRefresh(owner, true, true, misses == 1);
                            long sinceMotion;
                            lock (Sync) { sinceMotion = NowMs() - lastMotionMs; }
                            sleepMs = (misses == 1) ? 60 : (!isFg ? 500 : (sinceMotion < 1200 ? 80 : 350));
                        }
                    }
                } catch {
                    sleepMs = 250;
                }
                if (stopLoop) break;
                wakeSignal.WaitOne(sleepMs);
            }
        }

        private static bool DoFastCachedPoll(IntPtr mainHwnd, out bool anchorLost) {
            anchorLost = false;
            long now = NowMs();
            AutomationElement anchor;
            AutomationElement rightGuard;
            bool fallbackAdd;
            bool isVisNow;
            int tick;
            lock (Sync) {
                if (cachedMainHwnd != mainHwnd || cachedAnchor == null) return false;
                anchor = cachedAnchor;
                rightGuard = cachedRightGuard;
                fallbackAdd = isFallbackAddButton;
                isVisNow = overlayVisible;
                steadyTickCounter++;
                tick = steadyTickCounter;
            }
            try {
                Native.RECT mainRect;
                if (!Native.GetWindowRect(mainHwnd, out mainRect)) {
                    StoreMissing(mainHwnd, now, false);
                    return false;
                }
                bool offscreen = false;
                try { offscreen = anchor.Current.IsOffscreen; } catch { offscreen = false; }
                if (offscreen) {
                    lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                    anchorLost = true;
                    StoreMissing(mainHwnd, now, false);
                    return false;
                }
                Rect r = anchor.Current.BoundingRectangle;
                if (!IsValidAnchorRect(r, mainRect)) {
                    lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                    anchorLost = true;
                    StoreMissing(mainHwnd, now, false);
                    return false;
                }
                bool anchorMoved;
                double prevGuard;
                lock (Sync) {
                    anchorMoved = lastAnchorRect.IsEmpty
                        || Math.Abs(r.Left - lastAnchorRect.Left) >= 1.0
                        || Math.Abs(r.Top - lastAnchorRect.Top) >= 1.0
                        || Math.Abs(r.Right - lastAnchorRect.Right) >= 1.0
                        || Math.Abs(r.Bottom - lastAnchorRect.Bottom) >= 1.0;
                    prevGuard = lastRightGuardLeft;
                }
                double rg = prevGuard;
                AutomationElement newGuardEl = rightGuard;
                bool forceGuardScan = (fallbackAdd && (tick % 4 == 0 || anchorMoved || !isVisNow)) || (tick % 10 == 0);
                bool needGuardRead = forceGuardScan || (rightGuard == null) || anchorMoved || !isVisNow || (tick % 6 == 0);
                if (needGuardRead) {
                    bool guardOk = false;
                    if (!forceGuardScan && rightGuard != null) {
                        try {
                            bool gOff = false;
                            try { gOff = rightGuard.Current.IsOffscreen; } catch { gOff = false; }
                            Rect rr = rightGuard.Current.BoundingRectangle;
                            double rMidY = (r.Top + r.Bottom) / 2.0;
                            double rowTol = Math.Max(24.0, r.Height * 0.65);
                            if (!gOff && IsRightOfAnchor(rr, r, mainRect)
                                && Math.Abs(((rr.Top + rr.Bottom) / 2.0) - rMidY) <= rowTol) {
                                rg = rr.Left;
                                guardOk = true;
                            }
                        } catch {
                            guardOk = false;
                        }
                    }
                    if (!guardOk) {
                        double foundLeft;
                        newGuardEl = FindRightGuard(anchor, r, mainRect, out foundLeft);
                        rg = foundLeft;
                        lock (Sync) { cachedRightGuard = newGuardEl; }
                    }
                    if (fallbackAdd) {
                        double scaleAdj = Math.Max(0.75, Math.Min(1.6, r.Height / 56.0));
                        bool adjacentChipAppeared = (rg > 0 && (rg - r.Right) <= (36.0 * scaleAdj));
                        bool permAppeared = (tick % 12 == 0) && HasSameRowPermissionButton(anchor, r);
                        if (adjacentChipAppeared || permAppeared) {
                            lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                            anchorLost = true;
                            return false;
                        }
                    }
                }
                StoreSample(mainHwnd, mainRect, r, rg, now);
                return anchorMoved;
            } catch {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                anchorLost = true;
                StoreMissing(mainHwnd, now, false);
                return false;
            }
        }

        public static void SetOnUpdated(System.Windows.Threading.Dispatcher dispatcher, Action callback) {
            lock (Sync) {
                uiDispatcher = dispatcher;
                onAnchorUpdated = callback;
            }
        }

        private static void NotifyUpdated() {
            System.Windows.Threading.Dispatcher d;
            Action cb;
            lock (Sync) {
                d = uiDispatcher;
                cb = onAnchorUpdated;
            }
            if (d != null && cb != null) {
                try {
                    d.BeginInvoke(System.Windows.Threading.DispatcherPriority.Send, cb);
                } catch { }
            }
        }

        private static long NowMs() {
            return DateTime.UtcNow.Ticks / TimeSpan.TicksPerMillisecond;
        }

        private static IntPtr FindRenderWidget(IntPtr mainHwnd) {
            IntPtr found = IntPtr.Zero;
            Native.EnumChildWindows(mainHwnd, delegate (IntPtr h, IntPtr l) {
                StringBuilder sb = new StringBuilder(128);
                Native.GetClassName(h, sb, 128);
                if (sb.ToString() == "Chrome_RenderWidgetHostHWND") {
                    found = h;
                    return false;
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private static bool IsValidAnchorRect(Rect r, Native.RECT mainRect) {
            if (r.IsEmpty || r.Width <= 20 || r.Height <= 16) return false;
            double mw = mainRect.Right - mainRect.Left;
            double mh = mainRect.Bottom - mainRect.Top;
            if (mw <= 100 || mh <= 100) return false;
            if (r.Left < mainRect.Left - 5 || r.Right > mainRect.Right + 5) return false;
            if (r.Bottom > mainRect.Bottom + 10) return false;
            if (r.Bottom < mainRect.Top + mh * 0.30) return false;
            return true;
        }

        private static bool HasChanged(Rect newAnchor, double newGuard, bool newFound, Rect oldAnchor, double oldGuard, bool oldFound) {
            if (newFound != oldFound) return true;
            if (!newFound) return false;
            if (oldAnchor.IsEmpty) return true;
            if (Math.Abs(newAnchor.Left - oldAnchor.Left) >= 1.0) return true;
            if (Math.Abs(newAnchor.Top - oldAnchor.Top) >= 1.0) return true;
            if (Math.Abs(newAnchor.Right - oldAnchor.Right) >= 1.0) return true;
            if (Math.Abs(newAnchor.Bottom - oldAnchor.Bottom) >= 1.0) return true;
            if (Math.Abs(newGuard - oldGuard) >= 1.0) return true;
            return false;
        }

        public static void RequestRefresh(IntPtr mainHwnd) {
            RequestRefresh(mainHwnd, false);
        }

        public static void RequestRefresh(IntPtr mainHwnd, bool forceImmediate) {
            if (mainHwnd == IntPtr.Zero) return;
            long now = NowMs();
            bool sameHwnd;
            bool needDiscovery;
            lock (Sync) {
                sameHwnd = (cachedMainHwnd == mainHwnd && cachedAnchor != null);
                if (sameHwnd && !forceImmediate && (now - lastReadMs) < 60) return;
                if (!sameHwnd) {
                    long discThrottle = forceImmediate ? 200 : 800;
                    if ((now - lastDiscoveryMs) < discThrottle) return;
                }
                needDiscovery = !sameHwnd;
            }
            if (Interlocked.CompareExchange(ref busy, 1, 0) != 0) return;
            ThreadPool.QueueUserWorkItem(delegate (object state) {
                try {
                    DoRefresh(mainHwnd, needDiscovery, forceImmediate);
                } catch {
                    // Never crash background thread
                } finally {
                    Interlocked.Exchange(ref busy, 0);
                }
            });
        }

        private static void CollectSameRowChips(
            TreeWalker walker,
            AutomationElement container,
            Rect addRect,
            Native.RECT mainRect,
            int depth,
            ref int visited,
            List<KeyValuePair<Rect, AutomationElement>> items
        ) {
            if (container == null || depth > 3 || visited >= 80) return;
            double anchorMidY = (addRect.Top + addRect.Bottom) / 2.0;
            double rowTol = Math.Max(24.0, addRect.Height * 0.65);
            double maxChipW = Math.Max(320.0, (mainRect.Right - mainRect.Left) * 0.42);
            AutomationElement cur = null;
            try { cur = walker.GetFirstChild(container); } catch { return; }
            while (cur != null && visited < 80) {
                visited++;
                try {
                    bool off = false;
                    try { off = cur.Current.IsOffscreen; } catch { off = false; }
                    if (!off) {
                        Rect cr = cur.Current.BoundingRectangle;
                        if (!cr.IsEmpty && cr.Width >= 14.0 && cr.Height >= 14.0
                            && cr.Left >= addRect.Left - 4.0 && cr.Right <= mainRect.Right + 5.0
                            && Math.Abs(((cr.Top + cr.Bottom) / 2.0) - anchorMidY) <= rowTol) {
                            ControlType ct = cur.Current.ControlType;
                            bool spansPastAdd = (cr.Left <= addRect.Left + 2.0 && cr.Right >= addRect.Right + 10.0);
                            bool isContainer = (ct == ControlType.Group || ct == ControlType.Pane || ct == ControlType.Custom || ct == ControlType.ToolBar);
                            if (cr.Width > maxChipW || spansPastAdd || isContainer) {
                                CollectSameRowChips(walker, cur, addRect, mainRect, depth + 1, ref visited, items);
                            } else if (ct == ControlType.Button || ct == ControlType.Image || ct == ControlType.MenuItem
                                || ct == ControlType.ComboBox || ct == ControlType.Hyperlink || ct == ControlType.Text) {
                                items.Add(new KeyValuePair<Rect, AutomationElement>(cr, cur));
                            }
                        } else if (!cr.IsEmpty && cr.Top <= anchorMidY + rowTol && cr.Bottom >= anchorMidY - rowTol) {
                            CollectSameRowChips(walker, cur, addRect, mainRect, depth + 1, ref visited, items);
                        }
                    }
                } catch { }
                try { cur = walker.GetNextSibling(cur); } catch { break; }
            }
        }

        private static void ResolveLeftClusterAnchor(
            AutomationElement addEl,
            Rect addRect,
            Native.RECT mainRect,
            out AutomationElement clusterAnchor,
            out Rect clusterRect
        ) {
            clusterAnchor = addEl;
            clusterRect = addRect;
            if (addEl == null) return;
            try {
                TreeWalker walker = TreeWalker.ControlViewWalker;
                AutomationElement parent = walker.GetParent(addEl);
                if (parent == null) return;
                List<KeyValuePair<Rect, AutomationElement>> items = new List<KeyValuePair<Rect, AutomationElement>>();
                int visited = 0;
                CollectSameRowChips(walker, parent, addRect, mainRect, 0, ref visited, items);
                if (items.Count <= 1) {
                    AutomationElement gp = walker.GetParent(parent);
                    if (gp != null) {
                        visited = 0;
                        items.Clear();
                        CollectSameRowChips(walker, gp, addRect, mainRect, 0, ref visited, items);
                    }
                }
                items.Sort(delegate (KeyValuePair<Rect, AutomationElement> a, KeyValuePair<Rect, AutomationElement> b) {
                    return a.Key.Left.CompareTo(b.Key.Left);
                });
                double scale = Math.Max(0.75, Math.Min(1.6, addRect.Height / 56.0));
                double maxAdjacentGap = 36.0 * scale;
                double curRight = addRect.Right;
                for (int i = 0; i < items.Count; i++) {
                    Rect cr = items[i].Key;
                    if (cr.Left < curRight - 10.0 || cr.Right <= curRight + 4.0) continue;
                    double gap = cr.Left - curRight;
                    if (gap <= maxAdjacentGap) {
                        curRight = cr.Right;
                        clusterAnchor = items[i].Value;
                        clusterRect = cr;
                    } else {
                        break;
                    }
                }
            } catch { }
        }

        private static bool IsRightOfAnchor(Rect candidate, Rect anchor, Native.RECT mainRect) {
            return !candidate.IsEmpty
                && candidate.Left >= anchor.Right - 8.0
                && candidate.Right > anchor.Right + 8.0
                && candidate.Left > anchor.Left + 8.0
                && candidate.Left <= mainRect.Right + 5.0;
        }

        private static bool HasSameRowPermissionButton(AutomationElement anchorEl, Rect anchorRect) {
            if (anchorEl == null) return false;
            try {
                TreeWalker walker = TreeWalker.ControlViewWalker;
                AutomationElement parent = walker.GetParent(anchorEl);
                if (parent == null) return false;
                double anchorMidY = (anchorRect.Top + anchorRect.Bottom) / 2.0;
                double rowTol = Math.Max(24.0, anchorRect.Height * 0.65);
                AutomationElement cur = walker.GetFirstChild(parent);
                int steps = 0;
                while (cur != null && steps < 40) {
                    steps++;
                    try {
                        if (cur.Current.ControlType == ControlType.Button) {
                            string nm = cur.Current.Name ?? "";
                            if (nm == "\u66f4\u6539\u6743\u9650" || nm == "Change permissions") {
                                bool cOff = false;
                                try { cOff = cur.Current.IsOffscreen; } catch { cOff = false; }
                                if (!cOff) {
                                    Rect cr = cur.Current.BoundingRectangle;
                                    if (!cr.IsEmpty && Math.Abs(((cr.Top + cr.Bottom) / 2.0) - anchorMidY) <= rowTol) {
                                        return true;
                                    }
                                }
                            }
                        }
                    } catch { }
                    cur = walker.GetNextSibling(cur);
                }
            } catch { }
            return false;
        }

        private static bool HasSameRowEditToRight(AutomationElement anchorEl, Rect anchorRect) {
            if (anchorEl == null) return false;
            try {
                TreeWalker walker = TreeWalker.ControlViewWalker;
                AutomationElement parent = walker.GetParent(anchorEl);
                AutomationElement[] containers = new AutomationElement[] {
                    parent,
                    parent != null ? walker.GetParent(parent) : null
                };
                double anchorMidY = (anchorRect.Top + anchorRect.Bottom) / 2.0;
                double rowTol = Math.Max(24.0, anchorRect.Height * 0.75);
                for (int ci = 0; ci < containers.Length; ci++) {
                    AutomationElement container = containers[ci];
                    if (container == null) continue;
                    AutomationElement cur = walker.GetFirstChild(container);
                    int steps = 0;
                    while (cur != null && steps < 40) {
                        steps++;
                        try {
                            ControlType ct = cur.Current.ControlType;
                            if (ct == ControlType.Edit || ct == ControlType.Document) {
                                bool cOff = false;
                                try { cOff = cur.Current.IsOffscreen; } catch { cOff = false; }
                                if (!cOff) {
                                    Rect cr = cur.Current.BoundingRectangle;
                                    if (!cr.IsEmpty
                                        && cr.Left >= anchorRect.Right - 4.0
                                        && Math.Abs(((cr.Top + cr.Bottom) / 2.0) - anchorMidY) <= rowTol) {
                                        return true;
                                    }
                                }
                            }
                        } catch { }
                        cur = walker.GetNextSibling(cur);
                    }
                }
            } catch { }
            return false;
        }

        private static AutomationElement FindRightGuard(AutomationElement anchorEl, Rect effectiveAnchorRect, Native.RECT mainRect, out double guardLeft) {
            guardLeft = 0;
            if (anchorEl == null) return null;
            try {
                TreeWalker walker = TreeWalker.ControlViewWalker;
                AutomationElement parent = walker.GetParent(anchorEl);
                AutomationElement[] containers = new AutomationElement[] {
                    parent,
                    parent != null ? walker.GetParent(parent) : null
                };
                for (int ci = 0; ci < containers.Length; ci++) {
                    AutomationElement container = containers[ci];
                    if (container == null) continue;
                    AutomationElement foundGuard = null;
                    double bestLeft = double.MaxValue;
                    AutomationElement cur = walker.GetFirstChild(container);
                    int guardSteps = 0;
                    double anchorMidY = (effectiveAnchorRect.Top + effectiveAnchorRect.Bottom) / 2.0;
                    double rowTol = Math.Max(24.0, effectiveAnchorRect.Height * 0.65);
                    while (cur != null && guardSteps < 40) {
                        guardSteps++;
                        try {
                            bool cOff = false;
                            try { cOff = cur.Current.IsOffscreen; } catch { cOff = false; }
                            if (!cOff) {
                                Rect cr = cur.Current.BoundingRectangle;
                                if (IsRightOfAnchor(cr, effectiveAnchorRect, mainRect)
                                    && Math.Abs(((cr.Top + cr.Bottom) / 2.0) - anchorMidY) <= rowTol) {
                                    string cname = cur.Current.Name ?? "";
                                    ControlType ct = cur.Current.ControlType;
                                    if ((ct == ControlType.Image && (cname.StartsWith("\u4e0a\u4e0b\u6587\u7528\u91cf") || cname.StartsWith("Context usage")))
                                        || ct == ControlType.Button
                                        || ct == ControlType.Edit
                                        || ct == ControlType.Document) {
                                        if (cr.Left < bestLeft) {
                                            bestLeft = cr.Left;
                                            foundGuard = cur;
                                            guardLeft = cr.Left;
                                        }
                                    }
                                }
                            }
                        } catch { }
                        cur = walker.GetNextSibling(cur);
                    }
                    if (foundGuard != null) return foundGuard;
                }
            } catch { }
            return null;
        }

        private static void StoreSample(IntPtr mainHwnd, Native.RECT mainRect, Rect effectiveRect, double guardLeft, long now) {
            bool notifyUi = false;
            lock (Sync) {
                double baseGap = isFallbackAddButton ? 26.0 : 16.0;
                double gapScaled = baseGap * Math.Max(0.75, Math.Min(1.5, effectiveRect.Height / 56.0));
                double targetLeft = effectiveRect.Right + gapScaled;
                double windowCap = Math.Max(0.0, (mainRect.Right - 20.0) - targetLeft);
                double newAvail = windowCap;
                if (guardLeft > 0) {
                    double guardCap = Math.Max(0.0, guardLeft - targetLeft - 10.0);
                    newAvail = Math.Min(windowCap, guardCap);
                }
                bool wasVisible = lastFound;
                bool heightChanged = Math.Abs(effectiveRect.Height - lastReportedAnchorHpx) >= 4.0;
                bool availChanged = ((newAvail > 0) != (lastReportedAvailWpx > 0))
                    || Math.Abs(newAvail - lastReportedAvailWpx) >= 10.0;
                lastAnchorRect = effectiveRect;
                lastSampleMainRect = mainRect;
                relGapLeftPx = (effectiveRect.Right + gapScaled) - mainRect.Left;
                relCenterFromBottomPx = mainRect.Bottom - ((effectiveRect.Top + effectiveRect.Bottom) / 2.0);
                lastAnchorHeightPx = effectiveRect.Height;
                lastRightGuardLeft = guardLeft;
                relRightGuardFromRightPx = guardLeft > 0 ? (mainRect.Right - guardLeft) : 0;
                lastFound = true;
                lastDiscoveryCompleted = true;
                consecutiveMisses = 0;
                lastAnchorSeenMs = now;
                lastResultMainHwnd = mainHwnd;
                lastReadMs = now;
                // Notify PowerShell on state/size transitions (not every move frame!)
                if (!wasVisible || !overlayVisible || heightChanged || availChanged) {
                    notifyUi = true;
                    lastReportedAnchorHpx = effectiveRect.Height;
                    lastReportedAvailWpx = newAvail;
                }
            }
            if (notifyUi) NotifyUpdated();
        }

        private static void StoreMissing(IntPtr mainHwnd, long now, bool discoveryDone) {
            bool notify = false;
            lock (Sync) {
                bool wasFound = lastFound;
                lastFound = false;
                lastDiscoveryCompleted = discoveryDone;
                lastResultMainHwnd = mainHwnd;
                lastReadMs = now;
                if (wasFound || (discoveryDone && overlayVisible)) notify = true;
            }
            if (notify) NotifyUpdated();
        }

        private static void RecordDiscoveryMiss(IntPtr mainHwnd, long now) {
            int misses;
            lock (Sync) {
                consecutiveMisses++;
                misses = consecutiveMisses;
            }
            StoreMissing(mainHwnd, now, misses >= 2);
        }

        private static void DoRefresh(IntPtr mainHwnd, bool forceDiscovery, bool forceImmediate) {
            DoRefresh(mainHwnd, forceDiscovery, forceImmediate, false);
        }

        private static void DoRefresh(IntPtr mainHwnd, bool forceDiscovery, bool forceImmediate, bool bypassThrottle) {
            long now = NowMs();
            Native.RECT mainRect;
            if (!Native.GetWindowRect(mainHwnd, out mainRect)) {
                StoreMissing(mainHwnd, now, false);
                return;
            }

            AutomationElement anchor = null;
            AutomationElement rightGuard = null;
            bool fallbackAdd = false;

            if (!forceDiscovery) {
                lock (Sync) {
                    if (cachedMainHwnd == mainHwnd) {
                        anchor = cachedAnchor;
                        rightGuard = cachedRightGuard;
                        fallbackAdd = isFallbackAddButton;
                    }
                }
                if (fallbackAdd) {
                    // Always re-discover from fallback mode so newly mounted permission buttons/chips promote cleanly
                    anchor = null;
                }
                if (anchor != null) {
                    try {
                        bool offscreen = false;
                        try { offscreen = anchor.Current.IsOffscreen; } catch { offscreen = false; }
                        if (!offscreen) {
                            // Capture main window rect immediately alongside UIA rect for exact relative offset
                            Native.GetWindowRect(mainHwnd, out mainRect);
                            Rect r = anchor.Current.BoundingRectangle;
                            if (IsValidAnchorRect(r, mainRect)) {
                                double rg = 0;
                                AutomationElement ng = rightGuard;
                                bool guardOk = false;
                                if (rightGuard != null) {
                                    try {
                                        bool gOff = false;
                                        try { gOff = rightGuard.Current.IsOffscreen; } catch { gOff = false; }
                                        Rect rr = rightGuard.Current.BoundingRectangle;
                                        double rMidY = (r.Top + r.Bottom) / 2.0;
                                        double rowTol = Math.Max(24.0, r.Height * 0.65);
                                        if (!gOff && IsRightOfAnchor(rr, r, mainRect)
                                            && Math.Abs(((rr.Top + rr.Bottom) / 2.0) - rMidY) <= rowTol) {
                                            rg = rr.Left;
                                            guardOk = true;
                                        }
                                    } catch {
                                        guardOk = false;
                                    }
                                }
                                if (!guardOk) {
                                    ng = FindRightGuard(anchor, r, mainRect, out rg);
                                    lock (Sync) { cachedRightGuard = ng; }
                                }
                                StoreSample(mainHwnd, mainRect, r, rg, now);
                                return;
                            }
                        }
                    } catch {
                        // Cached element stale; fall through to rediscovery
                    }
                }
            }

            // Full discovery throttled (bypassed on immediate retry for 2-miss confirmation)
            long discThrottle = forceImmediate ? 50 : 350;
            lock (Sync) {
                if (!bypassThrottle && (now - lastDiscoveryMs) < discThrottle && cachedMainHwnd == mainHwnd) {
                    lastReadMs = now;
                    return;
                }
                lastDiscoveryMs = now;
            }

            IntPtr renderHwnd = FindRenderWidget(mainHwnd);
            if (renderHwnd == IntPtr.Zero) renderHwnd = mainHwnd;

            AutomationElement root = null;
            try {
                root = AutomationElement.FromHandle(renderHwnd);
            } catch {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }
            if (root == null) {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }

            PropertyCondition isBtn = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button);
            OrCondition permNames = new OrCondition(
                new PropertyCondition(AutomationElement.NameProperty, "\u66f4\u6539\u6743\u9650"),
                new PropertyCondition(AutomationElement.NameProperty, "Change permissions")
            );
            AutomationElement foundAnchor = null;
            try {
                foundAnchor = root.FindFirst(TreeScope.Descendants, new AndCondition(isBtn, permNames));
            } catch {
                foundAnchor = null;
            }

            if (foundAnchor == null) {
                OrCondition addNames = new OrCondition(
                    new PropertyCondition(AutomationElement.NameProperty, "\u6dfb\u52a0\u6587\u4ef6\u7b49\u5185\u5bb9"),
                    new PropertyCondition(AutomationElement.NameProperty, "Add files and more")
                );
                try {
                    foundAnchor = root.FindFirst(TreeScope.Descendants, new AndCondition(isBtn, addNames));
                    fallbackAdd = (foundAnchor != null);
                } catch {
                    foundAnchor = null;
                }
            }

            if (foundAnchor == null) {
                lock (Sync) {
                    cachedMainHwnd = mainHwnd;
                    cachedRenderHwnd = renderHwnd;
                    cachedAnchor = null;
                    cachedRightGuard = null;
                }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }

            Rect anchorRect = Rect.Empty;
            bool isOff = false;
            try {
                Native.GetWindowRect(mainHwnd, out mainRect);
                anchorRect = foundAnchor.Current.BoundingRectangle;
                try { isOff = foundAnchor.Current.IsOffscreen; } catch { isOff = false; }
            } catch {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }
            if (isOff || !IsValidAnchorRect(anchorRect, mainRect)) {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }
            if (fallbackAdd && HasSameRowEditToRight(foundAnchor, anchorRect)) {
                lock (Sync) { cachedAnchor = null; cachedRightGuard = null; }
                RecordDiscoveryMiss(mainHwnd, now);
                return;
            }
            AutomationElement finalAnchor = foundAnchor;
            Rect effectiveRect = anchorRect;
            if (fallbackAdd) {
                ResolveLeftClusterAnchor(foundAnchor, anchorRect, mainRect, out finalAnchor, out effectiveRect);
            }

            double guardLeft = 0;
            AutomationElement foundGuard = FindRightGuard(finalAnchor, effectiveRect, mainRect, out guardLeft);

            lock (Sync) {
                cachedMainHwnd = mainHwnd;
                cachedRenderHwnd = renderHwnd;
                cachedAnchor = finalAnchor;
                cachedRightGuard = foundGuard;
                isFallbackAddButton = fallbackAdd;
            }
            StoreSample(mainHwnd, mainRect, effectiveRect, guardLeft, now);
        }

        public static bool NeedsResizeRefresh(IntPtr mainHwnd) {
            Native.RECT curRect;
            if (!Native.GetWindowRect(mainHwnd, out curRect)) return false;
            lock (Sync) {
                if (!lastFound || lastResultMainHwnd != mainHwnd) return true;
                int curW = curRect.Right - curRect.Left;
                int curH = curRect.Bottom - curRect.Top;
                int sampW = lastSampleMainRect.Right - lastSampleMainRect.Left;
                int sampH = lastSampleMainRect.Bottom - lastSampleMainRect.Top;
                return (curW != sampW || curH != sampH);
            }
        }

        public static bool ComputeAnchoredPosition(
            IntPtr mainHwnd,
            double overlayWidthPx,
            double overlayHeightPx,
            out int outLeftPx,
            out int outTopPx,
            out double outAvailWidthPx,
            out double outAnchorHeightPx,
            out bool hideForNoComposer
        ) {
            outLeftPx = 0;
            outTopPx = 0;
            outAvailWidthPx = 0;
            outAnchorHeightPx = 0;
            hideForNoComposer = false;

            Native.RECT curRect;
            if (!Native.GetWindowRect(mainHwnd, out curRect)) {
                hideForNoComposer = true;
                return false;
            }

            long now = NowMs();
            lock (Sync) {
                if (routeSuppressed) {
                    hideForNoComposer = true;
                    return false;
                }
                bool hasSample = (lastResultMainHwnd == mainHwnd && !lastAnchorRect.IsEmpty && lastAnchorSeenMs > 0);
                if (hasSample && lastFound) {
                    int curW = curRect.Right - curRect.Left;
                    int curH = curRect.Bottom - curRect.Top;
                    int sampW = lastSampleMainRect.Right - lastSampleMainRect.Left;
                    int sampH = lastSampleMainRect.Bottom - lastSampleMainRect.Top;

                    double targetLeft;
                    double targetCenterY = curRect.Bottom - relCenterFromBottomPx;
                    if (curW == sampW && curH == sampH) {
                        // Exact 1:1 lock during window move
                        targetLeft = curRect.Left + relGapLeftPx;
                    } else {
                        // Smooth centered prediction during live resize until UIA snaps exact
                        targetLeft = curRect.Left + relGapLeftPx + (curW - sampW) * 0.5;
                    }

                    double windowCap = Math.Max(0.0, (curRect.Right - 20.0) - targetLeft);
                    double availCap = windowCap;
                    if (relRightGuardFromRightPx > 0 || (curW == sampW && lastRightGuardLeft > 0)) {
                        double guardPx = (curW == sampW && lastRightGuardLeft > 0)
                            ? lastRightGuardLeft
                            : (curRect.Right - relRightGuardFromRightPx);
                        if (guardPx > 0 && guardPx <= curRect.Right + 5) {
                            double guardCap = Math.Max(0.0, guardPx - targetLeft - 10.0);
                            availCap = Math.Min(windowCap, guardCap);
                        }
                    }
                    outAvailWidthPx = availCap;

                    outLeftPx = (int)Math.Round(targetLeft);
                    outTopPx = (int)Math.Round(targetCenterY - overlayHeightPx / 2.0);
                    double minTop = curRect.Top + 40.0;
                    double maxTop = curRect.Bottom - overlayHeightPx - 2.0;
                    if (outTopPx < minTop) outTopPx = (int)Math.Round(minTop);
                    if (outTopPx > maxTop) outTopPx = (int)Math.Round(maxTop);
                    outAnchorHeightPx = lastAnchorHeightPx;
                    return true;
                }

                // Explicit confirmed absence hides immediately (Voice/Settings)
                if (lastDiscoveryCompleted && !lastFound) {
                    hideForNoComposer = true;
                    return false;
                }

                // Short grace period prevents flicker only during in-flight rediscovery
                if (hasSample && (now - lastAnchorSeenMs) <= 180) {
                    int curW = curRect.Right - curRect.Left;
                    int sampW = lastSampleMainRect.Right - lastSampleMainRect.Left;
                    double targetLeft = curRect.Left + relGapLeftPx + (curW - sampW) * 0.5;
                    double targetCenterY = curRect.Bottom - relCenterFromBottomPx;
                    outAvailWidthPx = Math.Max(0.0, (curRect.Right - 20.0) - targetLeft);
                    outLeftPx = (int)Math.Round(targetLeft);
                    outTopPx = (int)Math.Round(targetCenterY - overlayHeightPx / 2.0);
                    outAnchorHeightPx = lastAnchorHeightPx;
                    return true;
                }

                hideForNoComposer = true;
                return false;
            }
        }

        public static bool TryGetAnchor(IntPtr mainHwnd, out Rect anchorPx, out double rightGuardLeftPx) {
            lock (Sync) {
                if (lastFound && lastResultMainHwnd == mainHwnd && !lastAnchorRect.IsEmpty) {
                    anchorPx = lastAnchorRect;
                    rightGuardLeftPx = lastRightGuardLeft;
                    return true;
                }
            }
            anchorPx = Rect.Empty;
            rightGuardLeftPx = 0;
            return false;
        }
    }
}
'@

# Enable DPI awareness BEFORE any GetWindowRect / UIA / XAML layout calls
[ContextMeter.Native]::EnableDpiAwareness()

[xml]$xaml = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Overlay.xaml') -Raw -Encoding UTF8
$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*[@Name]')) { $ui[$node.Name] = $window.FindName($node.Name) }

# Attach custom vector icons & throughput chart
$ctxRing = New-Object ContextMeter.ContextRing
$ui.ContextRingHost.Children.Add($ctxRing) | Out-Null

$speedIcon = New-Object ContextMeter.SpeedGaugeIcon
$ui.SpeedIconHost.Children.Add($speedIcon) | Out-Null

$quotaIcon = New-Object ContextMeter.QuotaRingIcon
$ui.QuotaIconHost.Children.Add($quotaIcon) | Out-Null

$chart = New-Object ContextMeter.ThroughputChart
$ui.ChartHost.Children.Add($chart) | Out-Null

if ($ValidateOnly) { Write-Output 'XAML and native helper compiled successfully.'; exit 0 }

. (Join-Path $PSScriptRoot 'Settings.ps1')
$settings = Get-MonitorSettings
$systemLanguage = [Globalization.CultureInfo]::GetCultureInfo([int][ContextMeter.Native]::GetUserDefaultUILanguage()).Name
$selectedLanguage = Resolve-MonitorLanguage $(if ($Language) { $Language } else { $settings.language }) $systemLanguage
$script:strings = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'locales.json') -Raw -Encoding UTF8 | ConvertFrom-Json).$selectedLanguage
function L([string]$key) {
    $v = $script:strings.$key
    if ($null -eq $v) { return $key }
    return [string]$v
}

# Apply localized static labels
$labelMap = @{
    LblContextWindow   = 'ContextWindow'
    LblUsedPrefix      = 'UsedPrefix'
    LblCatMessages     = 'CatMessages'
    LblCatSystemPrompt = 'CatSystemPrompt'
    LblCatSystemTools  = 'CatSystemTools'
    LblCatSubagents    = 'CatSubagents'
    LblCatSkills       = 'CatSkills'
    LblCatPlugins      = 'CatPlugins'
    LblRemainingSpace  = 'RemainingSpace'
    LblCacheReuse      = 'CacheReuse'
    LblNewStepInput    = 'NewStepInput'
    LblSubagentContext = 'SubagentContext'
    LblSessionStats    = 'SessionStats'
    LblTurnsSteps      = 'TurnsSteps'
    LblActualModel     = 'ActualModel'
    LblCumulativeTokens= 'CumulativeTokens'
    LblApiReferenceCost= 'ApiReferenceCost'
    LblAvgSpeed        = 'AvgSpeed'
    LblPeakSpeed       = 'PeakSpeed'
    LblLastSpeed       = 'LastSpeed'
    LblRecentThroughput= 'RecentThroughput'
    LblLegendSpeed     = 'LegendSpeed'
    LblLegendCache     = 'LegendCache'
    LblStreaming       = 'Streaming'
    LblCacheHit        = 'CacheHit'
    LblMoreStats       = 'MoreStats'
    LblModelTime       = 'ModelTime'
    LblToolTime        = 'ToolTime'
    LblTtft            = 'Ttft'
    LblQuotaTitle          = 'QuotaTitle'
    LblQuota5h             = 'Quota5h'
    LblQuota7d             = 'Quota7d'
    LblQuotaSettings       = 'QuotaSettings'
    LblCredits             = 'CreditsLabel'
    LblModelUsage          = 'ModelUsage'
    LblPricingLink         = 'PricingLink'
    LblSettingsTitle       = 'SettingsTitle'
    LblSettingsTheme       = 'SettingsTheme'
    LblThemeLight          = 'SettingsThemeLight'
    LblThemeDark           = 'SettingsThemeDark'
    LblSettingsZoom        = 'SettingsZoom'
    LblSettingsAutoAnchor  = 'SettingsAutoAnchor'
    LblSettingsAutoAnchorSub = 'SettingsAutoAnchorSub'
    LblSettingsCenter      = 'SettingsCenterBtn'
    LblSettingsQuotaRefresh = 'SettingsQuotaRefresh'
    LblSettingsRefreshNow  = 'SettingsRefreshNow'
    LblSettingsAutoStart   = 'SettingsAutoStart'
    LblSettingsAutoStartSub = 'SettingsAutoStartSub'
    LblSettingsTip         = 'SettingsTip'
}
foreach ($name in $labelMap.Keys) {
    if ($ui.ContainsKey($name) -and $null -ne $ui[$name]) {
        $ui[$name].Text = L $labelMap[$name]
    }
}
$ui.BtnQuota5.Content     = L 'SettingsQuota5m'
$ui.BtnQuota15.Content    = L 'SettingsQuota15m'
$ui.BtnQuota30.Content    = L 'SettingsQuota30m'
$ui.BtnQuota60.Content    = L 'SettingsQuota60m'
$ui.BtnQuota0.Content     = L 'SettingsQuotaOff'
$ui.QuotaSettingsButton.ToolTip = L 'QuotaSettingsTip'
$ui.SettingsBackButton.ToolTip  = L 'SettingsBackTip'
$ui.DragHandle.ToolTip = L 'Drag'
$ui.SpeedButton.ToolTip = L 'SpeedTip'
$ui.QuotaButton.ToolTip = L 'QuotaTip'
$ui.QuotaRefreshButton.ToolTip = L 'QuotaRefresh'
$script:quotaSpinTransform = New-Object Windows.Media.RotateTransform 0.0
$ui.QuotaRefreshIconHost.RenderTransformOrigin = New-Object Windows.Point(0.5, 0.5)
$ui.QuotaRefreshIconHost.RenderTransform = $script:quotaSpinTransform
$script:quotaSpinActive = $false
$chart.EmptyText = L 'EmptyChart'

# Mutex & stop file
$createdNew = $false
$mutexName = if ($RenderPreview) { 'Local\CodexContextMonitor-preview-' + $PID } else { 'Local\CodexContextMonitor-v1' }
$mutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$createdNew)
if (-not $createdNew) { $mutex.Dispose(); exit 0 }
$stopPath = Join-Path $runtime 'stop.request'
if (-not $RenderPreview -and (Test-Path -LiteralPath $stopPath)) { Remove-Item -LiteralPath $stopPath }

function Limit-MonitorRatio([double]$ratio) {
    return [Math]::Max(0.0, [Math]::Min(1.0, $ratio))
}

$script:zoomSteps = @(100, 125, 150)
$placementPath = Join-Path $runtime 'placement.json'

function Read-MonitorPlacement {
    $value = @{
        layoutVersion       = 2
        autoAnchor          = $true
        theme               = 'light'
        leftRatio           = 0.5
        bottom              = 24.0
        scalePercent        = 100
        quotaRefreshMinutes = 15
    }
    $migrated = $false
    if (Test-Path -LiteralPath $placementPath) {
        try {
            $saved = Get-Content -LiteralPath $placementPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $saved.leftRatio) { $value.leftRatio = Limit-MonitorRatio ([double]$saved.leftRatio) }
            if ($null -ne $saved.bottom) { $value.bottom = [Math]::Max(0.0, [double]$saved.bottom) }
            if ($null -ne $saved.quotaRefreshMinutes) {
                try {
                    $qrm = [double]$saved.quotaRefreshMinutes
                    if ($qrm -eq 0) { $value.quotaRefreshMinutes = 0 }
                    else { $value.quotaRefreshMinutes = [int][Math]::Max(5, [Math]::Min(1440, [Math]::Round($qrm))) }
                } catch {}
            }
            if ([int]$saved.layoutVersion -ge 2) {
                $value.layoutVersion = [int]$saved.layoutVersion
                if ($null -ne $saved.autoAnchor) { $value.autoAnchor = [bool]$saved.autoAnchor }
                if ($saved.theme -eq 'dark' -or $saved.theme -eq 'light') { $value.theme = [string]$saved.theme }
                if ($script:zoomSteps -contains [int]$saved.scalePercent) { $value.scalePercent = [int]$saved.scalePercent }
            } else {
                # Migrate legacy placement to v2 defaults (auto-anchor light 100%)
                $value.layoutVersion = 2
                $value.autoAnchor = $true
                $value.theme = 'light'
                $value.scalePercent = 100
                $migrated = $true
            }
        } catch {}
    } else {
        $migrated = $true
    }
    if ($migrated) {
        try {
            $value | ConvertTo-Json | Set-Content -LiteralPath $placementPath -Encoding UTF8
        } catch {}
    }
    return $value
}

function Save-MonitorPlacement {
    try {
        $script:placement | ConvertTo-Json | Set-Content -LiteralPath $placementPath -Encoding UTF8
    } catch {}
}

function Set-MonitorDragPosition($bounds, [double]$left, [double]$top) {
    $span = [double]$bounds.right - [double]$bounds.left - [double]$window.Width
    if ($span -gt 0.0) { $script:placement.leftRatio = Limit-MonitorRatio (([double]$left - [double]$bounds.left) / $span) }
    $script:placement.bottom = [Math]::Max(0.0, ([double]$bounds.bottom - [double]$top - [double]$window.Height))
    $script:placement.autoAnchor = $false
    Save-MonitorPlacement
}

function Get-MonitorLeft($bounds) {
    $span = [Math]::Max(0.0, ([double]$bounds.right - [double]$bounds.left - [double]$window.Width))
    return ([double]$bounds.left + $span * [double]$script:placement.leftRatio)
}

# Runtime state
$script:placement = Read-MonitorPlacement
$script:dragging = $false
$script:closed = $false
$script:ownerHandle = [IntPtr]::Zero
$script:ownerPid = 0
$script:ownerCodexExe = ''
$script:ownerCodexExePid = 0
$script:quotaRefreshReqAt = [datetime]::MinValue
$script:quotaRefreshPreMs = [int64]0
$script:quotaRefreshPreSeq = 0
$script:quotaRefreshItems = @()
$script:syncingSettingsUi = $false
$script:ownerBounds = $null
$script:lastCheckedForeground = [IntPtr]::Zero
$script:nextFollowSync = [datetime]::MinValue
$script:lastState = $null
$script:lastStateWrite = [datetime]::MinValue
$script:nextOwnerScan = [datetime]::MinValue
$script:nextOwnerWrite = [datetime]::MinValue
$script:nextStatePoll = [datetime]::MinValue
$script:forceVisibleUntil = [datetime]::MinValue
$script:activeTab = ''
$script:lastClosedTab = ''
$script:popupClosedAt = [datetime]::MinValue
$script:modelSignature = ''
$script:worker = $null
$script:readerStartedMs = 0.0
$script:nextReaderStartMs = 0.0
$script:readerFailures = 0
$script:readerErrorTask = $null
$script:recovering = $false
$script:currentScale = 1.0
$script:cardScale = 1.0
$script:codexZoomFactor = 1.0
$script:codexZoomFromUia = $false
$script:codexSansFontSize = 16.0
$script:codexFontScale = 1.0
$script:codexFontFamilyStack = 'Segoe UI, Microsoft YaHei, Microsoft YaHei UI'
$script:lastAppearanceSig = ''
$script:isDark = ($script:placement.theme -eq 'dark')
$script:quotaAvailable = $false
$script:hideForUnsupportedRoute = $false
$script:layoutMode = 'full'
$script:lastSpeedValue = $null
$script:lastContextPctText = '—'
$script:lastQuotaPctText = '—'
$script:recentSamples = @()
$script:settleTimer = $null
$script:popupWatchTimer = $null
$script:popupPrevMouseDown = $false
$script:lastDataRev = -1
$script:nextEnsureReader = [datetime]::MinValue
$script:nextOwnerAliveCheck = [datetime]::MinValue

# Theme helpers
function New-Brush([string]$hex) {
    return (New-Object Windows.Media.BrushConverter).ConvertFromString($hex)
}

function Apply-Theme([string]$themeName) {
    $dark = ($themeName -eq 'dark')
    $script:isDark = $dark
    $script:placement.theme = if ($dark) { 'dark' } else { 'light' }
    $res = $window.Resources
    if ($dark) {
        $res['CardBgBrush']        = New-Brush '#242529'
        $res['CardBorderBrush']    = New-Brush '#3A3C44'
        $res['InsetBgBrush']       = New-Brush '#1C1D21'
        $res['InsetBorderBrush']   = New-Brush '#32343B'
        $res['DividerBrush']       = New-Brush '#32343B'
        $res['TrackBgBrush']       = New-Brush '#34363E'
        $res['PrimaryTextBrush']   = New-Brush '#F3F4F6'
        $res['SecondaryTextBrush'] = New-Brush '#C4C7CE'
        $res['MutedTextBrush']     = New-Brush '#9CA3AF'
        $res['PillTextBrush']      = New-Brush '#D1D5DB'
        $res['PillIdleBgBrush']    = New-Brush '#01000000'
        $res['PillHoverBgBrush']   = New-Brush '#34363E'
        $res['PillActiveBgBrush']  = New-Brush '#3E414A'
        $res['BadgeBgBrush']       = New-Brush '#34363E'
        $res['BadgeTextBrush']     = New-Brush '#D1D5DB'
        $res['SeparatorBrush']           = New-Brush '#242529'
        $res['DragDotBrush']             = New-Brush '#71717A'
        $res['SegmentTrackBrush']        = New-Brush '#17181C'
        $res['SegmentActiveBgBrush']     = New-Brush '#31343D'
        $res['SegmentActiveBorderBrush'] = New-Brush '#474B58'
        $res['ToggleTrackOffBrush']      = New-Brush '#464954'
        $res['ToggleTrackOnBrush']       = New-Brush '#3B82F6'
        $res['AccentBrush']              = New-Brush '#60A5FA'
        $res['StatusDotOnBrush']         = New-Brush '#4ADE80'
        $res['StatusDotOffBrush']        = New-Brush '#6B7280'
    } else {
        $res['CardBgBrush']              = New-Brush '#FFFFFF'
        $res['CardBorderBrush']          = New-Brush '#E5E7EB'
        $res['InsetBgBrush']             = New-Brush '#FAFAFB'
        $res['InsetBorderBrush']         = New-Brush '#EBEDF0'
        $res['DividerBrush']             = New-Brush '#F0F1F3'
        $res['TrackBgBrush']             = New-Brush '#ECEDF0'
        $res['PrimaryTextBrush']         = New-Brush '#111827'
        $res['SecondaryTextBrush']       = New-Brush '#4B5563'
        $res['MutedTextBrush']           = New-Brush '#6B7280'
        $res['PillTextBrush']            = New-Brush '#5F6368'
        $res['PillIdleBgBrush']          = New-Brush '#01FFFFFF'
        $res['PillHoverBgBrush']         = New-Brush '#EFF1F4'
        $res['PillActiveBgBrush']        = New-Brush '#E8EBEE'
        $res['BadgeBgBrush']             = New-Brush '#F1F3F5'
        $res['BadgeTextBrush']           = New-Brush '#4B5563'
        $res['SeparatorBrush']           = New-Brush '#FFFFFF'
        $res['DragDotBrush']             = New-Brush '#9CA3AF'
        $res['SegmentTrackBrush']        = New-Brush '#EEF0F4'
        $res['SegmentActiveBgBrush']     = New-Brush '#FFFFFF'
        $res['SegmentActiveBorderBrush'] = New-Brush '#D8DCE3'
        $res['ToggleTrackOffBrush']      = New-Brush '#D5D9E0'
        $res['ToggleTrackOnBrush']       = New-Brush '#1F2328'
        $res['AccentBrush']              = New-Brush '#2563EB'
        $res['StatusDotOnBrush']         = New-Brush '#22C55E'
        $res['StatusDotOffBrush']        = New-Brush '#9CA3AF'
    }
    if ($null -ne $menu) { $menu.Resources = $window.Resources }
    $ctxRing.IsDark = $dark
    $speedIcon.IsDark = $dark
    $quotaIcon.IsDark = $dark
    $chart.IsDark = $dark
    if ($null -ne $script:themeLightItem) { $script:themeLightItem.IsChecked = (-not $dark) }
    if ($null -ne $script:themeDarkItem) { $script:themeDarkItem.IsChecked = $dark }
    if ($null -ne $script:lastState) { Set-Usage $script:lastState }
}

function Get-QuotaColorHex([double]$pct, [bool]$dark) {
    if ($pct -ge 50.0) { return $(if ($dark) { '#66BB6A' } else { '#3D8B37' }) }
    if ($pct -ge 20.0) { return $(if ($dark) { '#EAB308' } else { '#B07D0A' }) }
    return $(if ($dark) { '#F87171' } else { '#CC3333' })
}

function Push-AnchorMetrics {
    if ($RenderPreview) { return }
    $source = [Windows.PresentationSource]::FromVisual($window)
    if ($null -ne $source -and $null -ne $source.CompositionTarget) {
        $sx = [double]$source.CompositionTarget.TransformToDevice.M11
        $sy = [double]$source.CompositionTarget.TransformToDevice.M22
    } else {
        $dpi = [Windows.Media.VisualTreeHelper]::GetDpi($window)
        $sx = if ($dpi.DpiScaleX -gt 0.0) { [double]$dpi.DpiScaleX } else { 1.0 }
        $sy = if ($dpi.DpiScaleY -gt 0.0) { [double]$dpi.DpiScaleY } else { 1.0 }
    }
    $helper = New-Object Windows.Interop.WindowInteropHelper $window
    [ContextMeter.CodexAnchor]::SetOverlayMetrics(
        $helper.Handle,
        ([double]$window.Width * $sx),
        ([double]$window.Height * $sy),
        [bool]$script:placement.autoAnchor,
        [bool]$window.IsVisible,
        [bool]$ui.DetailsPopup.IsOpen
    )
}

function Update-WindowSize {
    foreach ($tb in @($ui.ContextPillText, $ui.SpeedPillText, $ui.QuotaPillText)) { $tb.InvalidateMeasure() }
    foreach ($b in @($ui.ContextButton, $ui.SpeedButton, $ui.QuotaButton)) { $b.InvalidateMeasure() }
    $ui.Bar.InvalidateMeasure()
    $ui.Bar.UpdateLayout()
    $ui.Bar.Measure((New-Object Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
    $scale = [double]$script:currentScale
    $w = [Math]::Ceiling($ui.Bar.DesiredSize.Width)
    $h = [Math]::Ceiling(32.0 * $scale)
    if ($w -lt 80) { $w = 80 }
    if ($window.Width -ne $w) { $window.Width = $w }
    if ($window.Height -ne $h) { $window.Height = $h }
    Push-AnchorMetrics
}

function Update-DragHandleVisibility {
    if ($script:placement.autoAnchor) {
        $ui.DragHandle.Visibility = 'Collapsed'
    } else {
        $ui.DragHandle.Visibility = 'Visible'
    }
    Update-WindowSize
}

function Apply-CodexTypography($appearance) {
    $sansPx = 16.0
    $winZoom = 1.0
    $customFont = ''
    if ($null -ne $appearance) {
        if ($null -ne $appearance.sans_font_size) {
            try { $sansPx = [double]$appearance.sans_font_size } catch { $sansPx = 16.0 }
        }
        if ($null -ne $appearance.window_zoom) {
            try { $winZoom = [Math]::Max(0.75, [Math]::Min(1.50, [double]$appearance.window_zoom)) } catch { $winZoom = 1.0 }
        }
        if ($script:isDark -and $appearance.dark_font_family) {
            $customFont = [string]$appearance.dark_font_family
        } elseif (-not $script:isDark -and $appearance.light_font_family) {
            $customFont = [string]$appearance.light_font_family
        }
    }
    $sansPx = [Math]::Max(11.0, [Math]::Min(24.0, $sansPx))
    $defaultStack = 'Segoe UI, Microsoft YaHei, Microsoft YaHei UI'
    $stack = if (-not [string]::IsNullOrWhiteSpace($customFont)) { $customFont + ', ' + $defaultStack } else { $defaultStack }
    $pillFs = [Math]::Round([Math]::Max(13.0, [Math]::Min(18.5, $sansPx * 0.94)), 1)
    $fontScale = [Math]::Round([Math]::Max(0.90, [Math]::Min(1.18, $sansPx / 15.5)), 3)
    $useZoomSeed = (-not $script:codexZoomFromUia -or -not $script:placement.autoAnchor)
    $zoomChanged = ($useZoomSeed -and [Math]::Abs($winZoom - [double]$script:codexZoomFactor) -ge 0.02)
    $sig = $stack + '|' + $pillFs + '|' + $fontScale + '|' + $(if ($useZoomSeed) { $winZoom } else { 'uia' })
    if ($sig -eq $script:lastAppearanceSig -and -not $zoomChanged) { return }
    $script:lastAppearanceSig = $sig
    if ($useZoomSeed) { $script:codexZoomFactor = $winZoom }
    $script:codexSansFontSize = $sansPx
    $script:codexFontScale = $fontScale
    $script:codexFontFamilyStack = $stack
    try {
        $ff = New-Object Windows.Media.FontFamily $stack
        $window.FontFamily = $ff
        $ui.DetailsHost.FontFamily = $ff
        if ($null -ne $menu) { $menu.FontFamily = $ff }
    } catch {}
    $chart.ChartFontFamily = $stack
    $ui.ContextPillText.FontSize = $pillFs
    $ui.SpeedPillText.FontSize = $pillFs
    $ui.QuotaPillText.FontSize = $pillFs
    Apply-EffectiveScale
}

function Apply-EffectiveScale {
    $baseScale = [double]$script:placement.scalePercent / 100.0
    $zoom = if ($script:placement.autoAnchor) { [double]$script:codexZoomFactor } else { 1.0 }
    $barScale = $baseScale * $zoom
    $cardZoom = 1.0 + ($zoom - 1.0) * 0.75
    $rawCardScale = [Math]::Max(0.82, [Math]::Min(1.30, $baseScale * $cardZoom * [double]$script:codexFontScale))
    $cardScale = [Math]::Round($rawCardScale * 8.0) / 8.0
    $script:currentScale = $barScale
    $script:cardScale = $cardScale
    $barTf = [Windows.Media.ScaleTransform]::new($barScale, $barScale)
    $cardTf = [Windows.Media.ScaleTransform]::new($cardScale, $cardScale)
    $ui.Bar.LayoutTransform = $barTf
    $ui.ContextCard.LayoutTransform = $cardTf
    $ui.StatsCard.LayoutTransform = $cardTf
    $ui.QuotaCard.LayoutTransform = $cardTf
    $ui.SettingsCard.LayoutTransform = $cardTf
    $ui.DetailsPopup.VerticalOffset = 6.0 * $barScale
    Update-WindowSize
}

function Sync-SettingsCardState {
    if ($script:syncingSettingsUi) { return }
    $script:syncingSettingsUi = $true
    try {
        $ui.BtnThemeLight.IsChecked = (-not $script:isDark)
        $ui.BtnThemeDark.IsChecked  = $script:isDark
        $sp = [int]$script:placement.scalePercent
        $ui.BtnZoom100.IsChecked = ($sp -eq 100)
        $ui.BtnZoom125.IsChecked = ($sp -eq 125)
        $ui.BtnZoom150.IsChecked = ($sp -eq 150)
        $autoAnchor = [bool]$script:placement.autoAnchor
        $ui.ToggleAutoAnchor.IsChecked = $autoAnchor
        $ui.BtnSettingsCenter.Visibility = if ($autoAnchor) { 'Collapsed' } else { 'Visible' }
        $qm = [int]$script:placement.quotaRefreshMinutes
        $ui.BtnQuota5.IsChecked  = ($qm -eq 5)
        $ui.BtnQuota15.IsChecked = ($qm -eq 15)
        $ui.BtnQuota30.IsChecked = ($qm -eq 30)
        $ui.BtnQuota60.IsChecked = ($qm -eq 60)
        $ui.BtnQuota0.IsChecked  = ($qm -eq 0)
        $ui.LblSettingsQuotaHint.Text = L $(if ($qm -eq 0) { 'SettingsQuotaHintOff' } else { 'SettingsQuotaHintOn' })
        $ui.QuotaStatusDot.Fill = $window.Resources[$(if ($qm -eq 0) { 'StatusDotOffBrush' } else { 'StatusDotOnBrush' })]
        $ui.ToggleAutoStart.IsChecked = (Get-MonitorAutoStartEnabled)
        if ($null -ne $script:autoAnchorItem) { $script:autoAnchorItem.IsChecked = $autoAnchor }
        if ($null -ne $script:themeLightItem) { $script:themeLightItem.IsChecked = (-not $script:isDark) }
        if ($null -ne $script:themeDarkItem)  { $script:themeDarkItem.IsChecked  = $script:isDark }
        foreach ($zi in $script:zoomItems) { $zi.IsChecked = ([int]$zi.Tag -eq $sp) }
        foreach ($qi in $script:quotaRefreshItems) { $qi.IsChecked = ([int]$qi.Tag -eq $qm) }
        if ($null -ne $script:autoStartItem) { $script:autoStartItem.IsChecked = [bool]$ui.ToggleAutoStart.IsChecked }
    } finally {
        $script:syncingSettingsUi = $false
    }
}

function Set-MonitorZoom([int]$percent, [bool]$keepOpen = $false) {
    if ($script:zoomSteps -notcontains $percent) { return }
    if (-not $keepOpen) {
        $ui.DetailsPopup.IsOpen = $false
        $script:activeTab = ''
    }
    $script:placement.scalePercent = $percent
    Apply-EffectiveScale
    foreach ($item in $script:zoomItems) { $item.IsChecked = ([int]$item.Tag -eq $percent) }
    if ($keepOpen -and $ui.DetailsPopup.IsOpen) { Position-PopupForTab $script:activeTab }
}

function New-StyledMenuItem([string]$header, [bool]$checkable = $false) {
    $mi = New-Object Windows.Controls.MenuItem
    $mi.Style = $window.Resources['ModernMenuItemStyle']
    $mi.Header = $header
    if ($checkable) { $mi.IsCheckable = $true }
    return $mi
}

function New-StyledSeparator {
    $sep = New-Object Windows.Controls.Separator
    $sep.Style = $window.Resources['ModernMenuSeparatorStyle']
    return $sep
}

# Build modern rounded right-click context menu
$menu = New-Object Windows.Controls.ContextMenu
$menu.Style = $window.Resources['ModernContextMenuStyle']
$menu.Resources = $window.Resources
$menu.FontSize = 13.0

$openSettingsItem = New-StyledMenuItem (L 'MenuOpenSettings')
$openSettingsItem.Add_Click({
    Open-Tab 'settings'
})
[void]$menu.Items.Add($openSettingsItem)

[void]$menu.Items.Add((New-StyledSeparator))

$script:autoAnchorItem = New-StyledMenuItem (L 'MenuAutoAnchor') $true
$script:autoAnchorItem.IsChecked = [bool]$script:placement.autoAnchor
$script:autoAnchorItem.Add_Click({
    $script:placement.autoAnchor = [bool]$script:autoAnchorItem.IsChecked
    Update-DragHandleVisibility
    Apply-EffectiveScale
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})
[void]$menu.Items.Add($script:autoAnchorItem)

$centerAction = New-StyledMenuItem (L 'MenuCenter')
$centerAction.Add_Click({
    $ui.DetailsPopup.IsOpen = $false
    $script:activeTab = ''
    $script:placement.autoAnchor = $false
    $script:autoAnchorItem.IsChecked = $false
    $script:placement.leftRatio = 0.5
    Update-DragHandleVisibility
    Apply-EffectiveScale
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})
[void]$menu.Items.Add($centerAction)

[void]$menu.Items.Add((New-StyledSeparator))

$script:themeLightItem = New-StyledMenuItem (L 'MenuThemeLight') $true
$script:themeLightItem.Add_Click({
    Apply-Theme 'light'
    Save-MonitorPlacement
    Sync-SettingsCardState
})
[void]$menu.Items.Add($script:themeLightItem)

$script:themeDarkItem = New-StyledMenuItem (L 'MenuThemeDark') $true
$script:themeDarkItem.Add_Click({
    Apply-Theme 'dark'
    Save-MonitorPlacement
    Sync-SettingsCardState
})
[void]$menu.Items.Add($script:themeDarkItem)

[void]$menu.Items.Add((New-StyledSeparator))

$script:zoomItems = @()
foreach ($step in $script:zoomSteps) {
    $item = New-StyledMenuItem ((L 'MenuZoom') -f $step) $true
    $item.Tag = $step
    $item.Add_Click({
        param($sender, $eventArgs)
        Set-MonitorZoom ([int]$sender.Tag)
        Save-MonitorPlacement
        Sync-SettingsCardState
        if (-not $RenderPreview) { Follow-Owner }
    })
    $script:zoomItems += $item
    [void]$menu.Items.Add($item)
}

function Set-QuotaRefreshVisual([bool]$spinning) {
    $ui.QuotaRefreshButton.IsEnabled = (-not $spinning)
    $ui.QuotaRefreshButton.ToolTip = L $(if ($spinning) { 'QuotaRefreshing' } else { 'QuotaRefresh' })
    $ui.BtnSettingsRefreshNow.IsEnabled = (-not $spinning)
    $ui.LblSettingsRefreshNow.Text = L $(if ($spinning) { 'QuotaRefreshing' } else { 'SettingsRefreshNow' })
    if ($spinning -and -not $script:quotaSpinActive) {
        $script:quotaSpinActive = $true
        if (-not $RenderPreview) {
            $anim = New-Object Windows.Media.Animation.DoubleAnimation
            $anim.From = 0.0
            $anim.To = 360.0
            $anim.Duration = New-Object Windows.Duration([timespan]::FromMilliseconds(850))
            $anim.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $script:quotaSpinTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $anim)
        }
    } elseif (-not $spinning -and $script:quotaSpinActive) {
        $script:quotaSpinActive = $false
        $script:quotaSpinTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
        $script:quotaSpinTransform.Angle = 0.0
    }
}

function Format-QuotaUpdatedText($quota) {
    if ($null -ne $quota -and $null -ne $quota.updated_at_ms) {
        $dtUpd = [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$quota.updated_at_ms).ToLocalTime()
        $fmtUpd = if ($dtUpd.Date -eq [datetime]::Now.Date) { $dtUpd.ToString('HH:mm:ss') } else { $dtUpd.ToString('MM/dd HH:mm') }
        return (L 'QuotaUpdated') -f $fmtUpd
    }
    return ''
}

function Request-QuotaRefresh {
    try {
        $reqPath = Join-Path $runtime 'quota-refresh.request'
        [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() | Set-Content -LiteralPath $reqPath -Encoding ASCII
        $script:quotaRefreshPreMs = if ($null -ne $script:lastState -and $null -ne $script:lastState.quota -and $null -ne $script:lastState.quota.updated_at_ms) { [int64]$script:lastState.quota.updated_at_ms } else { [int64]0 }
        $script:quotaRefreshPreSeq = if ($null -ne $script:lastState -and $null -ne $script:lastState.quota -and $null -ne $script:lastState.quota.refresh_seq) { [int]$script:lastState.quota.refresh_seq } else { 0 }
        $script:quotaRefreshReqAt = [datetime]::UtcNow
        Set-QuotaRefreshVisual $true
        $refreshText = L 'QuotaRefreshing'
        if ($ui.ValQuotaUpdated.Text -and $ui.ValQuotaUpdated.Text -ne '—' -and $ui.ValQuotaUpdated.Text -notlike ('*' + $refreshText + '*')) {
            $ui.ValQuotaUpdated.Text = $ui.ValQuotaUpdated.Text + ' · ' + $refreshText
        } else {
            $ui.ValQuotaUpdated.Text = $refreshText
        }
    } catch {}
}

[void]$menu.Items.Add((New-StyledSeparator))

$quotaRefreshNowItem = New-StyledMenuItem (L 'MenuQuotaRefreshNow')
$quotaRefreshNowItem.Add_Click({ Request-QuotaRefresh })
[void]$menu.Items.Add($quotaRefreshNowItem)

$quotaAutoMenu = New-StyledMenuItem (L 'MenuQuotaAutoRefresh')
$script:quotaRefreshItems = @()
foreach ($opt in @(
    @{ mins = 5;  key = 'MenuQuotaEvery5m' },
    @{ mins = 15; key = 'MenuQuotaEvery15m' },
    @{ mins = 30; key = 'MenuQuotaEvery30m' },
    @{ mins = 60; key = 'MenuQuotaEvery1h' },
    @{ mins = 0;  key = 'MenuQuotaOff' }
)) {
    $qItem = New-StyledMenuItem (L $opt.key) $true
    $qItem.Tag = $opt.mins
    $qItem.IsChecked = ([int]$script:placement.quotaRefreshMinutes -eq $opt.mins)
    $qItem.Add_Click({
        param($sender, $eventArgs)
        $chosen = [int]$sender.Tag
        $script:placement.quotaRefreshMinutes = $chosen
        foreach ($qi in $script:quotaRefreshItems) { $qi.IsChecked = ([int]$qi.Tag -eq $chosen) }
        Save-MonitorPlacement
        Sync-SettingsCardState
    })
    $script:quotaRefreshItems += $qItem
    [void]$quotaAutoMenu.Items.Add($qItem)
}
[void]$menu.Items.Add($quotaAutoMenu)

[void]$menu.Items.Add((New-StyledSeparator))

$script:autoStartItem = New-StyledMenuItem (L 'MenuAutoStart') $true
$script:autoStartItem.IsChecked = (Get-MonitorAutoStartEnabled)
$script:autoStartItem.Add_Click({
    Set-MonitorAutoStart ([bool]$script:autoStartItem.IsChecked)
    $script:autoStartItem.IsChecked = (Get-MonitorAutoStartEnabled)
    Sync-SettingsCardState
})
[void]$menu.Items.Add($script:autoStartItem)

$ui.BarHost.ContextMenu = $menu
$menu.Add_Opened({
    Close-DetailsPopup
    $menu.Resources = $window.Resources
    Sync-SettingsCardState
})

# Formatters
function Format-TokensLower($number) {
    if ($null -eq $number) { return '—' }
    $v = [double]$number
    if ($v -ge 1000000) { return ('{0:0.0}m' -f ($v / 1000000.0)) }
    if ($v -ge 1000) { return ('{0:0.0}k' -f ($v / 1000.0)) }
    return ('{0:0}' -f $v)
}

function Format-TokensUpper($number) {
    if ($null -eq $number) { return '—' }
    $v = [double]$number
    if ($v -ge 1000000) { return ('{0:0.0}M' -f ($v / 1000000.0)) }
    if ($v -ge 1000) { return ('{0:0.0}K' -f ($v / 1000.0)) }
    return ('{0:0}' -f $v)
}

function Format-Cost($number) {
    if ($null -eq $number) { return (L 'Unpriced') }
    $v = [double]$number
    if ($v -gt 0 -and $v -lt 0.01) { return ('$' + ('{0:0.0000}' -f $v)) }
    return ('$' + ('{0:0.00}' -f $v))
}

function Format-Duration($ms) {
    if ($null -eq $ms -or [double]$ms -le 0) { return '—' }
    $sec = [Math]::Round([double]$ms / 1000.0)
    if ($sec -lt 60) {
        if ($selectedLanguage -eq 'zh-CN') { return ('{0:0.0}秒' -f ([double]$ms / 1000.0)) }
        return ('{0:0.0}s' -f ([double]$ms / 1000.0))
    }
    $m = [Math]::Floor($sec / 60.0)
    $s = $sec - $m * 60.0
    if ($m -lt 60) {
        if ($selectedLanguage -eq 'zh-CN') { return ('{0:0}分{1:00}秒' -f $m, $s) }
        return ('{0:0}m {1:00}s' -f $m, $s)
    }
    $h = [Math]::Floor($m / 60.0)
    $m2 = $m - $h * 60.0
    if ($selectedLanguage -eq 'zh-CN') { return ('{0:0}时{1:00}分' -f $h, $m2) }
    return ('{0:0}h {1:00}m' -f $h, $m2)
}

function Format-QuotaWindowLabel($winMins, [bool]$isSecondary) {
    if ($null -eq $winMins -or [double]$winMins -le 0) {
        return (L $(if ($isSecondary) { 'QuotaSecondaryFallback' } else { 'QuotaPrimaryFallback' }))
    }
    $m = [int][Math]::Round([double]$winMins)
    if ($m -lt 60) {
        if ($selectedLanguage -eq 'zh-CN') { return ('{0} 分钟剩余' -f $m) }
        return ('{0}m remaining' -f $m)
    }
    if ($m -lt 1440) {
        $h = [int][Math]::Round($m / 60.0)
        if ($selectedLanguage -eq 'zh-CN') { return ('{0} 小时剩余' -f $h) }
        return ('{0}-hour remaining' -f $h)
    }
    if ($m -lt 40320) {
        $d = [int][Math]::Round($m / 1440.0)
        if ($selectedLanguage -eq 'zh-CN') { return ('{0} 天剩余' -f $d) }
        return ('{0}-day remaining' -f $d)
    }
    $mo = [Math]::Max(1, [int][Math]::Round($m / 43200.0))
    if ($selectedLanguage -eq 'zh-CN') { return ('{0} 个月剩余' -f $mo) }
    return ('{0}-month remaining' -f $mo)
}

function Format-ResetTime($resetsAt, [bool]$expired, [bool]$isWeekly) {
    if ($expired) { return (L 'QuotaResetDone') }
    if ($null -eq $resetsAt) { return '—' }
    $target = [DateTimeOffset]::FromUnixTimeSeconds([int64]$resetsAt).ToLocalTime()
    $now = [DateTimeOffset]::Now
    $diff = $target - $now
    if ($diff.TotalSeconds -le 0) { return (L 'QuotaResetDone') }
    if ($isWeekly) {
        if ($selectedLanguage -eq 'zh-CN') {
            return ('{0}月{1}日 {2:HH:mm} 重置' -f $target.Month, $target.Day, $target)
        }
        return ('Resets {0:MMM d, HH:mm}' -f $target)
    }
    $hrs = [Math]::Floor($diff.TotalHours)
    $mins = $diff.Minutes
    if ($selectedLanguage -eq 'zh-CN') {
        if ($hrs -ge 1) { return ('约 {0}小时{1}分后重置 ({2:HH:mm})' -f $hrs, $mins, $target) }
        return ('约 {0}分后重置 ({1:HH:mm})' -f [Math]::Max(1, $mins), $target)
    }
    if ($hrs -ge 1) { return ('Resets in {0}h {1}m ({2:HH:mm})' -f $hrs, $mins, $target) }
    return ('Resets in {0}m ({1:HH:mm})' -f [Math]::Max(1, $mins), $target)
}

function Update-ActivePillStyles {
    foreach ($btn in @($ui.ContextButton, $ui.SpeedButton, $ui.QuotaButton)) {
        $btn.Background = $window.Resources['PillIdleBgBrush']
    }
    Push-AnchorMetrics
}

function Close-DetailsPopup {
    if ($null -ne $script:popupWatchTimer) { $script:popupWatchTimer.Stop() }
    $chart.SetPopupVisible($false)
    if ($ui.DetailsPopup.IsOpen) {
        $ui.DetailsPopup.IsOpen = $false
    } else {
        Update-ActivePillStyles
    }
}

function Update-ChartFooter([int]$sampleIdx) {
    $samples = $script:recentSamples
    if ($sampleIdx -ge 0 -and $null -ne $samples -and $sampleIdx -lt $samples.Count) {
        $s = $samples[$sampleIdx]
        $outTok = if ($null -ne $s.output_tokens) { [string]$s.output_tokens } else { '—' }
        if ($null -ne $s.ttft_ms) {
            $ui.ValChartFooter.Text = (L 'FooterHoverOutputTtft') -f ($sampleIdx + 1), $samples.Count, $outTok, (Format-Duration $s.ttft_ms)
        } else {
            $ui.ValChartFooter.Text = (L 'FooterHoverOutputOnly') -f ($sampleIdx + 1), $samples.Count, $outTok
        }
        return
    }
    $ss = if ($null -ne $script:lastState) { $script:lastState.session_stats } else { $null }
    if ($null -ne $ss -and $null -ne $ss.last_output_tokens) {
        if ($null -ne $ss.last_ttft_ms) {
            $ui.ValChartFooter.Text = (L 'FooterOutputTtft') -f ([string]$ss.last_output_tokens), (Format-Duration $ss.last_ttft_ms)
        } else {
            $ui.ValChartFooter.Text = (L 'FooterOutputOnly') -f ([string]$ss.last_output_tokens)
        }
    } else {
        $ui.ValChartFooter.Text = '—'
    }
}

$chart.OnHoverChanged = [Action[int]]{ param($idx) Update-ChartFooter $idx }

function Position-PopupForTab([string]$tab) {
    $cardWidth = if ($tab -eq 'quota' -or $tab -eq 'settings') { 300.0 } else { 340.0 }
    $cScale = [double]$script:cardScale
    $popupOuterW = $cardWidth * $cScale + 28.0
    $targetBtn = switch ($tab) {
        'stats'    { $ui.SpeedButton }
        'quota'    { $ui.QuotaButton }
        'settings' { $ui.QuotaButton }
        default    { $ui.ContextButton }
    }
    $btnRightX = 0.0
    try {
        if ($targetBtn.IsVisible -and $ui.BarHost.IsVisible) {
            if ($targetBtn.ActualWidth -le 0) { $ui.BarHost.UpdateLayout() }
            $ptRight = $targetBtn.TranslatePoint((New-Object Windows.Point($targetBtn.ActualWidth, 0)), $ui.BarHost)
            $btnRightX = $ptRight.X
        }
    } catch {}
    # Align card right edge flush with clicked pill right edge (opens leftward, matching Antigravity)
    $offset = $btnRightX - ($cardWidth * $cScale + 14.0)
    if ($null -ne $script:ownerBounds -and -not $RenderPreview) {
        $absLeft = $window.Left + $offset
        $minLeft = [double]$script:ownerBounds.left + 4.0
        $maxLeft = [double]$script:ownerBounds.right - $popupOuterW - 4.0
        if ($absLeft -gt $maxLeft) { $offset = $maxLeft - $window.Left }
        if ($window.Left + $offset -lt $minLeft) { $offset = $minLeft - $window.Left }
    }
    if ([Math]::Abs([double]$ui.DetailsPopup.HorizontalOffset - $offset) -lt 0.001) {
        $ui.DetailsPopup.HorizontalOffset = $offset + 0.01
    }
    $ui.DetailsPopup.HorizontalOffset = $offset
}

function Open-Tab([string]$tab) {
    $ui.ContextCard.Visibility  = if ($tab -eq 'context')  { 'Visible' } else { 'Collapsed' }
    $ui.StatsCard.Visibility    = if ($tab -eq 'stats')    { 'Visible' } else { 'Collapsed' }
    $ui.QuotaCard.Visibility    = if ($tab -eq 'quota')    { 'Visible' } else { 'Collapsed' }
    $ui.SettingsCard.Visibility = if ($tab -eq 'settings') { 'Visible' } else { 'Collapsed' }
    $script:activeTab = $tab
    if ($tab -eq 'settings') { Sync-SettingsCardState }
    Position-PopupForTab $tab
    $ui.DetailsPopup.IsOpen = $true
    if ($tab -eq 'stats') {
        $chart.SetPopupVisible($true)
        if (-not $RenderPreview) { $chart.PlayReveal() }
    } else {
        $chart.SetPopupVisible($false)
    }
    if (-not $RenderPreview -and $null -ne $script:popupWatchTimer) {
        $script:popupPrevMouseDown = [ContextMeter.Native]::IsAnyMouseButtonDown()
        $script:popupWatchTimer.Start()
    }
    Update-ActivePillStyles
}

function Toggle-Tab([string]$tab) {
    if ($ui.DetailsPopup.IsOpen -and $script:activeTab -eq $tab) {
        Close-DetailsPopup
        return
    }
    Open-Tab $tab
}

function Test-UnsupportedCodexRoute($data) {
    $route = if ($null -ne $data -and $null -ne $data.active_window -and $data.active_window.route) { [string]$data.active_window.route } else { '' }
    if ($route -match '^/(dots|dot|settings|preferences|skills|plugins|automations|memories|voice)(/|$)') {
        return $true
    }
    return $false
}

function Set-Usage($data) {
    $script:lastState = $data
    $suppress = Test-UnsupportedCodexRoute $data
    if ($suppress -ne $script:hideForUnsupportedRoute) {
        $script:hideForUnsupportedRoute = $suppress
        [ContextMeter.CodexAnchor]::SetRouteSuppressed($suppress)
        if ($suppress) {
            Close-DetailsPopup
            if ($window.IsVisible) {
                $window.Hide()
                Push-AnchorMetrics
            }
        }
    }
    Apply-CodexTypography $data.codex_appearance
    $ready = $data.history_complete -ne $false
    $dark = $script:isDark

    # -------- Pill 1: Context % --------
    $ui.ContextButton.ToolTip = (L 'ContextTip') -f $data.title
    if ($null -ne $data.percent -and $ready) {
        $pct = [double]$data.percent
        $ui.ContextPillText.Text = '{0:0.0}%' -f $pct
        $ctxRing.Percent = $pct
        $ui.ContextPercentLarge.Text = '{0:0.0}%' -f $pct
        $ui.ContextRatioText.Text = (Format-TokensLower $data.usage.total_tokens) + ' / ' + (Format-TokensLower $data.window)
    } else {
        $ui.ContextPillText.Text = '—'
        $ctxRing.Percent = [double]::NaN
        $ui.ContextPercentLarge.Text = '—'
        $ui.ContextRatioText.Text = if (-not $ready) { L 'Indexing' } elseif ($data.compacted) { L 'Compacted' } elseif (-not $data.thread_id) { L 'NoChat' } else { L 'Waiting' }
    }

    # -------- Pill 2: Speed tok/s --------
    $ss = $data.session_stats
    $displaySpeed = $null
    if ($null -ne $ss -and $null -ne $ss.last_speed_tps) {
        $displaySpeed = [double]$ss.last_speed_tps
    } elseif ($null -ne $data.speed_tps) {
        $displaySpeed = [double]$data.speed_tps
    }
    $script:lastSpeedValue = $displaySpeed
    $script:lastContextPctText = $ui.ContextPillText.Text
    $speedUnit = if ($script:layoutMode -eq 'tight') { 't/s' } else { 'tok/s' }
    if ($null -ne $displaySpeed -and $displaySpeed -gt 0) {
        $ui.SpeedPillText.Text = ('{0:0.0} {1}' -f $displaySpeed, $speedUnit)
        $ui.SpeedPillText.Foreground = New-Brush $(if ($dark) { '#66BB6A' } else { '#4A8E38' })
        $speedIcon.Active = $true
        $ui.SpeedButton.ToolTip = ((L 'SpeedTip') + "`n" + ('{0:0.0} tok/s' -f $displaySpeed))
    } else {
        $ui.SpeedPillText.Text = ('— {0}' -f $speedUnit)
        $ui.SpeedPillText.Foreground = New-Brush $(if ($dark) { '#9CA3AF' } else { '#6B7280' })
        $speedIcon.Active = $false
        $ui.SpeedButton.ToolTip = L 'SpeedTip'
    }

    # -------- Pill 3: Quota % --------
    $quota = $data.quota
    if ($null -ne $quota -and $null -ne $quota.display_percent) {
        $script:quotaAvailable = $true
        $qPct = [double]$quota.display_percent
        $qHex = Get-QuotaColorHex $qPct $dark
        $ui.QuotaPillText.Text = '{0:0}%' -f $qPct
        $script:lastQuotaPctText = $ui.QuotaPillText.Text
        $ui.QuotaPillText.Foreground = New-Brush $qHex
        $quotaIcon.Percent = $qPct
        $ui.QuotaButton.ToolTip = ((L 'QuotaTip') + "`n" + $script:lastQuotaPctText)
        if ($script:layoutMode -in @('full', 'tight', 'icons')) {
            $ui.QuotaButton.Visibility = 'Visible'
        } else {
            $ui.QuotaButton.Visibility = 'Collapsed'
        }
    } else {
        $script:quotaAvailable = $false
        $ui.QuotaPillText.Text = '—'
        $script:lastQuotaPctText = '—'
        $ui.QuotaPillText.Foreground = New-Brush '#9CA3AF'
        $quotaIcon.Percent = [double]::NaN
        $ui.QuotaButton.ToolTip = L 'QuotaTip'
        $ui.QuotaButton.Visibility = 'Collapsed'
    }
    $ui.ContextButton.ToolTip = ((L 'ContextTip') -f $data.title) + $(if ($script:layoutMode -eq 'icons') { "`n" + $script:lastContextPctText } else { '' })

    # -------- Card 1: Context Window Breakdown --------
    $cb = $data.context_breakdown
    $catControls = @{
        messages      = @{ seg = $ui.SegMessages;     tok = $ui.ValTokMessages;     pct = $ui.ValPctMessages;     sub = $ui.SubMessages;     chev = $ui.ChevronMessages }
        system_prompt = @{ seg = $ui.SegSystemPrompt; tok = $ui.ValTokSystemPrompt; pct = $ui.ValPctSystemPrompt; sub = $ui.SubSystemPrompt; chev = $ui.ChevronSystemPrompt }
        system_tools  = @{ seg = $ui.SegSystemTools;  tok = $ui.ValTokSystemTools;  pct = $ui.ValPctSystemTools;  sub = $ui.SubSystemTools;  chev = $ui.ChevronSystemTools }
        subagents     = @{ seg = $ui.SegSubagents;    tok = $ui.ValTokSubagents;    pct = $ui.ValPctSubagents;    sub = $ui.SubSubagents;    chev = $ui.ChevronSubagents }
        skills        = @{ seg = $ui.SegSkills;       tok = $ui.ValTokSkills;       pct = $ui.ValPctSkills;       sub = $ui.SubSkills;       chev = $ui.ChevronSkills }
        plugins       = @{ seg = $ui.SegPlugins;      tok = $ui.ValTokPlugins;      pct = $ui.ValPctPlugins;      sub = $ui.SubPlugins;      chev = $ui.ChevronPlugins }
    }
    $seps = @($ui.Sep1, $ui.Sep2, $ui.Sep3, $ui.Sep4, $ui.Sep5)
    $barTotalW = 302.0
    if ($null -ne $cb -and $ready) {
        $cats = @($cb.categories)
        $windowVal = [double]$data.window
        $orderKeys = @('messages', 'system_prompt', 'system_tools', 'subagents', 'skills', 'plugins')
        $segWidths = @{}
        $nonZeroCount = 0
        foreach ($c in $cats) {
            if ($null -eq $c) { continue }
            $k = [string]$c.key
            if (-not $catControls.ContainsKey($k)) { continue }
            $ctrl = $catControls[$k]
            $tokNum = [double]$c.tokens
            $ctrl.tok.Text = Format-TokensLower $tokNum
            $ctrl.pct.Text = '{0:0.0}%' -f [double]$c.percent
            $children = @($c.children | Where-Object { $null -ne $_ })
            if ($children.Count -gt 0) {
                $ctrl.chev.Visibility = 'Visible'
                $subRows = @($children | ForEach-Object {
                    [pscustomobject]@{ label = [string]$_.label; tokensText = (Format-TokensLower $_.tokens) }
                })
                $ctrl.sub.ItemsSource = $subRows
            } else {
                $ctrl.chev.Visibility = 'Collapsed'
                $ctrl.sub.ItemsSource = $null
                $ctrl.sub.Visibility = 'Collapsed'
            }
            $w = if ($windowVal -gt 0 -and $tokNum -gt 0) { [Math]::Max(2.0, $barTotalW * $tokNum / $windowVal) } else { 0.0 }
            $segWidths[$k] = $w
            if ($w -gt 0) { $nonZeroCount++ }
        }
        $sepTotal = if ($nonZeroCount -gt 1) { ($nonZeroCount - 1) * 1.5 } else { 0.0 }
        $rawSumW = 0.0
        foreach ($k in $orderKeys) { if ($segWidths.ContainsKey($k)) { $rawSumW += $segWidths[$k] } }
        $scaleW = if (($rawSumW + $sepTotal) -gt $barTotalW -and $rawSumW -gt 0) { ($barTotalW - $sepTotal) / $rawSumW } else { 1.0 }
        $seenAny = $false
        for ($i = 0; $i -lt $orderKeys.Count; $i++) {
            $k = $orderKeys[$i]
            $w = if ($segWidths.ContainsKey($k)) { $segWidths[$k] * $scaleW } else { 0.0 }
            $catControls[$k].seg.Width = $w
            if ($i -gt 0) {
                if ($seenAny -and $w -gt 0) { $seps[$i - 1].Width = 1.5 } else { $seps[$i - 1].Width = 0.0 }
            }
            if ($w -gt 0) { $seenAny = $true }
        }

        $ui.ValTokRemaining.Text = Format-TokensLower $cb.remaining_tokens
        $ui.ValPctRemaining.Text = '{0:0.0}%' -f [double]$cb.remaining_percent

        $cPct = [double]$cb.cache_reuse_percent
        $nPct = [double]$cb.new_input_percent
        $cW = if ($cPct -gt 0) { $barTotalW * $cPct / 100.0 } else { 0.0 }
        $nW = if ($nPct -gt 0) { $barTotalW * $nPct / 100.0 } else { 0.0 }
        if ($cW -gt 0 -and $nW -gt 0) {
            if ($cW -lt 2.0) { $cW = 2.0 }
            if ($nW -lt 2.0) { $nW = 2.0 }
            $sumCN = $cW + $nW + 1.5
            if ($sumCN -gt $barTotalW) {
                $f = ($barTotalW - 1.5) / ($cW + $nW)
                $cW = $cW * $f
                $nW = $nW * $f
            }
            $ui.SepCache.Width = 1.5
        } else {
            $ui.SepCache.Width = 0.0
        }
        $ui.SegCacheReuse.Width = $cW
        $ui.SegNewInput.Width = $nW
        $ui.ValTokCacheReuse.Text = Format-TokensLower $cb.cache_reuse_tokens
        $ui.ValPctCacheReuse.Text = '{0:0.0}%' -f $cPct
        $ui.ValTokNewInput.Text = Format-TokensLower $cb.new_input_tokens
        $ui.ValPctNewInput.Text = '{0:0.0}%' -f $nPct
    } else {
        foreach ($k in $catControls.Keys) {
            $ctrl = $catControls[$k]
            $ctrl.seg.Width = 0
            $ctrl.tok.Text = '—'
            $ctrl.pct.Text = '—'
            $ctrl.chev.Visibility = 'Collapsed'
        }
        foreach ($s in $seps) { $s.Width = 0 }
        $ui.SegCacheReuse.Width = 0
        $ui.SegNewInput.Width = 0
        $ui.SepCache.Width = 0
        $ui.ValTokRemaining.Text = '—'
        $ui.ValPctRemaining.Text = '—'
        $ui.ValTokCacheReuse.Text = '—'
        $ui.ValPctCacheReuse.Text = '—'
        $ui.ValTokNewInput.Text = '—'
        $ui.ValPctNewInput.Text = '—'
    }

    # Optional subagent threads
    $subThreads = @($data.subagent_threads | Where-Object { $null -ne $_ })
    if ($subThreads.Count -gt 0) {
        $ui.SubagentSection.Visibility = 'Visible'
        $ui.SubagentThreadsList.ItemsSource = @($subThreads | ForEach-Object {
            [pscustomobject]@{ title = [string]$_.title; tokensText = (Format-TokensLower $_.tokens_used) }
        })
    } else {
        $ui.SubagentSection.Visibility = 'Collapsed'
        $ui.SubagentThreadsList.ItemsSource = $null
    }

    # -------- Card 2: Session Stats & Chart --------
    $bill = $data.billing
    if ($null -ne $ss) {
        $ui.ValTurnsSteps.Text = ('{0} / {1}' -f [int]$ss.turns, [int]$ss.steps)
        $ui.ValActualModel.Text = if ($ss.model) { [string]$ss.model } else { '—' }
        $ui.ValCumulativeTokens.Text = Format-TokensUpper $ss.total_tokens
        if (-not $ready) {
            $ui.ValApiCost.Text = L 'Calculating'
        } elseif ($ss.cost_partial) {
            $ui.ValApiCost.Text = (Format-Cost $ss.known_cost_usd) + (L 'PartialSuffix')
        } elseif ($null -ne $ss.cost_usd) {
            $ui.ValApiCost.Text = Format-Cost $ss.cost_usd
        } else {
            $ui.ValApiCost.Text = '—'
        }
        $pDate = if ($null -ne $bill -and $bill.pricing_date) { [string]$bill.pricing_date } else { '2026-12-27' }
        $ui.ValApiCost.ToolTip = (L 'EstimateHelp') -f $pDate
        $ui.LblApiReferenceCost.ToolTip = $ui.ValApiCost.ToolTip

        $ui.ValAvgSpeed.Text  = if ($null -ne $ss.avg_speed_tps)  { '{0:0.0} tok/s' -f [double]$ss.avg_speed_tps }  else { '—' }
        $ui.ValPeakSpeed.Text = if ($null -ne $ss.peak_speed_tps) { '{0:0.0} tok/s' -f [double]$ss.peak_speed_tps } else { '—' }
        $ui.ValLastSpeed.Text = if ($null -ne $ss.last_speed_tps) { '{0:0.0} tok/s' -f [double]$ss.last_speed_tps } else { '—' }

        $samples = @($ss.recent_samples | Where-Object { $null -ne $_ })
        $script:recentSamples = $samples
        $animateChart = ($ui.DetailsPopup.IsOpen -and $script:activeTab -eq 'stats' -and -not $RenderPreview)
        if ($samples.Count -gt 0) {
            $meanVal = if ($null -ne $ss.recent_avg_tps) { [double]$ss.recent_avg_tps } else { [double]::NaN }
            $ui.ValRecentMean.Text = (L 'RecentMeanFormat') -f $samples.Count, ('{0:0.0}' -f $meanVal)
            $sArr = [double[]]@($samples | ForEach-Object { [double]$_.tps })
            $cArr = [double[]]@($samples | ForEach-Object { [double]$_.cache_pct })
            $chart.SetData($sArr, $cArr, $meanVal, $animateChart)
        } else {
            $ui.ValRecentMean.Text = '—'
            $chart.SetData([double[]]@(), [double[]]@(), [double]::NaN, $false)
        }

        Update-ChartFooter $chart.HoverIndex

        $ui.ValCacheHit.Text = if ($null -ne $ss.cache_hit_percent) { '{0:0.0}%' -f [double]$ss.cache_hit_percent } else { '—' }
        $ui.ValModelTime.Text = Format-Duration $ss.model_time_ms
        $ui.ValToolTime.Text  = Format-Duration $ss.tool_time_ms
        $ui.ValTtft.Text      = if ($null -ne $ss.avg_ttft_ms) { Format-Duration $ss.avg_ttft_ms } else { '—' }
    } else {
        $script:recentSamples = @()
        $ui.ValTurnsSteps.Text = '—'
        $ui.ValActualModel.Text = if ($data.model) { [string]$data.model } else { '—' }
        $ui.ValCumulativeTokens.Text = '—'
        $ui.ValApiCost.Text = '—'
        $ui.ValAvgSpeed.Text = '—'
        $ui.ValPeakSpeed.Text = '—'
        $ui.ValLastSpeed.Text = '—'
        $ui.ValRecentMean.Text = '—'
        $ui.ValChartFooter.Text = '—'
        $ui.ValCacheHit.Text = '—'
        $ui.ValModelTime.Text = '—'
        $ui.ValToolTime.Text = '—'
        $ui.ValTtft.Text = '—'
        $chart.SetData([double[]]@(), [double[]]@(), [double]::NaN, $false)
    }

    $isRunning = ($data.running -eq $true)
    $chart.IsRunning = $isRunning
    if ($isRunning) {
        $ui.StreamingLiveDot.Visibility = 'Visible'
        $ui.StreamingBadge.Background = New-Brush $(if ($dark) { '#1D3324' } else { '#EAF7ED' })
        $ui.LblStreaming.Foreground = New-Brush $(if ($dark) { '#66BB6A' } else { '#2E7D32' })
    } else {
        $ui.StreamingLiveDot.Visibility = 'Collapsed'
        $ui.StreamingBadge.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'BadgeBgBrush')
        $ui.LblStreaming.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'BadgeTextBrush')
    }

    # More stats details
    if ($null -ne $bill) {
        $ui.ValTotalBreakdown.Text = (L 'TotalBreakdown') -f (Format-TokensUpper $bill.input_tokens), (Format-TokensUpper $bill.cached_input_tokens), (Format-TokensUpper $bill.output_tokens), (Format-TokensUpper $bill.reasoning_output_tokens)
        $sig = $bill | ConvertTo-Json -Depth 6 -Compress
        if ($sig -ne $script:modelSignature) {
            $rows = @($bill.models | Where-Object { $null -ne $_ } | ForEach-Object {
                $tip = ("{0}`nIn {1:N0} · Cached {2:N0} · Out {3:N0} ({4} req)" -f $_.model, $_.input_tokens, $_.cached_input_tokens, $_.output_tokens, $_.requests)
                $mName = if ($_.model -eq 'unknown') { L 'UnknownModel' } else { [string]$_.display_name }
                [pscustomobject]@{
                    name    = $mName
                    tokens  = (Format-TokensUpper $_.total_tokens)
                    cost    = (Format-Cost $_.cost_usd)
                    tooltip = $tip
                }
            })
            $ui.ModelsList.ItemsSource = $rows
            $script:modelSignature = $sig
        }
    }
    $cs = $data.client_speed
    if ($null -ne $cs) {
        $csVal = if ($cs.sampled_count -gt 0 -and $null -ne $cs.speed_tps) { '{0:0.0} tok/s' -f [double]$cs.speed_tps } else { '—' }
        $ui.ValClientLiveSpeed.Text = (L 'ClientSpeedLabel') + ': ' + ((L 'ClientSpeedVal') -f $csVal, [int]$cs.running_count, [int]$cs.sampled_count)
    } else {
        $ui.ValClientLiveSpeed.Text = ''
    }

    # -------- Card 3: Quota & Rate Limits --------
    $qBarMaxW = 262.0
    if ($null -ne $quota -and ($null -ne $quota.primary -or $null -ne $quota.secondary)) {
        $ui.QuotaEmptyText.Visibility = 'Collapsed'
        if ($quota.plan_type) {
            $pt = [string]$quota.plan_type
            $ui.PlanBadgeText.Text = $pt.Substring(0, 1).ToUpper() + $pt.Substring(1)
            $ui.PlanBadge.Visibility = 'Visible'
        } else {
            $ui.PlanBadge.Visibility = 'Collapsed'
        }
        $tipLines = @((L 'QuotaTip'))
        if ($null -ne $quota.primary) {
            $ui.QuotaPrimaryPanel.Visibility = 'Visible'
            $pWin = $quota.primary.window_minutes
            $pLabel = Format-QuotaWindowLabel $pWin $false
            $ui.LblQuota5h.Text = $pLabel
            $p5 = [double]$quota.primary.effective_remaining_percent
            $hex5 = Get-QuotaColorHex $p5 $dark
            $ui.ValQuota5hPct.Text = '{0:0}%' -f $p5
            $ui.ValQuota5hPct.Foreground = New-Brush $hex5
            $ui.BarQuota5h.Background = New-Brush $hex5
            $ui.BarQuota5h.Width = [Math]::Max(0.0, [Math]::Min($qBarMaxW, $qBarMaxW * $p5 / 100.0))
            $pIsLong = ($null -ne $pWin -and [double]$pWin -ge 1440.0)
            $ui.ValQuota5hReset.Text = Format-ResetTime $quota.primary.resets_at ([bool]$quota.primary.expired) $pIsLong
            $tipLines += ('{0}: {1:0}%' -f $pLabel, $p5)
        } else {
            $ui.QuotaPrimaryPanel.Visibility = 'Collapsed'
        }
        if ($null -ne $quota.secondary) {
            $ui.QuotaSecondaryPanel.Visibility = 'Visible'
            $sWin = $quota.secondary.window_minutes
            $sLabel = Format-QuotaWindowLabel $sWin $true
            $ui.LblQuota7d.Text = $sLabel
            $p7 = [double]$quota.secondary.effective_remaining_percent
            $hex7 = Get-QuotaColorHex $p7 $dark
            $ui.ValQuota7dPct.Text = '{0:0}%' -f $p7
            $ui.ValQuota7dPct.Foreground = New-Brush $hex7
            $ui.BarQuota7d.Background = New-Brush $hex7
            $ui.BarQuota7d.Width = [Math]::Max(0.0, [Math]::Min($qBarMaxW, $qBarMaxW * $p7 / 100.0))
            $sIsLong = if ($null -ne $sWin) { [double]$sWin -ge 1440.0 } else { $true }
            $ui.ValQuota7dReset.Text = Format-ResetTime $quota.secondary.resets_at ([bool]$quota.secondary.expired) $sIsLong
            $tipLines += ('{0}: {1:0}%' -f $sLabel, $p7)
        } else {
            $ui.QuotaSecondaryPanel.Visibility = 'Collapsed'
        }
        $ui.QuotaButton.ToolTip = ($tipLines -join "`n")
        if ($null -ne $quota.credits) {
            if ($quota.credits.unlimited) {
                $ui.ValCredits.Text = L 'CreditsUnlimited'
            } elseif ($quota.credits.has_credits -and $null -ne $quota.credits.balance) {
                $ui.ValCredits.Text = '$' + [string]$quota.credits.balance
            } else {
                $ui.ValCredits.Text = L 'CreditsNone'
            }
        } else {
            $ui.ValCredits.Text = L 'CreditsNone'
        }
        $ui.ValQuotaUpdated.Text = Format-QuotaUpdatedText $quota
    } else {
        $ui.QuotaEmptyText.Text = L 'QuotaNoData'
        $ui.QuotaEmptyText.Visibility = 'Visible'
        $ui.PlanBadge.Visibility = 'Collapsed'
        $ui.QuotaPrimaryPanel.Visibility = 'Collapsed'
        $ui.QuotaSecondaryPanel.Visibility = 'Collapsed'
        $ui.ValCredits.Text = '—'
        $ui.ValQuotaUpdated.Text = ''
    }

    $rpcRefreshing = ($null -ne $quota -and $quota.refreshing -eq $true)
    if ($rpcRefreshing) {
        $script:quotaRefreshReqAt = [datetime]::MinValue
    } elseif ($script:quotaRefreshReqAt -ne [datetime]::MinValue) {
        $curUpdMs = if ($null -ne $quota -and $null -ne $quota.updated_at_ms) { [int64]$quota.updated_at_ms } else { [int64]0 }
        $curSeq = if ($null -ne $quota -and $null -ne $quota.refresh_seq) { [int]$quota.refresh_seq } else { 0 }
        if ($curSeq -gt $script:quotaRefreshPreSeq -or $curUpdMs -gt $script:quotaRefreshPreMs -or ([datetime]::UtcNow - $script:quotaRefreshReqAt).TotalSeconds -ge 12.0) {
            $script:quotaRefreshReqAt = [datetime]::MinValue
        }
    }
    $isQuotaRefreshing = $rpcRefreshing -or ($script:quotaRefreshReqAt -ne [datetime]::MinValue)
    $ui.QuotaRefreshButton.Visibility = 'Visible'
    Set-QuotaRefreshVisual $isQuotaRefreshing
    if ($isQuotaRefreshing) {
        $refreshText = L 'QuotaRefreshing'
        if ($ui.ValQuotaUpdated.Text -and $ui.ValQuotaUpdated.Text -ne '—') {
            $ui.ValQuotaUpdated.Text = $ui.ValQuotaUpdated.Text + ' · ' + $refreshText
        } else {
            $ui.ValQuotaUpdated.Text = $refreshText
        }
    }

    Update-WindowSize
    Update-Age
}

function Update-Age {
    if ($RenderPreview) { return }
    $data = $script:lastState
    if ($null -eq $data) { return }
    if ($script:recovering -or ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$data.heartbeat_ms) -gt 6000) {
        $ui.ContextButton.ToolTip = L 'Stale'
    }
    if ($script:quotaRefreshReqAt -ne [datetime]::MinValue -and ([datetime]::UtcNow - $script:quotaRefreshReqAt).TotalSeconds -ge 12.0) {
        $script:quotaRefreshReqAt = [datetime]::MinValue
        if ($null -eq $data.quota -or $data.quota.refreshing -ne $true) {
            Set-QuotaRefreshVisual $false
            $ui.ValQuotaUpdated.Text = Format-QuotaUpdatedText $data.quota
        }
    }
}

function Select-BarLayoutMode([double]$availDip) {
    $s = [double]$script:currentScale
    $h = 14.0 * $s
    $rank = @{ 'hidden' = 0; 'icons' = 1; 'tight' = 2; 'full' = 3 }
    $curRank = if ($rank.ContainsKey($script:layoutMode)) { $rank[$script:layoutMode] } else { 3 }

    $fullNeed  = 310.0 * $s + $(if ($curRank -lt 3) { $h } else { 0.0 })
    $tightNeed = 248.0 * $s + $(if ($curRank -lt 2) { $h } else { 0.0 })
    $iconsNeed = 120.0 * $s + $(if ($curRank -lt 1) { $h } else { 0.0 })

    if ($availDip -ge $fullNeed)  { return 'full' }
    if ($availDip -ge $tightNeed) { return 'tight' }
    if ($availDip -ge $iconsNeed) { return 'icons' }
    return 'hidden'
}

function Set-BarLayoutMode([string]$mode) {
    if ($mode -eq $script:layoutMode) { return }
    $script:layoutMode = $mode
    if ($mode -eq 'hidden') {
        Close-DetailsPopup
        if ($window.IsVisible) { $window.Hide(); Push-AnchorMetrics }
        return
    }

    $btns  = @($ui.ContextButton, $ui.SpeedButton, $ui.QuotaButton)
    $texts = @($ui.ContextPillText, $ui.SpeedPillText, $ui.QuotaPillText)
    $icons = @($ui.ContextRingHost, $ui.SpeedIconHost, $ui.QuotaIconHost)

    if ($mode -eq 'full') {
        for ($i = 0; $i -lt 3; $i++) {
            $btns[$i].Width = [double]::NaN
            $btns[$i].Height = 32.0
            $btns[$i].Padding = New-Object Windows.Thickness(9, 2, 9, 2)
            $btns[$i].Margin = if ($i -lt 2) { New-Object Windows.Thickness(0, 0, 8, 0) } else { New-Object Windows.Thickness(0) }
            $texts[$i].Visibility = 'Visible'
            $icons[$i].Margin = New-Object Windows.Thickness(0, 0, 6, 0)
        }
        $ui.ContextButton.Visibility = 'Visible'
        $ui.SpeedButton.Visibility = 'Visible'
        $ui.QuotaButton.Visibility = if ($script:quotaAvailable) { 'Visible' } else { 'Collapsed' }
        $ui.SpeedPillText.Text = if ($null -ne $script:lastSpeedValue -and $script:lastSpeedValue -gt 0) { '{0:0.0} tok/s' -f [double]$script:lastSpeedValue } else { '— tok/s' }
    } elseif ($mode -eq 'tight') {
        for ($i = 0; $i -lt 3; $i++) {
            $btns[$i].Width = [double]::NaN
            $btns[$i].Height = 32.0
            $btns[$i].Padding = New-Object Windows.Thickness(6, 2, 6, 2)
            $btns[$i].Margin = if ($i -lt 2) { New-Object Windows.Thickness(0, 0, 3, 0) } else { New-Object Windows.Thickness(0) }
            $texts[$i].Visibility = 'Visible'
            $icons[$i].Margin = New-Object Windows.Thickness(0, 0, 4, 0)
        }
        $ui.ContextButton.Visibility = 'Visible'
        $ui.SpeedButton.Visibility = 'Visible'
        $ui.QuotaButton.Visibility = if ($script:quotaAvailable) { 'Visible' } else { 'Collapsed' }
        $ui.SpeedPillText.Text = if ($null -ne $script:lastSpeedValue -and $script:lastSpeedValue -gt 0) { '{0:0.0} t/s' -f [double]$script:lastSpeedValue } else { '— t/s' }
    } else {
        # Circular icon-only mode (all 3 icons visible when quota available)
        for ($i = 0; $i -lt 3; $i++) {
            $btns[$i].Width = 32.0
            $btns[$i].Height = 32.0
            $btns[$i].Padding = New-Object Windows.Thickness(0)
            $texts[$i].Visibility = 'Collapsed'
            $icons[$i].Margin = New-Object Windows.Thickness(0)
        }
        $ui.ContextButton.Visibility = 'Visible'
        $ui.SpeedButton.Visibility = 'Visible'
        $ui.QuotaButton.Visibility = if ($script:quotaAvailable) { 'Visible' } else { 'Collapsed' }
        $ui.ContextButton.Margin = New-Object Windows.Thickness(0, 0, 6, 0)
        $ui.SpeedButton.Margin   = if ($script:quotaAvailable) { New-Object Windows.Thickness(0, 0, 6, 0) } else { New-Object Windows.Thickness(0) }
        $ui.QuotaButton.Margin   = New-Object Windows.Thickness(0)
    }

    if ($null -ne $script:lastState) {
        $title = [string]$script:lastState.title
        $showVal = ($mode -eq 'icons')
        $ui.ContextButton.ToolTip = ((L 'ContextTip') -f $title) + $(if ($showVal) { "`n" + $script:lastContextPctText } else { '' })
        $ui.SpeedButton.ToolTip = (L 'SpeedTip') + $(if ($null -ne $script:lastSpeedValue -and $script:lastSpeedValue -gt 0) { "`n" + ('{0:0.0} tok/s' -f [double]$script:lastSpeedValue) } else { '' })
        $ui.QuotaButton.ToolTip = (L 'QuotaTip') + $(if ($script:quotaAvailable) { "`n" + $script:lastQuotaPctText } else { '' })
    }
    Update-WindowSize
}

function Sync-OverlayPosition([bool]$isMoveResizeEvent) {
    if ($script:dragging -or $script:closed -or $RenderPreview) { return }
    if ($script:hideForUnsupportedRoute) {
        Close-DetailsPopup
        if ($window.IsVisible) {
            $window.Hide()
            Push-AnchorMetrics
        }
        return
    }
    $owner = $script:ownerHandle
    if ($owner -eq [IntPtr]::Zero -or -not [ContextMeter.Native]::IsWindow($owner) -or [ContextMeter.Native]::IsIconic($owner) -or -not [ContextMeter.Native]::IsWindowVisible($owner)) {
        if ([datetime]::UtcNow -gt $script:forceVisibleUntil) {
            $ui.DetailsPopup.IsOpen = $false
            if ($window.IsVisible) {
                $window.Hide()
                Push-AnchorMetrics
            }
        }
        return
    }

    $rect = New-Object ContextMeter.Native+RECT
    if (-not [ContextMeter.Native]::GetWindowRect($owner, [ref]$rect)) { return }
    $source = [Windows.PresentationSource]::FromVisual($window)
    if ($null -ne $source -and $null -ne $source.CompositionTarget) {
        $sx = [double]$source.CompositionTarget.TransformToDevice.M11
        $sy = [double]$source.CompositionTarget.TransformToDevice.M22
    } else {
        $dpi = [Windows.Media.VisualTreeHelper]::GetDpi($window)
        $sx = if ($dpi.DpiScaleX -gt 0.0) { [double]$dpi.DpiScaleX } else { 1.0 }
        $sy = if ($dpi.DpiScaleY -gt 0.0) { [double]$dpi.DpiScaleY } else { 1.0 }
    }
    $bounds = @{ left = $rect.Left / $sx; top = $rect.Top / $sy; right = $rect.Right / $sx; bottom = $rect.Bottom / $sy }
    $script:ownerBounds = $bounds
    $helper = New-Object Windows.Interop.WindowInteropHelper $window
    $overlayHwnd = $helper.Handle

    if ($script:placement.autoAnchor) {
        if ($isMoveResizeEvent -and [ContextMeter.CodexAnchor]::NeedsResizeRefresh($owner)) {
            [ContextMeter.CodexAnchor]::RequestRefresh($owner, $true)
        }
        $overlayWpx = [double]$window.Width * $sx
        $overlayHpx = [double]$window.Height * $sy
        $leftPx = 0
        $topPx = 0
        $availWpx = 0.0
        $anchorHpx = 0.0
        $hideNoComposer = $false
        $ok = [ContextMeter.CodexAnchor]::ComputeAnchoredPosition(
            $owner,
            $overlayWpx,
            $overlayHpx,
            [ref]$leftPx,
            [ref]$topPx,
            [ref]$availWpx,
            [ref]$anchorHpx,
            [ref]$hideNoComposer
        )
        if ($ok) {
            # Adapt to Codex page zoom (baseline 更改权限 height at 1.0x zoom = 31.2 DIP)
            if ($anchorHpx -gt 16.0 -and $sy -gt 0.0) {
                $script:codexZoomFromUia = $true
                $rawZoom = ($anchorHpx / $sy) / 31.2
                $clampedZoom = [Math]::Max(0.75, [Math]::Min(1.50, $rawZoom))
                $targetZoom = if ([Math]::Abs($clampedZoom - 1.0) -lt 0.04) { 1.0 } else { [Math]::Round($clampedZoom * 20.0) / 20.0 }
                if ([Math]::Abs($targetZoom - [double]$script:codexZoomFactor) -ge 0.05) {
                    $script:codexZoomFactor = $targetZoom
                    Apply-EffectiveScale
                    $overlayWpx = [double]$window.Width * $sx
                    $overlayHpx = [double]$window.Height * $sy
                    [void][ContextMeter.CodexAnchor]::ComputeAnchoredPosition($owner, $overlayWpx, $overlayHpx, [ref]$leftPx, [ref]$topPx, [ref]$availWpx, [ref]$anchorHpx, [ref]$hideNoComposer)
                }
            }

            $availDip = [Math]::Max(0.0, $availWpx / $sx)
            $desiredMode = Select-BarLayoutMode $availDip
            if ($desiredMode -ne $script:layoutMode) {
                Set-BarLayoutMode $desiredMode
                if ($desiredMode -eq 'hidden') { return }
                $overlayWpx = [double]$window.Width * $sx
                $overlayHpx = [double]$window.Height * $sy
            } elseif ($desiredMode -eq 'hidden') {
                return
            }

            if (-not $window.IsVisible) {
                $window.Left = $leftPx / $sx
                $window.Top = $topPx / $sy
                $window.Show()
                if ($helper.Owner -ne $owner) { $helper.Owner = $owner }
            }
            Push-AnchorMetrics
            [ContextMeter.CodexAnchor]::ApplyFastPosition($owner, $false)
            [ContextMeter.CodexAnchor]::EnsureOverlayAboveOwner($owner)
            if ($ui.DetailsPopup.IsOpen) { Position-PopupForTab $script:activeTab }
            return
        }

        if ($hideNoComposer) {
            $ui.DetailsPopup.IsOpen = $false
            if ($window.IsVisible) {
                $window.Hide()
                Push-AnchorMetrics
            }
            return
        }
        # Still waiting for initial anchor discovery — keep hidden briefly so we don't flash at a wrong spot
        return
    }

    # Manual positioning mode
    if ($script:layoutMode -ne 'full') {
        Set-BarLayoutMode 'full'
    }
    $mLeftPx = [int][Math]::Round((Get-MonitorLeft $bounds) * $sx)
    $mTopPx = [int][Math]::Round([Math]::Max([double]$bounds.top + 40.0, [double]$bounds.bottom - [double]$script:placement.bottom - [double]$window.Height) * $sy)
    if (-not $window.IsVisible) { $window.Show() }
    $overlayHwnd = $helper.Handle
    if ($overlayHwnd -ne [IntPtr]::Zero) {
        [void][ContextMeter.Native]::SetWindowPos(
            $overlayHwnd,
            [IntPtr]::Zero,
            $mLeftPx,
            $mTopPx,
            0,
            0,
            ([ContextMeter.Native]::SWP_NOSIZE -bor [ContextMeter.Native]::SWP_NOZORDER -bor [ContextMeter.Native]::SWP_NOACTIVATE)
        )
        [ContextMeter.CodexAnchor]::EnsureOverlayAboveOwner($owner)
    }
    if ($ui.DetailsPopup.IsOpen) { Position-PopupForTab $script:activeTab }
}

function Ensure-OwnerHooks([IntPtr]$owner) {
    if ($owner -eq [IntPtr]::Zero -or $RenderPreview) {
        [ContextMeter.WindowTracker]::Detach()
        return
    }
    $helper = New-Object Windows.Interop.WindowInteropHelper $window
    if ($helper.Owner -ne $owner) { $helper.Owner = $owner }
    if ([ContextMeter.WindowTracker]::TrackedHandle -ne $owner) {
        $onLoc = [Action]{ Sync-OverlayPosition $true }
        $onMoveStart = [Action]{
            if ($ui.DetailsPopup.IsOpen) { $ui.DetailsPopup.IsOpen = $false }
        }
        $onMoveEnd = [Action]{
            if ($script:ownerHandle -ne [IntPtr]::Zero) {
                [ContextMeter.CodexAnchor]::RequestRefresh($script:ownerHandle, $true)
                if ($null -ne $script:settleTimer) {
                    $script:settleTimer.Stop()
                    $script:settleTimer.Start()
                }
            }
        }
        $onMin = [Action]{
            Sync-OverlayPosition $false
            if ($null -ne $script:settleTimer) {
                $script:settleTimer.Stop()
                $script:settleTimer.Start()
            }
        }
        [ContextMeter.WindowTracker]::Attach($owner, $onLoc, $onMoveStart, $onMoveEnd, $onMin)
    }
}

function Follow-Owner {
    if ($script:dragging -or $script:closed) { return }
    $now = [datetime]::UtcNow
    $prevOwner = $script:ownerHandle
    $foreground = [ContextMeter.Native]::GetForegroundWindow()
    if ($foreground -ne $script:lastCheckedForeground) {
        $script:lastCheckedForeground = $foreground
        [uint32]$foregroundPid = 0
        [void][ContextMeter.Native]::GetWindowThreadProcessId($foreground, [ref]$foregroundPid)
        if ($foregroundPid -ne $PID -and $foregroundPid -gt 0 -and $foreground -ne $script:ownerHandle) {
            $candidate = Get-Process -Id $foregroundPid -ErrorAction SilentlyContinue |
                Where-Object { ($_.ProcessName -eq 'ChatGPT' -or $_.ProcessName -eq 'Codex') -and $_.Path -match 'OpenAI[.\\].*Codex|OpenAI.Codex|[\\/]Codex[\\/]' }
            if ($null -ne $candidate) {
                $script:ownerHandle = [ContextMeter.Native]::GetAncestor($foreground, 2)
                $script:ownerPid = $candidate.Id
            }
        }
    }
    if (-not [ContextMeter.Native]::IsWindow($script:ownerHandle) -and $now -gt $script:nextOwnerScan) {
        $script:nextOwnerScan = $now.AddSeconds(3)
        $process = Get-CodexWindowProcess
        if ($null -ne $process) {
            $script:ownerHandle = $process.MainWindowHandle
            $script:ownerPid = $process.Id
        }
    }

    Ensure-OwnerHooks $script:ownerHandle

    if ($script:ownerPid -gt 0 -and $script:ownerPid -ne $script:ownerCodexExePid) {
        $script:ownerCodexExePid = $script:ownerPid
        $script:ownerCodexExe = ''
        try {
            $ownerProc = Get-Process -Id $script:ownerPid -ErrorAction SilentlyContinue
            if ($null -ne $ownerProc -and $ownerProc.Path) {
                $siblingCodex = Join-Path (Split-Path $ownerProc.Path) 'resources\codex.exe'
                if (Test-Path -LiteralPath $siblingCodex) { $script:ownerCodexExe = $siblingCodex }
            }
        } catch {}
    }

    if ($now -gt $script:nextOwnerWrite) {
        try {
            @{ process_id = $script:ownerPid; window_handle = $script:ownerHandle.ToInt64(); codex_exe = $script:ownerCodexExe; heartbeat_ms = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() } |
                ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $runtime 'owner.json') -Encoding UTF8
        } catch {}
        $script:nextOwnerWrite = $now.AddSeconds(1)
    }

    $ownerValid = ($script:ownerHandle -ne [IntPtr]::Zero -and [ContextMeter.Native]::IsWindow($script:ownerHandle) -and -not [ContextMeter.Native]::IsIconic($script:ownerHandle))
    if ($ownerValid -and $window.IsVisible) {
        [ContextMeter.CodexAnchor]::EnsureOverlayAboveOwner($script:ownerHandle)
    }
    if ($script:placement.autoAnchor -and $ownerValid) {
        [ContextMeter.CodexAnchor]::StartTrackingLoop($script:ownerHandle)
    }

    $ownerChanged = ($script:ownerHandle -ne $prevOwner)
    if ($ownerChanged -or -not $script:placement.autoAnchor -or -not $ownerValid -or -not $window.IsVisible -or $now -ge $script:nextFollowSync) {
        $script:nextFollowSync = $now.AddSeconds(2)
        Sync-OverlayPosition $false
    }
}

function Write-ReaderLog([string]$message) {
    try {
        $path = Join-Path $runtime 'reader-recovery.log'
        $previous = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { '' }
        $text = $previous + [DateTimeOffset]::UtcNow.ToString('o') + ' ' + $message + [Environment]::NewLine
        if ($text.Length -gt 65536) { $text = $text.Substring($text.Length - 49152) }
        [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
    } catch {}
}

function Start-Reader {
    try {
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $script:readerExecutable
        $startInfo.Arguments = '"' + (Join-Path $PSScriptRoot 'monitor.py') + '" --runtime "' + $runtime + '" --parent-pid ' + $PID
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
        $startInfo.RedirectStandardError = $true
        $startInfo.StandardErrorEncoding = [Text.Encoding]::UTF8
        $startInfo.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
        $script:worker = [Diagnostics.Process]::Start($startInfo)
        $script:readerErrorTask = $script:worker.StandardError.ReadToEndAsync()
        $script:readerStartedMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        $script:nextReaderStartMs = 0
        Write-ReaderLog ('started pid=' + $script:worker.Id)
    } catch {
        $script:worker = $null
        $script:recovering = $true
        $script:readerFailures++
        $delay = Get-MonitorReaderRetrySeconds $script:readerFailures
        $script:nextReaderStartMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + $delay * 1000
        Write-ReaderLog ('start-failed retry_seconds=' + $delay + ' ' + $_.Exception.Message)
    }
}

function Stop-Reader([string]$reason) {
    if ($null -eq $script:worker) { return $true }
    try {
        $readerPid = $script:worker.Id
        if (-not $script:worker.HasExited) { $script:worker.Kill() }
        if (-not $script:worker.WaitForExit(1000)) { return $false }
        $exitCode = $script:worker.ExitCode
        $errorText = ''
        try {
            if ($script:readerErrorTask -and $script:readerErrorTask.Wait(100)) {
                $errorText = [string]$script:readerErrorTask.Result
                if ($errorText.Length -gt 8192) { $errorText = $errorText.Substring($errorText.Length - 8192) }
            }
        } catch { $errorText = 'stderr unavailable: ' + $_.Exception.Message }
        Write-ReaderLog ($reason + ' pid=' + $readerPid + ' exit_code=' + $exitCode + ' ' + $errorText)
        $script:worker.Dispose()
        $script:worker = $null
        $script:readerErrorTask = $null
        return $true
    } catch {
        Write-ReaderLog ('stop-failed ' + $_.Exception.Message)
        return $false
    }
}

function Ensure-Reader {
    if ($script:closed) { return }
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $running = $null -ne $script:worker
    $exited = $running -and $script:worker.HasExited
    $heartbeatMs = if ($null -ne $script:lastState -and $null -ne $script:lastState.heartbeat_ms) { [double]$script:lastState.heartbeat_ms } else { 0.0 }
    $action = Get-MonitorReaderAction $running $exited $nowMs $script:readerStartedMs $heartbeatMs $script:nextReaderStartMs
    if ($action -eq 'restart') {
        $script:recovering = $true
        $reason = if ($exited) { 'exited' } else { 'heartbeat-timeout' }
        if (Stop-Reader $reason) {
            $script:readerFailures++
            $delay = Get-MonitorReaderRetrySeconds $script:readerFailures
            $script:nextReaderStartMs = $nowMs + $delay * 1000
            Write-ReaderLog ('retry_seconds=' + $delay)
        } else { $script:nextReaderStartMs = $nowMs + 5000 }
    } elseif ($action -eq 'start') { Start-Reader }
    elseif ($running -and -not $exited -and $heartbeatMs -ge $script:readerStartedMs -and $nowMs - $heartbeatMs -le 6000) {
        $script:recovering = $false
        if ($nowMs - $script:readerStartedMs -ge 60000) { $script:readerFailures = 0 }
    }
}

# Initialize theme, drag handle, & zoom
Apply-Theme $script:placement.theme
Update-DragHandleVisibility
Set-MonitorZoom $script:placement.scalePercent

# Preview rendering mode (renders bar + all 3 cards cleanly at 144 DPI)
if ($RenderPreview) {
    $previewData = Get-Content -LiteralPath $PreviewState -Raw -Encoding UTF8 | ConvertFrom-Json
    Set-Usage $previewData
    [void][IO.Directory]::CreateDirectory($PreviewOutput)

    function Render-ElementToPng([Windows.FrameworkElement]$el, [string]$outFile, [double]$bgAlpha) {
        $el.UpdateLayout()
        $el.InvalidateMeasure()
        $el.InvalidateArrange()
        $el.Measure((New-Object Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
        $w = [Math]::Ceiling($el.DesiredSize.Width)
        $h = [Math]::Ceiling($el.DesiredSize.Height)
        if ($w -lt 1) { $w = 1 }
        if ($h -lt 1) { $h = 1 }
        $el.Arrange((New-Object Windows.Rect(0, 0, $w, $h)))
        $el.UpdateLayout()
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap(([int]($w * 1.5)), ([int]($h * 1.5)), 144, 144, ([Windows.Media.PixelFormats]::Pbgra32))
        if ($bgAlpha -gt 0) {
            $dv = New-Object Windows.Media.DrawingVisual
            $dc = $dv.RenderOpen()
            $bgColor = if ($script:isDark) { [Windows.Media.Color]::FromArgb([byte](255 * $bgAlpha), 30, 31, 36) } else { [Windows.Media.Color]::FromArgb([byte](255 * $bgAlpha), 255, 255, 255) }
            $dc.DrawRectangle((New-Object Windows.Media.SolidColorBrush $bgColor), $null, (New-Object Windows.Rect(0, 0, $w, $h)))
            $dc.Close()
            $bmp.Render($dv)
        }
        $bmp.Render($el)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create($outFile)
        try { $enc.Save($fs) } finally { $fs.Dispose() }
    }

    # Bar on crisp white background so colors match Codex composer
    Set-BarLayoutMode 'full'
    Render-ElementToPng $ui.Bar (Join-Path $PreviewOutput 'preview-bar.png') 1.0

    # Compact icon-only bar preview (Antigravity Screenshot 2 style)
    Set-BarLayoutMode 'icons'
    Render-ElementToPng $ui.Bar (Join-Path $PreviewOutput 'preview-bar-compact.png') 1.0
    Set-BarLayoutMode 'full'

    # Each card rendered with outer shadow margin intact
    Sync-SettingsCardState
    foreach ($entry in @(
        @{ name = 'context';  el = $ui.ContextCard },
        @{ name = 'stats';    el = $ui.StatsCard },
        @{ name = 'quota';    el = $ui.QuotaCard },
        @{ name = 'settings'; el = $ui.SettingsCard }
    )) {
        $ui.ContextCard.Visibility  = if ($entry.name -eq 'context')  { 'Visible' } else { 'Collapsed' }
        $ui.StatsCard.Visibility    = if ($entry.name -eq 'stats')    { 'Visible' } else { 'Collapsed' }
        $ui.QuotaCard.Visibility    = if ($entry.name -eq 'quota')    { 'Visible' } else { 'Collapsed' }
        $ui.SettingsCard.Visibility = if ($entry.name -eq 'settings') { 'Visible' } else { 'Collapsed' }
        Render-ElementToPng $ui.DetailsHost (Join-Path $PreviewOutput ('preview-' + $entry.name + '.png')) 0.0
    }

    # Interactive hover state preview for Stats card
    $ui.ContextCard.Visibility  = 'Collapsed'
    $ui.StatsCard.Visibility    = 'Visible'
    $ui.QuotaCard.Visibility    = 'Collapsed'
    $ui.SettingsCard.Visibility = 'Collapsed'
    $hoverIdx = [Math]::Max(0, $script:recentSamples.Count - 4)
    $chart.SetHoverIndexForPreview($hoverIdx)
    Update-ChartFooter $hoverIdx
    Render-ElementToPng $ui.DetailsHost (Join-Path $PreviewOutput 'preview-stats-hover.png') 0.0
    $chart.SetHoverIndexForPreview(-1)
    Update-ChartFooter -1

    @{
        ok      = $true
        context = $ui.ContextPillText.Text
        speed   = $ui.SpeedPillText.Text
        quota   = $ui.QuotaPillText.Text
        cost    = $ui.ValApiCost.Text
    } | ConvertTo-Json -Compress
    $mutex.ReleaseMutex()
    $mutex.Dispose()
    exit 0
}

# Wire pill interactions
$ui.ContextButton.Add_Click({ Toggle-Tab 'context' })
$ui.SpeedButton.Add_Click({ Toggle-Tab 'stats' })
$ui.QuotaButton.Add_Click({ Toggle-Tab 'quota' })

$ui.DetailsPopup.Add_Closed({
    if ($null -ne $script:popupWatchTimer) { $script:popupWatchTimer.Stop() }
    $chart.SetPopupVisible($false)
    $script:lastClosedTab = $script:activeTab
    $script:popupClosedAt = [datetime]::UtcNow
    Update-ActivePillStyles
})

# Popup-only outside-click watcher (runs only while DetailsPopup is open, zero global hooks)
$script:popupWatchTimer = New-Object Windows.Threading.DispatcherTimer
$script:popupWatchTimer.Interval = [timespan]::FromMilliseconds(30)
$script:popupWatchTimer.Add_Tick({
    if (-not $ui.DetailsPopup.IsOpen -or $script:closed) {
        $script:popupWatchTimer.Stop()
        return
    }
    $fg = [ContextMeter.Native]::GetForegroundWindow()
    if ($fg -ne [IntPtr]::Zero -and $fg -ne $script:ownerHandle) {
        $fgPid = [uint32]0
        [void][ContextMeter.Native]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        if ($fgPid -ne [uint32]$PID) {
            Close-DetailsPopup
            return
        }
    }
    $isDown = [ContextMeter.Native]::IsAnyMouseButtonDown()
    if ($isDown -and -not $script:popupPrevMouseDown) {
        $pt = New-Object ContextMeter.Native+POINT
        if ([ContextMeter.Native]::GetCursorPos([ref]$pt)) {
            $inOverlay = $false
            $inPopup = $false
            $ovHelper = New-Object Windows.Interop.WindowInteropHelper $window
            if ($ovHelper.Handle -ne [IntPtr]::Zero -and $window.IsVisible) {
                $ovRect = New-Object ContextMeter.Native+RECT
                if ([ContextMeter.Native]::GetWindowRect($ovHelper.Handle, [ref]$ovRect)) {
                    $inOverlay = [ContextMeter.Native]::PointInRect($pt, $ovRect)
                }
            }
            $ps = [Windows.PresentationSource]::FromVisual($ui.DetailsHost)
            if ($ps -is [Windows.Interop.HwndSource] -and $ps.Handle -ne [IntPtr]::Zero) {
                $popRect = New-Object ContextMeter.Native+RECT
                if ([ContextMeter.Native]::GetWindowRect($ps.Handle, [ref]$popRect)) {
                    $inPopup = [ContextMeter.Native]::PointInRect($pt, $popRect)
                }
            }
            if (-not $inOverlay -and -not $inPopup) {
                Close-DetailsPopup
            }
        }
    }
    $script:popupPrevMouseDown = $isDown
})

$window.Add_PreviewKeyDown({
    if ($_.Key -eq 'Escape') { Close-DetailsPopup; $_.Handled = $true }
})
foreach ($card in @($ui.ContextCard, $ui.StatsCard, $ui.QuotaCard, $ui.SettingsCard)) {
    $card.Add_PreviewKeyDown({
        if ($_.Key -eq 'Escape') { Close-DetailsPopup; $_.Handled = $true }
    })
}

# Wire SettingsCard entry, back button, and controls
$ui.QuotaSettingsButton.Add_Click({ Open-Tab 'settings' })
$ui.SettingsBackButton.Add_Click({ Open-Tab 'quota' })

$ui.BtnThemeLight.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Apply-Theme 'light'
    Save-MonitorPlacement
    Sync-SettingsCardState
})
$ui.BtnThemeDark.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Apply-Theme 'dark'
    Save-MonitorPlacement
    Sync-SettingsCardState
})

$ui.BtnZoom100.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Set-MonitorZoom 100 $true
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})
$ui.BtnZoom125.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Set-MonitorZoom 125 $true
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})
$ui.BtnZoom150.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Set-MonitorZoom 150 $true
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})

$ui.ToggleAutoAnchor.Add_Click({
    if ($script:syncingSettingsUi) { return }
    $script:placement.autoAnchor = [bool]$ui.ToggleAutoAnchor.IsChecked
    Update-DragHandleVisibility
    Apply-EffectiveScale
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})

$ui.BtnSettingsCenter.Add_Click({
    if ($script:syncingSettingsUi) { return }
    $script:placement.autoAnchor = $false
    $script:placement.leftRatio = 0.5
    Update-DragHandleVisibility
    Apply-EffectiveScale
    Save-MonitorPlacement
    Sync-SettingsCardState
    if (-not $RenderPreview) { Follow-Owner }
})

$ui.BtnSettingsRefreshNow.Add_Click({ Request-QuotaRefresh })

foreach ($qPair in @(
    @{ btn = $ui.BtnQuota5;  mins = 5 },
    @{ btn = $ui.BtnQuota15; mins = 15 },
    @{ btn = $ui.BtnQuota30; mins = 30 },
    @{ btn = $ui.BtnQuota60; mins = 60 },
    @{ btn = $ui.BtnQuota0;  mins = 0 }
)) {
    $qPair.btn.Tag = $qPair.mins
    $qPair.btn.Add_Click({
        param($sender, $eventArgs)
        if ($script:syncingSettingsUi) { return }
        $script:placement.quotaRefreshMinutes = [int]$sender.Tag
        Save-MonitorPlacement
        Sync-SettingsCardState
    })
}

$ui.ToggleAutoStart.Add_Click({
    if ($script:syncingSettingsUi) { return }
    Set-MonitorAutoStart ([bool]$ui.ToggleAutoStart.IsChecked)
    Sync-SettingsCardState
})

# Wire expandable context category rows
$expandBindings = @(
    @{ btn = $ui.RowBtnMessages;     sub = $ui.SubMessages;     chev = $ui.ChevronMessages },
    @{ btn = $ui.RowBtnSystemPrompt; sub = $ui.SubSystemPrompt; chev = $ui.ChevronSystemPrompt },
    @{ btn = $ui.RowBtnSystemTools;  sub = $ui.SubSystemTools;  chev = $ui.ChevronSystemTools },
    @{ btn = $ui.RowBtnSubagents;    sub = $ui.SubSubagents;    chev = $ui.ChevronSubagents },
    @{ btn = $ui.RowBtnSkills;       sub = $ui.SubSkills;       chev = $ui.ChevronSkills },
    @{ btn = $ui.RowBtnPlugins;      sub = $ui.SubPlugins;      chev = $ui.ChevronPlugins }
)
foreach ($b in $expandBindings) {
    $b.btn.Tag = $b
    $b.btn.Add_Click({
        param($sender, $e)
        $info = $sender.Tag
        if ($null -eq $info.sub.ItemsSource -or @($info.sub.ItemsSource).Count -eq 0) { return }
        if ($info.sub.Visibility -eq 'Visible') {
            $info.sub.Visibility = 'Collapsed'
            $info.chev.Text = '›'
        } else {
            $info.sub.Visibility = 'Visible'
            $info.chev.Text = '⌄'
        }
    })
}

# Wire expandable More stats
$ui.MoreStatsButton.Add_Click({
    if ($ui.MoreStatsPanel.Visibility -eq 'Visible') {
        $ui.MoreStatsPanel.Visibility = 'Collapsed'
        $ui.ChevronMoreStats.Text = '›'
    } else {
        $ui.MoreStatsPanel.Visibility = 'Visible'
        $ui.ChevronMoreStats.Text = '⌄'
    }
})

$ui.PricingLinkButton.Add_Click({
    Start-Process 'https://developers.openai.com/api/docs/pricing'
})

$ui.QuotaRefreshButton.Add_Click({ Request-QuotaRefresh })

# Drag handle hover & reposition
$ui.Bar.Add_MouseEnter({ $ui.DragHandle.Opacity = 0.55 })
$ui.Bar.Add_MouseLeave({ $ui.DragHandle.Opacity = 0.0 })
$ui.DragHandle.Add_MouseLeftButtonDown({
    $ui.DetailsPopup.IsOpen = $false
    $script:dragging = $true
    try {
        $window.DragMove()
        if ($null -ne $script:ownerBounds) {
            Set-MonitorDragPosition $script:ownerBounds $window.Left $window.Top
            $script:autoAnchorItem.IsChecked = $false
            Update-DragHandleVisibility
            Apply-EffectiveScale
        }
    } finally {
        $script:dragging = $false
    }
    $_.Handled = $true
})

# One-shot post-resize settle timer (150ms) to catch Chromium layout finalize
$script:settleTimer = New-Object Windows.Threading.DispatcherTimer
$script:settleTimer.Interval = [timespan]::FromMilliseconds(150)
$script:settleTimer.Add_Tick({
    $script:settleTimer.Stop()
    if (-not $script:closed -and $script:ownerHandle -ne [IntPtr]::Zero) {
        [ContextMeter.CodexAnchor]::RequestRefresh($script:ownerHandle, $true)
        Sync-OverlayPosition $false
    }
})

# Marshal background UIA updates safely onto the WPF STA thread
[ContextMeter.CodexAnchor]::SetOnUpdated($window.Dispatcher, [Action]{ Sync-OverlayPosition $false })

# Locate Python & launch reader
$python = Find-MonitorPython $settings
if (-not $python) {
    if (-not $RenderPreview) {
        try {
            [void][Windows.MessageBox]::Show((L 'MissingPython'), 'Codex Context Monitor', 'OK', 'Information')
        } catch {}
    }
    exit 1
}
$script:readerExecutable = $python
if ((Split-Path $python -Leaf) -ieq 'pythonw.exe') {
    $consolePython = Join-Path (Split-Path $python) 'python.exe'
    if (Test-Path -LiteralPath $consolePython) { $script:readerExecutable = $consolePython }
}
Start-Reader

$watcherStopPath = Join-Path $runtime 'watcher-stop.request'
$script:nextWatcherCheck = [datetime]::UtcNow.AddSeconds(15)

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [timespan]::FromMilliseconds(250)
$timer.Add_Tick({
    try {
        if (Test-Path -LiteralPath $stopPath) { $window.Close(); return }
        $nowUtc = [datetime]::UtcNow
        if ($nowUtc -ge $script:nextWatcherCheck) {
            $script:nextWatcherCheck = $nowUtc.AddSeconds(30)
            if (-not (Test-Path -LiteralPath $watcherStopPath) -and -not [ContextMeter.Native]::IsMutexHeld('Local\CodexContextMonitor-watcher-v1')) {
                $pyWatcher = Join-Path $PSScriptRoot 'watcher.pyw'
                $pywExe = Join-Path (Split-Path $script:readerExecutable) 'pythonw.exe'
                if ((Test-Path -LiteralPath $pyWatcher) -and (Test-Path -LiteralPath $pywExe)) {
                    try {
                        $wsi = New-Object Diagnostics.ProcessStartInfo
                        $wsi.FileName = $pywExe
                        $wsi.Arguments = '"' + $pyWatcher + '"'
                        $wsi.WorkingDirectory = $PSScriptRoot
                        $wsi.UseShellExecute = $false
                        $wsi.CreateNoWindow = $true
                        [void][Diagnostics.Process]::Start($wsi)
                    } catch {}
                }
            }
        }
        if ($script:ownerPid -gt 0 -and (-not [ContextMeter.Native]::IsWindow($script:ownerHandle) -or $nowUtc -ge $script:nextOwnerAliveCheck)) {
            $script:nextOwnerAliveCheck = $nowUtc.AddSeconds(3)
            if (-not (Get-Process -Id $script:ownerPid -ErrorAction SilentlyContinue)) {
                $window.Close()
                return
            }
        }
        Follow-Owner
        if ($nowUtc -ge $script:nextEnsureReader) {
            $script:nextEnsureReader = $nowUtc.AddMilliseconds(500)
            Ensure-Reader
        }
        $stateFile = Get-Item -LiteralPath (Join-Path $runtime 'state.json') -ErrorAction SilentlyContinue
        if ($null -ne $stateFile -and $stateFile.LastWriteTimeUtc -ne $script:lastStateWrite) {
            try {
                $parsed = Get-Content -LiteralPath $stateFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                $script:lastStateWrite = $stateFile.LastWriteTimeUtc
                if ($null -ne $parsed.data_rev -and [int]$parsed.data_rev -eq $script:lastDataRev -and $null -ne $script:lastState) {
                    $script:lastState.heartbeat_ms = $parsed.heartbeat_ms
                    Update-Age
                } else {
                    $script:lastDataRev = if ($null -ne $parsed.data_rev) { [int]$parsed.data_rev } else { -1 }
                    Set-Usage $parsed
                    if ($script:placement.autoAnchor) { Sync-OverlayPosition $false }
                }
            } catch {
                # Brief atomic replace sharing violation; retry next tick
            }
        } else {
            Update-Age
        }
    } catch {
        $_.Exception.Message | Set-Content -LiteralPath (Join-Path $runtime 'timer-error.txt') -Encoding UTF8
    }
})

$window.Add_Closed({
    $script:closed = $true
    if ($script:quotaSpinActive) {
        $script:quotaSpinActive = $false
        $script:quotaSpinTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
        $script:quotaSpinTransform.Angle = 0.0
    }
    $chart.StopAnimations()
    Close-DetailsPopup
    $timer.Stop()
    if ($null -ne $script:settleTimer) { $script:settleTimer.Stop() }
    [ContextMeter.CodexAnchor]::SetOnUpdated($null, $null)
    [ContextMeter.CodexAnchor]::StopTrackingLoop()
    [ContextMeter.WindowTracker]::Detach()
    [void](Stop-Reader 'overlay-closed')
    $mutex.ReleaseMutex()
    $mutex.Dispose()
    [Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown()
})

Follow-Owner
$timer.Start()
[Windows.Threading.Dispatcher]::Run()
