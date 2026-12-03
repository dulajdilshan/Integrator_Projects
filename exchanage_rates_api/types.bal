// types.bal
// API-facing (HTTP) types for the FX-rate aggregation service.
// Core domain types (Bank, RateType, BankRate, BankAdapter) live in modules/model.

import myorg/sample.model;

# Fetch status of one bank adapter, used for cache/health reporting.
public type BankFetchStatus record {|
    model:Bank bank;
    boolean lastFetchSuccess;
    string? lastSuccessfulFetchTime;
    boolean stale;
    string? lastErrorMessage;
|};

# One leg (buy or sell) used while computing a conversion.
public type ConversionLeg record {|
    model:Bank bank;
    string currency;
    model:RateType rateType;
    string side;
    decimal rate;
|};

# Per-bank result of a conversion request.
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
public type ConvertResponse record {|
    string 'from;
    string to;
    decimal amount;
    model:RateType rateType;
    BankConversionResult[] banks;
    model:Bank? best;
|};

# Response body for GET /v1/rates.
public type RatesResponse record {|
    model:BankRate[] rates;
|};

# Describes what a bank currently supports for one currency.
public type CurrencySupport record {|
    string currency;
    model:RateType[] rateTypes;
|};

# Per-bank supported currencies/rate types, for GET /v1/currencies.
public type BankCurrencies record {|
    model:Bank bank;
    CurrencySupport[] currencies;
|};

# Response body for GET /v1/currencies.
public type CurrenciesResponse record {|
    BankCurrencies[] banks;
|};

# Response body for GET /health.
public type HealthResponse record {|
    string status;
    BankFetchStatus[] banks;
|};

# Generic error payload returned to clients.
public type ErrorDetail record {|
    string message;
|};
