using System;
using System.Linq;
using System.Net;
using System.Threading;
using System.Windows.Forms;

namespace GuildBankSync
{
    public static class Program
    {
        [STAThread]
        public static int Main(string[] args)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;

            // "--once <settings folder> [code]" does a single round without a window, for the tests.
            if (args.Length >= 2 && args[0] == "--once") return Once(args[1], args.Skip(2).FirstOrDefault());

            using (var single = new Mutex(true, "GuildBankSync-running", out var first))
            {
                if (!first)
                {
                    MessageBox.Show("Guild Bank Sync is already running. Look for its icon next to the clock.", "Guild Bank Sync");
                    return 0;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new MainWindow(args.Contains("--hidden")));
                GC.KeepAlive(single);
            }
            return 0;
        }

        private static int Once(string folder, string code)
        {
            Settings.UseFolder(folder);
            var settings = Settings.Load();
            if (code != null)
            {
                var answer = new GuildSite(settings.Site).Connect(code).GetAwaiter().GetResult();
                settings.Token = answer.token;
                settings.Officer = answer.officer;
                settings.Save();
            }
            var status = new Syncer(settings).Run().GetAwaiter().GetResult();
            Console.WriteLine(status.Health + ": " + status.Text + " claimed=" + status.Claimed + " open=" + status.Open);
            return status.Health == Health.Good ? 0 : 1;
        }
    }
}
