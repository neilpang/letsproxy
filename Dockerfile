# syntax=docker/dockerfile:1

# nginx version of the final image. .github/workflows/nginx-update.yml
# bumps it to every new nginx release. Past security bumps: 1.31.9
# (CVE-2026-123007 / CVE-2026-123633 in HTTP/2, which is always on in
# nginx.tmpl, among others) and 1.31.11 (CVE-2026-137663, CVE-2026-141128,
# CVE-2026-141132, CVE-2026-141133, CVE-2026-141135, CVE-2026-141138).
# The image is built on the official nginx image and only the nginx-proxy
# parts are copied over, the same way upstream's Dockerfile.debian assembles
# its own image, so a fixed nginx can be picked up here before
# nginxproxy/nginx-proxy:latest ships it. While :latest ships the same or a
# newer nginx, this can also go back to a plain
# "FROM nginxproxy/nginx-proxy:latest".
ARG NGINX_VERSION=1.31.11

FROM nginxproxy/nginx-proxy:latest AS nginx-proxy

FROM nginx:${NGINX_VERSION}

# Same environment as upstream's Dockerfile.debian. acme-companion relies on
# DOCKER_GEN_VERSION being set, the value itself does not matter.
ARG NGINX_PROXY_VERSION
ARG DOCKER_GEN_VERSION="unknown"
ENV NGINX_PROXY_VERSION=${NGINX_PROXY_VERSION} \
    DOCKER_GEN_VERSION=${DOCKER_GEN_VERSION} \
    DOCKER_HOST=unix:///tmp/docker.sock

# Same nginx.conf changes as upstream's Dockerfile.debian.
RUN echo "\ninclude /etc/nginx/toplevel.conf.d/*.conf;" >> /etc/nginx/nginx.conf \
 && sed -i 's/worker_connections.*;$/worker_connections  10240;/' /etc/nginx/nginx.conf \
 && sed -i -e '/^\}$/{s//\}\nworker_rlimit_nofile 20480;/;:a' -e '$!N;$!ba' -e '}' /etc/nginx/nginx.conf \
 && mkdir -p '/etc/nginx/toplevel.conf.d' \
 && mkdir -p '/etc/nginx/dhparam' \
 && mkdir -p '/etc/nginx/certs' \
 && mkdir -p '/usr/share/nginx/html/errors'

# forego, docker-gen, network_internal.conf and /app (entrypoint, Procfile,
# dhparam, nginx.tmpl) from the nginx-proxy image.
COPY --from=nginx-proxy /usr/local/bin/forego /usr/local/bin/forego
COPY --from=nginx-proxy /usr/local/bin/docker-gen /usr/local/bin/docker-gen
COPY --from=nginx-proxy /etc/nginx/network_internal.conf /etc/nginx/
COPY --from=nginx-proxy /app/ /app/
WORKDIR /app/

RUN apt-get update \
 && apt-get install -y -q --no-install-recommends \
    cron curl nginx-module-njs \
 && apt-get clean \
 && rm -r /var/lib/apt/lists/*


ENV AUTO_UPGRADE=1
ENV LE_WORKING_DIR=/acme.sh
ENV LE_CONFIG_HOME=/acmecerts
RUN curl https://get.acme.sh | sh && crontab -l | sed 's#> /dev/null##' | crontab - \
    && $LE_WORKING_DIR/acme.sh --set-default-ca --server letsencrypt

VOLUME ["/acmecerts"]
EXPOSE 443

COPY nginx.tmpl /app/
COPY Procfile /app/
RUN  echo "cron: cron -f" >>/app/Procfile

COPY updatessl.sh /app/

RUN chmod +x /app/updatessl.sh

RUN mkdir -p /etc/nginx/stream.d && echo "stream { \
include /etc/nginx/stream.d/*.conf; \
}" >> /etc/nginx/nginx.conf

RUN  sed -i '1s|^|load_module modules/ngx_http_js_module.so;\n|'  /etc/nginx/nginx.conf \
  && sed -i '1s|^|load_module modules/ngx_stream_js_module.so;\n|'  /etc/nginx/nginx.conf

RUN mkdir -p /etc/nginx/socks


VOLUME ["/etc/nginx/stream.d"]

COPY entry.sh /app/
RUN chmod +x /app/entry.sh

ENTRYPOINT ["/app/entry.sh"]

CMD ["forego", "start", "-r"]


