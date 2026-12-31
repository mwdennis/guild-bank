using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace GuildBankSync
{
    public enum Health { Good, Waiting, Problem }

    public class Status
    {
        public Health Health;
        public string Text;
        public DateTime? LastUpload;
        public int Claimed, Open;
    }

    /// <summary>
    /// Watches the addon's saved file and keeps both sides up to date: uploads when the game has
    /// written new data, and fetches requests for the addon.
    /// </summary>
    public class Syncer
    {
        private readonly Settings settings;
        private readonly Dictionary<string, DateTime> uploaded = new Dictionary<string, DateTime>();
        private readonly SemaphoreSlim one = new SemaphoreSlim(1, 1);
        private string writtenRev;
        private DateTime? lastUpload;

        public Syncer(Settings settings) { this.settings = settings; }

        /// <summary>One round of checking. Never throws; problems come back as a status to show.</summary>
        public async Task<Status> Run()
        {
            await one.WaitAsync().ConfigureAwait(false);
            try { return await Check().ConfigureAwait(false); }
            catch (SiteException e)
            {
                if (e.Disconnected) { settings.Token = null; settings.Officer = ""; settings.Save(); }
                return Say(Health.Problem, e.Message);
            }
            catch (Exception e) when (e is IOException || e is UnauthorizedAccessException)
            {
                return Say(Health.Waiting, "Waiting for the game to finish with its files.");
            }
            catch (Exception e) { return Say(Health.Problem, "Something went wrong: " + e.Message); }
            finally { one.Release(); }
        }

        /// <summary>Forget what was sent, so the next round sends everything again.</summary>
        public void Reset() { uploaded.Clear(); writtenRev = null; }

        private Status Say(Health health, string text, Inbox inbox = null) =>
            new Status { Health = health, Text = text, LastUpload = lastUpload, Claimed = inbox?.Claimed ?? 0, Open = inbox?.Open ?? 0 };

        private async Task<Status> Check()
        {
            var files = new WowFiles(settings.WowFolder);
            if (!files.GameFound) return Say(Health.Problem, "Choose your World of Warcraft folder.");
            var token = settings.Token;
            if (token == null) return Say(Health.Problem, "Connect this PC with a code from the website.");
            if (!files.AddonInstalled) return Say(Health.Problem, "The Guild Bank Sync addon isn't installed in that folder.");

            var site = new GuildSite(settings.Site);
            Inbox inbox = null;
            string rejected = null;
            foreach (var file in files.SavedFiles())
            {
                var changed = File.GetLastWriteTimeUtc(file);
                if (uploaded.TryGetValue(file, out var seen) && seen == changed) continue;
                var payload = WowFiles.ReadPayload(file);
                if (payload != null)
                {
                    try { inbox = await site.Upload(token, payload).ConfigureAwait(false); }
                    catch (SiteException e) when (e.Message.StartsWith("The site couldn't read"))
                    {
                        // Sending the same file again won't help. Carry on, so requests still arrive.
                        rejected = e.Message;
                        uploaded[file] = changed;
                        continue;
                    }
                    lastUpload = DateTime.Now;
                }
                uploaded[file] = changed;
            }
            inbox = inbox ?? await site.GetInbox(token).ConfigureAwait(false);
            // Written again if it's missing too, for example after the addon was updated.
            if (inbox.Rev != writtenRev || !InboxFilled(files))
            {
                files.WriteInbox(inbox.Data);
                writtenRev = inbox.Rev;
            }
            if (settings.Officer != inbox.Officer) { settings.Officer = inbox.Officer; settings.Save(); }
            return rejected != null ? Say(Health.Problem, rejected, inbox)
                : Say(Health.Good, lastUpload == null ? "Connected. Waiting for data from the game." : "Up to date.", inbox);
        }

        private static bool InboxFilled(WowFiles files)
        {
            var file = new FileInfo(Path.Combine(files.AddonFolder, "Inbox.lua"));
            return file.Exists && file.Length > 250;
        }
    }
}
