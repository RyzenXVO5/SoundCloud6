#!/usr/bin/env python3
"""
SoundCloud6 Companion Relay Server for iPhone 4s (iOS 6.1.3)
============================================================
Zero external dependencies (Python 3 standard library only).

Why this exists:
- iOS 6.1.3 uses an outdated 2013 TLS stack that often fails to negotiate modern
  TLS 1.2/1.3 cipher suites used by soundcloud.com / api-v2.soundcloud.com.
- Modern SoundCloud streams use fMP4 HLS v7 (init.mp4 + dataNNN.m4s AAC-LC), which
  iOS 6.1.3 AVPlayer does not support natively (Apple added fMP4 HLS in iOS 10).
- This relay handles modern HTTPS + client_id scraping + on-the-fly lossless fMP4
  -> ADTS (.aac) HLS v3 transmuxing so iPhone 4s plays crisp AAC natively with
  instant seeking and Lock Screen artwork.

Usage:
    python3 sc_relay.py --port 8086
"""

import argparse
import json
import os
import re
import socket
import struct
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
    "Chrome/126.0.0.0 Safari/537.36"
)
SC_API_BASE = "https://api-v2.soundcloud.com"


def parse_audio_specific_config(init_bytes):
    """Extract (aot, freq_idx, chan_cfg) from init.mp4 esds box."""
    aot, freq_idx, chan_cfg = 2, 4, 2  # AAC-LC, 44100Hz, stereo defaults
    pos = init_bytes.find(b"esds")
    if pos < 4:
        return aot, freq_idx, chan_cfg
    box_size = struct.unpack_from(">I", init_bytes, pos - 4)[0]
    p = pos + 8  # skip 'esds' + version/flags
    end = min(len(init_bytes), pos - 4 + box_size)
    while p + 2 < end:
        tag = init_bytes[p]
        p += 1
        dlen = 0
        for _ in range(4):
            if p >= end:
                break
            x = init_bytes[p]
            p += 1
            dlen = (dlen << 7) | (x & 0x7F)
            if (x & 0x80) == 0:
                break
        if tag == 0x03:
            p += 3
        elif tag == 0x04:
            p += 13
        elif tag == 0x05:
            if p + 2 <= end:
                b0, b1 = init_bytes[p], init_bytes[p + 1]
                a = (b0 >> 3) & 0x1F
                f = ((b0 & 0x07) << 1) | ((b1 >> 7) & 0x01)
                c = (b1 >> 3) & 0x0F
                if 1 <= a <= 4 and f <= 12 and 1 <= c <= 7:
                    aot, freq_idx, chan_cfg = a, f, c
            break
        else:
            p += dlen
    return aot, freq_idx, chan_cfg


def fmp4_segment_to_adts(seg_bytes, aot=2, freq_idx=4, chan_cfg=2):
    """Losslessly convert an fMP4 (.m4s) AAC segment into ADTS (.aac) frames."""
    trun_pos = seg_bytes.find(b"trun")
    mdat_pos = seg_bytes.find(b"mdat")
    if trun_pos < 4 or mdat_pos < 4:
        return None

    trun_flags = (
        (seg_bytes[trun_pos + 5] << 16)
        | (seg_bytes[trun_pos + 6] << 8)
        | seg_bytes[trun_pos + 7]
    )
    sample_count = struct.unpack_from(">I", seg_bytes, trun_pos + 8)[0]
    mdat_size = struct.unpack_from(">I", seg_bytes, mdat_pos - 4)[0]
    mdat_start = mdat_pos + 4
    mdat_end = min(len(seg_bytes), mdat_pos - 4 + mdat_size) if mdat_size >= 8 else len(seg_bytes)

    default_sample_size = 0
    tfhd_pos = seg_bytes.find(b"tfhd")
    if tfhd_pos >= 4 and tfhd_pos + 12 <= len(seg_bytes):
        tfhd_flags = (
            (seg_bytes[tfhd_pos + 5] << 16)
            | (seg_bytes[tfhd_pos + 6] << 8)
            | seg_bytes[tfhd_pos + 7]
        )
        fp = tfhd_pos + 12
        if tfhd_flags & 0x000001:
            fp += 8
        if tfhd_flags & 0x000002:
            fp += 4
        if tfhd_flags & 0x000008:
            fp += 4
        if (tfhd_flags & 0x000010) and fp + 4 <= len(seg_bytes):
            default_sample_size = struct.unpack_from(">I", seg_bytes, fp)[0]

    tp = trun_pos + 12
    if trun_flags & 0x000001:
        tp += 4  # data_offset
    if trun_flags & 0x000004:
        tp += 4  # first_sample_flags

    profile = max(0, aot - 1)  # ADTS profile = AOT - 1 (AAC-LC = 1)
    mp = mdat_start
    out = bytearray()

    for _ in range(sample_count):
        sample_size = default_sample_size
        if trun_flags & 0x000100:
            tp += 4
        if trun_flags & 0x000200:
            if tp + 4 > len(seg_bytes):
                break
            sample_size = struct.unpack_from(">I", seg_bytes, tp)[0]
            tp += 4
        if trun_flags & 0x000400:
            tp += 4
        if trun_flags & 0x000800:
            tp += 4
        if sample_size <= 0 or mp + sample_size > mdat_end:
            break

        frame_len = sample_size + 7
        out.append(0xFF)
        out.append(0xF1)
        out.append(((profile & 0x03) << 6) | ((freq_idx & 0x0F) << 2) | ((chan_cfg >> 2) & 0x01))
        out.append(((chan_cfg & 0x03) << 6) | ((frame_len >> 11) & 0x03))
        out.append((frame_len >> 3) & 0xFF)
        out.append(((frame_len & 0x07) << 5) | 0x1F)
        out.append(0xFC)
        out.extend(seg_bytes[mp : mp + sample_size])
        mp += sample_size

    return bytes(out) if out else None


def normalize_sc_url(raw_input):
    text = (raw_input or "").strip()
    m = re.search(r"https?://[^\s\"'<>]+", text, re.IGNORECASE)
    if m:
        text = m.group(0)
    elif text and not text.startswith(("http://", "https://")):
        text = "https://" + text
    text = re.sub(r"^https?://(m|mobile|www)\.soundcloud\.com/", "https://soundcloud.com/", text, flags=re.IGNORECASE)
    text = re.sub(r"^http://soundcloud\.com/", "https://soundcloud.com/", text, flags=re.IGNORECASE)
    text = text.split("#", 1)[0]
    if "?" in text and "secret_token=" not in text.lower():
        text = text.split("?", 1)[0]
    return text


class ThreadingHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class SoundCloudEngine:
    def __init__(self, forced_client_id=None):
        self._lock = threading.Lock()
        self._forced_client_id = forced_client_id
        self._client_id = forced_client_id
        self._client_id_fetched_at = 0.0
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
            if not force_refresh and self._client_id and (now - self._client_id_fetched_at) < 3600:
                return self._client_id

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
            script_urls = re.findall(r"https://a-v2\.sndcdn\.com/assets/[^\"'\s]+\.js", html)
            seen = set()
            ordered = []
            for u in reversed(script_urls):
                if u not in seen:
                    seen.add(u)
                    ordered.append(u)

            patterns = [
                r'client_id\s*:\s*"([a-zA-Z0-9]{20,40})"',
                r"client_id\s*:\s*'([a-zA-Z0-9]{20,40})'",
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
        best_hls_mp3 = None
        best_hls_aac_hq = None
        best_hls_aac = None
        fallback = None

        for tc in transcodings:
            tc_url = tc.get("url")
            if not tc_url:
                continue
            fmt = tc.get("format") or {}
            proto = (fmt.get("protocol") or "").lower()
            mime = (fmt.get("mime_type") or "").lower()
            preset = (tc.get("preset") or "").lower()

            is_mpegurl = "mpegurl" in mime
            is_mpeg = (not is_mpegurl) and ("mpeg" in mime)
            is_aac = ("mp4" in mime) or ("aac" in mime)
            is_ogg = ("ogg" in mime) or ("opus" in mime)

            if proto == "progressive" and (is_mpeg or is_aac):
                best_prog = (tc_url, "progressive")
                break
            if proto == "hls" and is_mpeg and not best_hls_mp3:
                best_hls_mp3 = (tc_url, "hls")
            elif proto == "hls" and is_aac:
                if "160" in preset and not best_hls_aac_hq:
                    best_hls_aac_hq = (tc_url, "hls")
                elif not best_hls_aac:
                    best_hls_aac = (tc_url, "hls")
            elif not is_ogg and not is_mpegurl and not fallback:
                fallback = (tc_url, proto or "progressive")

        return best_prog or best_hls_mp3 or best_hls_aac_hq or best_hls_aac or fallback or (None, None)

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
            "stream_protocol": proto or "hls",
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
        target = normalize_sc_url(sc_url)
        if "on.soundcloud.com" in target.lower() or "snd.sc" in target.lower():
            try:
                _, _, _, final_url = self._http_get(target, timeout=15)
                target = normalize_sc_url(final_url)
            except Exception:
                pass

        data = self.api_get_json("/resolve", {"url": target})
        kind = data.get("kind")
        if kind == "playlist":
            raw_tracks = data.get("tracks") or []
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

        resolved_url = None
        protocol = "hls"

        if tc_url:
            try:
                params = {"track_authorization": auth} if auth else {}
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
                track_data = self.api_get_json("/resolve", {"url": normalize_sc_url(permalink_url)})

            if not isinstance(track_data, dict):
                raise RuntimeError("Could not refresh track metadata from SoundCloud")

            fresh_tc, fresh_proto = self.pick_best_transcoding(track_data)
            if not fresh_tc:
                raise RuntimeError("No compatible MP3/AAC stream found for this track")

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
                    {"ok": True, "service": "SoundCloud6 Relay", "client_id_ok": bool(cid)},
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
                if not img_url or not img_url.startswith(("http://", "https://")):
                    self.send_json(400, {"error": "Invalid artwork url"})
                    return
                self._proxy_binary(img_url, head_only=head_only, default_ct="image/jpeg")
                return

            if path in ("/api/stream", "/api/stream.m3u8", "/api/stream.mp3"):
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

            if path in ("/api/aac", "/api/aac.aac"):
                seg_url = q("url").strip()
                aot = int(q("aot", "2") or "2")
                freq = int(q("freq", "4") or "4")
                ch = int(q("ch", "2") or "2")
                if not seg_url.startswith(("http://", "https://")):
                    self.send_json(400, {"error": "Invalid segment url"})
                    return
                req = urllib.request.Request(seg_url, headers={"User-Agent": USER_AGENT})
                with urllib.request.urlopen(req, timeout=25) as resp:
                    m4s_bytes = resp.read()
                adts = fmp4_segment_to_adts(m4s_bytes, aot=aot, freq_idx=freq, chan_cfg=ch)
                if not adts:
                    self.send_json(502, {"error": "Failed to transmux fMP4 segment to ADTS"})
                    return
                self.send_response(200)
                self.send_header("Content-Type", "audio/aac")
                self.send_header("Content-Length", str(len(adts)))
                self.send_header("Connection", "close")
                self.end_headers()
                if not head_only:
                    self.wfile.write(adts)
                return

            if path in ("/api/hls", "/api/hls.m3u8", "/api/hls.mp3"):
                target = q("url").strip()
                if not target or not target.startswith(("http://", "https://")):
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

        # Detect fMP4 HLS v7 (#EXT-X-MAP:URI="init.mp4") -> transmux to iOS 6-native HLS v3 ADTS .aac
        is_fmp4 = False
        aot, freq_idx, chan_cfg = 2, 4, 2
        map_match = re.search(r'#EXT-X-MAP:URI="([^"]+)"', raw)
        if map_match:
            is_fmp4 = True
            init_url = urllib.parse.urljoin(m3u8_url, map_match.group(1))
            try:
                init_req = urllib.request.Request(init_url, headers={"User-Agent": USER_AGENT})
                with urllib.request.urlopen(init_req, timeout=20) as init_resp:
                    aot, freq_idx, chan_cfg = parse_audio_specific_config(init_resp.read())
            except Exception:
                pass

        base_proxy = self._base_url()
        out_lines = []
        for line in raw.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            if stripped.startswith("#EXT-X-MAP:"):
                continue  # Strip fMP4 map for iOS 6 HLS v3
            if stripped.startswith("#EXT-X-VERSION:") and is_fmp4:
                out_lines.append("#EXT-X-VERSION:3")
                continue
            if stripped.startswith("#"):
                if 'URI="' in line:
                    def repl(m):
                        abs_u = urllib.parse.urljoin(m3u8_url, m.group(1))
                        return f'URI="{base_proxy}/api/hls?url={urllib.parse.quote(abs_u, safe="")}"'
                    line = re.sub(r'URI="([^"]+)"', repl, line)
                out_lines.append(line)
            else:
                abs_seg = urllib.parse.urljoin(m3u8_url, stripped)
                if is_fmp4:
                    proxied = (
                        f"{base_proxy}/api/aac.aac?aot={aot}&freq={freq_idx}&ch={chan_cfg}"
                        f"&url={urllib.parse.quote(abs_seg, safe='')}"
                    )
                else:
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
            self.send_response(resp.status)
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
    print("  Dia chi nhap tren iPhone 4s (Cai dat -> Proxy):")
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
