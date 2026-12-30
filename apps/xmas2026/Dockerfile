# syntax=docker/dockerfile:1
# The main build context is the card's web export; see release.env.
FROM nginxinc/nginx-unprivileged:1.30.6-alpine-slim
COPY --from=pilab nginx.conf /etc/nginx/conf.d/default.conf
COPY . /usr/share/nginx/html/
