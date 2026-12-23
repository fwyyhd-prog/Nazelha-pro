FROM python:3.12-slim

# ffmpeg لدمج الفيديو+الصوت وتحويل البث HLS/DASH إلى ملف
RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .

# حدّث yt-dlp عند كل إعادة بناء — المنصات تغيّر واجهاتها باستمرار
EXPOSE 8000
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000"]
