"""
نزّلها Pro — خادم استخراج الوسائط الخاص بالمستخدم.

محرك روابط عام (Universal Link Engine) بسلسلة بدائل مرتبة:
  1) رابط ملف مباشر بأي نوع -> يُرجع كما هو (والتطبيق ينزّله مباشرة)
  2) بث HLS (.m3u8) / DASH (.mpd) -> yt-dlp، والتنزيل عبر /fetch
  3) أي منصة أو صفحة ويب -> yt-dlp (بما فيه generic extractor)
  4) فشل generic -> مسح HTML: og:video/og:audio/og:image
     وtwitter:player:stream ووسوم <video>/<audio>/<source>/<img>
  5) لا وسيط إطلاقًا -> خيار «تنزيل الرابط كملف» بدل الفشل

العلامة المائية: يُفضَّل دائمًا المصدر الأصلي النظيف متى وفرته المنصة
(مثل بث TikTok الأصلي غير الموسوم بدل نسخة download الموسومة)،
وكل صيغة تحمل watermark: false / true / "unknown".
لا قصّ ولا معالجة لإخفاء علامة مطبوعة على الفيديو نفسه.

حدود صريحة: المحتوى المحمي بـ DRM أو خلف تسجيل دخول/دفع لا يمكن استخراجه.
الاستخدام للمحتوى الذي يملك المستخدم حق تنزيله فقط.
"""

import base64
import copy
import ipaddress
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from html.parser import HTMLParser

import yt_dlp
from fastapi import BackgroundTasks, FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel

API_KEY = os.environ.get("API_KEY", "").strip()
ALLOW_NO_AUTH = os.environ.get("ALLOW_NO_AUTH", "").strip() == "1"
PUBLIC_BASE_URL = os.environ.get("PUBLIC_BASE_URL", "").strip().rstrip("/")

USER_AGENT = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
)

app = FastAPI(title="Nazzelha Pro Extractor", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)


class ExtractRequest(BaseModel):
    url: str


# ---------------------------------------------------------------- auth

def require_auth(x_api_key: str | None) -> None:
    if not API_KEY:
        if ALLOW_NO_AUTH:
            return
        raise HTTPException(
            status_code=503,
            detail="الخادم غير مهيأ: عيّن متغير البيئة API_KEY على الخادم ثم أدخل نفس المفتاح في إعدادات التطبيق.",
        )
    if not x_api_key or x_api_key != API_KEY:
        raise HTTPException(status_code=401, detail="مفتاح API غير صحيح أو مفقود.")


# ---------------------------------------------------------------- helpers

def validate_url(url: str) -> str:
    url = (url or "").strip()
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise HTTPException(status_code=400, detail="الرابط غير صحيح. أرسل رابطًا كاملًا يبدأ بـ https://")
    host = parsed.hostname.lower()
    if host in ("localhost",) or host.endswith(".local"):
        raise HTTPException(status_code=400, detail="روابط الشبكة المحلية غير مسموحة على الخادم.")
    try:
        ip = ipaddress.ip_address(host)
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
            raise HTTPException(status_code=400, detail="عناوين IP الخاصة غير مسموحة على الخادم.")
    except ValueError:
        pass  # اسم نطاق عادي
    return url


def path_extension(url: str) -> str:
    path = urllib.parse.urlparse(url).path
    _, dot, ext = path.rpartition(".")
    return ext.lower() if dot else ""


DIRECT_KINDS = {
    "mp4": "video", "mov": "video", "m4v": "video", "webm": "video",
    "mkv": "video", "avi": "video", "3gp": "video", "ts": "video",
    "mp3": "audio", "m4a": "audio", "wav": "audio", "aac": "audio",
    "ogg": "audio", "flac": "audio", "opus": "audio", "wma": "audio",
    "jpg": "image", "jpeg": "image", "png": "image", "gif": "image",
    "webp": "image", "heic": "image", "bmp": "image", "svg": "image",
    "pdf": "file", "zip": "file", "rar": "file", "7z": "file",
    "tar": "file", "gz": "file", "doc": "file", "docx": "file",
    "xls": "file", "xlsx": "file", "ppt": "file", "pptx": "file",
    "txt": "file", "csv": "file", "epub": "file", "apk": "file",
    "ipa": "file", "dmg": "file", "iso": "file", "bin": "file",
}

STREAM_EXTENSIONS = {"m3u8", "mpd"}

# منصات يوفر yt-dlp بثها الأصلي بدون علامة مائية مضافة
KNOWN_CLEAN_EXTRACTORS = (
    "youtube", "instagram", "facebook", "twitter", "pinterest",
    "twitch", "linkedin", "tumblr", "soundcloud", "vimeo",
    "reddit", "dailymotion", "bilibili", "tiktok", "threads",
    "snapchat", "streamable", "gfycat", "imgur",
)

PLATFORM_NAMES = [
    ("youtube", "YouTube"), ("youtu", "YouTube"), ("tiktok", "TikTok"),
    ("instagram", "Instagram"), ("twitter", "X"), ("facebook", "Facebook"),
    ("pinterest", "Pinterest"), ("twitch", "Twitch"), ("linkedin", "LinkedIn"),
    ("tumblr", "Tumblr"), ("soundcloud", "SoundCloud"), ("vimeo", "Vimeo"),
    ("reddit", "Reddit"), ("threads", "Threads"), ("snapchat", "Snapchat"),
    ("dailymotion", "Dailymotion"), ("bilibili", "Bilibili"),
    ("generic", "رابط ويب عام"),
]


def friendly_platform(extractor: str, url: str) -> str:
    key = (extractor or "").lower()
    for needle, name in PLATFORM_NAMES:
        if needle in key:
            return name
    host = urllib.parse.urlparse(url).hostname or ""
    return host.replace("www.", "") or "رابط ويب عام"


def infer_watermark(fmt: dict, extractor: str, kind: str):
    """false = نظيف، true = موسوم، "unknown" = غير مؤكد."""
    if kind == "audio":
        return False
    note = " ".join(
        str(fmt.get(field) or "")
        for field in ("format_note", "format_id", "format")
    ).lower()
    if "watermark" in note:
        return True
    key = (extractor or "").lower()
    if any(name in key for name in KNOWN_CLEAN_EXTRACTORS):
        return False
    return "unknown"


def watermark_rank(value) -> int:
    if value is False:
        return 0
    if value == "unknown":
        return 1
    return 2


def fetch_url(request: Request, page_url: str, format_id: str) -> str:
    base = PUBLIC_BASE_URL or str(request.base_url).rstrip("/")
    query = urllib.parse.urlencode({"url": page_url, "format_id": format_id})
    return f"{base}/fetch?{query}"


def http_head(url: str):
    request = urllib.request.Request(url, method="HEAD",
                                     headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return response.status, {k.lower(): v for k, v in response.headers.items()}
    except Exception:
        return None, {}


def filename_from_disposition(disposition: str):
    if not disposition:
        return None
    match = re.search(r"filename\*\s*=\s*[^']*''([^;]+)", disposition, re.I)
    if match:
        return urllib.parse.unquote(match.group(1).strip().strip('"'))
    match = re.search(r'filename\s*=\s*"?([^";]+)"?', disposition, re.I)
    if match:
        return urllib.parse.unquote(match.group(1).strip())
    return None


CONTENT_TYPE_EXT = {
    "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
    "video/x-matroska": "mkv", "audio/mpeg": "mp3", "audio/mp4": "m4a",
    "audio/x-m4a": "m4a", "audio/wav": "wav", "audio/x-wav": "wav",
    "audio/ogg": "ogg", "audio/flac": "flac", "image/jpeg": "jpg",
    "image/png": "png", "image/gif": "gif", "image/webp": "webp",
    "image/heic": "heic", "application/pdf": "pdf",
    "application/zip": "zip", "application/octet-stream": "bin",
    "text/plain": "txt",
}


def kind_for_content_type(content_type: str):
    if content_type.startswith("video/"):
        return "video"
    if content_type.startswith("audio/"):
        return "audio"
    if content_type.startswith("image/"):
        return "image"
    if content_type.startswith("application/") or content_type.startswith("text/"):
        return "file"
    return None


# ------------------------------------------------- 1) رابط ملف مباشر

def probe_direct_file(url: str):
    ext = path_extension(url)
    if ext in STREAM_EXTENSIONS:
        return None
    status, headers = http_head(url)
    content_type = (headers.get("content-type") or "").split(";")[0].strip().lower()
    if "text/html" in content_type or "application/xhtml" in content_type:
        return None
    if "mpegurl" in content_type or "dash+xml" in content_type:
        return None  # بث -> yt-dlp
    if status is None or status >= 400:
        # HEAD فشل/رُفض: إن كان الامتداد معروفًا نرجعه كملف مباشر رغم ذلك
        if ext not in DIRECT_KINDS:
            return None
        content_type = ""
        headers = {}
    elif not content_type and ext not in DIRECT_KINDS:
        return None

    filename = filename_from_disposition(headers.get("content-disposition", ""))
    if not filename:
        last = urllib.parse.urlparse(url).path.rstrip("/").rsplit("/", 1)[-1]
        filename = urllib.parse.unquote(last) if last else None
    name_ext = filename.rpartition(".")[2].lower() if filename and "." in filename else ""
    final_ext = name_ext or ext or CONTENT_TYPE_EXT.get(content_type, "bin")
    kind = kind_for_content_type(content_type) or DIRECT_KINDS.get(final_ext, "file")
    title = filename or "ملف مباشر"
    if "." in title and title.rpartition(".")[2].lower() == final_ext:
        title = title.rpartition(".")[0] or title
    size = headers.get("content-length")
    return {
        "title": title,
        "platform": "رابط مباشر",
        "thumbnail": None,
        "duration": None,
        "webpage_url": url,
        "note": None,
        "formats": [{
            "id": "direct",
            "label": f"{ {'video':'فيديو','audio':'صوت','image':'صورة','file':'ملف'}[kind] } {final_ext.upper()}",
            "kind": kind,
            "url": url,
            "ext": final_ext,
            "filesize": int(size) if size and size.isdigit() else None,
            "width": None, "height": None, "abr": None,
            "has_audio": True,
            "watermark": False,
        }],
    }


# ------------------------------------------------- 2+3) yt-dlp

def is_youtube(url: str) -> bool:
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    return host in ("youtube.com", "youtu.be") or host.endswith(".youtube.com")


_COOKIES_FILE = None


def youtube_cookies_file():
    """كوكيز يوتيوب اختيارية من بيئة الخادم (قرار صاحب الخادم فقط):
    YOUTUBE_COOKIES_B64 (محتوى cookies.txt بصيغة Netscape مشفرًا base64)
    أو YOUTUBE_COOKIES_FILE (مسار ملف على الخادم). غائبة افتراضيًا."""
    global _COOKIES_FILE
    if _COOKIES_FILE is not None:
        return _COOKIES_FILE or None
    path = os.environ.get("YOUTUBE_COOKIES_FILE", "").strip()
    if path and os.path.exists(path):
        _COOKIES_FILE = path
        return path
    encoded = os.environ.get("YOUTUBE_COOKIES_B64", "").strip()
    if encoded:
        try:
            target = os.path.join(tempfile.gettempdir(), "azhalni-yt-cookies.txt")
            with open(target, "wb") as handle:
                handle.write(base64.b64decode(encoded))
            _COOKIES_FILE = target
            return target
        except Exception:
            pass
    _COOKIES_FILE = ""
    return None


def _proxy_for(url: str):
    explicit = os.environ.get("PROXY_URL", "").strip()
    if explicit:
        return explicit
    return None


def _impersonate_option() -> dict:
    try:
        from yt_dlp.networking.impersonate import ImpersonateTarget
        return {"impersonate": ImpersonateTarget.from_str("chrome")}
    except Exception:
        return {}


def ytdlp_options(extra: dict | None = None, url: str = "") -> dict:
    options = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "socket_timeout": 30,
        "retries": 5,
        "fragment_retries": 5,
        # بروكسي اختياري من بيئة الخادم فقط (قرار صاحب الخادم)
        **({"proxy": _proxy_for(url)} if _proxy_for(url) else {}),
        **({"cookiefile": youtube_cookies_file()}
           if is_youtube(url) and youtube_cookies_file() else {}),
        # لا نفرض UA آيفون على عملاء يوتيوب (tv/android_vr...) — عدم
        # التطابق يرفع احتمال فحص البوت؛ yt-dlp يضع UA العميل الصحيح
        **({} if is_youtube(url) else {"http_headers": {"User-Agent": USER_AGENT}}),
        # محاكاة متصفح لغير يوتيوب: X يرجع 403 بدونها (مثبت بالاختبار)
        **({} if is_youtube(url) else _impersonate_option()),
        # يوتيوب الحديث يحتاج محرك JS (deno) لحل تحديات المشغّل؛
        # بدونه تختفي أغلب الصيغ أو يفشل الاستخراج كليًا
        "js_runtimes": {"deno": {}},
        # للاختبار المحلي فقط خلف بروكسي بشهادة ذاتية؛ لا يُفعّل على Render
        **({"nocheckcertificate": True}
           if os.environ.get("YTDLP_NOCHECKCERT") == "1" else {}),
    }
    if extra:
        options.update(extra)
    return options


# محاولات عملاء يوتيوب عند حجب IP الخادم (bot check): كل محاولة
# (عملاء، فرض PO token، محاكاة متصفح). العملاء الجدد tv_samsung/visionos
# هم افتراضي yt-dlp الحديث، وmweb/web مع fetch_pot=always يستخدمان
# مزوّد bgutil فعليًا (PO token لا يُطلب تلقائيًا لكل عميل).
YOUTUBE_ATTEMPTS = (
    (None, None, None),
    (["tv_samsung"], None, None),
    (["visionos"], None, None),
    (["mweb"], "always", None),
    (["web"], "always", "chrome"),
    (["android_vr"], None, None),
    (["tv_downgraded"], None, None),
    (["web_embedded"], None, None),
    (["ios"], None, None),
    (["tv_simply"], None, None),
    (["web_safari"], "always", None),
    (["android"], None, None),
    (["tv"], None, None),
)
# للتوافق مع أي استعمال قديم
YOUTUBE_CLIENT_FALLBACKS = tuple(a[0] for a in YOUTUBE_ATTEMPTS[1:])

_LAST_GOOD_YT_ATTEMPT = None
_EXTRACT_CACHE: dict = {}
_EXTRACT_CACHE_TTL = 1800  # روابط الصيغ تعيش ساعات؛ ٣٠ دقيقة آمنة


def _yt_attempt_extra(attempt, base: dict | None = None) -> dict:
    clients, fetch_pot, impersonate = attempt
    extra = dict(base or {})
    yt_args = {}
    if clients:
        yt_args["player_client"] = clients
    if fetch_pot:
        yt_args["fetch_pot"] = [fetch_pot]
    if yt_args:
        extra["extractor_args"] = {"youtube": yt_args}
    if impersonate:
        try:
            from yt_dlp.networking.impersonate import ImpersonateTarget
            extra["impersonate"] = ImpersonateTarget.from_str(impersonate)
        except Exception:
            pass
    return extra


def _ordered_yt_attempts():
    attempts = list(YOUTUBE_ATTEMPTS)
    if _LAST_GOOD_YT_ATTEMPT in attempts:
        attempts.remove(_LAST_GOOD_YT_ATTEMPT)
        attempts.insert(0, _LAST_GOOD_YT_ATTEMPT)
    return attempts


def ytdlp_extract(url: str, use_cache: bool = True) -> dict:
    global _LAST_GOOD_YT_ATTEMPT
    if use_cache:
        cached = _EXTRACT_CACHE.get(url)
        if cached and time.time() - cached[0] < _EXTRACT_CACHE_TTL:
            return copy.deepcopy(cached[1])
    if not is_youtube(url):
        with yt_dlp.YoutubeDL(
                ytdlp_options({"skip_download": True}, url)) as ydl:
            info = ydl.extract_info(url, download=False)
        if info and (info.get("formats") or info.get("url")
                     or info.get("_type") == "playlist"):
            _EXTRACT_CACHE[url] = (time.time(), copy.deepcopy(info))
            return info
        raise RuntimeError("no formats")
    last_error = None
    for attempt in _ordered_yt_attempts():
        extra = _yt_attempt_extra(attempt, {
            "skip_download": True,
            "socket_timeout": 20,
            "retries": 2,
            "extractor_retries": 0,
        })
        try:
            with yt_dlp.YoutubeDL(ytdlp_options(extra, url)) as ydl:
                info = ydl.extract_info(url, download=False)
            if info and (info.get("formats") or info.get("url")
                         or info.get("_type") == "playlist"):
                _LAST_GOOD_YT_ATTEMPT = attempt
                _EXTRACT_CACHE[url] = (time.time(), copy.deepcopy(info))
                return info
            last_error = RuntimeError("no formats")
        except Exception as error:  # جرّب العميل التالي
            last_error = error
    raise last_error or RuntimeError("extraction failed")


def youtube_formats(info: dict, page_url: str, request: Request) -> list:
    """خيارات يوتيوب تفتح على iOS فقط: فيديو H.264 (avc1) + صوت AAC
    مدمجين عبر الخادم لكل جودة، وصوت M4A. لا WebM/VP9/AV1 ولا فيديو
    صامت ولا storyboard — كلها ملفات لا تفتح أو ناقصة على الآيفون."""
    raw = info.get("formats") or []
    audios = [f for f in raw
              if (f.get("acodec") or "").startswith("mp4a")
              and f.get("vcodec") in (None, "none")
              and f.get("format_id")]
    best_audio = max(audios, key=lambda f: f.get("abr") or 0, default=None)
    by_height = {}
    for fmt in raw:
        if not (fmt.get("vcodec") or "").startswith("avc1"):
            continue
        if fmt.get("ext") in ("mhtml",) or not fmt.get("format_id"):
            continue
        height = fmt.get("height")
        if not height:
            continue
        progressive = bool(fmt.get("acodec") and fmt["acodec"] != "none")
        current = by_height.get(height)
        # فضّل الأعلى معدلًا؛ وعند التساوي فضّل المدمج أصلًا
        # https مباشر أثبت من m3u8 عند التنزيل من IP الخادم
        score = (1 if (fmt.get("protocol") or "").startswith("http") else 0,
                 fmt.get("tbr") or 0, 1 if progressive else 0)
        if current is None or score > current[0]:
            by_height[height] = (score, fmt, progressive)
    formats = []
    for height in sorted(by_height, reverse=True):
        _score, fmt, progressive = by_height[height]
        if progressive:
            format_id = str(fmt["format_id"])
        elif best_audio:
            format_id = f"{fmt['format_id']}+{best_audio['format_id']}"
        else:
            continue  # فيديو صامت بلا صوت متاح: لا نعرضه
        size = fmt.get("filesize") or fmt.get("filesize_approx")
        if size and not progressive and best_audio:
            size += best_audio.get("filesize") or best_audio.get("filesize_approx") or 0
        formats.append({
            "id": format_id,
            "label": f"{height}p MP4 مع الصوت",
            "kind": "video",
            "url": fetch_url(request, page_url, format_id),
            "ext": "mp4",
            "filesize": size,
            "width": fmt.get("width"),
            "height": height,
            "abr": None,
            "has_audio": True,
            "watermark": False,
        })
    if best_audio:
        formats.append({
            "id": str(best_audio["format_id"]),
            "label": f"صوت {int(best_audio['abr'])}kbps M4A"
                     if best_audio.get("abr") else "صوت M4A",
            "kind": "audio",
            "url": fetch_url(request, page_url, str(best_audio["format_id"])),
            "ext": "m4a",
            "filesize": best_audio.get("filesize") or best_audio.get("filesize_approx"),
            "width": None, "height": None,
            "abr": best_audio.get("abr"),
            "has_audio": True,
            "watermark": False,
        })
    return formats


def build_formats(info: dict, page_url: str, request: Request) -> list:
    extractor = info.get("extractor_key") or info.get("extractor") or ""
    if is_youtube(page_url) or "youtube" in extractor.lower():
        return youtube_formats(info, page_url, request)
    raw_formats = info.get("formats") or []
    if not raw_formats and info.get("url"):
        raw_formats = [info]

    candidates = []
    for fmt in raw_formats:
        fmt_url = fmt.get("url")
        if not fmt_url:
            continue
        protocol = (fmt.get("protocol") or "").lower()
        ext = (fmt.get("ext") or "").lower()
        if ext in ("mhtml", "html"):
            continue  # storyboard/صفحة — ليست ملف وسائط
        vcodec = fmt.get("vcodec")
        acodec = fmt.get("acodec")
        is_stream = (
            "m3u8" in protocol or "dash" in protocol
            or ext in STREAM_EXTENSIONS
            or path_extension(fmt_url) in STREAM_EXTENSIONS
        )
        if ext in ("jpg", "jpeg", "png", "webp", "gif") and vcodec in (None, "none"):
            kind = "image"
        elif vcodec and vcodec != "none":
            kind = "video"
        elif acodec and acodec != "none":
            kind = "audio"
        else:
            # صيغة بدون ترميز معلن (generic/مباشرة): خمّن من الامتداد
            kind = DIRECT_KINDS.get(ext, "video")
        has_audio = bool(acodec and acodec != "none") or kind in ("audio", "image")
        height = fmt.get("height")
        abr = fmt.get("abr")
        watermark = infer_watermark(fmt, extractor, kind)
        format_id = str(fmt.get("format_id") or fmt_url)

        if kind == "video":
            label = f"{height}p {ext.upper()}" if height else f"فيديو {ext.upper()}"
        elif kind == "audio":
            label = f"صوت {int(abr)}kbps {ext.upper()}" if abr else f"صوت {ext.upper()}"
        elif kind == "image":
            width = fmt.get("width")
            label = f"صورة {width}x{height}" if width and height else f"صورة {ext.upper()}"
        else:
            label = f"ملف {ext.upper()}"

        download_url = fmt_url
        if is_stream:
            # البث لا يُنزَّل كملف مباشرة؛ الخادم يجلبه ويحوّله لملف عبر /fetch
            download_url = fetch_url(request, page_url, format_id)
            label += " (بث عبر الخادم)"
            if ext in STREAM_EXTENSIONS:
                ext = "mp4"

        candidates.append({
            "id": format_id,
            "label": label,
            "kind": kind,
            "url": download_url,
            "ext": ext or ("mp4" if kind == "video" else "bin"),
            "filesize": fmt.get("filesize") or fmt.get("filesize_approx"),
            "width": fmt.get("width"),
            "height": height,
            "abr": abr,
            "has_audio": has_audio,
            "watermark": watermark,
            "_tbr": fmt.get("tbr") or 0,
            "_stream": is_stream,
        })

    # إزالة التكرار: نفس النوع/الدقة/الامتداد/الصوت/العلامة -> الأعلى معدلًا
    deduped = {}
    for fmt in candidates:
        key = (fmt["kind"], fmt["height"], fmt["ext"],
               fmt["has_audio"], str(fmt["watermark"]))
        existing = deduped.get(key)
        if existing is None or (fmt["_tbr"] or 0) > (existing["_tbr"] or 0):
            deduped[key] = fmt
    formats = list(deduped.values())

    # خيار دمج: أعلى فيديو نظيف بدون صوت + أفضل صوت، عبر الخادم
    silent_videos = [f for f in formats
                     if f["kind"] == "video" and not f["has_audio"]]
    audios = [f for f in formats if f["kind"] == "audio"]
    if silent_videos and audios:
        best_silent = sorted(
            silent_videos,
            key=lambda f: (watermark_rank(f["watermark"]), -(f["height"] or 0)),
        )[0]
        formats.append({
            "id": f"merged-{best_silent['id']}",
            "label": f"{best_silent['height']}p مع الصوت (دمج عبر الخادم)"
                     if best_silent["height"] else "فيديو مع الصوت (دمج عبر الخادم)",
            "kind": "video",
            "url": fetch_url(request, page_url, f"{best_silent['id']}+ba"),
            "ext": "mp4",
            "filesize": None,
            "width": best_silent["width"],
            "height": best_silent["height"],
            "abr": None,
            "has_audio": True,
            "watermark": best_silent["watermark"],
            "_tbr": best_silent["_tbr"],
            "_stream": False,
        })

    kind_order = {"video": 0, "audio": 1, "image": 2, "file": 3}
    formats.sort(key=lambda f: (
        watermark_rank(f["watermark"]),          # النظيف أولًا دائمًا
        kind_order.get(f["kind"], 9),
        0 if f["has_audio"] else 1,
        -(f["height"] or 0),
        -(f["_tbr"] or 0),
    ))

    # قصّ القائمة لحد معقول لكل نوع
    limits = {"video": 14, "audio": 6, "image": 8, "file": 4}
    counts, trimmed = {}, []
    for fmt in formats:
        counts[fmt["kind"]] = counts.get(fmt["kind"], 0) + 1
        if counts[fmt["kind"]] <= limits.get(fmt["kind"], 4):
            fmt.pop("_tbr", None)
            fmt.pop("_stream", None)
            trimmed.append(fmt)
    return trimmed


def ytdlp_result(url: str, request: Request):
    info = ytdlp_extract(url)
    if info.get("_type") == "playlist":
        entries = [e for e in (info.get("entries") or []) if e]
        if not entries:
            return None
        info = entries[0]
    formats = build_formats(info, url, request)
    if not formats:
        return None
    extractor = info.get("extractor_key") or info.get("extractor") or ""
    return {
        "title": info.get("title") or "بدون عنوان",
        "platform": friendly_platform(extractor, url),
        "thumbnail": info.get("thumbnail"),
        "duration": info.get("duration"),
        "webpage_url": info.get("webpage_url") or url,
        "note": None,
        "formats": formats,
    }


# ------------------------------------------------- 4) مسح صفحة الويب

class PageMediaParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.meta = {}
        self.media = []  # (kind, src)
        self.title_parts = []
        self._in_title = False

    def handle_starttag(self, tag, attrs):
        attr = dict(attrs)
        if tag == "title":
            self._in_title = True
        elif tag == "meta":
            key = (attr.get("property") or attr.get("name") or "").lower()
            content = attr.get("content")
            if key and content:
                self.meta.setdefault(key, content)
        elif tag in ("video", "audio"):
            if attr.get("src"):
                self.media.append((tag, attr["src"]))
            if attr.get("poster"):
                self.media.append(("image", attr["poster"]))
        elif tag == "source":
            src, mime = attr.get("src"), (attr.get("type") or "")
            if src:
                kind = "audio" if mime.startswith("audio") else "video"
                self.media.append((kind, src))
        elif tag == "img":
            src = attr.get("src") or attr.get("data-src")
            if src:
                self.media.append(("image", src))
        elif tag == "a":
            href = attr.get("href") or ""
            ext = path_extension(href)
            if ext in DIRECT_KINDS:
                self.media.append((DIRECT_KINDS[ext], href))

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_title:
            self.title_parts.append(data)


def scrape_page(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=25) as response:
            content_type = (response.headers.get("Content-Type") or "").lower()
            if "html" not in content_type and "text" not in content_type:
                return None
            raw = response.read(3_000_000)
            charset = response.headers.get_content_charset() or "utf-8"
            final_url = response.geturl()
    except Exception:
        return None
    html = raw.decode(charset, errors="ignore")
    parser = PageMediaParser()
    try:
        parser.feed(html)
    except Exception:
        return None

    found = []  # (kind, absolute_url, priority)
    meta = parser.meta
    for key, kind in (
        ("og:video", "video"), ("og:video:url", "video"),
        ("og:video:secure_url", "video"),
        ("twitter:player:stream", "video"),
        ("og:audio", "audio"), ("og:audio:url", "audio"),
        ("og:image", "image"), ("og:image:url", "image"),
        ("twitter:image", "image"),
    ):
        if meta.get(key):
            found.append((kind, meta[key], 0))
    for kind, src in parser.media:
        found.append((kind, src, 1))

    seen, formats = set(), []
    for kind, src, _priority in sorted(found, key=lambda item: item[2]):
        absolute = urllib.parse.urljoin(final_url, src.strip())
        if not absolute.startswith(("http://", "https://")) or absolute in seen:
            continue
        if absolute.startswith("data:"):
            continue
        ext = path_extension(absolute)
        if ext in STREAM_EXTENSIONS:
            continue  # بث داخل صفحة: يحتاج yt-dlp على رابط البث نفسه
        # og:video عند يوتيوب وغيره غالبًا رابط صفحة تضمين (/embed/)
        # لا ملف وسائط؛ حفظه بامتداد mp4 ينتج ملف HTML لا يفتح.
        # لا نقبل إلا امتداد وسائط معروفًا أو نوع محتوى وسائط مؤكدًا.
        if "/embed" in urllib.parse.urlparse(absolute).path:
            continue
        if ext not in DIRECT_KINDS:
            _status, headers = http_head(absolute)
            content_type = (headers.get("content-type") or "").split(";")[0].strip().lower()
            confirmed = kind_for_content_type(content_type)
            if confirmed != kind:
                continue
            ext = CONTENT_TYPE_EXT.get(content_type, ext)
        seen.add(absolute)
        kind = DIRECT_KINDS.get(ext, kind)
        label = {"video": "فيديو من الصفحة", "audio": "صوت من الصفحة",
                 "image": "صورة من الصفحة", "file": "ملف من الصفحة"}[kind]
        if ext:
            label += f" {ext.upper()}"
        formats.append({
            "id": f"scraped-{len(formats)}",
            "label": label,
            "kind": kind,
            "url": absolute,
            "ext": ext or ("mp4" if kind == "video" else "bin"),
            "filesize": None, "width": None, "height": None, "abr": None,
            "has_audio": True,
            "watermark": False if kind == "audio" else "unknown",
        })
        if len(formats) >= 20:
            break
    if not formats:
        return None

    title = (meta.get("og:title") or meta.get("twitter:title")
             or "".join(parser.title_parts).strip() or "صفحة ويب")
    kind_order = {"video": 0, "audio": 1, "image": 2, "file": 3}
    formats.sort(key=lambda f: kind_order.get(f["kind"], 9))
    return {
        "title": title.strip()[:200],
        "platform": friendly_platform("", url),
        "thumbnail": meta.get("og:image") or meta.get("twitter:image"),
        "duration": None,
        "webpage_url": url,
        "note": "استُخرجت الوسائط من صفحة الويب مباشرة (og:video / وسوم الوسائط). حالة العلامة المائية غير مؤكدة لهذه الخيارات.",
        "formats": formats,
    }


# ------------------------------------------------- Snapchat خاص
# مستخرج yt-dlp يطابق فقط snapchat.com/spotlight/<id>، بينما روابط
# المشاركة من التطبيق تأتي /@user/spotlight/<id> أو /t/<id>، والستوري
# /@user أو /@user/highlight/<uuid> — فنطبّع الرابط أولًا، وإن فشل
# الاستخراج نمسح __NEXT_DATA__ في الصفحة عن روابط الوسائط المباشرة.

DESKTOP_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
)


def is_snapchat(url: str) -> bool:
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    return host == "snapchat.com" or host.endswith(".snapchat.com")


def normalize_snapchat_url(url: str) -> str:
    parsed = urllib.parse.urlparse(url)
    path = parsed.path.rstrip("/")
    match = re.fullmatch(r"/@[^/]+/spotlight/([\w-]+)", path)
    if match:
        return f"https://www.snapchat.com/spotlight/{match.group(1)}"
    if re.fullmatch(r"/t/[\w-]+", path):
        # رابط مشاركة قصير: تتبّع التحويل بمحاكاة متصفح ثم طبّع الوجهة
        try:
            from curl_cffi import requests as cffi_requests
            final = cffi_requests.get(
                url, impersonate="chrome", timeout=30,
                verify=os.environ.get("YTDLP_NOCHECKCERT") != "1").url
            if final and final != url:
                return normalize_snapchat_url(final)
        except Exception:
            pass
        request = urllib.request.Request(url, headers={"User-Agent": DESKTOP_UA})
        try:
            with urllib.request.urlopen(request, timeout=25) as response:
                final = response.geturl()
            if final != url:
                return normalize_snapchat_url(final)
        except Exception:
            pass
    return url


def _collect_media_urls(node, found: list, depth: int = 0) -> None:
    if depth > 14 or len(found) > 300:
        return
    if isinstance(node, dict):
        # snapMediaType: 0 = صورة، 1 = فيديو؛ ورابط mediaUrl على CDN
        # سناب شات غالبًا بلا امتداد ملف
        media_type = node.get("snapMediaType")
        for key, value in node.items():
            if key in ("mediaUrl", "media_url") and isinstance(value, str) \
                    and value.startswith("http"):
                kind = "image" if media_type == 0 else "video"
                found.append((kind, value))
            else:
                _collect_media_urls(value, found, depth + 1)
    elif isinstance(node, list):
        for value in node:
            _collect_media_urls(value, found, depth + 1)
    elif isinstance(node, str) and node.startswith("http"):
        lowered = node.lower()
        if any(skip in lowered for skip in ("bitmoji", "avatar", "profile_pic", "/add/")):
            return
        ext = path_extension(node)
        if "sc-cdn.net/d/" in lowered:
            found.append(("video", node))
        elif ext in ("mp4", "mov", "m4v", "webm", "m3u8"):
            found.append(("video", node))
        elif ext in ("jpg", "jpeg", "png", "webp") and (
            "sc-cdn" in lowered or "snapchat" in lowered
        ):
            found.append(("image", node))


def snapchat_fetch(url: str):
    """سناب شات يحجب الطلبات العادية بـ403؛ محاكاة متصفح Chrome
    (curl_cffi) تمرّر الصفحة كما يراها المتصفح الحقيقي."""
    try:
        from curl_cffi import requests as cffi_requests
        response = cffi_requests.get(
            url, impersonate="chrome", timeout=30,
            verify=os.environ.get("YTDLP_NOCHECKCERT") != "1")
        if response.status_code == 200:
            return response.text
    except Exception:
        pass
    request = urllib.request.Request(url, headers={"User-Agent": DESKTOP_UA})
    try:
        with urllib.request.urlopen(request, timeout=25) as response:
            return response.read(5_000_000).decode("utf-8", errors="ignore")
    except Exception:
        return None


def snapchat_scrape(url: str):
    html = snapchat_fetch(url)
    if not html:
        return None
    # أضواء/ستوري عام: og:video هو رابط الفيديو المباشر نفسه
    parser = PageMediaParser()
    try:
        parser.feed(html)
    except Exception:
        parser = None
    if parser:
        og_video = parser.meta.get("og:video") or parser.meta.get("og:video:secure_url")
        if og_video:
            title = parser.meta.get("og:title") or "Snapchat"
            return {
                "title": title.strip()[:200],
                "platform": "Snapchat",
                "thumbnail": parser.meta.get("og:image"),
                "duration": None,
                "webpage_url": url,
                "note": None,
                "formats": [{
                    "id": "snapchat-og",
                    "label": "فيديو سناب شات MP4",
                    "kind": "video",
                    "url": og_video,
                    "ext": "mp4",
                    "filesize": None, "width": None, "height": None, "abr": None,
                    "has_audio": True,
                    "watermark": False,
                }],
            }
    # الصفحة الحديثة RSC (لا __NEXT_DATA__ ولا og:video): كائن video
    # فيه rawSnapId وposterUrl وvideoUrl بهروب \" و\u0026
    unescaped = html.replace('\\"', '"').replace("\\u0026", "&") \
        .replace("&amp;", "&")
    snap_id = urllib.parse.urlparse(url).path.rstrip("/").rsplit("/", 1)[-1]
    candidates = re.findall(
        r'"rawSnapId":"([^"]+)".{0,2500}?"videoUrl":"([^"]+)"',
        unescaped, re.S)
    if candidates:
        chosen_url = next(
            (u for raw_id, u in candidates if raw_id == snap_id),
            candidates[0][1])
        poster = re.search(
            r'"rawSnapId":"%s".{0,2500}?"posterUrl":"([^"]+)"'
            % re.escape(snap_id), unescaped, re.S)
        creator = re.search(
            r'"rawSnapId":"%s".{0,600}?"creatorName":"([^"]+)"'
            % re.escape(snap_id), unescaped, re.S)
        og_title = parser.meta.get("og:title") if parser else None
        title = og_title or (
            f"{creator.group(1)} on Snapchat" if creator else "Snapchat")
        return {
            "title": title.strip()[:200],
            "platform": "Snapchat",
            "thumbnail": (poster.group(1) if poster else
                          (parser.meta.get("og:image") if parser else None)),
            "duration": None,
            "webpage_url": url,
            "note": None,
            "formats": [{
                "id": "snapchat-rsc",
                "label": "فيديو سناب شات MP4",
                "kind": "video",
                "url": chosen_url,
                "ext": "mp4",
                "filesize": None, "width": None, "height": None, "abr": None,
                "has_audio": True,
                "watermark": False,
            }],
        }
    match = re.search(
        r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if not match:
        return None
    try:
        data = json.loads(match.group(1))
    except Exception:
        return None
    found: list = []
    _collect_media_urls(data, found)
    seen, videos, images = set(), [], []
    for kind, media_url in found:
        if media_url in seen:
            continue
        seen.add(media_url)
        (videos if kind == "video" else images).append(media_url)
    # فيديو الستوري/الأضواء أولًا؛ الصور فقط إن لم يوجد فيديو (سناب صورة)
    chosen = [("video", u) for u in videos[:10]] or \
             [("image", u) for u in images[:5]]
    if not chosen:
        return None
    formats = []
    for index, (kind, media_url) in enumerate(chosen):
        ext = path_extension(media_url) or ("jpg" if kind == "image" else "mp4")
        if ext == "m3u8":
            continue  # بث يحتاج yt-dlp على رابط البث نفسه
        formats.append({
            "id": f"snapchat-{index}",
            "label": f"{'فيديو' if kind == 'video' else 'صورة'} سناب شات {ext.upper()}",
            "kind": kind,
            "url": media_url,
            "ext": ext,
            "filesize": None, "width": None, "height": None, "abr": None,
            "has_audio": True,
            "watermark": False,
        })
    if not formats:
        return None
    username = re.search(r"/@([^/]+)", urllib.parse.urlparse(url).path)
    title = f"Snapchat @{username.group(1)}" if username else "Snapchat"
    return {
        "title": title,
        "platform": "Snapchat",
        "thumbnail": images[0] if images else None,
        "duration": None,
        "webpage_url": url,
        "note": None,
        "formats": formats,
    }



# ------------------------------------------------- منصات بديلة عن yt-dlp
# yt-dlp يفشل حاليًا في: Threads (لا مستخرج أصلًا)، Tumblr (تحدي
# متصفح 403 على www)، Vimeo (العميل الويب يتطلب تسجيل دخول)، Reddit
# (403/429 على JSON)، Dailymotion (403 على m3u8)، Bilibili (412).
# البدائل هنا تستخدم واجهات/صفحات عامة بمحاكاة متصفح (curl_cffi):
#   Threads: JSON المضمّن في الصفحة (video_versions)
#   Tumblr: واجهة المدونة القديمة api/read/json
#   Reddit: صفحة embed -> v.redd.it HLS
#   Bilibili: buvid3/buvid4 من finger/spi ثم view/playurl API
#   Vimeo: player config (progressive أو HLS غير DRM فقط)
#   Dailymotion: player metadata ثم فحص m3u8 فعليًا قبل العرض
# المحمي بـ DRM أو المحجوب من IP الخادم يُرفض صراحة (PlatformError)
# بدل تقديم صيغة وهمية لا تُحمَّل.

class PlatformError(Exception):
    """فشل نهائي مفهوم السبب (DRM/حجب IP/تسجيل دخول) -> 422 صريح."""


def _nocheckcert() -> bool:
    return os.environ.get("YTDLP_NOCHECKCERT") == "1"


def cffi_session():
    from curl_cffi import requests as cffi_requests
    return cffi_requests.Session(impersonate="chrome",
                                 verify=not _nocheckcert())


def cffi_get(url: str, headers: dict | None = None, session=None,
             timeout: int = 30):
    try:
        if session is not None:
            return session.get(url, headers=headers or {}, timeout=timeout)
        from curl_cffi import requests as cffi_requests
        return cffi_requests.get(url, impersonate="chrome",
                                 verify=not _nocheckcert(),
                                 headers=headers or {}, timeout=timeout)
    except Exception:
        return None


def host_is(url: str, *names: str) -> bool:
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    return any(host == name or host.endswith("." + name) for name in names)


def make_format(fmt_id, label, kind, url, ext, filesize=None, width=None,
                height=None, abr=None, has_audio=True, watermark=False):
    return {
        "id": fmt_id, "label": label, "kind": kind, "url": url, "ext": ext,
        "filesize": filesize, "width": width, "height": height, "abr": abr,
        "has_audio": has_audio, "watermark": watermark,
    }


def make_result(title, platform, thumbnail, duration, url, formats, note=None):
    return {
        "title": (title or platform).strip()[:200],
        "platform": platform,
        "thumbnail": thumbnail,
        "duration": duration,
        "webpage_url": url,
        "note": note,
        "formats": formats,
    }


def hls_heights(master_text: str) -> list:
    heights = set()
    for match in re.finditer(r"RESOLUTION=(\d+)x(\d+)", master_text or ""):
        heights.add(int(match.group(2)))
    return sorted(heights, reverse=True)


def hls_formats(request, page_url, prefix, heights):
    if not heights:
        heights = [720]
    return [
        make_format(f"{prefix}-{height}", f"{height}p MP4 مع الصوت (بث عبر الخادم)",
                    "video", fetch_url(request, page_url, f"{prefix}-{height}"),
                    "mp4", height=height)
        for height in heights[:6]
    ]


# ---- Threads: video_versions/image_versions2 في JSON الصفحة

def threads_extract(url: str, request: Request):
    response = cffi_get(url)
    if response is None or response.status_code != 200:
        return None
    final_url = str(response.url)
    code_match = re.search(r"/post/([\w-]+)", final_url) or \
        re.search(r"/post/([\w-]+)", url)
    post_code = code_match.group(1) if code_match else None
    html = response.text.replace("\\/", "/")
    parser = PageMediaParser()
    try:
        parser.feed(html)
    except Exception:
        parser = None
    og_title = parser.meta.get("og:title") if parser else None
    og_image = parser.meta.get("og:image") if parser else None
    if og_image:
        og_image = og_image.replace("&amp;", "&")

    def paired_media(field: str):
        """كل عنصر وسائط يسبق "code" الخاص بمنشوره في نفس الكائن."""
        found = []
        pattern = re.compile(
            r'"%s":(\[.*?\]),"giphy_media_info"' % field, re.S)
        for match in pattern.finditer(html):
            code_after = re.search(r'"code":"([\w-]+)"',
                                   html[match.end():match.end() + 300])
            try:
                items = json.loads(match.group(1))
            except Exception:
                continue
            if items:
                found.append((code_after.group(1) if code_after else None,
                              items))
        return found

    def pick(pairs):
        for code, items in pairs:
            if post_code and code == post_code:
                return items
        return pairs[0][1] if len(pairs) == 1 else None

    videos = pick(paired_media("video_versions"))
    if videos:
        by_height = {}
        for item in videos:
            if item.get("url"):
                by_height.setdefault(item.get("height") or 0, item)
        formats = [
            make_format(f"threads-{height or index}",
                        f"{height}p MP4" if height else "فيديو MP4",
                        "video", item["url"], "mp4",
                        width=item.get("width"), height=height or None)
            for index, (height, item) in enumerate(
                sorted(by_height.items(), reverse=True))
        ]
        if formats:
            return make_result(og_title or "Threads", "Threads", og_image,
                               None, url, formats)
    # منشور صورة: image_versions2 candidates
    image_pairs = []
    for match in re.finditer(r'"image_versions2":\{"candidates":(\[.*?\])\}',
                             html, re.S):
        tail = html[match.end():match.end() + 4000]
        code_after = re.search(r'"code":"([\w-]+)"', tail)
        try:
            items = json.loads(match.group(1))
        except Exception:
            continue
        if items:
            image_pairs.append(
                (code_after.group(1) if code_after else None, items))
    images = pick(image_pairs)
    if images:
        best = max(images, key=lambda i: (i.get("width") or 0))
        if best.get("url"):
            return make_result(
                og_title or "Threads", "Threads", og_image, None, url,
                [make_format("threads-image", "صورة JPG", "image",
                             best["url"], "jpg", width=best.get("width"),
                             height=best.get("height"))])
    return None


# ---- Tumblr: واجهة api/read/json القديمة على نطاق المدونة

def tumblr_extract(url: str, request: Request):
    parsed = urllib.parse.urlparse(url)
    host = (parsed.hostname or "").lower()
    blog = post_id = None
    match = re.search(r"/(\d{6,})(?:/|$)", parsed.path)
    if match:
        post_id = match.group(1)
    if host.endswith(".tumblr.com") and host not in (
            "www.tumblr.com", "embed.tumblr.com"):
        blog = host[:-len(".tumblr.com")]
    else:
        parts = [p for p in parsed.path.split("/") if p]
        if parts and parts[0] not in ("post", "embed", "tagged", "search"):
            blog = parts[0]
    if not blog or not post_id:
        return None
    response = cffi_get(
        f"https://{blog}.tumblr.com/api/read/json?id={post_id}")
    if response is None or response.status_code != 200:
        return None
    text = response.text.strip()
    if text.startswith("var tumblr_api_read ="):
        text = text[len("var tumblr_api_read ="):].strip().rstrip(";")
    try:
        data = json.loads(text)
        post = (data.get("posts") or [None])[0]
    except Exception:
        return None
    if not post:
        return None
    title = (post.get("regular-title") or post.get("photo-caption")
             or post.get("video-caption") or post.get("slug") or "Tumblr")
    title = re.sub(r"<[^>]+>", " ", str(title)).strip() or "Tumblr"
    blob = json.dumps(post).replace("\\/", "/")
    formats, thumbnail, duration = [], None, None
    hd = re.search(r'hdUrl\\?"\s*:\s*\\?"(https:[^"\\]+\.mp4)', blob)
    poster = re.search(r"poster='(https:[^']+)'", blob)
    if poster:
        thumbnail = poster.group(1)
    dur = re.search(r'duration\\?"\s*:\s*(\d+(?:\.\d+)?)', blob)
    if dur:
        duration = float(dur.group(1))
    if hd:
        height_match = re.search(r"_(\d{3,4})\.mp4", hd.group(1))
        height = int(height_match.group(1)) if height_match else None
        formats.append(make_format(
            "tumblr-hd", f"{height}p MP4" if height else "فيديو MP4",
            "video", hd.group(1), "mp4", height=height))
    else:
        for index, mp4 in enumerate(dict.fromkeys(
                re.findall(r"https://[\w.-]*media\.tumblr\.com/[^\s\"'\\]+\.mp4",
                           blob))):
            formats.append(make_format(f"tumblr-{index}", "فيديو MP4",
                                       "video", mp4, "mp4"))
    if not formats and post.get("photo-url-1280"):
        thumbnail = thumbnail or post["photo-url-1280"]
        formats.append(make_format("tumblr-photo", "صورة JPG", "image",
                                   post["photo-url-1280"], "jpg"))
    if not formats:
        audio = re.search(r"https://[^\s\"'\\]+\.mp3", blob)
        if audio:
            formats.append(make_format("tumblr-audio", "صوت MP3", "audio",
                                       audio.group(0), "mp3"))
    if not formats:
        return None
    return make_result(title, "Tumblr", thumbnail, duration, url, formats)


# ---- Reddit: صفحة embed تكشف v.redd.it ثم HLS

def reddit_video_id(url: str):
    """(video_id, title, thumbnail) من رابط v.redd.it أو embed المنشور."""
    parsed = urllib.parse.urlparse(url)
    host = (parsed.hostname or "").lower()
    if host == "v.redd.it":
        video_id = parsed.path.strip("/").split("/")[0]
        return (video_id or None), None, None
    match = re.search(r"/comments/([a-z0-9]+)", parsed.path)
    if not match:
        match = re.fullmatch(r"/([a-z0-9]+)/?", parsed.path) \
            if host in ("redd.it", "www.redd.it") else None
    if not match:
        return None, None, None
    embed_url = ("https://www.redditmedia.com"
                 + parsed.path.rstrip("/") + "/?embed=true") \
        if "/comments/" in parsed.path else \
        f"https://www.redditmedia.com/comments/{match.group(1)}/?embed=true"
    response = cffi_get(embed_url)
    if response is None or response.status_code != 200:
        return None, None, None
    html = response.text
    video = re.search(r"v\.redd\.it/([A-Za-z0-9]+)", html)
    title_match = re.search(r"<h1[^>]*>([^<]+)</h1>", html)
    thumb_match = re.search(
        r"https:(?:\\/\\/|//)(?:preview|external-preview)\.redd\.it/[^\s\"']+",
        html)
    return (video.group(1) if video else None,
            title_match.group(1).strip() if title_match else None,
            thumb_match.group(0).replace("\\/", "/").replace("&amp;", "&") if thumb_match else None)


def reddit_extract(url: str, request: Request):
    video_id, title, thumbnail = reddit_video_id(url)
    if not video_id:
        return None
    hls_url = f"https://v.redd.it/{video_id}/HLSPlaylist.m3u8"
    response = cffi_get(hls_url)
    if response is None or response.status_code != 200:
        return None
    heights = hls_heights(response.text)
    return make_result(title or "Reddit", "Reddit", thumbnail, None, url,
                       hls_formats(request, url, "reddit", heights))


# ---- Bilibili: buvid cookies ثم view/playurl

BILI_HEIGHTS = {16: 360, 32: 480, 64: 720, 74: 720, 80: 1080, 112: 1080,
                116: 1080, 120: 2160, 127: 4320}


def bilibili_session(url: str):
    session = cffi_session()
    response = cffi_get(
        "https://api.bilibili.com/x/frontend/finger/spi", session=session)
    if response is not None and response.status_code == 200:
        try:
            data = response.json().get("data") or {}
            if data.get("b_3"):
                session.cookies.set("buvid3", data["b_3"],
                                    domain=".bilibili.com")
            if data.get("b_4"):
                session.cookies.set("buvid4", data["b_4"],
                                    domain=".bilibili.com")
        except Exception:
            pass
    return session


def bilibili_playurl(url: str, quality: int):
    """(view, playurl_data) أو (None, None). fnval=1 = MP4 مدمج (durl)."""
    bvid_match = re.search(r"(BV[0-9A-Za-z]+)", url)
    avid_match = re.search(r"/av(\d+)", url)
    if not bvid_match and not avid_match:
        return None, None
    session = bilibili_session(url)
    headers = {"Referer": "https://www.bilibili.com/"}
    id_param = f"bvid={bvid_match.group(1)}" if bvid_match \
        else f"aid={avid_match.group(1)}"
    view_resp = cffi_get(
        f"https://api.bilibili.com/x/web-interface/view?{id_param}",
        headers=headers, session=session)
    if view_resp is None or view_resp.status_code != 200:
        return None, None
    try:
        view = view_resp.json().get("data") or {}
    except Exception:
        return None, None
    if not view.get("cid"):
        return None, None
    play_resp = cffi_get(
        "https://api.bilibili.com/x/player/playurl?"
        f"{id_param}&cid={view['cid']}&qn={quality}&fnval=1&fourk=1",
        headers={"Referer": url}, session=session)
    if play_resp is None or play_resp.status_code != 200:
        return view, None
    try:
        return view, play_resp.json().get("data") or {}
    except Exception:
        return view, None


def bilibili_extract(url: str, request: Request):
    view, play = bilibili_playurl(url, 80)
    if not view or not play or not play.get("durl"):
        return None
    formats = []
    for quality in play.get("accept_quality") or [play.get("quality")]:
        if not quality:
            continue
        if quality == play.get("quality"):
            data = play
        else:
            _view, data = bilibili_playurl(url, quality)
        if not data or not data.get("durl"):
            continue
        height = BILI_HEIGHTS.get(quality)
        formats.append(make_format(
            f"bili-{quality}",
            f"{height}p MP4 مع الصوت (عبر الخادم)" if height
            else "فيديو MP4 مع الصوت (عبر الخادم)",
            "video", fetch_url(request, url, f"bili-{quality}"), "mp4",
            filesize=data["durl"][0].get("size"), height=height))
    if not formats:
        return None
    thumbnail = view.get("pic")
    if thumbnail and thumbnail.startswith("http://"):
        thumbnail = "https://" + thumbnail[len("http://"):]
    return make_result(view.get("title") or "Bilibili", "Bilibili",
                       thumbnail, view.get("duration"), url, formats)


# ---- Vimeo: player config

def vimeo_config(url: str):
    parsed = urllib.parse.urlparse(url)
    match = re.search(r"/video/(\d+)", parsed.path) or \
        re.search(r"^/(\d+)(?:/([\w-]+))?", parsed.path)
    if not match:
        return None, None
    video_id = match.group(1)
    privacy_hash = urllib.parse.parse_qs(parsed.query).get("h", [None])[0]
    if not privacy_hash and match.lastindex and match.lastindex >= 2:
        privacy_hash = match.group(2)
    config_url = f"https://player.vimeo.com/video/{video_id}/config"
    if privacy_hash:
        config_url += f"?h={privacy_hash}"
    response = cffi_get(config_url,
                        headers={"Referer": f"https://vimeo.com/{video_id}"})
    if response is None or response.status_code != 200:
        return video_id, None
    try:
        return video_id, response.json()
    except Exception:
        return video_id, None


def vimeo_hls_url(config: dict):
    files = ((config.get("request") or {}).get("files") or {})
    cdns = ((files.get("hls") or {}).get("cdns") or {})
    for cdn in cdns.values():
        if isinstance(cdn, dict) and cdn.get("url"):
            return cdn["url"]
    return None


def vimeo_extract(url: str, request: Request):
    video_id, config = vimeo_config(url)
    if not video_id:
        return None
    if not config:
        raise PlatformError(
            "Vimeo يمنع استخراج هذا الفيديو بدون تسجيل دخول "
            "(إعدادات الخصوصية/التضمين للمالك، وعميل الويب في yt-dlp "
            "يتطلب حسابًا). جرّب رابطًا عامًا قابلًا للتضمين.")
    video = config.get("video") or {}
    files = ((config.get("request") or {}).get("files") or {})
    thumbnail = None
    thumbs = video.get("thumbs") or {}
    if isinstance(thumbs, dict) and thumbs:
        thumbnail = thumbs.get("1280") or next(iter(thumbs.values()), None)
    progressive = files.get("progressive") or []
    if progressive:
        formats = []
        for item in sorted(progressive,
                           key=lambda i: -(i.get("height") or 0)):
            if item.get("url"):
                height = item.get("height")
                formats.append(make_format(
                    f"vimeo-{height or len(formats)}",
                    f"{height}p MP4" if height else "فيديو MP4",
                    "video", item["url"], "mp4", width=item.get("width"),
                    height=height))
        if formats:
            return make_result(video.get("title") or "Vimeo", "Vimeo",
                               thumbnail, video.get("duration"), url, formats)
    hls_url = vimeo_hls_url(config)
    if hls_url and "/drm/" in hls_url:
        raise PlatformError(
            "هذا الفيديو على Vimeo محمي بـ DRM (SAMPLE-AES/FairPlay) "
            "ولا توجد نسخة MP4 مباشرة، فلا يمكن تنزيله كملف. "
            "المحتوى المحمي بـ DRM خارج نطاق الاستخراج.")
    if not hls_url:
        raise PlatformError(
            "Vimeo يمنع استخراج هذا الفيديو بدون تسجيل دخول "
            "(لا ملفات تشغيل في إعدادات المشغّل لهذا الرابط من IP الخادم).")
    response = cffi_get(hls_url)
    heights = hls_heights(response.text) if response is not None \
        and response.status_code == 200 else []
    return make_result(video.get("title") or "Vimeo", "Vimeo", thumbnail,
                       video.get("duration"), url,
                       hls_formats(request, url, "vimeo", heights))


# ---- Dailymotion: player metadata + فحص m3u8

def dailymotion_metadata(url: str):
    match = re.search(r"/video/([a-z0-9]+)", url, re.I) or \
        re.search(r"dai\.ly/([a-z0-9]+)", url, re.I)
    if not match:
        return None, None, None
    video_id = match.group(1)
    session = cffi_session()
    response = cffi_get(
        f"https://www.dailymotion.com/player/metadata/video/{video_id}",
        headers={"Referer": f"https://www.dailymotion.com/video/{video_id}"},
        session=session)
    if response is None or response.status_code != 200:
        return video_id, None, session
    try:
        return video_id, response.json(), session
    except Exception:
        return video_id, None, session


def dailymotion_m3u8(metadata: dict):
    for entries in (metadata.get("qualities") or {}).values():
        for entry in entries or []:
            if isinstance(entry, dict) and entry.get("url"):
                return entry["url"]
    return None


def dailymotion_extract(url: str, request: Request):
    video_id, metadata, session = dailymotion_metadata(url)
    if not video_id or not metadata:
        return None
    m3u8_url = dailymotion_m3u8(metadata)
    if not m3u8_url:
        return None
    probe = cffi_get(m3u8_url, session=session, headers={
        "Referer": f"https://www.dailymotion.com/video/{video_id}"})
    if probe is None or probe.status_code != 200:
        status = probe.status_code if probe is not None else "timeout"
        raise PlatformError(
            f"Dailymotion يعرض بيانات الفيديو لكنه يحجب بث m3u8 من "
            f"IP الخادم (HTTP {status}) حتى بمحاكاة متصفح، فلا يمكن "
            f"تنزيله من هذا الخادم حاليًا؛ يحتاج IP غير محجوب/بروكسي سكني.")
    thumbnails = metadata.get("thumbnails") or {}
    thumbnail = thumbnails.get("720") or thumbnails.get("480")
    return make_result(metadata.get("title") or "Dailymotion",
                       "Dailymotion", thumbnail, metadata.get("duration"),
                       url, hls_formats(request, url, "dm",
                                         hls_heights(probe.text)))


def platform_extract(url: str, request: Request):
    """مستخرجات المنصات التي يفشل فيها yt-dlp؛ None = أكمل السلسلة."""
    if host_is(url, "threads.com", "threads.net"):
        return threads_extract(url, request)
    if host_is(url, "tumblr.com"):
        return tumblr_extract(url, request)
    if host_is(url, "reddit.com", "redd.it", "redditmedia.com"):
        return reddit_extract(url, request)
    if host_is(url, "bilibili.com", "b23.tv"):
        return bilibili_extract(url, request)
    if host_is(url, "vimeo.com"):
        return vimeo_extract(url, request)
    if host_is(url, "dailymotion.com", "dai.ly"):
        return dailymotion_extract(url, request)
    return None


def resolve_platform_stream(url: str, format_id: str):
    """لـ/fetch: (رابط البث/الملف، ترويسات إضافية، هل هو ملف مباشر)."""
    prefix, _, value = format_id.partition("-")
    if prefix == "reddit":
        video_id, _title, _thumb = reddit_video_id(url)
        if video_id:
            return f"https://v.redd.it/{video_id}/HLSPlaylist.m3u8", {}, False
    elif prefix == "vimeo":
        _video_id, config = vimeo_config(url)
        if config:
            hls_url = vimeo_hls_url(config)
            if hls_url and "/drm/" not in hls_url:
                return hls_url, {}, False
            raise PlatformError("فيديو Vimeo هذا محمي بـ DRM فلا يمكن جلبه.")
    elif prefix == "dm":
        video_id, metadata, session = dailymotion_metadata(url)
        if metadata:
            m3u8_url = dailymotion_m3u8(metadata)
            cookies = "; ".join(
                f"{k}={v}" for k, v in session.cookies.get_dict().items())
            headers = {"Referer":
                       f"https://www.dailymotion.com/video/{video_id}"}
            if cookies:
                headers["Cookie"] = cookies
            return m3u8_url, headers, False
    elif prefix == "bili":
        quality = int(value) if value.isdigit() else 64
        _view, play = bilibili_playurl(url, quality)
        if play and play.get("durl"):
            return play["durl"][0]["url"], \
                {"Referer": "https://www.bilibili.com/"}, True
    return None, {}, False


# ------------------------------------------------- 5) تنزيل الرابط كملف

def fallback_file_result(url: str, reason: str = ""):
    ext = path_extension(url) or "html"
    host = urllib.parse.urlparse(url).hostname or "رابط"
    note = ("لم نجد وسيطًا قابلًا للاستخراج من هذا الرابط، فهذا الخيار ينزّل "
            "الرابط نفسه كملف كما هو. المحتوى المحمي بـ DRM أو خلف تسجيل "
            "دخول/دفع لا يمكن استخراجه.")
    if reason:
        note += f" ({reason})"
    return {
        "title": host,
        "platform": "رابط ويب عام",
        "thumbnail": None,
        "duration": None,
        "webpage_url": url,
        "note": note,
        "formats": [{
            "id": "as-file",
            "label": "تنزيل الرابط كملف",
            "kind": "file",
            "url": url,
            "ext": ext,
            "filesize": None, "width": None, "height": None, "abr": None,
            "has_audio": True,
            "watermark": "unknown",
        }],
    }



def probe_media_file(path: str) -> bool:
    """ffprobe: هل في الملف مسار صوت أو صورة فعلي؟"""
    if os.path.getsize(path) < 1024:
        return False
    ffprobe = shutil.which("ffprobe")
    if not ffprobe:
        with open(path, "rb") as handle:
            head = handle.read(512).lstrip().lower()
        return not head.startswith((b"<!doctype", b"<html"))
    try:
        result = subprocess.run(
            [ffprobe, "-v", "error", "-show_entries", "stream=codec_type",
             "-of", "csv=p=0", path],
            capture_output=True, text=True, timeout=30)
        return any(kind in result.stdout for kind in ("video", "audio"))
    except Exception:
        return False

def download_cached_format(url: str, format_id: str, workdir: str) -> bool:
    """ينزّل صيغة (أو فيديو+صوت مدمجين) من روابط استخراج مخزّن حديثًا.
    يعيد False إن لا كاش/لا صيغة مطابقة، ويرمي عند فشل تنزيل فعلي."""
    if _proxy_for(url):
        return False  # روابط الصيغ مرتبطة بـIP الخروج؛ yt-dlp عبر البروكسي
    cached = _EXTRACT_CACHE.get(url)
    if not cached or time.time() - cached[0] >= _EXTRACT_CACHE_TTL:
        return False
    info = cached[1]
    formats = {str(f.get("format_id")): f for f in (info.get("formats") or [])}
    wanted = format_id.split("+")
    # صيغ الدمج العامة مثل 137+ba: ba = أفضل صوت
    resolved = []
    for part in wanted:
        if part in formats:
            resolved.append(formats[part])
        elif part in ("ba", "bestaudio"):
            audios = [f for f in formats.values()
                      if f.get("acodec") not in (None, "none")
                      and f.get("vcodec") in (None, "none") and f.get("url")]
            if not audios:
                return False
            resolved.append(max(audios, key=lambda f: f.get("abr") or 0))
        else:
            return False
    if any(not f.get("url") or "m3u8" in (f.get("protocol") or "")
           for f in resolved):
        return False  # البث يُترك لـyt-dlp
    paths = []
    for index, fmt in enumerate(resolved):
        ext = (fmt.get("ext") or "mp4").lower()
        path = os.path.join(workdir, f"part{index}.{ext}")
        headers = dict(fmt.get("http_headers") or {})
        headers.setdefault("User-Agent", USER_AGENT)
        request = urllib.request.Request(fmt["url"], headers=headers)
        with urllib.request.urlopen(request, timeout=120) as response, \
                open(path, "wb") as out:
            shutil.copyfileobj(response, out, 1024 * 256)
        if os.path.getsize(path) < 1024:
            raise RuntimeError("direct download too small")
        paths.append(path)
    title = re.sub(r"[^\w\- ]+", "", info.get("title") or "video")[:80].strip() or "video"
    if len(paths) == 1:
        ext = os.path.splitext(paths[0])[1] or ".mp4"
        os.rename(paths[0], os.path.join(workdir, f"{title}{ext}"))
        return True
    merged = os.path.join(workdir, f"{title}.mp4")
    proc = subprocess.run(
        ["ffmpeg", "-y", "-i", paths[0], "-i", paths[1],
         "-c", "copy", "-movflags", "+faststart", merged],
        capture_output=True, text=True, timeout=600)
    if proc.returncode != 0 or not probe_media_file(merged):
        proc = subprocess.run(
            ["ffmpeg", "-y", "-i", paths[0], "-i", paths[1],
             "-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac",
             "-movflags", "+faststart", merged],
            capture_output=True, text=True, timeout=900)
        if proc.returncode != 0:
            raise RuntimeError(f"ffmpeg merge failed: {(proc.stderr or '')[-200:]}")
    for path in paths:
        os.remove(path)
    return True


# ---------------------------------------------------------------- routes

def pot_provider_up() -> bool:
    try:
        with urllib.request.urlopen("http://127.0.0.1:4416/ping", timeout=2) as r:
            return r.status == 200
    except Exception:
        return False


# فحص ذاتي دوري من IP الخادم نفسه: يثبت هل يوتيوب/تيك توك يعملان
# فعليًا من هذا الخادم، ويظهر في /health دون مفتاح (لا بيانات مستخدم).
_SELFTEST: dict = {"checked_at": None, "running": False}
_SELFTEST_LOCK = threading.Lock()
_SELFTEST_YT_URL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
_SELFTEST_TT_URL = "https://soundcloud.com/ethmusic/lostin-powers-she-so-heavy"


def _selftest_youtube() -> dict:
    attempts = []
    for attempt in _ordered_yt_attempts():
        clients = attempt[0] or ["default"]
        extra = _yt_attempt_extra(attempt, {
            "skip_download": True, "socket_timeout": 20,
            "retries": 1, "extractor_retries": 0})
        try:
            with yt_dlp.YoutubeDL(
                    ytdlp_options(extra, _SELFTEST_YT_URL)) as ydl:
                info = ydl.extract_info(_SELFTEST_YT_URL, download=False)
            formats = info.get("formats") or []
            progressive = [f for f in formats
                           if f.get("url")
                           and f.get("vcodec") not in (None, "none")
                           and f.get("acodec") not in (None, "none")
                           and (f.get("protocol") or "").startswith("http")]
            download_ok = False
            if progressive:
                fmt = min(progressive, key=lambda f: f.get("height") or 9999)
                headers = dict(fmt.get("http_headers") or {})
                headers["Range"] = "bytes=0-262143"
                proxy = _proxy_for(_SELFTEST_YT_URL)
                if proxy:
                    session = cffi_session()
                    response = session.get(
                        fmt["url"], headers=headers, timeout=30,
                        proxies={"http": proxy, "https": proxy})
                    head = response.content
                    session.close()
                else:
                    request = urllib.request.Request(fmt["url"], headers=headers)
                    with urllib.request.urlopen(request, timeout=30) as response:
                        head = response.read(262144)
                download_ok = len(head) > 10000 and b"ftyp" in head[:64]
            attempts.append({"client": "+".join(clients), "ok": True,
                             "formats": len(formats),
                             "download_probe_ok": download_ok})
            return {"ok": True, "client": "+".join(clients),
                    "formats": len(formats),
                    "download_probe_ok": download_ok, "attempts": attempts}
        except Exception as error:
            text = str(error).replace("\n", " ")
            kind = ("bot_check" if "not a bot" in text.lower()
                    or "confirm you" in text.lower() else text[:120])
            attempts.append({"client": "+".join(clients), "ok": False,
                             "error": kind})
    return {"ok": False, "attempts": attempts}


def _run_selftest() -> None:
    with _SELFTEST_LOCK:
        if _SELFTEST.get("running"):
            return
        _SELFTEST["running"] = True
    try:
        result = {"checked_at": int(time.time()), "running": False,
                  "youtube": _selftest_youtube()}
        try:
            info = ytdlp_extract(_SELFTEST_TT_URL, use_cache=False)
            result["soundcloud"] = {"ok": bool(info.get("formats")),
                                    "formats": len(info.get("formats") or [])}
        except Exception as error:
            result["soundcloud"] = {"ok": False,
                                "error": str(error).replace("\n", " ")[:120]}
        try:
            info = ytdlp_extract(
                "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
                use_cache=False)
            result["hls"] = {"ok": bool(info.get("formats")),
                             "formats": len(info.get("formats") or [])}
        except Exception as error:
            result["hls"] = {"ok": False,
                             "error": str(error).replace("\n", " ")[:120]}
        for name, test_url in (
            ("tiktok", "https://www.tiktok.com/@desi.public.62/video/7721751720421854484"),
            ("instagram", "https://www.instagram.com/reel/DEKjvfGpe1N/"),
            ("x", "https://x.com/NASA/status/2113776971603689874"),
        ):
            try:
                info = ytdlp_extract(test_url, use_cache=False)
                result[name] = {"ok": bool(info.get("formats")),
                                "formats": len(info.get("formats") or [])}
            except Exception as error:
                result[name] = {"ok": False,
                                "error": str(error).replace("\n", " ")[:120]}
        with _SELFTEST_LOCK:
            _SELFTEST.clear()
            _SELFTEST.update(result)
    finally:
        with _SELFTEST_LOCK:
            _SELFTEST["running"] = False


threading.Thread(target=_run_selftest, daemon=True).start()


@app.get("/health")
def health(selftest: int = 0):
    if selftest and (not _SELFTEST.get("checked_at")
                     or time.time() - _SELFTEST["checked_at"] > 600):
        threading.Thread(target=_run_selftest, daemon=True).start()
    return {
        "status": "ok",
        "service": "nazzelha-pro-extractor",
        "yt_dlp_version": yt_dlp.version.__version__,
        "auth_configured": bool(API_KEY),
        "deno_available": bool(shutil.which("deno")),
        "pot_provider": pot_provider_up(),
        "youtube_cookies_configured": bool(youtube_cookies_file()),
        "proxy_configured": bool(os.environ.get("PROXY_URL", "").strip()),
        "selftest": dict(_SELFTEST),
    }


@app.post("/extract")
def extract(payload: ExtractRequest, request: Request,
            x_api_key: str | None = Header(default=None)):
    require_auth(x_api_key)
    url = validate_url(payload.url)

    # 2) بث HLS/DASH عبر yt-dlp مباشرة
    if path_extension(url) in STREAM_EXTENSIONS:
        try:
            result = ytdlp_result(url, request)
        except Exception as error:
            raise HTTPException(
                status_code=422,
                detail=f"تعذر استخراج رابط البث. قد يكون محميًا بـ DRM أو منتهيًا. ({str(error)[:200]})",
            )
        if result:
            result["platform"] = "بث HLS/DASH"
            return result
        raise HTTPException(status_code=422,
                            detail="لم يجد الخادم صيغًا في رابط البث هذا.")

    # Snapchat: طبّع رابط المشاركة/الأضواء، ثم yt-dlp، ثم مسح الستوري
    if is_snapchat(url):
        normalized = normalize_snapchat_url(url)
        try:
            result = ytdlp_result(normalized, request)
            if result:
                result["platform"] = "Snapchat"
                return result
        except Exception:
            pass
        for candidate in dict.fromkeys((normalized, url)):
            scraped_snap = snapchat_scrape(candidate)
            if scraped_snap:
                return scraped_snap

    # 1) ملف مباشر بأي نوع
    direct = probe_direct_file(url)
    if direct:
        return direct

    # 2ب) منصات يفشل فيها yt-dlp: مستخرجات بديلة بواجهات عامة
    try:
        platform_result = platform_extract(url, request)
    except PlatformError as error:
        raise HTTPException(status_code=422, detail=str(error))
    if platform_result:
        return platform_result

    # 3) منصات + أي صفحة ويب عبر yt-dlp (generic)
    ytdlp_error = ""
    try:
        result = ytdlp_result(url, request)
        if result:
            return result
    except yt_dlp.utils.DownloadError as error:
        ytdlp_error = str(error)
    except Exception as error:  # لا نوقف السلسلة عند أي خطأ
        ytdlp_error = str(error)

    # يوتيوب: og:video صفحة تضمين لا ملف؛ عند فشل yt-dlp نصرّح
    # بالسبب بدل تقديم ملف وهمي لا يفتح
    if is_youtube(url):
        lowered_yt = ytdlp_error.lower()
        if "not a bot" in lowered_yt or "confirm you" in lowered_yt:
            detail = ("provider_blocked: يوتيوب يمنع استخراج هذا الفيديو من IP الخادم (فحص البوت)، "
                      "ولا يوجد مسار موثوق ومصرح به لتجاوز هذا الحجب. "
                      "شاهد الفيديو رسميًا داخل التطبيق من أيقونة يوتيوب، "
                      "والتحميل يعمل للمحتوى المملوك أو المصرح به من بقية المصادر.")
        elif "private video" in lowered_yt or "this video is private" in lowered_yt:
            detail = "هذا الفيديو خاص فعلًا، فلا يمكن استخراجه."
        elif "age" in lowered_yt:
            detail = "هذا الفيديو مقيّد بالعمر ويتطلب تسجيل دخول، فلا يمكن استخراجه."
        else:
            detail = ("تعذر استخراج فيديو يوتيوب من الخادم حاليًا "
                      "(قد يكون حجبًا مؤقتًا من يوتيوب على IP الخادم). "
                      "جرّب بعد قليل أو برابط فيديو آخر.")
        raise HTTPException(status_code=422, detail=detail)

    # 4) مسح صفحة الويب
    scraped = scrape_page(url)
    if scraped:
        return scraped

    # 5) تنزيل الرابط كملف بدل الفشل
    reason = ""
    lowered = ytdlp_error.lower()
    if "login" in lowered or "sign in" in lowered or "private" in lowered:
        reason = "يبدو أن المحتوى خاص أو خلف تسجيل دخول"
    elif "drm" in lowered:
        reason = "المحتوى محمي بـ DRM"
    return fallback_file_result(url, reason)


@app.get("/fetch")
def fetch(url: str, format_id: str, background: BackgroundTasks,
          x_api_key: str | None = Header(default=None)):
    """يجلب صيغة تحتاج معالجة خادم (بث HLS/DASH أو دمج فيديو+صوت)
    ويعيدها ملفًا واحدًا للتطبيق."""
    require_auth(x_api_key)
    url = validate_url(url)
    if not re.fullmatch(r"[A-Za-z0-9._+\-*/<>=,\[\]]{1,120}", format_id or ""):
        raise HTTPException(status_code=400, detail="معرّف الصيغة غير صالح.")

    workdir = tempfile.mkdtemp(prefix="nazzelha-")

    # صيغ المنصات البديلة: reddit-<h>/vimeo-<h>/dm-<h> بث HLS يُجلب
    # بـyt-dlp، وbili-<qn> ملف MP4 يحتاج Referer فيُبث عبر الخادم
    if re.fullmatch(r"(reddit|vimeo|dm|bili)-\d+", format_id):
        height = int(format_id.rsplit("-", 1)[1])
        try:
            stream_url, stream_headers, is_direct = \
                resolve_platform_stream(url, format_id)
        except PlatformError as error:
            shutil.rmtree(workdir, ignore_errors=True)
            raise HTTPException(status_code=422, detail=str(error))
        if not stream_url:
            shutil.rmtree(workdir, ignore_errors=True)
            raise HTTPException(
                status_code=422,
                detail="تعذر إعادة استخراج رابط البث لهذه الصيغة؛ أعد الاستخراج ثم حاول.")
        target = os.path.join(workdir, "video.mp4")
        try:
            if is_direct:
                session = cffi_session()
                with session.stream("GET", stream_url,
                                    headers=stream_headers,
                                    timeout=120) as response:
                    if response.status_code != 200:
                        raise RuntimeError(f"HTTP {response.status_code}")
                    with open(target, "wb") as out:
                        for chunk in response.iter_content(1024 * 256):
                            out.write(chunk)
            else:
                extra = {
                    "format": f"bv*[height<={height}]+ba/b[height<={height}]/b",
                    "merge_output_format": "mp4",
                    "outtmpl": os.path.join(workdir, "%(title).80s.%(ext)s"),
                    "socket_timeout": 60,
                }
                if stream_headers:
                    extra["http_headers"] = stream_headers
                with yt_dlp.YoutubeDL(ytdlp_options(extra, stream_url)) as ydl:
                    ydl.download([stream_url])
        except Exception as error:
            shutil.rmtree(workdir, ignore_errors=True)
            raise HTTPException(
                status_code=422,
                detail=f"تعذر جلب الملف عبر الخادم. ({str(error)[:200]})")
        files = [os.path.join(workdir, name) for name in os.listdir(workdir)
                 if not name.endswith((".part", ".ytdl"))]
        if not files or not probe_media_file(max(files, key=os.path.getsize)):
            shutil.rmtree(workdir, ignore_errors=True)
            raise HTTPException(
                status_code=422,
                detail="الملف الناتج ليس وسائط صالحة، فلم نرسله. جرّب جودة أخرى.")
        biggest = max(files, key=os.path.getsize)
        background.add_task(shutil.rmtree, workdir, ignore_errors=True)
        return FileResponse(biggest, filename=os.path.basename(biggest),
                            media_type="video/mp4")

    # أولًا: تنزيل مباشر من روابط الصيغ المستخرجة قبل قليل (الكاش) —
    # بلا إعادة استخراج قد تصطدم بفحص البوت مرة ثانية
    downloaded = False
    last_error = None
    try:
        downloaded = download_cached_format(url, format_id, workdir)
    except Exception as error:
        last_error = error
        for name in os.listdir(workdir):
            os.remove(os.path.join(workdir, name))
    if not downloaded:
        attempts = _ordered_yt_attempts() if is_youtube(url) else [(None, None, None)]
        for attempt in attempts:
            extra = _yt_attempt_extra(attempt, {
                "format": format_id,
                "merge_output_format": "mp4",
                "outtmpl": os.path.join(workdir, "%(title).80s.%(ext)s"),
                "socket_timeout": 60,
            })
            try:
                with yt_dlp.YoutubeDL(ytdlp_options(extra, url)) as ydl:
                    ydl.download([url])
                downloaded = True
                break
            except Exception as error:
                last_error = error
                for name in os.listdir(workdir):  # نظّف بقايا المحاولة الفاشلة
                    os.remove(os.path.join(workdir, name))
    if not downloaded:
        shutil.rmtree(workdir, ignore_errors=True)
        raise HTTPException(
            status_code=422,
            detail=f"تعذر جلب الملف عبر الخادم. حدّث yt-dlp وحاول مجددًا. ({str(last_error)[:200]})",
        )

    files = [
        os.path.join(workdir, name) for name in os.listdir(workdir)
        if not name.endswith((".part", ".ytdl"))
    ]
    if not files:
        shutil.rmtree(workdir, ignore_errors=True)
        raise HTTPException(status_code=422, detail="لم ينتج الخادم ملفًا لهذه الصيغة.")
    biggest = max(files, key=os.path.getsize)
    # تحقق أخير: الملف وسائط حقيقية (فيه مسار صوت/صورة) لا صفحة HTML
    # محفوظة بامتداد فيديو — هذا ما كان يجعل الملف لا يفتح على الجهاز
    if not probe_media_file(biggest):
        shutil.rmtree(workdir, ignore_errors=True)
        raise HTTPException(
            status_code=422,
            detail="الملف الناتج ليس وسائط صالحة، فلم نرسله. جرّب جودة أخرى.",
        )
    ext = path_extension(biggest)
    media_type = {
        "mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime",
        "webm": "video/webm", "mkv": "video/x-matroska",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "opus": "audio/opus",
        "ogg": "audio/ogg", "wav": "audio/wav",
    }.get(ext, "application/octet-stream")
    background.add_task(shutil.rmtree, workdir, ignore_errors=True)
    return FileResponse(biggest, filename=os.path.basename(biggest),
                        media_type=media_type)


# ------------------------------------------------- تحويل الصيغ عبر الخادم

CONVERT_TARGETS = {
    # فيديو
    "mp4": ["-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac", "-movflags", "+faststart"],
    "mov": ["-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac"],
    "m4v": ["-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac"],
    "mkv": ["-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac"],
    "webm": ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "32", "-c:a", "libopus"],
    "avi": ["-c:v", "mpeg4", "-q:v", "5", "-c:a", "libmp3lame"],
    "gif": ["-vf", "fps=12,scale=480:-1:flags=lanczos", "-loop", "0"],
    "3gp": ["-c:v", "h263", "-c:a", "aac", "-ar", "8000", "-ac", "1"],
    "ts": ["-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac"],
    # صوت
    "mp3": ["-vn", "-c:a", "libmp3lame", "-q:a", "2"],
    "m4a": ["-vn", "-c:a", "aac", "-b:a", "192k"],
    "aac": ["-vn", "-c:a", "aac", "-b:a", "192k"],
    "wav": ["-vn", "-c:a", "pcm_s16le"],
    "flac": ["-vn", "-c:a", "flac"],
    "ogg": ["-vn", "-c:a", "libvorbis", "-q:a", "5"],
    "opus": ["-vn", "-c:a", "libopus", "-b:a", "128k"],
    "wma": ["-vn", "-c:a", "wmav2", "-b:a", "128k"],
    "aiff": ["-vn", "-c:a", "pcm_s16be"],
    # صور
    "jpg": ["-frames:v", "1", "-q:v", "2"],
    "png": ["-frames:v", "1"],
    "webp": ["-frames:v", "1", "-q:v", "85"],
    "bmp": ["-frames:v", "1"],
    "tiff": ["-frames:v", "1"],
    "heic": ["-frames:v", "1", "-c:v", "libx265", "-tag:v", "hvc1"],
}
CONVERT_MEDIA_TYPES = {
    "mp4": "video/mp4", "mov": "video/quicktime", "m4v": "video/mp4",
    "mkv": "video/x-matroska", "webm": "video/webm", "avi": "video/x-msvideo",
    "gif": "image/gif", "3gp": "video/3gpp", "ts": "video/mp2t",
    "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac",
    "wav": "audio/wav", "flac": "audio/flac", "ogg": "audio/ogg",
    "opus": "audio/opus", "wma": "audio/x-ms-wma", "aiff": "audio/aiff",
    "jpg": "image/jpeg", "png": "image/png", "webp": "image/webp",
    "bmp": "image/bmp", "tiff": "image/tiff", "heic": "image/heic",
}
MAX_CONVERT_BYTES = 200 * 1024 * 1024


@app.post("/convert")
async def convert(background: BackgroundTasks,
                  file: UploadFile = File(...),
                  target: str = Form(...),
                  height: int = Form(0),
                  x_api_key: str | None = Header(default=None)):
    """تحويل صيغة ملف مرفوع عبر ffmpeg الخادم (الصيغ التي لا يحوّلها
    الجهاز محليًا مثل MP3/MKV/WebM). height اختياري لتصغير الدقة."""
    require_auth(x_api_key)
    target = (target or "").strip().lower().lstrip(".")
    if target not in CONVERT_TARGETS:
        raise HTTPException(status_code=400,
                            detail=f"صيغة هدف غير مدعومة على الخادم: {target}")
    workdir = tempfile.mkdtemp(prefix="nazzelha-convert-")
    src_ext = path_extension(file.filename or "") or "bin"
    src = os.path.join(workdir, f"input.{src_ext}")
    size = 0
    with open(src, "wb") as out:
        while chunk := await file.read(1024 * 1024):
            size += len(chunk)
            if size > MAX_CONVERT_BYTES:
                shutil.rmtree(workdir, ignore_errors=True)
                raise HTTPException(status_code=413,
                                    detail="الملف أكبر من حد التحويل على الخادم (200MB).")
            out.write(chunk)
    base = os.path.splitext(os.path.basename(file.filename or "converted"))[0] or "converted"
    dst = os.path.join(workdir, f"{base}.{target}")
    args = ["ffmpeg", "-y", "-i", src]
    if height and target in ("mp4", "mov", "m4v", "mkv", "webm", "avi", "ts"):
        args += ["-vf", f"scale=-2:{int(height)}"]
    args += CONVERT_TARGETS[target] + [dst]
    try:
        proc = subprocess.run(args, capture_output=True, text=True, timeout=900)
    except subprocess.TimeoutExpired:
        shutil.rmtree(workdir, ignore_errors=True)
        raise HTTPException(status_code=422, detail="انتهت مهلة التحويل على الخادم.")
    if proc.returncode != 0 or not os.path.exists(dst) or os.path.getsize(dst) == 0:
        tail = (proc.stderr or "")[-300:]
        shutil.rmtree(workdir, ignore_errors=True)
        raise HTTPException(status_code=422,
                            detail=f"تعذر تحويل الملف إلى {target.upper()}. ({tail})")
    background.add_task(shutil.rmtree, workdir, ignore_errors=True)
    return FileResponse(dst, filename=f"{base}.{target}",
                        media_type=CONVERT_MEDIA_TYPES[target])


# ------------------------------------------------- بث للمشغّل الأصلي

from fastapi.responses import StreamingResponse


@app.get("/stream")
def stream(url: str, format_id: str, request: Request,
           x_api_key: str | None = Header(default=None)):
    """يمرّر بث الصيغة المطلوبة للمشغّل الأصلي في التطبيق (تشغيل فوري
    وخلفية وشاشة قفل) مع تمرير Range للتنقل داخل الفيديو.
    الصيغ المدمجة (فيديو+صوت) فقط؛ الدمج يبقى عبر /fetch."""
    require_auth(x_api_key)
    url = validate_url(url)
    if "+" in format_id:
        raise HTTPException(status_code=400,
                            detail="البث الفوري للصيغ المدمجة فقط؛ اختر جودة مدمجة أو نزّل الملف.")
    info = ytdlp_extract(url)
    fmt = next((f for f in (info.get("formats") or [])
                if str(f.get("format_id")) == format_id and f.get("url")), None)
    if fmt is None and info.get("url"):
        fmt = info
    if fmt is None:
        raise HTTPException(status_code=422, detail="لم تُوجد الصيغة المطلوبة للبث.")
    direct = fmt["url"]
    headers = dict(fmt.get("http_headers") or {})
    headers.setdefault("User-Agent", USER_AGENT)
    range_header = request.headers.get("range")
    if range_header:
        headers["Range"] = range_header
    proxy = _proxy_for(url)
    if proxy:
        # رابط الصيغة مرتبط بـIP الخروج: البث عبر نفس البروكسي
        session = cffi_session()
        try:
            response = session.get(
                direct, headers=headers, timeout=30, stream=True,
                proxies={"http": proxy, "https": proxy})
        except Exception as error:
            raise HTTPException(status_code=502,
                                detail=f"تعذر فتح البث من المصدر: {error}")
        out_headers = {k: v for k, v in response.headers.items()
                       if k.lower() in ("content-type", "content-length",
                                        "content-range", "accept-ranges")}
        out_headers.setdefault("Accept-Ranges", "bytes")

        def proxy_chunks():
            try:
                yield from response.iter_content(256 * 1024)
            finally:
                response.close()
                session.close()

        return StreamingResponse(
            proxy_chunks(), status_code=response.status_code,
            headers=out_headers,
            media_type=out_headers.get("Content-Type", "video/mp4"))
    upstream = urllib.request.Request(direct, headers=headers)
    try:
        response = urllib.request.urlopen(upstream, timeout=30)
    except Exception as error:
        raise HTTPException(status_code=502,
                            detail=f"تعذر فتح البث من المصدر: {error}")
    out_headers = {}
    for key in ("Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"):
        value = response.headers.get(key)
        if value:
            out_headers[key] = value
    out_headers.setdefault("Accept-Ranges", "bytes")

    def chunks():
        try:
            while True:
                data = response.read(256 * 1024)
                if not data:
                    break
                yield data
        finally:
            response.close()

    return StreamingResponse(chunks(), status_code=response.status,
                             headers=out_headers,
                             media_type=out_headers.get("Content-Type", "video/mp4"))
