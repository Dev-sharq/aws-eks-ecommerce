FROM python:3.12-alpine
RUN apk upgrade --no-cache && apk info | grep -E "krb5|gssapi" | xargs -r apk del
WORKDIR /srv
RUN pip install --no-cache-dir boto3==1.38.46 gunicorn==23.0.0 Flask==3.1.2
COPY store.py index.html ./
ENV PYTHONDONTWRITEBYTECODE=1
USER 10001
EXPOSE 8080
CMD ["gunicorn","--bind","0.0.0.0:8080","--workers","2","--access-logfile","-","store:app"]
