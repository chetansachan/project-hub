# project-hub

A single Render web service that serves every portfolio project, because the
free tier only permits one.

- `docker/hub-entrypoint.sh` boots RabbitMQ, the booking platform's four Node
  apps, nginx, and any project apps that get added over time.
- `docker/nginx.conf.template` routes by path: `/` is the booking platform,
  each further project lives under `/p/<slug>/`.

Projects are cloned at build time, so the hub always ships their latest `main`.