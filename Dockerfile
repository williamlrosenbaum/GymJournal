FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY *.py *.sql ./
COPY templates templates
COPY static static
RUN useradd --create-home gym && mkdir data && chown gym data
USER gym
ENV GYM_ONLINE=1 GYM_TIMEZONE=America/Chicago
VOLUME /app/data
EXPOSE 8000
HEALTHCHECK CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
# Keep this at one worker: the limits on repeated logins are kept in that worker's memory.
CMD ["gunicorn", "--workers", "1", "--threads", "8", "--bind", "0.0.0.0:8000", "app:app"]
