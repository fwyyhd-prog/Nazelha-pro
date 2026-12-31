#!/bin/sh
# مزوّد PO token في الخلفية (localhost فقط)
node /opt/bgutil/build/main.js --host 127.0.0.1 &

# نفق Cloudflare WARP المجاني (wgcf + wireproxy بمساحة المستخدم،
# بلا root): خروج يوتيوب عبر IP كلاودفلير بدل IP مركز بيانات Render
# المحجوب بفحص البوت. إن فشل التسجيل/النفق يعمل الخادم مباشرة كما كان.
if command -v wgcf >/dev/null 2>&1 && command -v wireproxy >/dev/null 2>&1; then
  mkdir -p /tmp/warp && cd /tmp/warp || true
  attempt=1
  while [ $attempt -le 3 ]; do
    if wgcf register --accept-tos >/tmp/warp/wgcf.log 2>&1 \
       && wgcf generate >>/tmp/warp/wgcf.log 2>&1; then
      break
    fi
    attempt=$((attempt + 1))
    sleep 2
  done
  if [ -f /tmp/warp/wgcf-profile.conf ]; then
    printf '\n[Socks5]\nBindAddress = 127.0.0.1:1080\n' >> /tmp/warp/wgcf-profile.conf
    wireproxy -c /tmp/warp/wgcf-profile.conf >/tmp/warp/wireproxy.log 2>&1 &
    # انتظر حتى يمر الترافيك فعليًا عبر WARP قبل إعلان البروكسي
    i=0
    while [ $i -lt 15 ]; do
      if curl -s -m 5 --socks5-hostname 127.0.0.1:1080 \
           https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
           | grep -q '^warp=on'; then
        export WARP_PROXY="socks5://127.0.0.1:1080"
        echo "WARP egress active"
        break
      fi
      i=$((i + 1))
      sleep 2
    done
  fi
  cd /app || true
fi

exec uvicorn app:app --host 0.0.0.0 --port 8000
