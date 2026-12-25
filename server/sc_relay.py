#!/usr/bin/env python3
"""
SoundCloud6 Companion Relay Server for iPhone 4s (iOS 6.1.3)
============================================================
Zero external dependencies (Python 3 standard library only).

Why this exists:
- iOS 6.1.3 uses an outdated 2013 TLS stack that fails to negotiate modern TLS 1.3 /
  Cloudflare ciphers used by api-v2.soundcloud.com and sndcdn.com.
- This lightweight relay runs on your PC/Mac/Raspberry Pi on the same Wi-Fi network,
  handles modern HTTPS + automatic SoundCloud client_id extraction, and serves clean
  HTTP JSON, artwork thumbnails, and seekable MP3/HLS streams to your iPhone 4s.

Usage:
    python3 sc_relay.py --port 8086
"""

import argparse
import json
import os
import re
import socket
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/124.0.0.0 Safari/537.36"
)
SC_API_BASE = "https://api-v2.soundcloud.com"


class ThreadingHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class SoundCloudEngine:
    def __init__(self, forced_client_id=None):
        self._lock = threading.Lock()
        self._forced_client_id = forced_client_id
        self._client_id = forced_client_id
        self._client_id_fetched_at = 0.0
        # Cache resolved signed stream URLs for 8 minutes so AVPlayer Range seeks are instant
        self._stream_cache = {}  # key -> (expires_at, final_url, protocol)

    def _http_get(self, url, headers=None, timeout=20):
        req_headers = {"User-Agent": USER_AGENT, "Accept": "*/*"}
        if headers:
            req_headers.update(headers)
        req = urllib.request.Request(url, headers=req_headers)
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, dict(resp.headers), resp.read(), resp.geturl()

    def get_client_id(self, force_refresh=False):
        with self._lock:
            if self._forced_client_id:
                return self._forced_client_id
            now = time.time()
            if (
                not force_refresh
                and self._client_id
                and (now - self._client_id_fetched_at) < 3600
            ):
                return self._client_id

        # Scrape fresh client_id outside lock
        cid = self._scrape_client_id()
        if cid:
            with self._lock:
                self._client_id = cid
                self._client_id_fetched_at = time.time()
        return cid

    def _scrape_client_id(self):
        try:
            _, _, body, _ = self._http_get("https://soundcloud.com/", timeout=20)
            html = body.decode("utf-8", errors="ignore")
            script_urls = re.findall(
                r"https://a-v2\.sndcdn\.com/assets/[^\"'\s]+\.js", html
            )
            # Check from the end backwards (client_id is typically in one of the last bundles)
            seen = set()
            ordered = []
            for u in reversed(script_urls):
                if u not in seen:
                    seen.add(u)
                    ordered.append(u)

            patterns = [
                r'client_id:"([a-zA-Z0-9]{20,40})"',
                r"client_id:'([a-zA-Z0-9]{20,40})'",
                r"client_id=([a-zA-Z0-9]{20,40})",
            ]
            for js_url in ordered[:10]:
                try:
                    _, _, js_body, _ = self._http_get(js_url, timeout=20)
                    js_text = js_body.decode("utf-8", errors="ignore")
                    for pat in patterns:
                        m = re.search(pat, js_text)
                        if m:
                            return m.group(1)
                except Exception:
                    continue
        except Exception as exc:
            print(f"[SC6] Failed to scrape client_id: {exc}", file=sys.stderr)
        return None

    def api_get_json(self, path_or_url, params=None, retry=True):
        cid = self.get_client_id()
        if not cid:
            raise RuntimeError("Could not extract SoundCloud client_id")

        q = dict(params or {})
        q["client_id"] = cid

        if path_or_url.startswith("http://") or path_or_url.startswith("https://"):
            sep = "&" if "?" in path_or_url else "?"
            url = f"{path_or_url}{sep}{urllib.parse.urlencode(q)}"
        else:
            url = f"{SC_API_BASE}{path_or_url}?{urllib.parse.urlencode(q)}"

        try:
            _, _, data, _ = self._http_get(url, timeout=20)
            return json.loads(data.decode("utf-8"))
        except urllib.error.HTTPError as e:
            if e.code in (401, 403) and retry and not self._forced_client_id:
                self.get_client_id(force_refresh=True)
                return self.api_get_json(path_or_url, params=params, retry=False)
            raise

    @staticmethod
    def pick_best_transcoding(track_dict):
        media = track_dict.get("media") or {}
        transcodings = media.get("transcodings") or []
        best_prog = None
        best_hls = None
        fallback = None

        for tc in transcodings:
            tc_url = tc.get("url")
            if not tc_url:
                continue
            fmt = tc.get("format") or {}
            proto = (fmt.get("protocol") or "").lower()
            mime = (fmt.get("mime_type") or "").lower()
            is_mpeg = "mpeg" in mime
            is_aac = "aac" in mime or "mp4" in mime
            is_ogg = "ogg" in mime or "opus" in mime

            if proto == "progressive" and (is_mpeg or is_aac):
                best_prog = (tc_url, "progressive")
                break
            if proto == "hls" and (is_mpeg or is_aac) and not best_hls:
                best_hls = (tc_url, "hls")
            elif not is_ogg and not fallback:
                fallback = (tc_url, proto or "progressive")

        return best_prog or best_hls or fallback or (None, None)

    @classmethod
    def normalize_track(cls, raw):
        if not isinstance(raw, dict):
            return None
        if "track" in raw and isinstance(raw["track"], dict):
            raw = raw["track"]
        tid = raw.get("id")
        if tid is None:
            return None
        user = raw.get("user") or {}
        artwork = raw.get("artwork_url") or user.get("avatar_url") or ""
        tc_url, proto = cls.pick_best_transcoding(raw)

        return {
            "id": str(tid),
            "title": raw.get("title") or "Untitled",
            "artist": user.get("username") or "SoundCloud Artist",
            "duration_ms": raw.get("duration") or 0,
            "artwork_url": artwork,
            "permalink_url": raw.get("permalink_url") or "",
            "track_authorization": raw.get("track_authorization") or "",
            "transcoding_url": tc_url or "",
            "stream_protocol": proto or "progressive",
            "genre": raw.get("genre") or "",
            "playback_count": raw.get("playback_count") or 0,
        }

    def search_tracks(self, query, limit=25):
        data = self.api_get_json(
            "/search/tracks",
            {"q": query, "limit": str(limit), "linked_partitioning": "1"},
        )
        tracks = []
        for item in data.get("collection") or []:
            t = self.normalize_track(item)
            if t:
                tracks.append(t)
        return tracks

    def resolve_url(self, sc_url):
        # Expand on.soundcloud.com short links first
        target = sc_url.strip()
        if "on.soundcloud.com" in target:
            try:
                _, _, _, final_url = self._http_get(target, timeout=15)
                target = final_url
            except Exception:
                pass

        data = self.api_get_json("/resolve", {"url": target})
        kind = data.get("kind")
        if kind == "playlist":
            raw_tracks = data.get("tracks") or []
            # Some playlist tracks only contain IDs; batch hydrate if needed
            missing_ids = [
                str(t["id"])
                for t in raw_tracks
                if isinstance(t, dict) and t.get("id") and not t.get("title")
            ]
            hydrated = {}
            if missing_ids:
                for i in range(0, len(missing_ids), 25):
                    chunk = ",".join(missing_ids[i : i + 25])
                    try:
                        chunk_data = self.api_get_json("/tracks", {"ids": chunk})
                        if isinstance(chunk_data, list):
                            for item in chunk_data:
                                if isinstance(item, dict) and item.get("id"):
                                    hydrated[str(item["id"])] = item
                    except Exception:
                        pass
            tracks = []
            for t in raw_tracks:
                if not isinstance(t, dict):
                    continue
                full = hydrated.get(str(t.get("id")), t)
                norm = self.normalize_track(full)
                if norm and norm.get("title") != "Untitled":
                    tracks.append(norm)
            return tracks
        else:
            norm = self.normalize_track(data)
            return [norm] if norm else []

    def charts_tracks(self, limit=25):
        try:
            data = self.api_get_json(
                "/charts",
                {
                    "kind": "trending",
                    "genre": "soundcloud:genres:all-music",
                    "limit": str(limit),
                },
            )
            tracks = []
            for item in data.get("collection") or []:
                t = self.normalize_track(item)
                if t:
                    tracks.append(t)
            if tracks:
                return tracks
        except Exception:
            pass
        return self.search_tracks("lofi chill music", limit=limit)

    def resolve_stream_url(self, track_id="", permalink_url="", tc_url="", auth=""):
        cache_key = track_id or permalink_url or tc_url
        now = time.time()
        with self._lock:
            cached = self._stream_cache.get(cache_key)
            if cached and cached[0] > now:
                return cached[1], cached[2]

        # Try provided transcoding URL first; if missing or expired, refresh track metadata
        resolved_url = None
        protocol = "progressive"

        if tc_url:
            try:
                params = {}
                if auth:
                    params["track_authorization"] = auth
                resp = self.api_get_json(tc_url, params=params)
                if resp.get("url"):
                    resolved_url = resp["url"]
                    protocol = "hls" if ".m3u8" in resolved_url or "/hls" in tc_url else "progressive"
            except Exception:
                resolved_url = None

        if not resolved_url:
            track_data = None
            if track_id and not track_id.startswith("url_"):
                try:
                    track_data = self.api_get_json(f"/tracks/{urllib.parse.quote(track_id)}")
                except Exception:
                    track_data = None
            if not track_data and permalink_url:
                track_data = self.api_get_json("/resolve", {"url": permalink_url})

            if not isinstance(track_data, dict):
                raise RuntimeError("Could not refresh track metadata from SoundCloud")

            fresh_tc, fresh_proto = self.pick_best_transcoding(track_data)
            if not fresh_tc:
                raise RuntimeError("No iOS 6 compatible MP3/HLS stream found for this track")

            fresh_auth = track_data.get("track_authorization") or ""
            params = {"track_authorization": fresh_auth} if fresh_auth else {}
            resp = self.api_get_json(fresh_tc, params=params)
            resolved_url = resp.get("url")
            protocol = fresh_proto or ("hls" if resolved_url and ".m3u8" in resolved_url else "progressive")

        if not resolved_url:
            raise RuntimeError("SoundCloud did not return a playable media URL")

        with self._lock:
            self._stream_cache[cache_key] = (now + 480.0, resolved_url, protocol)

        return resolved_url, protocol


ENGINE = None


class RelayHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print(f"[{time.strftime('%H:%M:%S')}] {self.client_address[0]} - {fmt % args}")

    def send_json(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def _base_url(self):
        host = self.headers.get("Host") or f"127.0.0.1:{self.server.server_port}"
        return f"http://{host}"

    def do_HEAD(self):
        self._handle_request(head_only=True)

    def do_GET(self):
        self._handle_request(head_only=False)

    def _handle_request(self, head_only=False):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        qs = urllib.parse.parse_qs(parsed.query)

        def q(name, default=""):
            vals = qs.get(name)
            return vals[0] if vals else default

        try:
            if path in ("/", "/api/health"):
                cid = ENGINE.get_client_id()
                self.send_json(
                    200,
                    {
                        "ok": True,
                        "service": "SoundCloud6 Relay",
                        "client_id_ok": bool(cid),
                    },
                )
                return

            if path == "/api/search":
                query = q("q").strip()
                limit = min(50, max(1, int(q("limit", "25") or "25")))
                tracks = ENGINE.search_tracks(query, limit=limit) if query else []
                self.send_json(200, {"tracks": tracks})
                return

            if path == "/api/resolve":
                sc_url = q("url").strip()
                if not sc_url:
                    self.send_json(400, {"error": "Missing url parameter"})
                    return
                tracks = ENGINE.resolve_url(sc_url)
                self.send_json(200, {"tracks": tracks})
                return

            if path == "/api/charts":
                limit = min(50, max(1, int(q("limit", "25") or "25")))
                tracks = ENGINE.charts_tracks(limit=limit)
                self.send_json(200, {"tracks": tracks})
                return

            if path == "/api/artwork":
                img_url = q("url").strip()
                if not img_url or not (
                    img_url.startswith("http://") or img_url.startswith("https://")
                ):
                    self.send_json(400, {"error": "Invalid artwork url"})
                    return
                self._proxy_binary(img_url, head_only=head_only, default_ct="image/jpeg")
                return

            if path == "/api/stream":
                tid = q("id").strip()
                sc_url = q("url").strip()
                tc_url = q("tc").strip()
                auth = q("auth").strip()
                media_url, proto = ENGINE.resolve_stream_url(
                    track_id=tid, permalink_url=sc_url, tc_url=tc_url, auth=auth
                )
                if proto == "hls" or ".m3u8" in media_url:
                    self._proxy_hls(media_url, head_only=head_only)
                else:
                    self._proxy_binary(
                        media_url,
                        head_only=head_only,
                        default_ct="audio/mpeg",
                        forward_range=True,
                    )
                return

            if path == "/api/hls":
                target = q("url").strip()
                if not target or not (
                    target.startswith("http://") or target.startswith("https://")
                ):
                    self.send_json(400, {"error": "Invalid HLS url"})
                    return
                if ".m3u8" in target:
                    self._proxy_hls(target, head_only=head_only)
                else:
                    self._proxy_binary(
                        target,
                        head_only=head_only,
                        default_ct="audio/mpeg",
                        forward_range=True,
                    )
                return

            self.send_json(404, {"error": "Endpoint not found"})
        except Exception as exc:
            print(f"[SC6] Error handling {self.path}: {exc}", file=sys.stderr)
            try:
                self.send_json(502, {"error": str(exc)})
            except Exception:
                pass

    def _proxy_hls(self, m3u8_url, head_only=False):
        req = urllib.request.Request(m3u8_url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(req, timeout=20) as resp:
            raw = resp.read().decode("utf-8", errors="ignore")

        base_proxy = self._base_url()
        out_lines = []
        for line in raw.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                # Rewrite URI="..." attributes inside EXT-X-KEY / EXT-X-MAP if present
                if 'URI="' in line:
                    def repl(m):
                        abs_u = urllib.parse.urljoin(m3u8_url, m.group(1))
                        return f'URI="{base_proxy}/api/hls?url={urllib.parse.quote(abs_u, safe="")}"'
                    line = re.sub(r'URI="([^"]+)"', repl, line)
                out_lines.append(line)
            else:
                abs_seg = urllib.parse.urljoin(m3u8_url, stripped)
                proxied = f"{base_proxy}/api/hls?url={urllib.parse.quote(abs_seg, safe='')}"
                out_lines.append(proxied)

        body = ("\n".join(out_lines) + "\n").encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.apple.mpegurl")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        if not head_only:
            self.wfile.write(body)

    def _proxy_binary(self, url, head_only=False, default_ct="application/octet-stream", forward_range=False):
        headers = {"User-Agent": USER_AGENT}
        if forward_range and self.headers.get("Range"):
            headers["Range"] = self.headers["Range"]

        req = urllib.request.Request(url, headers=headers, method=("HEAD" if head_only else "GET"))
        try:
            resp = urllib.request.urlopen(req, timeout=25)
        except urllib.error.HTTPError as e:
            if e.code == 416:
                self.send_response(416)
                if e.headers.get("Content-Range"):
                    self.send_header("Content-Range", e.headers["Content-Range"])
                self.send_header("Connection", "close")
                self.end_headers()
                return
            raise

        with resp:
            status = resp.status
            self.send_response(status)
            ct = resp.headers.get("Content-Type") or default_ct
            self.send_header("Content-Type", ct)
            if resp.headers.get("Content-Length"):
                self.send_header("Content-Length", resp.headers["Content-Length"])
            if resp.headers.get("Content-Range"):
                self.send_header("Content-Range", resp.headers["Content-Range"])
            if forward_range:
                self.send_header("Accept-Ranges", resp.headers.get("Accept-Ranges") or "bytes")
            else:
                self.send_header("Cache-Control", "public, max-age=86400")
            self.send_header("Connection", "close")
            self.end_headers()

            if head_only:
                return

            while True:
                chunk = resp.read(32768)
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                    break


def get_lan_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


def main():
    global ENGINE
    parser = argparse.ArgumentParser(description="SoundCloud6 Companion Relay for iPhone 4s (iOS 6.1.3)")
    parser.add_argument("--host", default="0.0.0.0", help="Bind address (default: 0.0.0.0)")
    parser.add_argument("--port", type=int, default=int(os.environ.get("PORT", "8086")), help="Port (default: 8086)")
    parser.add_argument("--client-id", default=os.environ.get("SC_CLIENT_ID"), help="Optional manual SoundCloud client_id")
    args = parser.parse_args()

    ENGINE = SoundCloudEngine(forced_client_id=args.client_id)
    print("============================================================")
    print("  SoundCloud6 Companion Relay Server (for iOS 6.1.3)")
    print("============================================================")
    cid = ENGINE.get_client_id()
    if cid:
        print(f"  SoundCloud client_id : OK ({cid[:8]}...)")
    else:
        print("  SoundCloud client_id : Chua lay duoc (se thu lai khi co request)")

    lan_ip = get_lan_ip()
    print(f"  Dia chi nhap tren iPhone 4s (Cai dat -> Proxy):")
    print(f"    http://{lan_ip}:{args.port}")
    print("  Nhan Ctrl+C de dung server.")
    print("============================================================")

    server = ThreadingHTTPServer((args.host, args.port), RelayHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nDa dung SoundCloud6 Relay Server.")
        server.server_close()


if __name__ == "__main__":
    main()
