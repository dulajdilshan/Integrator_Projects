// functions.bal
// Conversion logic (X -> Y through LKR) and currency/rate-type support helpers,
// built purely on the normalized model:BankRate data served by the cache.

import myorg/sample.model;

const string LKR = "LKR";

# Looks up the cached rates for a bank filtered to one rate type, together with staleness.
# + bank - the bank to look up
# + rateType - the rate type to filter to
# + return - the matching rates and whether they are stale, or () if nothing is cached yet
isolated function getBankRatesForType(model:Bank bank, model:RateType rateType) returns record {| model:BankRate[] rates; boolean stale; |}? {
    record {| model:BankRate[] rates; boolean stale; |}? cached = rateCache.get(bank);
    if cached is () {
        return ();
    }
    model:BankRate[] filtered = from model:BankRate rate in cached.rates
        where rate.rateType == rateType
        select rate;
    return {rates: filtered, stale: cached.stale};
}

# Finds a currency's rate within a list of bank rates.
# + rates - the rates to search
# + currency - the ISO currency code to find
# + return - the matching rate, or () if the bank does not quote that currency
isolated function findRate(model:BankRate[] rates, string currency) returns model:BankRate? {
    model:BankRate[] matches = from model:BankRate rate in rates
        where rate.currency == currency
        select rate;
    return matches.length() > 0 ? matches[0] : ();
}

# Computes one bank's conversion result for a from/to/amount/rateType request.
# + bank - the bank to compute for
# + fromCurrency - source currency ISO code (LKR or a quoted foreign currency)
# + toCurrency - target currency ISO code (LKR or a quoted foreign currency)
# + amount - the amount to convert, denominated in fromCurrency
# + rateType - the rate type to use
# + return - the per-bank conversion result
isolated function computeBankConversion(model:Bank bank, string fromCurrency, string toCurrency, decimal amount, model:RateType rateType)
        returns BankConversionResult {
    record {| model:BankRate[] rates; boolean stale; |}? bankRates = getBankRatesForType(bank, rateType);
    if bankRates is () {
        return {
            bank,
            available: false,
            reason: string `${bank} has no cached rates yet`,
            effectiveRate: (),
            mid: (),
            convertedAmount: (),
            legs: [],
            asOf: (),
            stale: true
        };
    }

    if fromCurrency == toCurrency {
        return {
            bank,
            available: true,
            reason: (),
            effectiveRate: 1d,
            mid: (),
            convertedAmount: amount,
            legs: [],
            asOf: (),
            stale: bankRates.stale
        };
    }

    if fromCurrency == LKR {
        // LKR -> Y: amount / sell(Y)
        model:BankRate? toRate = findRate(bankRates.rates, toCurrency);
        if toRate is () {
            return unavailable(bank, string `${bank} does not quote ${toCurrency} for ${rateType}`, bankRates.stale);
        }
        decimal? sell = toRate.sell;
        if sell is () {
            return unavailable(bank, string `${bank} does not publish a selling rate for ${toCurrency} (${rateType})`, bankRates.stale);
        }
        decimal convertedAmount = amount / sell;
        decimal? mid = toRate.buy is decimal ? (<decimal>toRate.buy + sell) / 2 : ();
        ConversionLeg leg = {bank, currency: toCurrency, rateType, side: "sell", rate: sell};
        return {
            bank,
            available: true,
            reason: (),
            effectiveRate: sell,
            mid,
            convertedAmount,
            legs: [leg],
            asOf: toRate.asOf,
            stale: bankRates.stale
        };
    }

    if toCurrency == LKR {
        // X -> LKR: amount * buy(X)
        model:BankRate? fromRate = findRate(bankRates.rates, fromCurrency);
        if fromRate is () {
            return unavailable(bank, string `${bank} does not quote ${fromCurrency} for ${rateType}`, bankRates.stale);
        }
        decimal? buy = fromRate.buy;
        if buy is () {
            return unavailable(bank, string `${bank} does not publish a buying rate for ${fromCurrency} (${rateType})`, bankRates.stale);
        }
        decimal convertedAmount = amount * buy;
        decimal? mid = fromRate.sell is decimal ? (buy + <decimal>fromRate.sell) / 2 : ();
        ConversionLeg leg = {bank, currency: fromCurrency, rateType, side: "buy", rate: buy};
        return {
            bank,
            available: true,
            reason: (),
            effectiveRate: buy,
            mid,
            convertedAmount,
            legs: [leg],
            asOf: fromRate.asOf,
            stale: bankRates.stale
        };
    }

    // X -> Y (both foreign): amount * buy(X) / sell(Y)
    model:BankRate? fromRate = findRate(bankRates.rates, fromCurrency);
    if fromRate is () {
        return unavailable(bank, string `${bank} does not quote ${fromCurrency} for ${rateType}`, bankRates.stale);
    }
    model:BankRate? toRate = findRate(bankRates.rates, toCurrency);
    if toRate is () {
        return unavailable(bank, string `${bank} does not quote ${toCurrency} for ${rateType}`, bankRates.stale);
    }
    decimal? buy = fromRate.buy;
    if buy is () {
        return unavailable(bank, string `${bank} does not publish a buying rate for ${fromCurrency} (${rateType})`, bankRates.stale);
    }
    decimal? sell = toRate.sell;
    if sell is () {
        return unavailable(bank, string `${bank} does not publish a selling rate for ${toCurrency} (${rateType})`, bankRates.stale);
    }
    decimal effectiveRate = buy / sell;
    decimal convertedAmount = amount * effectiveRate;
    ConversionLeg buyLeg = {bank, currency: fromCurrency, rateType, side: "buy", rate: buy};
    ConversionLeg sellLeg = {bank, currency: toCurrency, rateType, side: "sell", rate: sell};
    string? asOf = fromRate.asOf ?: toRate.asOf;
    return {
        bank,
        available: true,
        reason: (),
        effectiveRate,
        mid: (),
        convertedAmount,
        legs: [buyLeg, sellLeg],
        asOf,
        stale: bankRates.stale
    };
}

isolated function unavailable(model:Bank bank, string reason, boolean stale = false) returns BankConversionResult {
    return {
        bank,
        available: false,
        reason,
        effectiveRate: (),
        mid: (),
        convertedAmount: (),
        legs: [],
        asOf: (),
        stale
    };
}

# Picks the bank that gives the customer the largest converted amount among the available results.
# + results - the per-bank conversion results
# + return - the best bank, or () if none are available
isolated function pickBestBank(BankConversionResult[] results) returns model:Bank? {
    model:Bank? best = ();
    decimal bestAmount = -1d;
    foreach BankConversionResult result in results {
        decimal? convertedAmount = result.convertedAmount;
        if result.available && convertedAmount is decimal && convertedAmount > bestAmount {
            bestAmount = convertedAmount;
            best = result.bank;
        }
    }
    return best;
}

# Builds the GET /v1/currencies response from whatever is currently cached for each bank.
# + return - per-bank currency/rate-type support
isolated function buildCurrenciesResponse() returns CurrenciesResponse {
    BankCurrencies[] bankCurrencies = [];
    foreach model:Bank bank in allBanks {
        record {| model:BankRate[] rates; boolean stale; |}? cached = rateCache.get(bank);
        model:BankRate[] rates;
        if cached is () {
            rates = [];
        } else {
            rates = cached.rates;
        }

        map<model:RateType[]> rateTypesByCurrency = {};
        foreach model:BankRate rate in rates {
            model:RateType[]? existing = rateTypesByCurrency[rate.currency];
            if existing is () {
                rateTypesByCurrency[rate.currency] = [rate.rateType];
            } else if existing.indexOf(rate.rateType) is () {
                existing.push(rate.rateType);
            }
        }

        CurrencySupport[] currencySupports = [];
        foreach string currency in rateTypesByCurrency.keys() {
            model:RateType[] rateTypes = rateTypesByCurrency.get(currency);
            currencySupports.push({currency, rateTypes});
        }
        bankCurrencies.push({bank, currencies: currencySupports});
    }
    return {banks: bankCurrencies};
}

# Validates that a currency code is syntactically a 3-letter ISO code (uppercased).
# + currency - the raw currency code from the request
# + return - the normalized currency code, or an error if it is not well-formed
isolated function normalizeCurrencyCode(string currency) returns string|error {
    string normalized = currency.trim().toUpperAscii();
    if normalized.length() != 3 {
        return error(string `'${currency}' is not a valid ISO 4217 currency code`);
    }
    return normalized;
}

# Parses a comma separated list of bank codes, validating each one.
# + banksParam - the raw comma separated banks query parameter
# + return - the parsed list of banks, or an error if one is unknown
isolated function parseBanksParam(string? banksParam) returns model:Bank[]|error {
    if banksParam is () || banksParam.trim() == "" {
        return allBanks;
    }
    string[] rawCodes = re `,`.split(banksParam);
    model:Bank[] parsedBanks = [];
    foreach string rawCode in rawCodes {
        string code = rawCode.trim().toUpperAscii();
        if code == "" {
            continue;
        }
        model:Bank|error bank = code.ensureType(model:Bank);
        if bank is error {
            return error(string `'${code}' is not a known bank; expected one of HNB, SAMPATH, COMBANK, BOC`);
        }
        parsedBanks.push(bank);
    }
    if parsedBanks.length() == 0 {
        return allBanks;
    }
    return parsedBanks;
}
