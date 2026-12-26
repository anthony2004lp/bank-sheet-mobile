FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /srv
COPY requirements.txt .
RUN pip install --require-hashes -r requirements.txt && useradd --create-home --uid 10001 bsm
COPY --chown=bsm:bsm app ./app
USER bsm
EXPOSE 8000
CMD ["python", "-m", "app.serve"]
