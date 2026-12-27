<#
.SYNOPSIS
  SoundCloud6 Companion Relay Server for Windows (No Python required!)
.DESCRIPTION
  Runs directly on built-in Windows PowerShell 5.1 / .NET Framework (no Admin rights
  needed). Handles modern TLS 1.2/1.3 SoundCloud API v2, client_id scraping, artwork
  proxying, and lossless fMP4 HLS v7 -> iOS 6.1.3-native ADTS (.aac) HLS v3 transmuxing.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File server\sc_relay.ps1 -Port 8086
#>
param(
    [int]$Port = 8086
)

$ErrorActionPreference = 'Stop'

$csharp = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

public class SoundCloudRelayServer
{
    private const string UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
    private const string ApiBase = "https://api-v2.soundcloud.com";

    private readonly int _port;
    private readonly object _cidLock = new object();
    private string _clientId;
    private DateTime _cidFetchedAt = DateTime.MinValue;
    private readonly ConcurrentDictionary<string, Tuple<DateTime, string, string>> _streamCache =
        new ConcurrentDictionary<string, Tuple<DateTime, string, string>>();
    private readonly JavaScriptSerializer _json = new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 };

    public SoundCloudRelayServer(int port)
    {
        _port = port;
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288;
        ServicePointManager.DefaultConnectionLimit = 64;
    }

    private byte[] HttpGetBytes(string url, out string contentType, out string finalUrl, out int statusCode, string rangeHeader = null)
    {
        var req = (HttpWebRequest)WebRequest.Create(url);
        req.UserAgent = UserAgent;
        req.Accept = "*/*";
        req.Timeout = 20000;
        req.ReadWriteTimeout = 25000;
        req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        if (!string.IsNullOrEmpty(rangeHeader))
        {
            var m = Regex.Match(rangeHeader, @"bytes=(\d+)-(\d*)");
            if (m.Success)
            {
                long start = long.Parse(m.Groups[1].Value);
                if (!string.IsNullOrEmpty(m.Groups[2].Value))
                    req.AddRange(start, long.Parse(m.Groups[2].Value));
                else
                    req.AddRange(start);
            }
        }
        using (var resp = (HttpWebResponse)req.GetResponse())
        {
            statusCode = (int)resp.StatusCode;
            contentType = resp.ContentType ?? "application/octet-stream";
            finalUrl = resp.ResponseUri != null ? resp.ResponseUri.AbsoluteUri : url;
            using (var ms = new MemoryStream())
            using (var rs = resp.GetResponseStream())
            {
                if (rs != null) rs.CopyTo(ms);
                return ms.ToArray();
            }
        }
    }

    private string HttpGetString(string url, out string finalUrl)
    {
        string ct;
        int code;
        var bytes = HttpGetBytes(url, out ct, out finalUrl, out code);
        return Encoding.UTF8.GetString(bytes);
    }

    public string GetClientId(bool forceRefresh = false)
    {
        lock (_cidLock)
        {
            if (!forceRefresh && !string.IsNullOrEmpty(_clientId) && (DateTime.UtcNow - _cidFetchedAt).TotalMinutes < 55)
                return _clientId;
        }
        string scraped = ScrapeClientId();
        if (!string.IsNullOrEmpty(scraped))
        {
            lock (_cidLock)
            {
                _clientId = scraped;
                _cidFetchedAt = DateTime.UtcNow;
            }
        }
        return scraped;
    }

    private string ScrapeClientId()
    {
        try
        {
            string dummy;
            string html = HttpGetString("https://soundcloud.com/", out dummy);
            var matches = Regex.Matches(html, @"https://a-v2\.sndcdn\.com/assets/[^""'\s]+\.js");
            var urls = new List<string>();
            for (int i = matches.Count - 1; i >= 0; i--)
            {
                string u = matches[i].Value;
                if (!urls.Contains(u)) urls.Add(u);
            }
            var patterns = new[] {
                @"client_id\s*:\s*""([a-zA-Z0-9]{20,40})""",
                @"client_id\s*:\s*'([a-zA-Z0-9]{20,40})'",
                @"client_id=([a-zA-Z0-9]{20,40})"
            };
            int tried = 0;
            foreach (var jsUrl in urls)
            {
                if (++tried > 10) break;
                try
                {
                    string js = HttpGetString(jsUrl, out dummy);
                    foreach (var pat in patterns)
                    {
                        var m = Regex.Match(js, pat);
                        if (m.Success) return m.Groups[1].Value;
                    }
                }
                catch { }
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine("[SC6] client_id scrape error: " + ex.Message);
        }
        return null;
    }

    private object ApiGetJson(string pathOrUrl, Dictionary<string, string> query, bool retry = true)
    {
        string cid = GetClientId();
        if (string.IsNullOrEmpty(cid))
            throw new Exception("Khong lay duoc SoundCloud client_id");

        var sb = new StringBuilder();
        if (pathOrUrl.StartsWith("http://") || pathOrUrl.StartsWith("https://"))
        {
            sb.Append(pathOrUrl);
            sb.Append(pathOrUrl.Contains("?") ? "&" : "?");
        }
        else
        {
            sb.Append(ApiBase).Append(pathOrUrl).Append("?");
        }
        sb.Append("client_id=").Append(Uri.EscapeDataString(cid));
        if (query != null)
        {
            foreach (var kv in query)
                sb.Append("&").Append(Uri.EscapeDataString(kv.Key)).Append("=").Append(Uri.EscapeDataString(kv.Value ?? ""));
        }

        try
        {
            string dummy;
            string text = HttpGetString(sb.ToString(), out dummy);
            return _json.DeserializeObject(text);
        }
        catch (WebException wex)
        {
            var resp = wex.Response as HttpWebResponse;
            if (resp != null && ((int)resp.StatusCode == 401 || (int)resp.StatusCode == 403) && retry)
            {
                GetClientId(true);
                return ApiGetJson(pathOrUrl, query, false);
            }
            throw;
        }
    }

    private static string NormalizeScUrl(string raw)
    {
        string text = (raw ?? "").Trim();
        var m = Regex.Match(text, @"https?://[^\s""'<>]+", RegexOptions.IgnoreCase);
        if (m.Success) text = m.Groups[0].Value;
        else if (text.Length > 0 && !text.StartsWith("http://") && !text.StartsWith("https://")) text = "https://" + text;
        text = Regex.Replace(text, @"^https?://(m|mobile|www)\.soundcloud\.com/", "https://soundcloud.com/", RegexOptions.IgnoreCase);
        text = Regex.Replace(text, @"^http://soundcloud\.com/", "https://soundcloud.com/", RegexOptions.IgnoreCase);
        int hash = text.IndexOf('#');
        if (hash >= 0) text = text.Substring(0, hash);
        int q = text.IndexOf('?');
        if (q >= 0 && text.IndexOf("secret_token=", StringComparison.OrdinalIgnoreCase) < 0)
            text = text.Substring(0, q);
        return text;
    }

    private static Tuple<string, string> PickBestTranscoding(Dictionary<string, object> raw)
    {
        var media = raw.ContainsKey("media") ? raw["media"] as Dictionary<string, object> : null;
        var list = (media != null && media.ContainsKey("transcodings")) ? media["transcodings"] as object[] : null;
        if (list == null) return Tuple.Create<string, string>(null, null);

        Tuple<string, string> prog = null, hlsMp3 = null, hlsAacHq = null, hlsAac = null, fallback = null;
        foreach (var o in list)
        {
            var tc = o as Dictionary<string, object>;
            if (tc == null) continue;
            string url = tc.ContainsKey("url") ? tc["url"] as string : null;
            if (string.IsNullOrEmpty(url)) continue;
            var fmt = tc.ContainsKey("format") ? tc["format"] as Dictionary<string, object> : null;
            string proto = ((fmt != null && fmt.ContainsKey("protocol") ? fmt["protocol"] as string : "") ?? "").ToLowerInvariant();
            string mime = ((fmt != null && fmt.ContainsKey("mime_type") ? fmt["mime_type"] as string : "") ?? "").ToLowerInvariant();
            string preset = ((tc.ContainsKey("preset") ? tc["preset"] as string : "") ?? "").ToLowerInvariant();

            bool isMpegUrl = mime.Contains("mpegurl");
            bool isMpeg = !isMpegUrl && mime.Contains("mpeg");
            bool isAac = mime.Contains("mp4") || mime.Contains("aac");
            bool isOgg = mime.Contains("ogg") || mime.Contains("opus");

            if (proto == "progressive" && (isMpeg || isAac)) { prog = Tuple.Create(url, "progressive"); break; }
            if (proto == "hls" && isMpeg && hlsMp3 == null) hlsMp3 = Tuple.Create(url, "hls");
            else if (proto == "hls" && isAac)
            {
                if (preset.Contains("160") && hlsAacHq == null) hlsAacHq = Tuple.Create(url, "hls");
                else if (hlsAac == null) hlsAac = Tuple.Create(url, "hls");
            }
            else if (!isOgg && !isMpegUrl && fallback == null) fallback = Tuple.Create(url, proto.Length > 0 ? proto : "hls");
        }
        return prog ?? hlsMp3 ?? hlsAacHq ?? hlsAac ?? fallback ?? Tuple.Create<string, string>(null, null);
    }

    private static Dictionary<string, object> NormalizeTrack(object obj)
    {
        var raw = obj as Dictionary<string, object>;
        if (raw == null) return null;
        if (raw.ContainsKey("track") && raw["track"] is Dictionary<string, object>)
            raw = (Dictionary<string, object>)raw["track"];
        if (!raw.ContainsKey("id") || raw["id"] == null) return null;
        var user = raw.ContainsKey("user") ? raw["user"] as Dictionary<string, object> : null;
        string art = raw.ContainsKey("artwork_url") ? raw["artwork_url"] as string : null;
        if (string.IsNullOrEmpty(art) && user != null && user.ContainsKey("avatar_url")) art = user["avatar_url"] as string;
        var tc = PickBestTranscoding(raw);
        return new Dictionary<string, object> {
            {"id", Convert.ToString(raw["id"])},
            {"title", raw.ContainsKey("title") && raw["title"] != null ? Convert.ToString(raw["title"]) : "Untitled"},
            {"artist", user != null && user.ContainsKey("username") && user["username"] != null ? Convert.ToString(user["username"]) : "SoundCloud Artist"},
            {"duration_ms", raw.ContainsKey("duration") && raw["duration"] != null ? raw["duration"] : 0},
            {"artwork_url", art ?? ""},
            {"permalink_url", raw.ContainsKey("permalink_url") && raw["permalink_url"] != null ? Convert.ToString(raw["permalink_url"]) : ""},
            {"track_authorization", raw.ContainsKey("track_authorization") && raw["track_authorization"] != null ? Convert.ToString(raw["track_authorization"]) : ""},
            {"transcoding_url", tc.Item1 ?? ""},
            {"stream_protocol", tc.Item2 ?? "hls"},
            {"genre", raw.ContainsKey("genre") && raw["genre"] != null ? Convert.ToString(raw["genre"]) : ""},
            {"playback_count", raw.ContainsKey("playback_count") && raw["playback_count"] != null ? raw["playback_count"] : 0}
        };
    }

    private static uint BE32(byte[] b, int o)
    {
        return ((uint)b[o] << 24) | ((uint)b[o + 1] << 16) | ((uint)b[o + 2] << 8) | b[o + 3];
    }

    private static int FindFourCC(byte[] b, string tag)
    {
        byte t0 = (byte)tag[0], t1 = (byte)tag[1], t2 = (byte)tag[2], t3 = (byte)tag[3];
        for (int i = 4; i <= b.Length - 4; i++)
            if (b[i] == t0 && b[i + 1] == t1 && b[i + 2] == t2 && b[i + 3] == t3) return i;
        return -1;
    }

    private static void ParseAsc(byte[] initBytes, out int aot, out int freq, out int ch)
    {
        aot = 2; freq = 4; ch = 2;
        int pos = FindFourCC(initBytes, "esds");
        if (pos < 4) return;
        int size = (int)BE32(initBytes, pos - 4);
        int p = pos + 8;
        int end = Math.Min(initBytes.Length, pos - 4 + size);
        while (p + 2 < end)
        {
            byte tag = initBytes[p++];
            int len = 0;
            for (int k = 0; k < 4 && p < end; k++)
            {
                byte x = initBytes[p++];
                len = (len << 7) | (x & 0x7F);
                if ((x & 0x80) == 0) break;
            }
            if (tag == 0x03) p += 3;
            else if (tag == 0x04) p += 13;
            else if (tag == 0x05 && p + 2 <= end)
            {
                byte b0 = initBytes[p], b1 = initBytes[p + 1];
                int a = (b0 >> 3) & 0x1F;
                int f = ((b0 & 0x07) << 1) | ((b1 >> 7) & 0x01);
                int c = (b1 >> 3) & 0x0F;
                if (a >= 1 && a <= 4 && f <= 12 && c >= 1 && c <= 7) { aot = a; freq = f; ch = c; }
                return;
            }
            else p += len;
        }
    }

    private static byte[] Fmp4ToAdts(byte[] seg, int aot, int freq, int ch)
    {
        int trunPos = FindFourCC(seg, "trun");
        int mdatPos = FindFourCC(seg, "mdat");
        if (trunPos < 4 || mdatPos < 4) return null;

        int trunFlags = (seg[trunPos + 5] << 16) | (seg[trunPos + 6] << 8) | seg[trunPos + 7];
        int sampleCount = (int)BE32(seg, trunPos + 8);
        int mdatSize = (int)BE32(seg, mdatPos - 4);
        int mdatStart = mdatPos + 4;
        int mdatEnd = mdatSize >= 8 ? Math.Min(seg.Length, mdatPos - 4 + mdatSize) : seg.Length;

        int defaultSize = 0;
        int tfhdPos = FindFourCC(seg, "tfhd");
        if (tfhdPos >= 4 && tfhdPos + 12 <= seg.Length)
        {
            int tfhdFlags = (seg[tfhdPos + 5] << 16) | (seg[tfhdPos + 6] << 8) | seg[tfhdPos + 7];
            int fp = tfhdPos + 12;
            if ((tfhdFlags & 0x01) != 0) fp += 8;
            if ((tfhdFlags & 0x02) != 0) fp += 4;
            if ((tfhdFlags & 0x08) != 0) fp += 4;
            if ((tfhdFlags & 0x10) != 0 && fp + 4 <= seg.Length) defaultSize = (int)BE32(seg, fp);
        }

        int tp = trunPos + 12;
        if ((trunFlags & 0x01) != 0) tp += 4;
        if ((trunFlags & 0x04) != 0) tp += 4;

        int profile = Math.Max(0, aot - 1);
        int mp = mdatStart;
        using (var ms = new MemoryStream((mdatEnd - mdatStart) + sampleCount * 7))
        {
            byte[] adts = new byte[7];
            for (int i = 0; i < sampleCount; i++)
            {
                int sz = defaultSize;
                if ((trunFlags & 0x100) != 0) tp += 4;
                if ((trunFlags & 0x200) != 0)
                {
                    if (tp + 4 > seg.Length) break;
                    sz = (int)BE32(seg, tp);
                    tp += 4;
                }
                if ((trunFlags & 0x400) != 0) tp += 4;
                if ((trunFlags & 0x800) != 0) tp += 4;
                if (sz <= 0 || mp + sz > mdatEnd) break;

                int flen = sz + 7;
                adts[0] = 0xFF;
                adts[1] = 0xF1;
                adts[2] = (byte)(((profile & 0x03) << 6) | ((freq & 0x0F) << 2) | ((ch >> 2) & 0x01));
                adts[3] = (byte)(((ch & 0x03) << 6) | ((flen >> 11) & 0x03));
                adts[4] = (byte)((flen >> 3) & 0xFF);
                adts[5] = (byte)(((flen & 0x07) << 5) | 0x1F);
                adts[6] = 0xFC;
                ms.Write(adts, 0, 7);
                ms.Write(seg, mp, sz);
                mp += sz;
            }
            return ms.Length > 0 ? ms.ToArray() : null;
        }
    }

    private Tuple<string, string> ResolveStream(string trackId, string permalink, string tcUrl, string auth)
    {
        string key = !string.IsNullOrEmpty(trackId) ? trackId : (!string.IsNullOrEmpty(permalink) ? permalink : tcUrl);
        Tuple<DateTime, string, string> cached;
        if (!string.IsNullOrEmpty(key) && _streamCache.TryGetValue(key, out cached) && cached.Item1 > DateTime.UtcNow)
            return Tuple.Create(cached.Item2, cached.Item3);

        string resolvedUrl = null, proto = "hls";
        if (!string.IsNullOrEmpty(tcUrl))
        {
            try
            {
                var q = new Dictionary<string, string>();
                if (!string.IsNullOrEmpty(auth)) q["track_authorization"] = auth;
                var d = ApiGetJson(tcUrl, q) as Dictionary<string, object>;
                if (d != null && d.ContainsKey("url"))
                {
                    resolvedUrl = d["url"] as string;
                    proto = (resolvedUrl != null && (resolvedUrl.Contains(".m3u8") || tcUrl.Contains("/hls"))) ? "hls" : "progressive";
                }
            }
            catch { resolvedUrl = null; }
        }

        if (string.IsNullOrEmpty(resolvedUrl))
        {
            Dictionary<string, object> td = null;
            if (!string.IsNullOrEmpty(trackId) && !trackId.StartsWith("url_"))
            {
                try { td = ApiGetJson("/tracks/" + Uri.EscapeDataString(trackId), null) as Dictionary<string, object>; }
                catch { td = null; }
            }
            if (td == null && !string.IsNullOrEmpty(permalink))
                td = ApiGetJson("/resolve", new Dictionary<string, string> { { "url", NormalizeScUrl(permalink) } }) as Dictionary<string, object>;
            if (td == null) throw new Exception("Khong tai duoc metadata bai hat");

            var best = PickBestTranscoding(td);
            if (string.IsNullOrEmpty(best.Item1)) throw new Exception("Khong tim thay luong am thanh tuong thich");
            string fauth = td.ContainsKey("track_authorization") ? td["track_authorization"] as string : "";
            var q = new Dictionary<string, string>();
            if (!string.IsNullOrEmpty(fauth)) q["track_authorization"] = fauth;
            var d = ApiGetJson(best.Item1, q) as Dictionary<string, object>;
            resolvedUrl = d != null && d.ContainsKey("url") ? d["url"] as string : null;
            proto = best.Item2 ?? "hls";
        }

        if (string.IsNullOrEmpty(resolvedUrl)) throw new Exception("SoundCloud khong tra ve URL phat nhac");
        if (!string.IsNullOrEmpty(key))
            _streamCache[key] = Tuple.Create(DateTime.UtcNow.AddMinutes(8), resolvedUrl, proto);
        return Tuple.Create(resolvedUrl, proto);
    }

    private static Dictionary<string, string> ParseQuery(string qs)
    {
        var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (string.IsNullOrEmpty(qs)) return dict;
        foreach (var part in qs.TrimStart('?').Split('&'))
        {
            if (string.IsNullOrEmpty(part)) continue;
            int eq = part.IndexOf('=');
            if (eq < 0) dict[Uri.UnescapeDataString(part.Replace('+', ' '))] = "";
            else dict[Uri.UnescapeDataString(part.Substring(0, eq).Replace('+', ' '))] =
                Uri.UnescapeDataString(part.Substring(eq + 1).Replace('+', ' '));
        }
        return dict;
    }

    private static void SendResponse(NetworkStream ns, int status, string statusText, string contentType, byte[] body, bool headOnly, string extraHeaders = null)
    {
        var sb = new StringBuilder();
        sb.AppendFormat("HTTP/1.1 {0} {1}\r\n", status, statusText);
        sb.AppendFormat("Content-Type: {0}\r\n", contentType);
        sb.AppendFormat("Content-Length: {0}\r\n", body != null ? body.Length : 0);
        if (!string.IsNullOrEmpty(extraHeaders)) sb.Append(extraHeaders);
        sb.Append("Connection: close\r\n\r\n");
        var hBytes = Encoding.ASCII.GetBytes(sb.ToString());
        ns.Write(hBytes, 0, hBytes.Length);
        if (!headOnly && body != null && body.Length > 0)
            ns.Write(body, 0, body.Length);
        ns.Flush();
    }

    private void SendJson(NetworkStream ns, int status, object payload, bool headOnly)
    {
        var body = Encoding.UTF8.GetBytes(_json.Serialize(payload));
        SendResponse(ns, status, status == 200 ? "OK" : "Error", "application/json; charset=utf-8", body, headOnly);
    }

    private void ProxyHls(NetworkStream ns, string m3u8Url, string baseProxy, bool headOnly)
    {
        string finalUrl;
        string raw = HttpGetString(m3u8Url, out finalUrl);
        var baseUri = new Uri(finalUrl);

        bool isFmp4 = false;
        int aot = 2, freq = 4, ch = 2;
        var mapMatch = Regex.Match(raw, @"#EXT-X-MAP:URI=""([^""]+)""");
        if (mapMatch.Success)
        {
            isFmp4 = true;
            string initUrl = new Uri(baseUri, mapMatch.Groups[1].Value).AbsoluteUri;
            try
            {
                string ct, fu; int sc;
                var initBytes = HttpGetBytes(initUrl, out ct, out fu, out sc);
                ParseAsc(initBytes, out aot, out freq, out ch);
            }
            catch { }
        }

        var outLines = new List<string>();
        foreach (var rawLine in raw.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string line = rawLine.Trim();
            if (line.StartsWith("#EXT-X-MAP:")) continue;
            if (line.StartsWith("#EXT-X-VERSION:") && isFmp4) { outLines.Add("#EXT-X-VERSION:3"); continue; }
            if (line.StartsWith("#")) { outLines.Add(line); continue; }
            string absSeg = new Uri(baseUri, line).AbsoluteUri;
            if (isFmp4)
                outLines.Add(string.Format("{0}/api/aac.aac?aot={1}&freq={2}&ch={3}&url={4}",
                    baseProxy, aot, freq, ch, Uri.EscapeDataString(absSeg)));
            else
                outLines.Add(string.Format("{0}/api/hls?url={1}", baseProxy, Uri.EscapeDataString(absSeg)));
        }
        var body = Encoding.UTF8.GetBytes(string.Join("\n", outLines) + "\n");
        SendResponse(ns, 200, "OK", "application/vnd.apple.mpegurl", body, headOnly);
    }

    private void HandleClient(object state)
    {
        var client = (TcpClient)state;
        using (client)
        using (var ns = client.GetStream())
        {
            client.ReceiveTimeout = 15000;
            client.SendTimeout = 30000;
            try
            {
                var buf = new byte[8192];
                int n = ns.Read(buf, 0, buf.Length);
                if (n <= 0) return;
                string reqText = Encoding.ASCII.GetString(buf, 0, n);
                var lines = reqText.Split(new[] { "\r\n" }, StringSplitOptions.None);
                if (lines.Length == 0) return;
                var parts = lines[0].Split(' ');
                if (parts.Length < 2) return;

                bool headOnly = parts[0].Equals("HEAD", StringComparison.OrdinalIgnoreCase);
                string rawTarget = parts[1];
                string hostHeader = "127.0.0.1:" + _port;
                string rangeHeader = null;
                foreach (var l in lines)
                {
                    if (l.StartsWith("Host:", StringComparison.OrdinalIgnoreCase)) hostHeader = l.Substring(5).Trim();
                    else if (l.StartsWith("Range:", StringComparison.OrdinalIgnoreCase)) rangeHeader = l.Substring(6).Trim();
                }

                int qIdx = rawTarget.IndexOf('?');
                string path = qIdx >= 0 ? rawTarget.Substring(0, qIdx) : rawTarget;
                var qs = ParseQuery(qIdx >= 0 ? rawTarget.Substring(qIdx + 1) : "");
                Func<string, string> q = k => qs.ContainsKey(k) ? qs[k] : "";
                string baseProxy = "http://" + hostHeader;

                Console.WriteLine(string.Format("[{0:HH:mm:ss}] {1} {2}", DateTime.Now, parts[0], path));

                if (path == "/" || path == "/api/health")
                {
                    string cid = GetClientId();
                    SendJson(ns, 200, new Dictionary<string, object> {
                        {"ok", true}, {"service", "SoundCloud6 Windows Relay"}, {"client_id_ok", !string.IsNullOrEmpty(cid)}
                    }, headOnly);
                    return;
                }
                if (path == "/api/search")
                {
                    string query = q("q").Trim();
                    int limit = 25;
                    int.TryParse(q("limit"), out limit);
                    if (limit <= 0 || limit > 50) limit = 25;
                    var tracks = new List<object>();
                    if (query.Length > 0)
                    {
                        var data = ApiGetJson("/search/tracks", new Dictionary<string, string> {
                            {"q", query}, {"limit", limit.ToString()}, {"linked_partitioning", "1"}
                        }) as Dictionary<string, object>;
                        var col = data != null && data.ContainsKey("collection") ? data["collection"] as object[] : null;
                        if (col != null)
                            foreach (var item in col) { var t = NormalizeTrack(item); if (t != null) tracks.Add(t); }
                    }
                    SendJson(ns, 200, new Dictionary<string, object> { { "tracks", tracks } }, headOnly);
                    return;
                }
                if (path == "/api/charts")
                {
                    int limit = 25;
                    int.TryParse(q("limit"), out limit);
                    if (limit <= 0 || limit > 50) limit = 25;
                    var tracks = new List<object>();
                    try
                    {
                        var data = ApiGetJson("/charts", new Dictionary<string, string> {
                            {"kind", "trending"}, {"genre", "soundcloud:genres:all-music"}, {"limit", limit.ToString()}
                        }) as Dictionary<string, object>;
                        var col = data != null && data.ContainsKey("collection") ? data["collection"] as object[] : null;
                        if (col != null)
                            foreach (var item in col) { var t = NormalizeTrack(item); if (t != null) tracks.Add(t); }
                    }
                    catch { }
                    if (tracks.Count == 0)
                    {
                        var data = ApiGetJson("/search/tracks", new Dictionary<string, string> {
                            {"q", "lofi chill"}, {"limit", limit.ToString()}, {"linked_partitioning", "1"}
                        }) as Dictionary<string, object>;
                        var col = data != null && data.ContainsKey("collection") ? data["collection"] as object[] : null;
                        if (col != null)
                            foreach (var item in col) { var t = NormalizeTrack(item); if (t != null) tracks.Add(t); }
                    }
                    SendJson(ns, 200, new Dictionary<string, object> { { "tracks", tracks } }, headOnly);
                    return;
                }
                if (path == "/api/resolve")
                {
                    string target = NormalizeScUrl(q("url"));
                    if (target.IndexOf("on.soundcloud.com", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        target.IndexOf("snd.sc", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        try { string fu; HttpGetString(target, out fu); target = NormalizeScUrl(fu); } catch { }
                    }
                    var data = ApiGetJson("/resolve", new Dictionary<string, string> { { "url", target } }) as Dictionary<string, object>;
                    var tracks = new List<object>();
                    if (data != null && Convert.ToString(data.ContainsKey("kind") ? data["kind"] : "") == "playlist")
                    {
                        var rawTracks = data.ContainsKey("tracks") ? data["tracks"] as object[] : null;
                        if (rawTracks != null)
                            foreach (var item in rawTracks) { var t = NormalizeTrack(item); if (t != null && Convert.ToString(t["title"]) != "Untitled") tracks.Add(t); }
                    }
                    else
                    {
                        var t = NormalizeTrack(data);
                        if (t != null) tracks.Add(t);
                    }
                    SendJson(ns, 200, new Dictionary<string, object> { { "tracks", tracks } }, headOnly);
                    return;
                }
                if (path == "/api/artwork")
                {
                    string imgUrl = q("url").Trim();
                    string ct, fu; int sc;
                    var bytes = HttpGetBytes(imgUrl, out ct, out fu, out sc);
                    SendResponse(ns, 200, "OK", ct, bytes, headOnly, "Cache-Control: public, max-age=86400\r\n");
                    return;
                }
                if (path == "/api/stream" || path == "/api/stream.m3u8" || path == "/api/stream.mp3")
                {
                    var st = ResolveStream(q("id"), q("url"), q("tc"), q("auth"));
                    if (st.Item2 == "hls" || st.Item1.Contains(".m3u8"))
                        ProxyHls(ns, st.Item1, baseProxy, headOnly);
                    else
                    {
                        string ct, fu; int sc;
                        var bytes = HttpGetBytes(st.Item1, out ct, out fu, out sc, rangeHeader);
                        SendResponse(ns, sc, sc == 206 ? "Partial Content" : "OK", ct, bytes, headOnly, "Accept-Ranges: bytes\r\n");
                    }
                    return;
                }
                if (path == "/api/aac" || path == "/api/aac.aac")
                {
                    int aot = 2, freq = 4, ch = 2;
                    int.TryParse(q("aot"), out aot); if (aot <= 0) aot = 2;
                    int.TryParse(q("freq"), out freq);
                    int.TryParse(q("ch"), out ch); if (ch <= 0) ch = 2;
                    string ct, fu; int sc;
                    var m4s = HttpGetBytes(q("url"), out ct, out fu, out sc);
                    var adts = Fmp4ToAdts(m4s, aot, freq, ch);
                    if (adts == null) { SendJson(ns, 502, new Dictionary<string, object> { { "error", "ADTS transmux failed" } }, headOnly); return; }
                    SendResponse(ns, 200, "OK", "audio/aac", adts, headOnly);
                    return;
                }
                if (path == "/api/hls" || path == "/api/hls.m3u8" || path == "/api/hls.mp3")
                {
                    string target = q("url").Trim();
                    if (target.Contains(".m3u8")) ProxyHls(ns, target, baseProxy, headOnly);
                    else
                    {
                        string ct, fu; int sc;
                        var bytes = HttpGetBytes(target, out ct, out fu, out sc, rangeHeader);
                        SendResponse(ns, sc, "OK", ct, bytes, headOnly, "Accept-Ranges: bytes\r\n");
                    }
                    return;
                }
                SendJson(ns, 404, new Dictionary<string, object> { { "error", "Not found" } }, headOnly);
            }
            catch (Exception ex)
            {
                Console.WriteLine("[SC6] Error: " + ex.Message);
                try { SendJson(ns, 502, new Dictionary<string, object> { { "error", ex.Message } }, false); } catch { }
            }
        }
    }

    public void Run()
    {
        var listener = new TcpListener(IPAddress.Any, _port);
        listener.Start();
        while (true)
        {
            var client = listener.AcceptTcpClient();
            ThreadPool.QueueUserWorkItem(HandleClient, client);
        }
    }
}
'@

Add-Type -TypeDefinition $csharp -ReferencedAssemblies System.Web.Extensions

$lanIP = '127.0.0.1'
try {
    $sock = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Dgram, [System.Net.Sockets.ProtocolType]::Udp)
    $sock.Connect('8.8.8.8', 80)
    $lanIP = ([System.Net.IPEndPoint]$sock.LocalEndPoint).Address.ToString()
    $sock.Close()
} catch {}

$srv = New-Object SoundCloudRelayServer($Port)
$cid = $srv.GetClientId()

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  SoundCloud6 Windows Relay Server (for iPhone 4s iOS 6.1.3)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
if ($cid) {
    Write-Host "  SoundCloud client_id : OK ($($cid.Substring(0,8))...)" -ForegroundColor Green
} else {
    Write-Host "  SoundCloud client_id : Chua lay duoc (se thu lai)" -ForegroundColor Yellow
}
Write-Host "  Nhap dia chi nay vao SoundCloud6 -> Cai dat -> Proxy:" -ForegroundColor White
Write-Host "    http://${lanIP}:${Port}" -ForegroundColor Green
Write-Host "  Nhan Ctrl+C de dung server."
Write-Host "============================================================" -ForegroundColor Cyan

$srv.Run()
