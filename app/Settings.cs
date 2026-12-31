using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;

namespace GuildBankSync
{
    /// <summary>What the app remembers between runs, kept in %APPDATA%\GuildBankSync\settings.json.</summary>
    public class Settings
    {
        public string Site { get; set; } = "https://guild.dawgsclan.com";
        public string WowFolder { get; set; } = "";
        public string Officer { get; set; } = "";
        /// <summary>The site token, encrypted so only this Windows user can read it.</summary>
        public string ProtectedToken { get; set; } = "";

        private static string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GuildBankSync");
        private static string FilePath => Path.Combine(folder, "settings.json");

        /// <summary>Keeps settings somewhere else (used by the tests).</summary>
        public static void UseFolder(string path) => folder = path;

        public static Settings Load()
        {
            try
            {
                if (File.Exists(FilePath)) return new JavaScriptSerializer().Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings();
            }
            catch (Exception e) when (e is IOException || e is ArgumentException || e is InvalidOperationException || e is UnauthorizedAccessException) { }
            return new Settings();
        }

        public void Save()
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(FilePath, new JavaScriptSerializer().Serialize(this));
        }

        [ScriptIgnore]
        public string Token
        {
            get
            {
                if (string.IsNullOrEmpty(ProtectedToken)) return null;
                try
                {
                    return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(ProtectedToken), null, DataProtectionScope.CurrentUser));
                }
                catch (Exception e) when (e is CryptographicException || e is FormatException) { return null; }
            }
            set
            {
                ProtectedToken = value == null ? "" : Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser));
            }
        }
    }
}
