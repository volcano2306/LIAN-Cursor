using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace LianCursorPanel
{
    // Retain the native range and keyboard/accessibility provider while painting a neutral thumb.
    internal sealed class SizeSlider : TrackBar
    {
        private bool pressed, hovered;
        private float scale = 1;
        internal SizeSlider()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
            TickStyle = TickStyle.None; AutoSize = false;
        }
        private float Inset { get { return 15 * scale; } }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            scale = g.DpiX / 96f;
            g.Clear(BackColor); g.SmoothingMode = SmoothingMode.AntiAlias;
            float center = Height / 2f, rail = 4 * scale;
            float length = Math.Max(1, Width - 2 * Inset);
            float x = Inset + length * (Value - Minimum) / Math.Max(1, Maximum - Minimum);
            var track = new RectangleF(Inset, center - rail / 2, length, rail);
            var thumb = new RectangleF(x - 12 * scale, center - 6 * scale, 24 * scale, 12 * scale);
            Color trackColor = SystemInformation.HighContrast ? SystemColors.ControlDark : Color.FromArgb(226, 227, 229);
            Color progress = SystemInformation.HighContrast ? SystemColors.ControlText : Color.FromArgb(178, 180, 184);
            int shade = !Enabled ? 171 : pressed ? 69 : hovered ? 91 : 108;
            Color thumbColor = SystemInformation.HighContrast ? SystemColors.Highlight : Color.FromArgb(shade, shade, shade);
            using (var path = Surface.Round(track, rail / 2))
            using (var brush = new SolidBrush(trackColor)) g.FillPath(brush, path);
            if (Enabled && x - Inset >= rail)
            {
                using (var path = Surface.Round(new RectangleF(Inset, track.Top, x - Inset, rail), rail / 2))
                using (var brush = new SolidBrush(progress)) g.FillPath(brush, path);
            }
            using (var path = Surface.Round(thumb, 3.5f * scale))
            using (var brush = new SolidBrush(thumbColor)) g.FillPath(brush, path);
            if (Focused && ShowFocusCues)
            {
                thumb.Inflate(2 * scale, 2 * scale);
                using (var path = Surface.Round(thumb, 5.5f * scale))
                using (var pen = new Pen(ForeColor, Math.Max(1, scale))) g.DrawPath(pen, path);
            }
        }
        private void MoveTo(int x)
        {
            double fraction = (x - Inset) / Math.Max(1, Width - 2 * Inset);
            double steps = (Maximum - Minimum) / (double)SmallChange;
            int step = (int)Math.Round(Math.Max(0, Math.Min(1, fraction)) * steps, MidpointRounding.AwayFromZero);
            Value = Minimum + step * SmallChange;
        }
        protected override void OnValueChanged(EventArgs e)
        {
            if (SmallChange > 1 && (Value - Minimum) % SmallChange != 0)
            {
                int step = (int)Math.Round((Value - Minimum) / (double)SmallChange);
                Value = Math.Min(Maximum, Minimum + step * SmallChange); return;
            }
            Invalidate(); base.OnValueChanged(e);
        }
        protected override void OnMouseEnter(EventArgs e) { hovered = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hovered = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
        protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
        protected override void WndProc(ref Message m)
        {
            int bits = unchecked((int)m.LParam.ToInt64()), x = (short)bits, y = (short)(bits >> 16);
            switch (m.Msg)
            {
                case 0x201: // WM_LBUTTONDOWN; clicking the rail selects the nearest physical size.
                case 0x203: // WM_LBUTTONDBLCLK
                    if (!Enabled) return;
                    Focus(); pressed = true; Capture = true;
                    OnMouseDown(new MouseEventArgs(MouseButtons.Left, 1, x, y, 0));
                    MoveTo(x); Invalidate(); return;
                case 0x200: // WM_MOUSEMOVE
                    if (pressed) { MoveTo(x); return; }
                    break;
                case 0x202: // WM_LBUTTONUP
                    if (pressed)
                    {
                        MoveTo(x); pressed = false; Capture = false;
                        OnMouseUp(new MouseEventArgs(MouseButtons.Left, 1, x, y, 0));
                        Invalidate(); return;
                    }
                    break;
                case 0x215: // WM_CAPTURECHANGED
                    pressed = false; Invalidate(); break;
            }
            base.WndProc(ref m);
        }
    }
}
