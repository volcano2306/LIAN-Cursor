using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace LianCursorPanel
{
    internal static class Surface
    {
        internal static GraphicsPath Round(RectangleF bounds, float radius)
        {
            var path = new GraphicsPath(); float d = radius * 2;
            path.AddArc(bounds.Left, bounds.Top, d, d, 180, 90);
            path.AddArc(bounds.Right - d, bounds.Top, d, d, 270, 90);
            path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
            path.AddArc(bounds.Left, bounds.Bottom - d, d, d, 90, 90);
            path.CloseFigure(); return path;
        }
    }

    internal sealed class SkinSwitch : CheckBox
    {
        internal SkinSwitch()
        {
            AutoCheck = false; AutoSize = false;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; g.Clear(BackColor); g.SmoothingMode = SmoothingMode.AntiAlias;
            float scale = g.DpiX / 96f, w = 37 * scale, h = 22 * scale;
            var pill = new RectangleF(Width - w - 2 * scale, (Height - h) / 2, w, h);
            using (var shape = Surface.Round(pill, h / 2))
            using (var fill = new SolidBrush(!Enabled ? Color.FromArgb(209, 211, 215) :
                                             Checked ? Color.FromArgb(37, 39, 42) : Color.FromArgb(176, 181, 188)))
                g.FillPath(fill, shape);
            float inset = 3 * scale, knob = h - 2 * inset;
            g.FillEllipse(Brushes.White, Checked ? pill.Right - inset - knob : pill.Left + inset, pill.Top + inset, knob, knob);
            var label = new Rectangle(0, 0, (int)(pill.Left - 8 * scale), Height);
            TextRenderer.DrawText(g, Checked ? "已启用" : "已关闭", Font, label, ForeColor,
                TextFormatFlags.Right | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, Rectangle.Inflate(ClientRectangle, -1, -1));
        }
    }

    internal sealed class Artwork : Control
    {
        private readonly Dictionary<int, Bitmap> images = new Dictionary<int, Bitmap>();
        private int pixels = 64;
        internal Artwork()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
            AccessibleRole = AccessibleRole.Graphic;
            AccessibleName = "正常选择指针预览";
            BackColor = Color.FromArgb(249, 249, 248);
            var app = Assembly.GetExecutingAssembly();
            foreach (int size in Backend.Sizes)
            using (Stream stream = app.GetManifestResourceStream("Arrow." + size + ".png"))
            using (var original = new Bitmap(stream))
                images.Add(size, new Bitmap(original));
        }
        internal int Pixels
        {
            set { pixels = value; AccessibleDescription = value + " 像素"; Invalidate(); }
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.Clear(Parent == null ? Color.White : Parent.BackColor);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var path = Surface.Round(new RectangleF(0, 0, Width - 1, Height - 1), 12 * g.DpiX / 96f))
            using (var fill = new SolidBrush(BackColor))
                g.FillPath(fill, path);
            int x = (Width - pixels) / 2, y = (Height - pixels) / 2;
            g.DrawImageUnscaled(images[pixels], x, y);
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing) foreach (Bitmap bitmap in images.Values) bitmap.Dispose();
            base.Dispose(disposing);
        }
    }

    internal sealed class ScaleMarks : Control
    {
        internal int EndPadding = 13;
        internal ScaleMarks()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
            AccessibleRole = AccessibleRole.None;
            TabStop = false;
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            float pad = Math.Max(EndPadding, g.MeasureString("128", Font).Width / 2 + 1);
            using (var brush = new SolidBrush(ForeColor))
            using (var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Near })
                foreach (int i in new[] { 0, Backend.Sizes.Length / 2, Backend.Sizes.Length - 1 })
                {
                    float center = pad + (Width - 2 * pad) * i / (Backend.Sizes.Length - 1);
                    g.DrawString(Backend.Sizes[i].ToString(), Font, brush, center, 0, format);
                }
        }
    }
}
