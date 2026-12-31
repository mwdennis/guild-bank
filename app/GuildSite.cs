using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace GuildBankSync
{
    /// <summary>The website said no, with a reason worth showing.</summary>
    public class SiteException : Exception
    {
        /// <summary>This PC has to be connected again.</summary>
        public bool Disconnected { get; }
        public SiteException(string message, bool disconnected = false) : base(message) { Disconnected = disconnected; }
    }

    public class Inbox
    {
        public string Officer, Rev, Data;
        public int Claimed, Open;
    }

    /// <summary>Talks to the guild website.</summary>
    public class GuildSite
    {
        // Redirects are refused, so the token can only ever go to the address that was entered.
        private static readonly HttpClient Http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(30) };
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private readonly string root;

        public GuildSite(string address)
        {
            root = CleanAddress(address);
        }

        /// <summary>Accepts "guild.example.com" or a full address. Only https, except on this PC for testing.</summary>
        public static string CleanAddress(string address)
        {
            var text = (address ?? "").Trim();
            if (text.Length > 0 && !text.Contains("://")) text = "https://" + text;
            if (!Uri.TryCreate(text, UriKind.Absolute, out var uri) || !(uri.Scheme == "https" || uri.Scheme == "http" && uri.IsLoopback))
            {
                throw new SiteException("Enter the website address, for example https://guild.example.com");
            }
            return uri.GetLeftPart(UriPartial.Authority);
        }

        private async Task<Dictionary<string, object>> Send(HttpMethod method, string path, string token, object body)
        {
            var request = new HttpRequestMessage(method, root + "/api/bank/" + path);
            if (token != null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            if (body != null) request.Content = new StringContent(Json.Serialize(body), Encoding.UTF8, "application/json");
            HttpResponseMessage response;
            string text;
            try
            {
                response = await Http.SendAsync(request).ConfigureAwait(false);
                text = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
            }
            catch (Exception e) when (e is HttpRequestException || e is TaskCanceledException || e is WebException)
            {
                throw new SiteException("Can't reach the website. Trying again shortly.");
            }
            Dictionary<string, object> data = null;
            try { data = Json.DeserializeObject(text) as Dictionary<string, object>; }
            catch (Exception e) when (e is ArgumentException || e is InvalidOperationException) { }
            if (response.IsSuccessStatusCode && data != null) return data;
            var reason = data != null && data.TryGetValue("error", out var r) ? r as string : null;
            throw new SiteException(reason ?? "The website isn't answering properly (" + (int)response.StatusCode + "). Trying again shortly.",
                response.StatusCode == HttpStatusCode.Unauthorized);
        }

        public async Task<(string token, string officer)> Connect(string code)
        {
            var d = await Send(HttpMethod.Post, "pair", null, new { code, device = Environment.MachineName }).ConfigureAwait(false);
            return ((string)d["token"], (string)d["officer"]);
        }

        public async Task<Inbox> Upload(string token, string payload) =>
            ReadInbox(await Send(HttpMethod.Post, "sync", token, new { payload }).ConfigureAwait(false));

        public async Task<Inbox> GetInbox(string token) =>
            ReadInbox(await Send(HttpMethod.Get, "inbox", token, null).ConfigureAwait(false));

        private static Inbox ReadInbox(Dictionary<string, object> d) => new Inbox
        {
            Officer = d["officer"] as string, Rev = d["rev"] as string, Data = d["inbox"] as string,
            Claimed = Convert.ToInt32(d["claimed"]), Open = Convert.ToInt32(d["open"]),
        };
    }
}
