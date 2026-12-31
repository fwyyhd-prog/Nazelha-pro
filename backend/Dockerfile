# مزوّد PO token ليوتيوب (bgutil) — يولّد توكنات تجعل طلبات IP
# مركز البيانات تبدو مشروعة وتخفف فحص «Sign in to confirm you're not a bot»
FROM node:26-bookworm-slim AS pot-build
WORKDIR /pot
ADD https://github.com/Brainicism/bgutil-ytdlp-pot-provider/archive/refs/tags/2.0.2.tar.gz /tmp/pot.tar.gz
RUN tar xzf /tmp/pot.tar.gz --strip-components=1 && cd server \
    && npm ci --no-audit --no-fund && npx tsc \
    && npm prune --omit=dev --no-audit --no-fund

FROM python:3.12-slim

# ffmpeg لدمج الفيديو+الصوت وتحويل البث HLS/DASH وتحويل الصيغ
RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Cloudflare WARP (مجاني) عبر wgcf + wireproxy بمساحة المستخدم:
# يوتيوب يحجب IP مراكز البيانات (Render) بفحص البوت مهما كان العميل
# وPO token — ثبت بالفحص الذاتي 13/13 bot_check. خروج WARP يغيّر
# IP الخروج فلا يُحجب. الثنائيات مثبتة بـsha256.
ARG WGCF_SHA256=69147e1a517c66129edd8ac8cb60484d6c9515178d7b4a2f95e3c925f225572a
ARG WIREPROXY_SHA256=b7dcff8f6e9d3410364e432aff24154eaa8db8206e0c6faac35d6c6ab06dac51
RUN curl -fsSL -o /usr/local/bin/wgcf \
      https://github.com/ViRb3/wgcf/releases/download/v2.2.31/wgcf_2.2.31_linux_amd64 \
    && echo "$WGCF_SHA256  /usr/local/bin/wgcf" | sha256sum -c - \
    && curl -fsSL -o /tmp/wireproxy.tar.gz \
      https://github.com/windtf/wireproxy/releases/download/v1.1.2/wireproxy_linux_amd64.tar.gz \
    && echo "$WIREPROXY_SHA256  /tmp/wireproxy.tar.gz" | sha256sum -c - \
    && tar xzf /tmp/wireproxy.tar.gz -C /usr/local/bin wireproxy \
    && chmod +x /usr/local/bin/wgcf /usr/local/bin/wireproxy \
    && rm /tmp/wireproxy.tar.gz

# Node + خادم PO token (يستمع على 127.0.0.1:4416 فقط، غير مكشوف خارجيًا)
COPY --from=pot-build /usr/local/bin/node /usr/local/bin/node
COPY --from=pot-build /pot/server/build /opt/bgutil/build
COPY --from=pot-build /pot/server/node_modules /opt/bgutil/node_modules
COPY --from=pot-build /pot/server/package.json /opt/bgutil/package.json

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
COPY start.sh .
RUN chmod +x start.sh

EXPOSE 8000
CMD ["./start.sh"]
