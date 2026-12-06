# Deployment

Hosted on [Render](https://render.com) on the free plan (region: `oregon`).

| Component | Render service | Type | URL |
| --- | --- | --- | --- |
| Platform API | `booking-platform` | Web service | https://booking-platform-qk2i.onrender.com |

Serves the `Booking-System` SPA, which is deployed separately as `booking-web-spa`.

## How deploys work

- Every push to `main` on `https://github.com/chetansachan/project-hub` redeploys the service automatically (`autoDeploy: yes`).
- Free instances sleep when idle; the first request afterwards takes 30-60 seconds while the container starts. The URL does not expire.

## Manual redeploy

```bash
git push origin main
```
