# Task: Build a Sri Lankan bank FX-rate integration API

Build a small HTTP service in [STACK] that gets the current exchange rates published by four
Sri Lankan banks: HNB, Sampath Bank, Commercial Bank and Bank of Ceylon (BOC). It must convert any
currency X to any currency Y, using only the currencies each bank actually quotes.

## 1. Data sources

Every bank quotes rates as **LKR per 1 unit of foreign currency**. Rates are indicative and change during the day.
Use these exact sources. They were found by watching each bank's public website.

### HNB: JSON
- `GET https://venus.hnb.lk/api/get_exchange_rates_contents_web?lang=en`
  Response: `[{ "currency": "Australian Dollars", "currencyCode": "AUD", "buyingRate": 216.3806, "sellingRate": 224.5795, "displayOrder": 1 }, ...]`
  These are telegraphic transfer (TT) rates only. The values are numbers.
- `GET https://venus.hnb.lk/api/get_exchange_rate_last_update_date_contents`
  Response: `[{ "lastUpdatedDate": "2026-12-03", ... }]`. Use this as the "as of" date.

### Sampath Bank: JSON
- `GET https://www.sampath.lk/api/exchange-rates`
  Response: `{ "success": true, "description": "...", "data": [{ "CurrCode": "USD", "CurrName": "U.S. Dollar", "TTBUY": "329", "ODBUY": "327.4118", "TTSEL": "337", "RateWEF": "Thursday, December 03 2026, 08:10:55 AM", "Order": "1", "RateType": "EXRT", "SplRemarks": "" }, ...] }`
  The values are **strings** and must be parsed to decimals. `ODBUY` is the buying rate for encashing drafts, travellers' cheques and
  similar instruments. There is no matching selling rate for it.
- Optional: `GET https://www.sampath.lk/api/currency-rates` returns `{ data: [{ CurrCode, CurName, ByOVC, RateWEF }] }`.
  This is a currency-notes buying rate for a wider list of currencies (for example BHD). Treat it as a separate rate type.

### Commercial Bank: JSON
- `GET https://www.combank.lk/api/exchange-rates/`. **The trailing slash is required.** Without it the server returns 404.
  Response: `[{ "excode": "USD", "description": "US DOLLARS", "currency_buying_rate": 327.07191, "currency_selling_rate": 337,
  "cheque_buying_rate": 327.21149, "cheque_selling_rate": 337, "telegraphic_transfers_buying_rate": 329,
  "telegraphic_transfers_selling_rate": 337, "sync_at": "2026-12-03", "updated_at": "2026-12-03T05:00:04.000000Z" }, ...]`
  Some currencies have null or zero values for some rate types. Treat those as "not available".

### BOC: HTML scraping (BOC has no rates API)
- `GET https://www.boc.lk/rates-tariff`. The exchange-rate table is rendered on the server into the HTML.
  The heading reads like "Exchange Rates: currency per unit of foreign currency as at: 03.12.2026 11:40:04 AM".
  Parse that timestamp from the heading.
- The rows look like `USD | 328.5000 | 337.5000 | 328.1000 | 337.5000 | 328.5000 | 337.5000`. Missing values appear as `-`
  (for example ZAR has `- | - | 18.5945 | ...`).
- **Do not hard-code column positions.** Read the table's header cells and map each column to a rate type
  (currency notes, drafts, TT) and side (buying or selling). Fail loudly if the headers can't be mapped.
- Do not use `POST /api/exchange-rates/calculate`. It only converts one amount and needs a CSRF token taken from the page.
- Write the parser so a site redesign is easy to fix: one module, with a saved HTML fixture used in its tests.

## 2. Normalised model

Map every bank into one shape:

```
BankRate {
  bank: "HNB" | "SAMPATH" | "COMBANK" | "BOC"
  currency: ISO 4217 code (trimmed, upper-case)
  rateType: "TT" | "NOTES" | "DRAFT" | "CHEQUE"
  buy: decimal | null    // LKR the bank pays per 1 unit (customer sells foreign currency)
  sell: decimal | null   // LKR the bank charges per 1 unit (customer buys foreign currency)
  asOf: timestamp from the bank (or null), fetchedAt: our timestamp
}
```

- Use a decimal type, never floating point.
- Check the unit for each currency, especially JPY. Today all four banks quote per 1 unit. If any source ever
  quotes per 100, add a per-bank divisor table.
- Use `TT` as the default rate type. Map the other rate types only where the bank publishes them.

## 3. Conversion logic (X → Y, through LKR)

For each bank, using the requested rate type:
- **LKR → Y**: `amount / sell(Y)`
- **X → LKR**: `amount * buy(X)`
- **X → Y (both foreign)**: `amount * buy(X) / sell(Y)` (the bank buys X, then sells Y)
- **X = Y**: return the amount unchanged.
- Also return a `mid` rate, `(buy + sell) / 2`, for information only.

A pair is **available** at a bank only if every rate the formula needs is present for that rate type.
Skip banks where it isn't, and say why (for example `"reason": "BOC does not quote NZD for TT"`).

## 4. HTTP API

- `GET /v1/convert?from=USD&to=EUR&amount=1000&rateType=TT&banks=HNB,SAMPATH` (`banks` is optional and defaults to all)
  Return, for each bank: `effectiveRate`, `convertedAmount`, the legs used (buy/sell values), `asOf`, and `available: true/false` with a reason.
  Also return a `best` field: the bank that gives the customer the largest `convertedAmount`.
- `GET /v1/rates?bank=HNB&rateType=TT` returns the normalised rates.
- `GET /v1/currencies` returns which currencies and rate types each bank supports right now. Clients can use this to see what's available.
- `GET /health` returns per-bank fetch status, last successful fetch time, and whether data is stale.
- Return clear 400 errors for unknown currencies or rate types, and 404 when no bank supports the pair.

## 5. Fetching and reliability

- Put each bank behind its own adapter that implements one interface, so a fifth bank can be added later.
- Cache each bank's normalised rates. Use a TTL that can be configured, with a default of 15 minutes. Banks usually update once or a few times a day.
- Use a timeout of about 10 seconds per bank and retry once with backoff. One bank failing must never fail the whole response.
  If the cache holds older data, serve it marked `stale: true`.
- Send a normal browser `User-Agent` and `Accept` header. These endpoints were only ever called from the banks' own websites,
  so check on startup that each one answers from a server. Log a clear error if one is blocked (403, a WAF/HTML challenge,
  a CORS-only setup) instead of failing silently.
- Check each response's shape and log a warning when a schema changes (missing fields, an empty list).