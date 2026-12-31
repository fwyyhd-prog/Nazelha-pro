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
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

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
