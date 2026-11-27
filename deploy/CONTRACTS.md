# Frontend contract matrix (B3a)

Drives B3b (frontend switches from demo to the real API). Gateway = `/api/v1/...` through Ocelot (`ocelot.azure.json`).
Status: **OK** works as called, **ADAPT** works but the frontend must change the call/shape, **GAP** no backend (keep demo or hide).

Score: 71 distinct frontend calls. Before B3a: 23 OK. After B3a: 58 OK, 4 ADAPT, 9 GAP.

## Cross-cutting rules

- Enums on the wire are snake_case (`in_progress`, `on_hold`); input accepts snake_case, PascalCase or numbers.
  Equipment `status` stays PascalCase (`Active`, `Maintenance`, `OutOfService`), technician `availability` stays free text
  (`Available`, `Occupied`, `On Leave`), `serviceType` stays PascalCase (`PreventiveMaintenance`, `Repair`...).
  The enum converter reads `preventive_maintenance` as well.
- Lists are plain arrays. Paging: `?page=1&pageSize=50` (max 200), total in header `X-Total-Count` (exposed to CORS).
- Errors are `application/problem+json` (`status`, `title`, `detail`): 400 validation, 401, 403, 404, 409 conflict/invalid
  transition, 402 payment required, 500 never carries the exception text. The frontend should read `detail`.
- Identity always comes from the token; ids in bodies/queries are ignored or checked against it.
- Legacy query params `userId`, `companyId`, `clientId`, `_sort`, `_order` are accepted and ignored: results are scoped to the caller.

## Calls

| # | Frontend call | Gateway route | Service endpoint | Status | Notes |
|---|---|---|---|---|---|
| 1 | `GET /analytics/equipments/{id}/readings` | analytics/{everything} | Analytics same | OK | B4: reads `telemetry_readings`; `type=temperature\|energy\|door_open\|defrost\|all`; `hours`<=720, `limit`<=5000 (clamped) |
| 2 | `GET /analytics/equipments/{id}/summaries` | analytics | Analytics same | OK | B4: daily stats from hourly rollups (lag <= rollup interval); `days`<=365 |
| 3 | `GET /analytics/equipments/overview` | analytics | Analytics same | OK | B4: real per-equipment `lastTemperature`, `status`, `timeInRangePct` (24h), `readingsCount`, `lastSeen` + fleet summary; <=200 ids |
| 4 | `GET /equipments` | equipments | Equipment `GET /equipments` | OK | caller's equipment, paged |
| 5 | `GET /equipments/{id}` | equipments | same | OK | owner/provider of it, admin, service |
| 6 | `GET /equipments/owners/{ownerId}` | equipments | `GET /equipments/owners/{ownerId}` | OK | `ownerId` = owner **profile** id (self) or service/admin |
| 7 | `POST /equipments` | equipments | same | OK | |
| 8 | `PATCH /equipments/{id}/operations` | equipments | same | OK | |
| 9 | `PUT /equipments/{id}` | equipments | same | OK | |
| 10 | `DELETE /equipments/{id}` | equipments | same | OK | |
| 11 | `POST /equipments/{id}/readings` | equipments | same | OK | B4: **202** `{accepted:true}`; published as `EquipmentReadingsRecorded` to Analytics; fresh temperature updates `currentTemperature`; types temperature/energy/door_open/defrost; do not read `id` |
| 12 | `GET /technicians` | technicians | WorkOrders `GET /technicians` | OK | paged |
| 13 | `GET /technicians/{id}` | technicians | same | OK | |
| 14 | `POST /technicians` | technicians | same | OK | |
| 15 | `PUT /technicians/{id}` | technicians | `PUT /technicians/{id}` | OK | partial update (null = keep); provider/admin/service |
| 16 | `DELETE /technicians/{id}` | technicians | `DELETE /technicians/{id}` | OK | 409 if the technician has assigned / in progress / on hold orders |
| 17 | `GET /subscriptions?userType=` | subscriptions | Subscriptions same | OK | anonymous |
| 18 | `GET /subscriptions/{id}` | subscriptions | same | OK | |
| 19 | `POST /payments/create-checkout-session` | payments | same | OK | |
| 20 | `POST /subscriptions/upgrade` | subscriptions | `POST /subscriptions/upgrade` | ADAPT | free plan applied (200 plan resource); paid plan answers **402** with `checkoutEndpoint` -> frontend must go to call 19. Body `userId` ignored (token). |
| 21 | `GET /workOrders` | workOrders (alias) | `GET /work-orders` | OK | filters `status`, `assignedTechnicianId`, `equipmentId`, `serviceRequestId`; a technician-role caller only sees own. Prefer `/work-orders` in B3b; the camelCase alias is gateway-only |
| 22 | `GET /workOrders?assignedTechnicianId=` | workOrders | `GET /work-orders?assignedTechnicianId=` | OK | |
| 23 | `GET /workOrders/{id}` | workOrders | same | OK | |
| 24 | `POST /workOrders` | workOrders | same | OK | `priority` lowercase ok; `serviceType` accepts Maintenance/Repair/Installation/Inspection/Emergency (+ the older names) |
| 25 | `PUT /workOrders/{id}` | workOrders | `PUT /work-orders/{id}` | OK | edits title, description, issueDetails, scheduledDate, timeSlot, serviceAddress, technicianNotes; 409 when closed |
| 26 | `DELETE /workOrders/{id}` | workOrders | `DELETE /work-orders/{id}` | OK | 204; only `created`/`cancelled`, else 409 |
| 27 | `PUT /workOrders/{id}/technician` | workOrders | `PUT /work-orders/{id}/technician` (alias of `/assign-technician`) | OK | |
| 28 | `PUT /workOrders/{id}/status` | workOrders | same | OK | `{newStatus:"in_progress"}`; B2 table: `created` cannot jump to `in_progress` (assign first) |
| 29 | `PUT /workOrders/{id}/resolution` | workOrders | same | OK | |
| 30 | `POST /authentication/sign-in` | authentication | IAM same | OK | technician accounts return `userType:"Technician"`, `technicianId`, `profileId` |
| 31 | `POST /authentication/sign-up` | authentication | IAM `sign-up` | ADAPT | registration is paid: body must carry `planId`, `userType` (Owner/Provider), `successUrl`, `cancelUrl`; response is the Stripe `checkoutUrl` (then `complete-registration`). `{username,password}` alone answers 400 with guidance |
| 32 | `GET /users/{id}` | users | IAM same | OK | self/admin |
| 33 | `GET /notifications?userId=` | notifications | Notifications `GET /notifications` | OK | caller's, newest first; fields `title,message,description,type,severity,equipmentId,serviceRequestId,isRead,status("read"/"unread"),timestamp`; paged |
| 34 | `PATCH /notifications/{id}` `{status:'read'}` | notifications/{notificationId} | same | OK | also `{isRead:true}`; 404 for someone else's; read-all is `PATCH /notifications/read-all` |
| 35 | `GET /service-requests` | service-requests | ServiceRequest same | OK | caller-scoped (owner own, provider assigned + pending marketplace, admin/service all); paged |
| 36 | `GET /service-requests?status=` | | | OK | snake_case or Pascal |
| 37 | `GET /service-requests?userId=` | | | OK | param ignored, scope comes from token |
| 38 | `GET /service-requests?companyId=` | | | OK | ignored, same |
| 39 | `GET /service-requests?equipmentId=` | | | OK | |
| 40 | `GET /service-requests/{id}` | | | OK | resource has `assignedTechnicianId`; `status/priority/urgency` snake_case. `clientId` is the owner profile id |
| 41 | `POST /service-requests` | | | OK | `clientId` from body is ignored (server sets owner profile id) |
| 42 | `PUT /service-requests/{id}` | | | OK | |
| 43 | `PUT /service-requests/{id}/assign-technician` | | alias of `/technician` | OK | provider/admin/service |
| 44 | `PUT /service-requests/{id}/reject` | | new | OK | provider/admin/service; only from `pending` |
| 45 | `PUT /service-requests/{id}/cancel` | | new | OK | requester, assigned provider or admin; B2 table decides (409 from terminal states) |
| 46 | `DELETE /service-requests/{id}` | | new | OK | soft cancel, returns 200 + resource (status `cancelled`), only while `pending`, owner of it |
| 47 | `PUT /service-requests/{id}/status` | | existing | OK | accepts only rejected/cancelled |
| 48 | `PUT /service-requests/{id}/feedback` | | existing | OK | |
| 49 | `GET /rentalEquipment?isAvailable=true` | rentalEquipment (alias) | Equipment `GET /rental-equipment` | OK | |
| 50 | `GET /rentalEquipment?type=cold_room&isAvailable=true` | | | OK | snake_case types (`cold_room`, `freezer`, `refrigerator`); the demo-only types (accessory, water_cooler, air_conditioner) do not exist in the real data model |
| 51 | `GET /rentalEquipment/{id}` | | `GET /rental-equipment/{id}` | OK | |
| 52 | `GET /rentalEquipment?q=` | | | OK | `q` searches name + model |
| 53 | `GET /rentalPricing?rentalEquipmentId=` | rentalPricing (alias) | `GET /rental-equipment/pricing?rentalEquipmentId=` (also `/rental-equipment/{id}/pricing`) | OK | array with one tier `{baseMonthlyPrice, discounts[{months,percentage}], setupFee, deliveryFee, insuranceMonthlyFee}` |
| 54 | `POST /rentalRequests` | | `POST /rental-equipment/request` `{equipmentId, months, successUrl, cancelUrl}` | ADAPT | real flow is **pay first**: returns `checkoutUrl`; there is no persisted draft. Totals are computed server-side |
| 55 | `GET /rentalRequests?userId=` | rentalRequests (alias) | `GET /rental-equipment/requests/mine` | ADAPT | returns equipment the caller already rented (`status:"active"`), not drafts |
| 56 | `PUT /rentalRequests/{id}` | | none | GAP | drafts are client-side now |
| 57 | `PATCH /rentalRequests/{id}` submit | | none | GAP | submit = call 54 |
| 58 | `PATCH /rentalRequests/{id}` cancel | | none | GAP | cancel a draft client-side; no refund/cancel API for paid rentals |
| 59 | `GET /api/rental-contracts?userId=&status=active` | | none | GAP | no contract model; also note the path wrongly starts with `/api/` (baseURL already has `/api/v1`) |
| 60 | `GET /api/rental-contracts/{id}` | | none | GAP | |
| 61 | `POST /api/rental-contracts/{id}/terminate` | | none | GAP | |
| 62 | `POST /api/rental-contracts/{id}/extend` | | none | GAP | |
| 63 | `GET /rentalPayments?contractId=` | | none | GAP | payments exist in Subscriptions (`/payment-history`) but not keyed by contract |
| 64 | `GET /rentalPayments?userId=&status=pending` | | none | GAP | |
| 65 | `GET /technician/me/dashboard` | technician/me/{everything} | WorkOrders `TechnicianPortalController` | OK | needs token role `technician` (IAM user linked via `PUT /technicians/{id}/user`) |
| 66 | `GET /technician/me/work-orders?status=` | | | OK | each order carries `checklist[{id,label,done}]` and `equipment{id,name,type,status}`; `status` filter accepts `all` |
| 67 | `PATCH /technician/me/work-orders/{id}` | | | OK | body `{status, checklist:[{id,done}], technicianNotes, resolutionDetails}`; `assigned/on_hold -> in_progress`, `in_progress -> on_hold/completed`; `completed` needs the whole checklist (409); not own order = 404; checklist `id` is a number (demo uses `"c1"` strings) |
| 68 | `GET /technician/me/equipment` | | | OK | `{id,name,type,status,openOrders,lastServiceDate}` only; temperature/model/location fields of the demo are not included (Equipment ACL gives name/type/status) |
| 69 | `GET /technician/me/inventory` | | | OK | `[]` until rows exist in `technician_inventory_items`; items `{kind,name,sku,quantity,minQuantity,unit,lowStock}` |
| 70 | `GET /technician/me/history` | | | OK | closed orders (completed/resolved/cancelled), newest first |
| 71 | `GET /contact` | contact | IAM `GET /contact` | OK | anonymous; env `Contact__*`; shape `{company, product, email, phone, address, hours, social[{name,url}]}` |

## Frontend adaptations for B3b (summary)

1. Replace `/workOrders` with `/work-orders` (alias works but is gateway-only), `/rentalEquipment` -> `/rental-equipment`,
   `/rentalPricing?rentalEquipmentId=` -> `/rental-equipment/pricing?rentalEquipmentId=`.
2. Rental: checkout instead of draft/submit; hide contracts/payments pages (GAP) or keep them demo-only.
3. Plan upgrade: handle 402 by calling `create-checkout-session`.
4. Sign-up: send plan fields (paid registration).
5. Readings POST: expect 202 `{accepted:true}` without `id` (B4).
6. Read `detail` from problem+json instead of `message`.
7. Technician checklist ids are numbers; technician equipment cards lack temperature data.

## Internal calls fixed in B3a

ServiceRequest, WorkOrders, Notifications and Analytics called `/api/v1/equipment/{id}` (singular, 404 in prod, so
service-request creation failed on "Equipment not found"). They now use `/api/v1/equipments/{id}` and
`/api/v1/equipments/owners/{ownerId}`; Equipment allows `role=service` to read any equipment.
Fixed in B4: Analytics no longer calls the non-existent `/api/v1/equipment/stats*` routes. Still broken: WorkOrders'
`PUT /equipments/{id}/status` has no endpoint (the call is unused).

## Product decisions taken (safest minimal)

- Paid plan upgrade never applied without Stripe (`POST /subscriptions/upgrade` and the old `PATCH /subscriptions/{id}` answer 402).
- Rental volume discounts (3 mo 5%, 6 mo 10%, 12 mo 15%) live in `RentalEquipmentController.PricingFor`; setup/delivery/insurance fees are 0.
- Service request `clientId` = owner profile id, set by the server.
- Work-order DELETE only for `created`/`cancelled`; technician DELETE blocked while they have open work.
- Contact data is configuration with the demo company as default.

## Telemetry ingestion (B4)

| Call | Gateway route | Auth | Response |
|---|---|---|---|
| `POST /analytics/equipments/{id}/readings` | analytics/{everything} | service, admin or equipment owner | 202 `{accepted, duplicates, rejected[]}`; 400 ProblemDetails when invalid |
| `POST /analytics/readings:batch` (array, 1..1000) | explicit route (POST only) | service, admin or owner of every equipment in the batch | 202 `{accepted, duplicates, rejected[]}`; 400 when empty/oversized/all rejected |

Reading: `{equipmentId?, metric: temperature|energy|door_open|defrost, value, unit?, timestamp (UTC, required, <= now+5min), quality?}`.
Idempotent on `(equipmentId, metric, timestamp)`.

## Real ML (B5)

All under `analytics/{everything}` (explicit routes for `models` and `models/retrain`). Reads: service, admin, or the
owner/provider that owns the equipment. Admin routes: admin or service only.

| Call | Response |
|---|---|
| `GET /analytics/equipments/{id}/forecast?horizonHours=24&confidence=0.9` (horizon 1..48, confidence 0.5..0.99) | `{generatedAt, model:{kind, version, trainedAt, trainedThrough, metrics{mae,rmse,mape,baseline_mae,baseline_rmse,baseline_mape,interval_coverage,holdout_steps}}, points:[{ts, value, lower, upper}], insufficientData, reason}`; points every 15 min starting after `now`; `insufficientData=true` + empty points when there is no recent telemetry (>3 h old) or fewer than ~3 days of contiguous data |
| `GET /analytics/equipments/{id}/anomalies?days=7` (1..30) | `{days, scannedAt, insufficientData, items:[{id, ts, kind: spike\|change_point\|drift\|door_open, score, severity: info\|warning\|critical, acknowledged}]}` newest first; persisted, idempotent on (equipment, ts, kind); **replaces the old single-object heuristic response** |
| `GET /analytics/equipments/{id}/maintenance-forecast` | `{generatedAt, riskScore 0..1, riskLevel: low\|moderate\|high\|critical, predictedWindowDays, topFactors:[{feature, value, contribution, description}], recommendedAction, model:{kind: ml\|rule_based, version}, insufficientData, reason}`; **replaces the old 0..100 `MaintenanceForecast` object** |
| `GET /analytics/models` | `{items:[{equipmentId\|null, kind, version, trainedAt, metrics, sizeBytes}], lastRun}` |
| `POST /analytics/models/retrain` | **202** `{runId, status, alreadyRunning, startedAt}`; while a run is in progress the same `runId` is returned with `alreadyRunning=true` |
| `GET /maintenance-notifications/forecast/{equipmentId}` (Equipment) | now delegates to Analytics via service token: `{equipmentId, equipmentName, source: analytics\|fallback_rule, status: ok\|due_soon\|overdue\|unknown, nextMaintenanceDue, daysUntilMaintenance, riskScore, riskLevel, predictedWindowDays, topFactors, recommendedAction, model, insufficientData}`; `fallback_rule` (installation + 90 d, adds `lastMaintenanceDate`, `maintenanceIntervalDays`) only when Analytics is unreachable |

Limitations: the risk classifier is trained on **synthetic** simulator data (see `BC-Analytics` docs below); `POST /maintenance-notifications/check-and-notify`
still uses the 90-day rule (not part of B5).

## First-time 2FA without a JWT (B8)

Sign-in for an account that has not set up 2FA yet answers `200` **without a token**:

```json
{
  "requiresTwoFactorSetup": true,
  "username": "owner@example.com",
  "challengeToken": "<signed, 5 min>",
  "setupToken": "<signed, 10 min, purpose=2fa_setup>",
  "qrCodeDataUrl": "data:image/png;base64,...",
  "manualEntryKey": "JBSW Y3DP EHPK 3PXP",
  "message": "First login detected. ..."
}
```

`setupToken` is an HMAC-signed token (same key as the JWT secret, separate signing domain) bound to that username,
`purpose=2fa_setup`, valid 10 minutes. It is **not** a JWT and is accepted nowhere except the two endpoints below.

| Endpoint | Body (JSON, camelCase) | Notes |
|---|---|---|
| `POST /api/v1/authentication/initiate-2fa` | `{ "username": "...", "setupToken": "..." }` | Returns `{ qrCodeDataUrl, manualEntryKey, message }` for the secret already stored at sign-in (nothing is regenerated). Use it to re-show the QR if the user lost the page. |
| `POST /api/v1/authentication/enable-2fa` | `{ "username": "...", "code": "123456", "setupToken": "..." }` | Validates the TOTP code and enables 2FA. `200 { message }`. Does not return a login token: continue with sign-in again (now `requires2FA`) and `verify-2fa`. |
| `POST /api/v1/authentication/verify-2fa` (unchanged) | `{ "username", "code", "challengeToken" }` | Shortest path: validates the code, enables 2FA on first setup **and returns the normal login payload with the JWT**. Prefer this to finish the first-time flow. |

Rules: a JWT caller keeps the previous behaviour (setupToken ignored). Without a JWT a missing/invalid/expired token is
`401`; a token issued for another user, or for an account whose 2FA is already enabled, is `403`; five wrong codes in
10 minutes for that user is `429` (`Retry-After`). `disable-2fa` and `2fa-status` still require a JWT.

Recommended frontend flow: sign-in -> show `qrCodeDataUrl`/`manualEntryKey` -> user types the code -> `verify-2fa`
(`username`, `code`, `challengeToken`) -> store `token`. Use `setupToken` with `initiate-2fa`/`enable-2fa` only if the UI
wants those separate steps.

## Telemetry-driven current temperature and analytics reads (B8)

- Analytics publishes `EquipmentTemperatureObserved { eventId, equipmentId, temperature, observedAt }` (latest accepted
  temperature per equipment per `POST /analytics/readings:batch` or `.../equipments/{id}/readings` call); Equipment applies
  it only if `observedAt` is newer than its stored `last_reading_at` (and not older than 1 h), so `GET /equipments/{id}`
  `currentTemperature` follows telemetry. Equipment's own reading endpoint uses the same rule.
- `GET /analytics/equipments/{id}/health` reads raw `telemetry_readings` (temperature, newest 5000 in the window) and
  `GET /analytics/equipments/{id}/costs` reads `telemetry_hourly` energy (kWh = avg x count per hour); the legacy
  temperature/energy tables are no longer read.
- The gateway no longer exposes `/api/v1/plans` (never had a downstream endpoint); plans live under `/api/v1/subscriptions`.
