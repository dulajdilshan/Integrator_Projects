## Build a Sri Lankan bank FX-rate integration API

Build a small HTTP service in **[STACK]** that fetches current exchange rates from four Sri Lankan banks:

- HNB
- Sampath Bank
- Commercial Bank
- Bank of Ceylon (BOC)

The service should allow conversion from any currency **X** to any currency **Y**, but only where the selected bank provides both currencies.

### Scope

- Pull each bank’s published FX rates (buy/sell as available).
- Normalize responses into a common internal format.
- Expose a conversion API using each bank’s quoted rates.
- Reject unsupported currency pairs for a specific bank.

### Suggested API

#### `GET /rates`

Returns latest normalized rates.

**Query params (optional):**

- `bank`: `hnb | sampath | combank | boc`
- `base`: currency code filter (for example `USD`)

#### `POST /convert`

Convert amount from `from` currency to `to` currency using one bank.

**Request body:**

```json
{
	"bank": "hnb",
	"from": "USD",
	"to": "LKR",
	"amount": 100
}
```

**Response body:**

```json
{
	"bank": "hnb",
	"from": "USD",
	"to": "LKR",
	"amount": 100,
	"rate": 320.5,
	"converted": 32050,
	"timestamp": "2026-01-15T08:30:00Z"
}
```

### Conversion logic

For a selected bank:

1. Validate both `from` and `to` exist in that bank’s quoted currencies.
2. Convert through a shared reference currency if needed (commonly LKR):
	 - `X -> LKR -> Y`
3. Use the correct side of the quote (`buy`/`sell`) based on direction.
4. Return clear errors when a rate is missing.

### Normalized rate model

Use a structure like:

```json
{
	"bank": "boc",
	"currency": "USD",
	"buy": 318.25,
	"sell": 323.75,
	"asOf": "2026-01-15T08:30:00Z",
	"source": "https://..."
}
```

### Reliability notes

- Cache latest successful rates per bank.
- Add fetch timeouts and retry with backoff.
- Log source parse failures separately per bank.
- Expose health endpoints (`/health`, `/ready`).

### Minimal project layout

```text
src/
	adapters/
		hnb.*
		sampath.*
		combank.*
		boc.*
	services/
		rates.*
		convert.*
	api/
		routes.*
	app.*
```

### Acceptance criteria

- All four bank connectors return normalized data.
- `/convert` works for any quoted pair per bank.
- Unsupported pairs return 400 with a clear message.
- Service returns last refreshed timestamp and source bank.
