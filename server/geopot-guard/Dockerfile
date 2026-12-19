# Geopot Guard — API zariadení (DECISIONS D171). Dostupné len cez kontajner geopot (nginx) a interne pre admin.
FROM docker.io/library/python:3.13-slim
RUN useradd -r -u 10002 -d /app guard && mkdir -p /app /data && chown guard /data
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
USER guard
EXPOSE 8090
HEALTHCHECK --interval=30s --timeout=5s CMD python -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8090/healthz')"
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8090", "--no-server-header", "--no-access-log"]
