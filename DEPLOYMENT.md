# Deployment

Hosted on [Render](https://render.com) on the free plan (region: `oregon`).

| Component | Render service | Type | URL |
| --- | --- | --- | --- |
| Platform API | `booking-platform` | Web service | https://booking-platform-qk2i.onrender.com |

Serves the `Booking-System` SPA, which is deployed separately as `booking-web-spa`.

## How deploys work

- Every push to `main` on `https://github.com/chetansachan/project-hub` redeploys the service automatically (`autoDeploy: yes`).
- Free instances sleep when idle; the first request afterwards takes 30-60 seconds while the container starts. The URL does not expire.

## Database

The hub uses Neon Postgres (`DATABASE_URL`, database `booking_db`). On boot it
applies `001_booking_schema.sql`, which is idempotent so restarts and deploys
keep existing bookings. The whiteboard bootstrap and the chat app create their
own `whiteboard` and `websocket_chat` databases in the same Neon project.
Render's free Postgres is no longer used; its 30-day expiry would have taken
the platform down.

## Manual redeploy

```bash
git push origin main
```
