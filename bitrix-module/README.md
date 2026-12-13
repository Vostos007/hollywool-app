# Bitrix module `hollywool.mobileapi`

The only Bitrix code in this public repository: a new module that gives the
mobile app's backend (BFF) what the site does not offer today. It contains no
code of the existing site and no settings; shop rules live in the site's private
code and plug in through `SitePolicyInterface`.

## What it does

| Part | Endpoint (`/bitrix/services/main/ajax.php?action=…`) | Purpose |
|---|---|---|
| Catalog outbox | `hollywool:mobileapi.changes.list` `{since, limit}` | Ids of changed products/offers/sections after a cursor; the BFF re-reads them. Light handlers on iblock and catalog (price, stock) events write only `{type, id, op}`. |
| | `hollywool:mobileapi.changes.head` | Current cursor, for the first full load. |
| Virtual order | `hollywool:mobileapi.checkout.quote` | Totals, discounts, coupons, delivery and payment options computed by the shop engine and the site policy. Nothing is saved. |
| Orders | `hollywool:mobileapi.order.create` (header `Idempotency-Key`) | Creates the order through the normal Bitrix save, so every `OnSaleOrderBeforeSaved` / `OnSaleOrderSaved` rule of the site applies. Retries never create a second order. |
| | `hollywool:mobileapi.order.list`, `order.get` | Order history of one buyer; both return `createdAt` (ISO 8601). |
| Login code | `hollywool:mobileapi.auth.sendCode` `{email, code, ttlMinutes}` → `{sent}` | Sends the app login code through the site's mail at once (mail event `HW_MOBILE_LOGIN_CODE`, template created on install). The BFF generates, rate-limits and checks the code. |
| Buyer | `hollywool:mobileapi.user.resolve` `{email, name?, phone?}` → `{userId, created, ambiguous}` | Called only after the BFF has verified the e-mail (code or Sber ID). Returns the site account with that e-mail or creates one. Inactive accounts → 403 `HW_ACCOUNT_BLOCKED`; staff (admin group, option `staff_group_ids`) → 403 `HW_STAFF_ACCOUNT`. |

All actions are `POST` with a JSON body and are called only by the BFF:
requests are signed with HMAC-SHA256 (`X-Hw-Key-Id`, `X-Hw-Timestamp`,
`X-Hw-Signature`, see `lib/Domain/Auth/RequestSignature.php`), optionally
limited by source IP. No Bitrix session, no CSRF token. Without configured keys
every request is refused. Without a registered site policy orders are refused
(fail closed).

## Layout

- `lib/Domain/` — framework-free logic (signature, outbox paging, idempotency, request validation). Unit-tested and statically analysed in CI.
- `lib/Outbox`, `lib/Checkout`, `lib/Idempotency`, `lib/Security`, `lib/Controller` — thin Bitrix adapters. Tested on the test stand from the private repository.
- `install/` — tables `hw_mobileapi_outbox`, `hw_mobileapi_idempotency`, event handlers, cleanup agents.

## Configuration (never in this repo)

Secrets go to the site's `bitrix/.settings_extra.php`:

```php
'hollywool.mobileapi' => ['value' => [
    'keys' => ['<key id>' => '<at least 32 random bytes>'],
    'allowed_ips' => ['<BFF address>'],
]],
```

Module options (`b_option`, module `hollywool.mobileapi`): `site_id`,
`person_type_id`, `payment_path`, `app_delivery_ids`. `allow_without_policy=Y`
exists for stands only and must never be set on production.

## Idempotency protocol

1. Insert a pending record for the key (autocommit, unique key). A concurrent twin gets 409.
2. One DB transaction: save the order, mark the record done with the order id and the response.
3. A crash inside step 2 rolls both back; the pending record is taken over after 120 s.
Same key + same body returns the stored response; same key + another body is 422.
