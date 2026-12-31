#!/bin/sh
# مزوّد PO token في الخلفية (localhost فقط) ثم خادم الاستخراج
node /opt/bgutil/build/main.js --host 127.0.0.1 &
exec uvicorn app:app --host 0.0.0.0 --port 8000
