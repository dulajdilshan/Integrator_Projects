// types.bal
// API-facing (HTTP) types for the FX-rate aggregation service.
// Core domain types (Bank, RateType, BankRate, BankAdapter) live in modules/model.

import myorg/sample.model;

# Fetch status of one bank adapter, used for cache/health reporting.
#
# + bank - the bank this status is for
# + lastFetchSuccess - whether the most recent fetch attempt succeeded
# + lastSuccessfulFetchTime - timestamp of the last successful fetch, or () if never succeeded
# + stale - whether the cached data is older than the configured TTL
# + lastErrorMessage - the most recent fetch error message, or () if the last fetch succeeded
public type BankFetchStatus record {|
    model:Bank bank;
    boolean lastFetchSuccess;
    string? lastSuccessfulFetchTime;
    boolean stale;
    string? lastErrorMessage;
|};

# One leg (buy or sell) used while computing a conversion.
#
# + bank - the bank this leg was quoted by
# + currency - ISO 4217 currency code this leg applies to
# + rateType - the rate type used for this leg
# + side - "buy" or "sell", indicating which rate was applied
# + rate - the rate applied for this leg
public type ConversionLeg record {|
    model:Bank bank;
    string currency;
    model:RateType rateType;
    string side;
    decimal rate;
|};

# Per-bank result of a conversion request.
#
# + bank - the bank this result is for
# + available - whether this bank can perform the requested conversion
# + reason - explanation when unavailable, or () when available
# + effectiveRate - the rate applied to convert from-currency to to-currency, or () if unavailable
# + mid - the mid rate ((buy + sell) / 2) for information only, or () if not applicable
# + convertedAmount - the resulting amount in the target currency, or () if unavailable
# + legs - the buy/sell legs used to compute the conversion
# + asOf - timestamp published by the bank for the rate(s) used, or () if unknown
# + stale - whether the underlying cached rate data is older than the configured TTL
public type BankConversionResult record {|
    model:Bank bank;
    boolean available;
    string? reason;
    decimal? effectiveRate;
    decimal? mid;
    decimal? convertedAmount;
    ConversionLeg[] legs;
    string? asOf;
    boolean stale;
|};

# Response body for GET /v1/convert.
#
# + 'from - source currency ISO code
# + to - target currency ISO code
# + amount - the amount that was converted
# + rateType - the rate type used
# + banks - conversion results per bank
# + best - the bank that gives the customer the largest converted amount, or () if none available
public type ConvertResponse record {|
    string 'from;
    string to;
    decimal amount;
    model:RateType rateType;
    BankConversionResult[] banks;
    model:Bank? best;
|};

# Response body for GET /v1/rates.
#
# + rates - the normalized rates matching the request filters
public type RatesResponse record {|
    model:BankRate[] rates;
|};

# Describes what a bank currently supports for one currency.
#
# + currency - ISO 4217 currency code
# + rateTypes - the rate types currently published for this currency
public type CurrencySupport record {|
    string currency;
    model:RateType[] rateTypes;
|};

# Per-bank supported currencies/rate types, for GET /v1/currencies.
#
# + bank - the bank this support list is for
# + currencies - the currencies and rate types currently supported by this bank
public type BankCurrencies record {|
    model:Bank bank;
    CurrencySupport[] currencies;
|};

# Response body for GET /v1/currencies.
#
# + banks - per-bank currency/rate-type support
public type CurrenciesResponse record {|
    BankCurrencies[] banks;
|};

# Response body for GET /health.
#
# + status - overall service status, "UP" or "DEGRADED"
# + banks - per-bank fetch status, last successful fetch time, and staleness
public type HealthResponse record {|
    string status;
    BankFetchStatus[] banks;
|};

# Generic error payload returned to clients.
#
# + message - a human readable error description
public type ErrorDetail record {|
    string message;
|};
