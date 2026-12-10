using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace LianCursorPanel
{
    internal sealed class PanelWindow : Form
    {
        private readonly Backend backend = new Backend();
        private readonly Label title = new Label(), sizeTitle = new Label(), sizeValue = new Label(), status = new Label();
        private readonly SkinSwitch toggle = new SkinSwitch();
        private readonly Button retry = new Button();
        private readonly Artwork preview = new Artwork();
        private readonly SizeSlider slider = new SizeSlider();
        private readonly ScaleMarks marks = new ScaleMarks();
        private readonly Timer debounce = new Timer { Interval = 260 };
        private readonly ToolTip tips = new ToolTip();
        private readonly Color canvas = Color.White;
        private ThemeState actual;
        private bool desired, busy, holding, closeAfter, retryEnabled;
        private int revision, dpi, retrySize;
        private string failure;
        private Font titleFont, labelFont, valueFont, normalFont, smallFont;

        [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);

        internal PanelWindow()
        {
            Text = "LIAN-MOUSE";
            AutoScaleMode = AutoScaleMode.None;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = canvas;
            ForeColor = Color.FromArgb(29, 31, 35);
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            title.Text = "LIAN-MOUSE";
            sizeTitle.Text = "指针尺寸";
            sizeValue.TextAlign = ContentAlignment.MiddleRight;
            status.AutoEllipsis = true;
            status.AccessibleName = "操作状态";
            toggle.TabIndex = 0;
            toggle.BackColor = canvas;
            toggle.Click += delegate {
                if (actual == null || closeAfter) return;
                failure = null; desired = !desired; revision++;
                debounce.Stop(); RefreshView(); Reconcile();
            };
            slider.AccessibleName = "指针尺寸";
            slider.Minimum = Backend.Sizes[0]; slider.Maximum = Backend.Sizes[Backend.Sizes.Length - 1];
            slider.SmallChange = 8; slider.LargeChange = 8; slider.Value = 64;
            slider.BackColor = canvas; slider.AutoSize = false; slider.TabIndex = 1;
            slider.MouseDown += delegate(object sender, MouseEventArgs e) { if (e.Button == MouseButtons.Left) holding = true; };
            slider.MouseUp += delegate { EndSlide(); };
            slider.MouseCaptureChanged += delegate { if (!slider.Capture) EndSlide(); };
            slider.ValueChanged += delegate {
                failure = null; revision++;
                if (actual != null && desired && !closeAfter) { debounce.Stop(); debounce.Start(); }
                RefreshView();
            };
            debounce.Tick += delegate { debounce.Stop(); if (!holding) Reconcile(); };
            retry.Text = "重试"; retry.FlatStyle = FlatStyle.Flat; retry.FlatAppearance.BorderSize = 0;
            retry.BackColor = Color.FromArgb(228, 230, 233); retry.TabIndex = 2;
            retry.Click += delegate {
                if (busy || closeAfter) return;
                failure = null;
                if (actual == null) { LoadState(); return; }
                slider.Value = retrySize;
                desired = retryEnabled; revision++; debounce.Stop(); RefreshView(); Reconcile();
            };
            Controls.AddRange(new Control[] { title, toggle, preview, sizeTitle, sizeValue, slider, marks, status, retry });
            FormClosing += delegate(object sender, FormClosingEventArgs e) {
                if (e.CloseReason != CloseReason.UserClosing || (!busy && !debounce.Enabled)) return;
                e.Cancel = true; closeAfter = true; holding = false; debounce.Stop();
                RefreshView(); Reconcile();
            };
            ApplyDpi(true);
            RefreshView();
            Shown += delegate { LoadState(); };
        }

        private int SelectedSize { get { return slider.Value; } }

        private void EndSlide()
        {
            if (!holding) return;
            holding = false; debounce.Stop(); Reconcile();
        }

        private async void LoadState()
        {
            busy = true; failure = null; RefreshView();
            try
            {
                ThemeState loaded = await Task.Run(() => backend.Read());
                actual = loaded; desired = actual.Enabled;
                int nearest = 0;
                for (int i = 1; i < Backend.Sizes.Length; i++)
                    if (Math.Abs(Backend.Sizes[i] - actual.Size) < Math.Abs(Backend.Sizes[nearest] - actual.Size)) nearest = i;
                slider.Value = Backend.Sizes[nearest];
                debounce.Stop();
            }
            catch (Exception ex) { failure = ex.Message; }
            busy = false; RefreshView(); CloseIfReady();
        }

        private async void Reconcile()
        {
            if (busy || actual == null || holding || debounce.Enabled || failure != null) { CloseIfReady(); return; }
            busy = true;
            try
            {
                while (!holding && !debounce.Enabled)
                {
                    bool targetEnabled = desired;
                    int targetSize = SelectedSize, requestedAt = revision;
                    string action = desired != actual.Enabled ? (desired ? "Install" : "Restore") :
                                    (desired && targetSize != actual.Size ? "SetSize" : null);
                    if (action == null) break;
                    RefreshView();
                    Exception problem = null;
                    try
                    {
                        ThemeState readback = await Task.Run(() => backend.Apply(action, targetSize));
                        actual = readback;
                        if (readback.Enabled != targetEnabled || (targetEnabled && readback.Size != targetSize))
                            throw new InvalidOperationException("系统返回的状态与请求不一致。");
                    }
                    catch (Exception ex) { problem = ex; }
                    if (problem != null)
                    {
                        // A command may have failed after changing state. Observe it before reconciling a newer request.
                        try { actual = await Task.Run(() => backend.Read()); }
                        catch { actual = null; }
                        if (actual != null && revision != requestedAt) continue;
                        retryEnabled = targetEnabled; retrySize = targetSize;
                        if (actual != null) desired = actual.Enabled;
                        failure = problem.Message; break;
                    }
                }
            }
            finally { busy = false; RefreshView(); CloseIfReady(); }
        }

        private void CloseIfReady()
        {
            if (closeAfter && !busy && !debounce.Enabled && !IsDisposed) BeginInvoke((Action)Close);
        }

        private void RefreshView()
        {
            int size = SelectedSize;
            preview.Pixels = size;
            sizeValue.Text = size + " 像素";
            slider.AccessibleDescription = sizeValue.Text;
            toggle.Enabled = actual != null && !closeAfter;
            slider.Enabled = actual != null && !closeAfter;
            toggle.Text = desired ? "关闭皮肤" : "启用皮肤";
            toggle.Checked = desired;
            toggle.ForeColor = Color.FromArgb(87, 90, 95);
            retry.Visible = failure != null && !closeAfter;
            status.ForeColor = failure != null ? Color.FromArgb(159, 41, 40) : Color.FromArgb(78, 82, 89);
            string text;
            if (failure != null) text = "操作失败：" + failure;
            else if (actual == null) text = "正在读取当前光标设置…";
            else if (busy) text = desired ? "正在应用…" : "正在恢复原光标…";
            else if (desired && size != actual.Size && (debounce.Enabled || holding)) text = "待应用";
            else if (desired && actual.EffectiveSize != actual.Size)
                text = "当前实际显示 " + actual.EffectiveSize + " 像素";
            else if (desired && actual.Size != size) text = "当前系统为 " + actual.Size + " 像素";
            else if (desired) text = "已应用";
            else text = "当前系统为 " + actual.EffectiveSize + " 像素，启用后应用所选尺寸";
            status.Text = text;
            tips.SetToolTip(status, text);
            if (dpi > 0) PlaceControls();
        }

        private int D(int pixels) { return (int)Math.Round((double)pixels * dpi / 96); }
        private Font MakeFont(int pixels, FontStyle style)
        { return new Font("Microsoft YaHei UI", D(pixels), style, GraphicsUnit.Pixel); }
        private void ApplyDpi(bool initial)
        {
            int current;
            try { current = (int)GetDpiForWindow(Handle); }
            catch (EntryPointNotFoundException) { using (var g = CreateGraphics()) current = (int)g.DpiX; }
            if (current < 72) current = 96;
            if (!initial && current == dpi) return;
            dpi = current;
            var oldTitle = titleFont; var oldLabel = labelFont; var oldValue = valueFont; var oldNormal = normalFont; var oldSmall = smallFont;
            title.Font = titleFont = MakeFont(25, FontStyle.Bold);
            sizeTitle.Font = labelFont = MakeFont(15, FontStyle.Regular);
            sizeTitle.TextAlign = ContentAlignment.MiddleLeft;
            sizeValue.Font = valueFont = MakeFont(21, FontStyle.Bold);
            retry.Font = toggle.Font = normalFont = MakeFont(13, FontStyle.Regular);
            status.Font = marks.Font = smallFont = MakeFont(12, FontStyle.Regular);
            marks.EndPadding = D(15);
            marks.ForeColor = Color.FromArgb(88, 92, 101);
            if (oldTitle != null) { oldTitle.Dispose(); oldLabel.Dispose(); oldValue.Dispose(); oldNormal.Dispose(); oldSmall.Dispose(); }
            if (initial) ClientSize = new Size(D(464), D(344));
            MinimumSize = SizeFromClientSize(new Size(D(370), D(330)));
            PlaceControls();
        }
        protected override void WndProc(ref Message m)
        {
            base.WndProc(ref m);
            if (m.Msg == 0x02e0 && IsHandleCreated) ApplyDpi(false);
        }
        protected override void OnResize(EventArgs e) { base.OnResize(e); if (dpi > 0) PlaceControls(); }
        private void PlaceControls()
        {
            int left = D(23), width = ClientSize.Width - left * 2, height = ClientSize.Height;
            int baseY = height - D(120), actionWidth = D(105);
            title.SetBounds(left, D(12), width - actionWidth - D(12), D(36));
            toggle.SetBounds(ClientSize.Width - left - actionWidth, D(14), actionWidth, D(31));
            preview.SetBounds(left, D(58), width, baseY - D(68));
            sizeTitle.SetBounds(left, baseY, width / 2, D(31));
            sizeValue.SetBounds(left + width / 2, baseY, width - width / 2, D(31));
            slider.SetBounds(left, baseY + D(31), width, D(27));
            marks.SetBounds(left, baseY + D(58), width, D(20));
            retry.SetBounds(ClientSize.Width - left - D(48), height - D(34), D(48), D(24));
            status.SetBounds(left, height - D(31), width - (retry.Visible ? D(58) : 0), D(25));
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing) { debounce.Dispose(); tips.Dispose(); }
            base.Dispose(disposing);
            if (disposing && titleFont != null) { titleFont.Dispose(); labelFont.Dispose(); valueFont.Dispose(); normalFont.Dispose(); smallFont.Dispose(); }
        }
    }
}
