# Schema changes for B2 (idempotency and consistency)

Services still create their schema with `EnsureCreated`, which does NOT alter existing databases and does NOT add
tables to a database that already exists. Apply the SQL below to each existing Azure MySQL database **before**
deploying the matching `feat/b2-idempotency` build (new code reads these columns/tables on its first request or
message). Migrations replace this in B6. All statements are MySQL 8; run them once per database.

Status enum values in `work_orders.status` are integers (Created=0, Assigned=1, InProgress=2, OnHold=3,
Completed=4, Resolved=5, Cancelled=6); `service_requests.status` is a string.

## Shared tables (copy into every database that needs them, see the matrix at the end)

```sql
CREATE TABLE IF NOT EXISTS processed_messages (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  consumer VARCHAR(100) NOT NULL,
  message_key VARCHAR(200) NOT NULL,
  processed_at DATETIME(6) NOT NULL,
  UNIQUE KEY ux_processed_messages_consumer_key (consumer, message_key)
);

CREATE TABLE IF NOT EXISTS idempotency_records (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  idem_key VARCHAR(128) NOT NULL,
  user_id INT NOT NULL,
  route VARCHAR(200) NOT NULL,
  request_hash VARCHAR(64) NOT NULL,
  status_code INT NOT NULL,
  response_body LONGTEXT NULL,
  content_type VARCHAR(100) NULL,
  created_at DATETIME(6) NOT NULL,
  UNIQUE KEY ux_idempotency_key_user_route (idem_key, user_id, route)
);
-- optional housekeeping (records older than 24h are ignored by the middleware):
-- DELETE FROM idempotency_records WHERE created_at < (UTC_TIMESTAMP() - INTERVAL 2 DAY);
```

## Subscriptions

Check for duplicates first; the unique indexes fail if any exist (resolve them by hand, keep the earliest row).

```sql
SELECT stripe_session_id, COUNT(*) FROM payments GROUP BY stripe_session_id HAVING COUNT(*) > 1;
SELECT work_order_id, COUNT(*) FROM service_payments GROUP BY work_order_id HAVING COUNT(*) > 1;

ALTER TABLE payments ADD COLUMN event_published TINYINT(1) NOT NULL DEFAULT 0;
UPDATE payments SET event_published = 1;               -- old payments already notified/upgraded
CREATE UNIQUE INDEX ux_payments_stripe_session ON payments (stripe_session_id);

ALTER TABLE service_payments
  ADD COLUMN stripe_session_id VARCHAR(255) NULL,
  ADD COLUMN event_published TINYINT(1) NOT NULL DEFAULT 0;
UPDATE service_payments SET event_published = 1, stripe_session_id = stripe_transaction_id WHERE status = 'Completed';
DROP INDEX idx_service_payments_work_order ON service_payments;
CREATE UNIQUE INDEX ux_service_payments_work_order ON service_payments (work_order_id);
CREATE UNIQUE INDEX ux_service_payments_stripe_session ON service_payments (stripe_session_id);

CREATE TABLE IF NOT EXISTS rental_payments (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  stripe_session_id VARCHAR(255) NOT NULL,
  equipment_id INT NOT NULL,
  owner_id INT NOT NULL,
  provider_id INT NOT NULL,
  months INT NOT NULL,
  monthly_fee DECIMAL(10,2) NOT NULL,
  total_amount DECIMAL(10,2) NOT NULL,
  platform_fee DECIMAL(10,2) NOT NULL,
  provider_amount DECIMAL(10,2) NOT NULL,
  start_date DATETIME(6) NOT NULL,
  end_date DATETIME(6) NOT NULL,
  event_published TINYINT(1) NOT NULL DEFAULT 0,
  UNIQUE KEY ux_rental_payments_stripe_session (stripe_session_id)
);
```
Plus `idempotency_records`. If the legacy index name differs, check `SHOW INDEX FROM service_payments`.

## Profiles

```sql
ALTER TABLE profiles_renter_providers ADD COLUMN version INT NOT NULL DEFAULT 0;
```
Plus `processed_messages` and `idempotency_records`.

## WorkOrders

```sql
SELECT service_request_id, COUNT(*) FROM work_orders WHERE service_request_id IS NOT NULL
  GROUP BY service_request_id HAVING COUNT(*) > 1;   -- must be empty

ALTER TABLE work_orders
  ADD COLUMN version INT NOT NULL DEFAULT 0,
  ADD COLUMN completion_event_published TINYINT(1) NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX ux_work_orders_service_request ON work_orders (service_request_id);
```
Plus `processed_messages`. Existing Resolved/Completed rows keep `completion_event_published = 0`: their completion
event was never published (the old code published only for status Completed), so the next status call on them
publishes it once. Set it to 1 for rows you do not want to re-announce.

## ServiceRequest

```sql
ALTER TABLE service_requests ADD COLUMN version INT NOT NULL DEFAULT 0;
```
Plus `processed_messages` and `idempotency_records`.

## Notifications

`processed_messages` only.

## Equipment

`idempotency_records` only.

## IAM

No schema change.

## Matrix

| Database | processed_messages | idempotency_records | other |
|---|---|---|---|
| Subscriptions | no | yes | payments, service_payments, rental_payments |
| Profiles | yes | yes | profiles_renter_providers.version |
| WorkOrders | yes | no | work_orders columns + unique index |
| ServiceRequest | yes | yes | service_requests.version |
| Notifications | yes | no | |
| Equipment | no | yes | |
| IAM | no | no | |

# Schema changes for B3 (contracts)

Only WorkOrders changes. Apply **before** deploying `feat/b3-contracts` (the technician portal and the
technician link read these on first use). MySQL 8, run once.

```sql
ALTER TABLE technicians ADD COLUMN user_id INT NULL;
CREATE INDEX ix_technicians_user_id ON technicians (user_id);

CREATE TABLE IF NOT EXISTS work_order_checklist_items (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  work_order_id INT NOT NULL,
  label VARCHAR(200) NOT NULL,
  done TINYINT(1) NOT NULL DEFAULT 0,
  sort_order INT NOT NULL DEFAULT 0,
  KEY ix_checklist_work_order (work_order_id)
);

CREATE TABLE IF NOT EXISTS technician_inventory_items (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  technician_id INT NOT NULL,
  kind VARCHAR(20) NOT NULL,
  name VARCHAR(200) NOT NULL,
  sku VARCHAR(50) NOT NULL,
  quantity DECIMAL(10,2) NOT NULL,
  min_quantity DECIMAL(10,2) NOT NULL,
  unit VARCHAR(10) NOT NULL,
  KEY ix_inventory_technician (technician_id)
);
```

Notes:
- Checklist rows are created lazily from a per service-type template the first time a technician opens an order.
- `technician_inventory_items` starts empty (the portal returns `[]`); fill it by SQL or a future admin screen.
- Enum additions (`EServiceType`: Maintenance, Repair, Inspection, Emergency) are code-only: the column is an int.
- To let a technician sign in: create the IAM user, then `PUT /api/v1/technicians/{id}/user {"userId": <iam user id>}`
  as a provider/admin. IAM puts `role=technician` in the next token.

# Schema changes for B4 (telemetry)

Only the Analytics database changes. Apply **before** deploying `feat/b4-telemetry` (ingestion, the rollup job and
the readings/summaries/overview queries read these tables). MySQL 8, run once. The old `temperature_readings` and
`energy_readings` tables are left untouched (no longer read or written).

```sql
CREATE TABLE IF NOT EXISTS telemetry_readings (
  id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  equipment_id INT NOT NULL,
  metric VARCHAR(20) NOT NULL,          -- temperature | energy | door_open | defrost
  ts DATETIME(6) NOT NULL,              -- UTC
  `value` DOUBLE NOT NULL,
  unit VARCHAR(20) NOT NULL,
  quality VARCHAR(20) NULL,
  created_at DATETIME(6) NOT NULL,
  UNIQUE KEY ux_telemetry_readings_key (equipment_id, metric, ts),
  KEY ix_telemetry_readings_created_at (created_at),
  KEY ix_telemetry_readings_ts (ts)
);

CREATE TABLE IF NOT EXISTS telemetry_hourly (
  equipment_id INT NOT NULL,
  metric VARCHAR(20) NOT NULL,
  `hour` DATETIME(6) NOT NULL,          -- UTC hour start
  `min` DOUBLE NOT NULL,
  `max` DOUBLE NOT NULL,
  `avg` DOUBLE NOT NULL,
  `count` INT NOT NULL,
  PRIMARY KEY (equipment_id, metric, `hour`)
);
```

Notes:
- The unique key makes ingestion idempotent: replays and event redeliveries are counted as `duplicates`.
- `telemetry_hourly` is maintained by a background job in Analytics (every `Telemetry__RollupIntervalMinutes`,
  recomputing hours of readings ingested in the last `Telemetry__RollupLookbackHours`). Raw rows older than
  `Telemetry__RawRetentionDays` are deleted in batches; rollups are kept.
- Demo/backfill: `BC-Analytics/tools/TelemetrySimulator` can write an `INSERT IGNORE` seed (`--mode sql`) or post to
  `POST /api/v1/analytics/readings:batch` (`--mode post`). Run the rollup job (or wait one interval) after seeding.
- Equipment needs no schema change (it stores no time series); `CurrentTemperature` is refreshed from fresh readings.
- Analytics now consumes `EquipmentReadingsRecorded` from RabbitMQ (queue created automatically by MassTransit).

# B5 (real ML): Analytics

Analytics database only. Apply **before** deploying `feat/b5-ml` (EnsureCreated will not add tables to an existing
database). MySQL 8, run once. Blobs are small (SSA forecaster ~tens of KB, risk classifier ~100-300 KB).

```sql
CREATE TABLE IF NOT EXISTS ml_models (
  id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  equipment_id INT NULL,                 -- NULL = global model (risk_classifier)
  kind VARCHAR(32) NOT NULL,             -- ssa_forecaster | risk_classifier
  version INT NOT NULL,
  trained_at DATETIME(6) NOT NULL,
  data_end DATETIME(6) NULL,             -- last grid timestamp the forecaster was fitted on
  step_minutes INT NOT NULL,
  max_horizon_steps INT NOT NULL,
  metrics_json LONGTEXT NOT NULL,
  `blob` LONGBLOB NOT NULL,
  UNIQUE KEY ux_ml_models_key (equipment_id, kind, version)
);

CREATE TABLE IF NOT EXISTS forecast_results (
  id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  equipment_id INT NOT NULL,
  generated_at DATETIME(6) NOT NULL,
  horizon_hours INT NOT NULL,
  confidence DOUBLE NOT NULL,
  model_version INT NOT NULL,
  points_json LONGTEXT NOT NULL,
  KEY ix_forecast_results_equipment_generated (equipment_id, generated_at)
);

CREATE TABLE IF NOT EXISTS anomaly_events (
  id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  equipment_id INT NOT NULL,
  ts DATETIME(6) NOT NULL,
  kind VARCHAR(20) NOT NULL,             -- spike | change_point | drift | door_open
  score DOUBLE NOT NULL,
  severity VARCHAR(10) NOT NULL,         -- info | warning | critical
  acknowledged TINYINT(1) NOT NULL DEFAULT 0,
  created_at DATETIME(6) NOT NULL,
  UNIQUE KEY ux_anomaly_events_key (equipment_id, ts, kind)
);
```

Notes:
- (ml_models: MySQL allows several NULL `equipment_id` rows under the unique key; the code assigns increasing versions
  per (equipment, kind), so global versions never collide.)
- Old model versions are pruned to `ML__KeepModelVersions` (default 3); forecast_results older than 2 days are deleted on write.
- Analytics' container image needs the OpenMP runtime (`libomp5`, symlinked as `libiomp5.so`) for ML.NET's MKL; see the
  BC-Analytics Dockerfile.
- Equipment needs no schema change.

# B6: EF migrations baseline

Every backend service now has an EF Core migration that matches its **current model, including all B2-B5 schema
additions** (generated with `dotnet ef` 9.0.6 from a design-time factory, local tool manifest `.config/dotnet-tools.json`).
Startup behaviour is unchanged by default: `Database:UseMigrations` = `false` keeps `EnsureCreated()`.
Set `Database__UseMigrations=true` to run `Database.Migrate()` instead.

| Service (repo) | Migration id(s) to baseline |
|---|---|
| iam-service (BC-IAM) | `20261127154241_InitialCreate` |
| profiles-service (BC-Profiles) | `20261127154405_InitialCreate` |
| equipment-service (BC-Equipment) | `20261127154227_InitialCreate` |
| workorders-service (BC-WorkOrders) | `20261127154334_InitialCreate` |
| servicerequests-service (BC-ServiceRequest) | `20261127154301_InitialCreate` |
| subscriptions-service (BC-Subscriptions) | `20261127154326_InitialCreate` |
| notifications-service (BC-Notifications) | `20251113035253_InitialCreate` **and** `20261127154414_SyncModelB2toB5` (the repo already had an old InitialCreate; the second one adds `processed_messages`) |
| analytics-service (BC-Analytics) | `20261127154348_InitialCreate` |

## New (empty) database

Just set `Database__UseMigrations=true` before the first start; `Migrate()` creates everything and the history table.

## Existing Azure database (created by `EnsureCreated`)

`Migrate()` on such a database would try to `CREATE TABLE` tables that already exist and fail, so baseline first. Per service:

1. Make sure the schema equals the current model: apply the SQL of the B2, B3, B4 and B5 sections above that concern this
   database (see the matrix in the B2 section; B4/B5 are Analytics only). `dotnet ef migrations script` (run in the API project)
   prints the expected DDL if you want to compare.
2. Create the history table and mark the migration(s) as applied (MySQL 8):

   ```sql
   CREATE TABLE IF NOT EXISTS `__EFMigrationsHistory` (
     `MigrationId` varchar(150) NOT NULL,
     `ProductVersion` varchar(32) NOT NULL,
     PRIMARY KEY (`MigrationId`)
   );
   INSERT IGNORE INTO `__EFMigrationsHistory` (`MigrationId`, `ProductVersion`)
   VALUES ('<id from the table above>', '9.0.6');   -- notifications: two rows
   ```

3. Deploy the service with `Database__UseMigrations=true`. Startup now runs `Migrate()`, which finds nothing pending.
4. From then on, schema changes ship as new migrations (`dotnet ef migrations add <Name> --project <Svc>.API --startup-project <Svc>.API`)
   and are applied automatically at startup while the flag is on. A unit test per service fails when the model drifts from
   the snapshot without a migration.

Rollback: set the flag back to `false` (or remove it); the service returns to `EnsureCreated()` and the history table is ignored.
Do not enable the flag on a database that was not baselined (or whose schema deviates from the model): startup logs the
migration error and the service runs without the missing schema.

# B8: Equipment `last_reading_at`

Equipment keeps `CurrentTemperature` in step with telemetry (Analytics publishes `EquipmentTemperatureObserved`; the REST
reading path follows the same "only if newer" rule). New nullable column, migration `AddLastReadingAt`
(`20261127162910_AddLastReadingAt`). With `Database__UseMigrations=true` it is applied automatically; on a database
still managed by `EnsureCreated`, run once **before** deploying the new build:

```sql
ALTER TABLE equipment ADD COLUMN last_reading_at DATETIME(6) NULL;
```

Rollback: `ALTER TABLE equipment DROP COLUMN last_reading_at;` (older builds ignore the column).

# B8: IAM `two_factor_setup_pending`

Makes first-time 2FA setup non-skippable: the first sign-in stores the secret and sets the flag; sign-in issues no token
until a valid code is verified (`verify-2fa` / `enable-2fa` clear it). New NOT NULL column, default 0, migration
`AddTwoFactorSetupPending` (`20261127163631_AddTwoFactorSetupPending`). Existing rows keep 0, so accounts that already have a secret and 2FA off
(for example demo accounts) still log in with the password alone. On a database still managed by `EnsureCreated`:

```sql
ALTER TABLE users ADD COLUMN two_factor_setup_pending TINYINT(1) NOT NULL DEFAULT 0;
-- optional hardening for existing accounts that started setup but never confirmed it:
-- UPDATE users SET two_factor_setup_pending = 1 WHERE two_factor_secret IS NOT NULL AND two_factor_enabled = 0;
```

Rollback: `ALTER TABLE users DROP COLUMN two_factor_setup_pending;`

# B9: Automatic schema upgrade (no manual SQL)

All the SQL in the sections above (B2-B8) is now applied automatically. After `EnsureCreated()` every service runs
`OsitoPolar.Shared.Schema.SchemaUpgrader` (Shared.Events): it derives the expected tables, columns and indexes from the EF model, reads
`information_schema`, and applies only what is missing: `CREATE TABLE`, `ALTER TABLE ... ADD COLUMN` (NOT NULL columns get a default so existing
rows are valid) and `CREATE [UNIQUE] INDEX`. It never drops or alters anything and is idempotent; a step that fails (for example a unique index over
duplicate rows) is logged as a warning and skipped, it never stops the service. Backfills: Subscriptions marks existing `payments` /
`service_payments` as already published and copies `stripe_transaction_id` into `service_payments.stripe_session_id` when those columns are added.
Skipped when `Database:UseMigrations=true` (Migrate owns the schema) or `Database:AutoUpgrade=false`.

B9 also adds IAM `users.registration_session_id VARCHAR(255) NULL` + unique index `ux_users_registration_session` (migration `AddRegistrationSessionId`).
