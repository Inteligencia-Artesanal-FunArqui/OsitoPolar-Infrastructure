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
