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
| analytics-service | `ML__TrainingEnabled` (nightly/interval training job; default `true`) | O |
| analytics-service | `ML__TrainingAtUtc` (`HH:mm` UTC daily training time; default `02:30`; empty = use `ML__TrainingIntervalHours`) | O |
| analytics-service | `ML__TrainingIntervalHours` (interval when no time of day is set; default 24), `ML__TrainOnStartup` (default `false`) | O |
| analytics-service | `ML__TrainingDays` (telemetry history per forecaster; default 14, capped by `Telemetry__RawRetentionDays`), `ML__MaxEquipmentsPerRun` (500), `ML__KeepModelVersions` (3) | O |
| analytics-service | `ML__RiskSyntheticUnits` (synthetic units for the risk model; default 80), `ML__RiskSyntheticSeed` (1000) | O |
| analytics-service | `ML__ForecastTtlMinutes` (30), `ML__AnomalyScanTtlMinutes` (15), `ML__AnomalyScanDays` (14), `ML__DefaultConfidence` (0.9), `ML__MaxHorizonHours` (48), `ML__DoorOpenMinMinutes` (10) | O |
| equipment-service | `ServiceUrls__AnalyticsService` (Analytics base URL for the maintenance forecast; default `http://localhost:5008`) | O (fallback rule when unreachable) |
| notifications-service | `MailerSend__SmtpUsername`, `MailerSend__SmtpPassword` | R for email |
| analytics-service | `Telemetry__RawRetentionDays` (raw readings kept this many days; default 30) | O |
| analytics-service | `Telemetry__RollupIntervalMinutes` (hourly rollup + purge cadence; default 5) | O |
| analytics-service | `Telemetry__RollupLookbackHours` (rollup recomputes hours of readings ingested in this window; default 24) | O |
| analytics-service | `Telemetry__DeleteBatchSize` (rows per retention delete batch; default 5000) | O |
| analytics-service | `Telemetry__MaxBatchSize` (max readings per batch request; default 1000) | O |
| analytics-service | `Telemetry__MaxFutureMinutes` (clock-skew allowance for future timestamps; default 5) | O |
| TelemetrySimulator (tool, not deployed) | `TELEMETRY_SERVICE_TOKEN` (role=service JWT used by `--mode post`) | O |
| api-gateway | none | - |

Container Apps example (do not paste real values in git):

```
az containerapp secret set -n <app> -g ositopolar-rg --secrets conn=<value>
az containerapp update -n <app> -g ositopolar-rg --set-env-vars ConnectionStrings__DefaultConnection=secretref:conn
```

Rotate every value that was previously committed (DB, RabbitMQ, JWT, Stripe, SMTP): they remain in git history.

## ML runtime notes (Analytics)

- Memory: each loaded risk model is cached (~0.3 MB); SSA forecasters are loaded per call (~tens of KB) and not cached.
  Fitting one SSA model (window 96, 14 days at 15 min = 1344 points) takes ~0.1 s and a few tens of MB transiently;
  the nightly run is sequential (one equipment at a time) and synthetic risk training generates one unit at a time.
  Measured: a full risk-model training (80+40 synthetic units, FastTree) peaks at ~120 MB working set in the test host. Budget **+200 MB** headroom over the previous Analytics footprint to be safe; the image grows ~100 MB (MKL native libs).
- One training run at a time per instance (`POST /analytics/models/retrain` returns the same run id while running). With
  several Analytics replicas each would train nightly; set `ML__TrainingEnabled=false` on all but one.
- The image must contain `libiomp5.so` (OpenMP) or SSA fails at runtime with `Unable to load shared library 'MklImports'`.
