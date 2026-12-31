using System;
using System.Drawing;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace GuildBankSync
{
    /// <summary>The settings window, and the icon next to the clock that keeps running when it's closed.</summary>
    public class MainWindow : Form
    {
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private static readonly Color Good = Color.FromArgb(24, 128, 78), Wait = Color.FromArgb(150, 98, 0), Bad = Color.FromArgb(180, 40, 34);

        private readonly Settings settings = Settings.Load();
        private readonly Syncer syncer;
        private readonly NotifyIcon tray = new NotifyIcon();
        private readonly Timer timer = new Timer { Interval = 15000 };
        private readonly Label status = new Label { AutoSize = true, MaximumSize = new Size(430, 0), Font = new Font("Segoe UI", 11f, FontStyle.Bold) };
        private readonly Label detail = new Label { AutoSize = true, MaximumSize = new Size(430, 0), ForeColor = SystemColors.GrayText };
        private readonly TextBox folder = new TextBox { Width = 330 }, site = new TextBox { Width = 330 }, code = new TextBox { Width = 130, CharacterCasing = CharacterCasing.Upper, MaxLength = 9 };
        private readonly Button browse = Button("Choose"), openSite = Button("Get code"), connect = Button("Connect");
        private readonly CheckBox startup = new CheckBox { Text = "Start with Windows", AutoSize = true };
        private readonly bool startHidden;
        private bool quitting, toldAboutTray;

        private static Button Button(string text) => new Button { Text = text, AutoSize = true, MinimumSize = new Size(84, 27) };

        public MainWindow(bool startHidden)
        {
            this.startHidden = startHidden;
            syncer = new Syncer(settings);
            if (!new WowFiles(settings.WowFolder).GameFound) settings.WowFolder = WowFiles.Detect() ?? settings.WowFolder;

            Text = "Guild Bank Sync";
            Font = new Font("Segoe UI", 9f);
            AutoScaleMode = AutoScaleMode.Dpi;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;
            Icon = DrawIcon(Good);

            var rows = new TableLayoutPanel { AutoSize = true, ColumnCount = 1, Padding = new Padding(18) };
            rows.Controls.Add(status);
            rows.Controls.Add(detail);
            rows.Controls.Add(Heading("World of Warcraft folder"));
            rows.Controls.Add(Line(folder, browse));
            rows.Controls.Add(Heading("Guild website"));
            rows.Controls.Add(Line(site, openSite));
            rows.Controls.Add(Heading("Code from the website's Officers page"));
            rows.Controls.Add(Line(code, connect));
            startup.Margin = new Padding(3, 18, 3, 0);
            rows.Controls.Add(startup);
            Controls.Add(rows);
            AcceptButton = connect;

            folder.Text = settings.WowFolder;
            site.Text = settings.Site;
            startup.Checked = StartsWithWindows;

            browse.Click += async (s, e) =>
            {
                using (var pick = new FolderBrowserDialog { Description = "Choose your World of Warcraft folder", SelectedPath = folder.Text })
                {
                    if (pick.ShowDialog(this) != DialogResult.OK) return;
                    folder.Text = pick.SelectedPath;
                }
                await SaveFolder();
            };
            folder.Leave += async (s, e) => { if (folder.Text != settings.WowFolder) await SaveFolder(); };
            openSite.Click += (s, e) => OpenOfficersPage();
            connect.Click += async (s, e) => await Connect();
            startup.CheckedChanged += (s, e) => StartsWithWindows = startup.Checked;
            timer.Tick += async (s, e) => await Sync();

            var menu = new ContextMenuStrip();
            menu.Items.Add("Open", null, (s, e) => ShowWindow());
            menu.Items.Add("Sync now", null, async (s, e) => { syncer.Reset(); await Sync(); });
            menu.Items.Add("Requests on the website", null, (s, e) => OpenOfficersPage());
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Quit", null, (s, e) => { quitting = true; Close(); });
            tray.ContextMenuStrip = menu;
            tray.DoubleClick += (s, e) => ShowWindow();
            tray.Icon = Icon;
            tray.Text = Text;
            tray.Visible = true;
        }

        private static Label Heading(string text) => new Label { Text = text, AutoSize = true, Margin = new Padding(3, 16, 3, 2) };

        private static Control Line(params Control[] controls)
        {
            var line = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = Padding.Empty };
            foreach (var c in controls) { c.Anchor = AnchorStyles.Left; line.Controls.Add(c); }
            return line;
        }

        protected override async void OnLoad(EventArgs e)
        {
            base.OnLoad(e);
            // Started with Windows and already set up: stay next to the clock.
            if (startHidden && settings.Token != null) BeginInvoke((Action)Hide);
            timer.Start();
            await Sync();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!quitting && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide();
                if (!toldAboutTray) tray.ShowBalloonTip(5000, Text, "Still running here, next to the clock. Right-click to quit.", ToolTipIcon.None);
                toldAboutTray = true;
                return;
            }
            tray.Visible = false;
            base.OnFormClosing(e);
        }

        public void ShowWindow() { Show(); WindowState = FormWindowState.Normal; Activate(); }

        private async Task SaveFolder()
        {
            settings.WowFolder = folder.Text.Trim().Trim('"');
            settings.Save();
            syncer.Reset();
            await Sync();
        }

        private void OpenOfficersPage()
        {
            try { System.Diagnostics.Process.Start(GuildSite.CleanAddress(site.Text) + "/bank/officer#pc"); }
            catch (Exception e) when (e is SiteException || e is System.ComponentModel.Win32Exception) { Show(Health.Problem, e.Message, ""); }
        }

        private async Task Connect()
        {
            connect.Enabled = false;
            Show(Health.Waiting, "Connecting…", "");
            try
            {
                var address = GuildSite.CleanAddress(site.Text);
                var answer = await new GuildSite(address).Connect(code.Text.Trim());
                settings.Site = site.Text = address;
                settings.Token = answer.token;
                settings.Officer = answer.officer;
                settings.Save();
                code.Text = "";
                syncer.Reset();
                await Sync();
            }
            catch (SiteException e) { Show(Health.Problem, e.Message, ""); }
            finally { connect.Enabled = true; }
        }

        private async Task Sync()
        {
            var s = await syncer.Run();
            var more = settings.Token == null ? "" : "Connected as " + settings.Officer + ".";
            if (s.LastUpload != null) more += " Last sent at " + s.LastUpload.Value.ToShortTimeString() + ".";
            if (s.Health == Health.Good && s.Claimed + s.Open > 0) more += " Requests: " + s.Claimed + " claimed by you, " + s.Open + " waiting.";
            Show(s.Health, s.Text, more);
        }

        private void Show(Health health, string text, string more)
        {
            var color = health == Health.Good ? Good : health == Health.Waiting ? Wait : Bad;
            if (status.Text != text || status.ForeColor != color)
            {
                status.Text = text;
                status.ForeColor = color;
                var old = tray.Icon;
                tray.Icon = DrawIcon(color);
                if (old != Icon) old?.Dispose();
                var tip = "Guild Bank Sync: " + text;
                tray.Text = tip.Length > 63 ? tip.Substring(0, 60) + "..." : tip; // Windows allows 63 characters
            }
            detail.Text = more;
            detail.Visible = more.Length > 0;
        }

        /// <summary>A small vault door, tinted by how things are going.</summary>
        private static Icon DrawIcon(Color color)
        {
            using (var image = new Bitmap(32, 32))
            using (var g = Graphics.FromImage(image))
            using (var fill = new SolidBrush(color))
            using (var line = new Pen(Color.White, 3))
            {
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.FillRectangle(fill, 2, 2, 28, 28);
                g.DrawEllipse(line, 9, 9, 14, 14);
                g.DrawLine(line, 16, 5, 16, 12);
                g.DrawLine(line, 16, 20, 16, 27);
                g.DrawLine(line, 5, 16, 12, 16);
                g.DrawLine(line, 20, 16, 27, 16);
                return Icon.FromHandle(image.GetHicon());
            }
        }

        private static bool StartsWithWindows
        {
            get { using (var k = Registry.CurrentUser.OpenSubKey(RunKey)) return k?.GetValue("GuildBankSync") != null; }
            set
            {
                using (var k = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (value) k.SetValue("GuildBankSync", "\"" + Application.ExecutablePath + "\" --hidden");
                    else k.DeleteValue("GuildBankSync", false);
                }
            }
        }
    }
}
