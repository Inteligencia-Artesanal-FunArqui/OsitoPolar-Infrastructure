# Service environment variables (names only)

Secrets are no longer committed in `appsettings.json` (values are empty). Set them as
Azure Container Apps secrets and reference them as env vars (ASP.NET `Section__Key` form).
Services fail fast at startup if a required one is missing.

Legend: R = required (startup throws if empty), O = optional feature.

| Service (app name) | Variable | Req |
|---|---|---|
| all 8 backend services | `ConnectionStrings__DefaultConnection` | R |
| all 8 backend services | `RabbitMQ__Password` (also `RabbitMQ__Host`, `RabbitMQ__Port`, `RabbitMQ__Username`) | R in Azure (empty falls back to `guest`) |
| iam-service | `TokenSettings__Secret` (signs JWTs) | R |
| profiles, equipment, workorders, servicerequests, subscriptions, notifications, analytics | `TokenSettings__Secret` (must equal IAM's) | R |
| workorders-service | `JwtSettings__Secret` (legacy, unused by code; may be left empty) | - |
| subscriptions-service | `Stripe__SecretKey` | R for payments |
| subscriptions-service | `Stripe__PublishableKey` | R for payments |
| subscriptions-service | `Stripe__WebhookSecret` | R for webhooks |
| subscriptions-service | `Culqi__SecretKey`, `Culqi__PublicKey` (class exists, not bound in Program.cs yet) | O |
| iam-service | `Stripe__SecretKey` (registration payments) | O |
| subscriptions-service, equipment-service | `Payments__AllowedRedirectOrigins` (comma-separated frontend origins, e.g. `https://app.example.com`; checkout success/cancel URLs must start with one of them. Unset = `http://localhost:5173` only) | R for checkout |
| iam-service | `TwoFactor__RequireChallenge` (`true` once the frontend sends `challengeToken` to verify-2fa; default `false`) | O |
| iam-service | `ServiceUrls__WorkOrdersService` (base URL of workorders-service; without it nobody gets the `technician` role) | O (needed for the technician portal) |
| iam-service | `Contact__Company`, `Contact__Email`, `Contact__Phone`, `Contact__Address`, `Contact__Hours` (public `GET /api/v1/contact`; defaults are the demo company data) | O |
| notifications-service | `MailerSend__SmtpUsername`, `MailerSend__SmtpPassword` | R for email |
| api-gateway | none | - |

Container Apps example (do not paste real values in git):

```
az containerapp secret set -n <app> -g ositopolar-rg --secrets conn=<value>
az containerapp update -n <app> -g ositopolar-rg --set-env-vars ConnectionStrings__DefaultConnection=secretref:conn
```

Rotate every value that was previously committed (DB, RabbitMQ, JWT, Stripe, SMTP): they remain in git history.
