using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace GuildBankSync
{
    /// <summary>
    /// Everything that touches the World of Warcraft folder. The app only reads the addon's own saved
    /// file and only writes the addon's own Inbox.lua. It never goes near the running game.
    /// </summary>
    public class WowFiles
    {
        public const string Addon = "GuildBankSync";
        private readonly string game;

        /// <param name="folder">The World of Warcraft folder, or the _forever_ folder inside it.</param>
        public WowFiles(string folder)
        {
            game = GameFolder(folder);
        }

        public bool GameFound => game != null;
        public string AddonFolder => game == null ? null : Path.Combine(game, "Interface", "AddOns", Addon);
        public bool AddonInstalled => game != null && File.Exists(Path.Combine(AddonFolder, Addon + ".toc"));

        private static string GameFolder(string folder)
        {
            if (string.IsNullOrWhiteSpace(folder)) return null;
            foreach (var path in new[] { Path.Combine(folder, "_forever_"), folder })
            {
                if (Path.GetFileName(path.TrimEnd('\\', '/')).Equals("_forever_", StringComparison.OrdinalIgnoreCase) && Directory.Exists(path)) return path;
            }
            return null;
        }

        /// <summary>Looks in the places the game is usually installed. Returns null if it isn't found.</summary>
        public static string Detect()
        {
            var places = new List<string>();
            foreach (var key in new[] { @"SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft", @"SOFTWARE\Blizzard Entertainment\World of Warcraft" })
            {
                try
                {
                    using (var k = Registry.LocalMachine.OpenSubKey(key))
                    {
                        // This points at one version's folder, such as D:\World of Warcraft\_retail_\
                        if (k?.GetValue("InstallPath") is string p && p.Length > 0)
                        {
                            places.Add(p);
                            places.Add(Path.GetDirectoryName(p.TrimEnd('\\', '/')) ?? p);
                        }
                    }
                }
                catch (Exception e) when (e is System.Security.SecurityException || e is UnauthorizedAccessException || e is IOException) { }
            }
            foreach (var drive in DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed && d.IsReady))
            {
                foreach (var sub in new[] { "World of Warcraft", @"Program Files (x86)\World of Warcraft", @"Program Files\World of Warcraft", @"Games\World of Warcraft" })
                {
                    places.Add(Path.Combine(drive.Name, sub));
                }
            }
            return places.FirstOrDefault(p => GameFolder(p) != null);
        }

        /// <summary>The addon's saved file for each game account on this PC.</summary>
        public IEnumerable<string> SavedFiles()
        {
            var accounts = game == null ? null : Path.Combine(game, "WTF", "Account");
            if (accounts == null || !Directory.Exists(accounts)) return Enumerable.Empty<string>();
            return Directory.GetDirectories(accounts)
                .Select(a => Path.Combine(a, "SavedVariables", Addon + ".lua"))
                .Where(File.Exists).ToList();
        }

        private static readonly Regex Payload = new Regex("^\\s*\\[\"payload\"\\] = \"([A-Za-z0-9+/=]+)\"", RegexOptions.Multiline);

        /// <summary>
        /// The data the addon packed for the website, or null if there is none. Throws IOException if
        /// the game is still writing the file; try again a moment later.
        /// </summary>
        public static string ReadPayload(string file)
        {
            string text;
            using (var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var reader = new StreamReader(stream, Encoding.UTF8))
            {
                text = reader.ReadToEnd();
            }
            // The game writes the file in one go, ending with the closing brace. Without it, it isn't finished.
            if (!text.TrimEnd().EndsWith("}")) throw new IOException("The saved file isn't complete yet.");
            var match = Payload.Match(text);
            return match.Success ? match.Groups[1].Value : null;
        }

        /// <summary>
        /// Hands the website's answer to the addon, which reads it at the next login or /reload.
        /// Only base64 is ever written, so nothing from the website can run as code in the game.
        /// </summary>
        public void WriteInbox(string base64)
        {
            if (!AddonInstalled) throw new DirectoryNotFoundException("The Guild Bank Sync addon isn't installed.");
            if (!Regex.IsMatch(base64 ?? "", "^[A-Za-z0-9+/=]*$")) throw new InvalidDataException("The website sent something unexpected.");
            var file = Path.Combine(AddonFolder, "Inbox.lua");
            var text = "-- Rewritten by the Guild Bank Sync app on your PC. The game reads it at login and on /reload.\r\n"
                + "local _, ns = ...\r\nns.inboxData = \"" + base64 + "\"\r\n";
            var temp = file + ".new";
            File.WriteAllText(temp, text, new UTF8Encoding(false));
            if (File.Exists(file)) File.Replace(temp, file, null);
            else File.Move(temp, file);
        }
    }
}
