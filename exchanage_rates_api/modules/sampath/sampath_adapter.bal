// modules/sampath/sampath_adapter.bal
// Adapter for Sampath Bank's public exchange-rate JSON endpoints.
//
// Rate types produced:
//   TT    - from TTBUY / TTSEL (telegraphic transfer)
//   DRAFT - from ODBUY (encashment of drafts/TCs); no matching sell rate
//   NOTES - from the optional currency-rates endpoint (ByOVC); buy only

import myorg/sample.model;
import ballerina/http;
import ballerina/log;
import ballerina/time;

const string EXCHANGE_RATES_PATH = "/api/exchange-rates";
const string CURRENCY_RATES_PATH = "/api/currency-rates";

final map<string|string[]> & readonly browserHeaders = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36",
    "Accept": "application/json, text/plain, */*"
};

# One row of Sampath's exchange-rates response (values are strings).
#
# + CurrCode - ISO currency code
# + CurrName - human readable currency name
# + TTBUY - telegraphic transfer buying rate
# + ODBUY - draft/traveller's cheque encashment buying rate
# + TTSEL - telegraphic transfer selling rate
# + RateWEF - timestamp from which this rate is effective
type SampathExchangeRateEntry record {
    string CurrCode;
    string CurrName?;
    string TTBUY?;
    string ODBUY?;
    string TTSEL?;
    string RateWEF?;
};

# Envelope for Sampath's exchange-rates endpoint response.
#
# + success - whether the request succeeded
# + data - the list of per-currency rate entries
type SampathExchangeRatesResponse record {
    boolean success?;
    SampathExchangeRateEntry[] data?;
};

# One row of Sampath's currency-rates response (notes buying rate).
#
# + CurrCode - ISO currency code
# + CurName - human readable currency name
# + ByOVC - currency-notes buying rate
# + RateWEF - timestamp from which this rate is effective
type SampathCurrencyRateEntry record {
    string CurrCode;
    string CurName?;
    string ByOVC?;
    string RateWEF?;
};

# Envelope for Sampath's currency-rates endpoint response.
#
# + data - the list of per-currency notes-rate entries
type SampathCurrencyRatesResponse record {
    SampathCurrencyRateEntry[] data?;
};

# Adapter that fetches and normalizes Sampath Bank's TT, draft-encashment and notes rates.
public isolated class SampathAdapter {
    *model:BankAdapter;

    private final http:Client httpClient;

    public isolated function init(http:Client httpClient) {
        self.httpClient = httpClient;
    }

    public isolated function getBank() returns model:Bank {
        return "SAMPATH";
    }

    public isolated function fetchRates() returns model:BankRate[]|error {
        string fetchedAt = time:utcToString(time:utcNow());

        model:BankRate[] ttAndDraftRates = check self.fetchExchangeRates(fetchedAt);
        model:BankRate[] notesRates = self.fetchCurrencyRatesBestEffort(fetchedAt);

        model:BankRate[] allRates = ttAndDraftRates.clone();
        foreach model:BankRate rate in notesRates {
            allRates.push(rate);
        }
        return allRates;
    }

    private isolated function fetchExchangeRates(string fetchedAt) returns model:BankRate[]|error {
        SampathExchangeRatesResponse response = check self.httpClient->get(EXCHANGE_RATES_PATH, headers = browserHeaders);
        SampathExchangeRateEntry[]? dataEntries = response.data;
        if dataEntries is () || dataEntries.length() == 0 {
            log:printWarn("Sampath exchange-rates response had no data; schema may have changed");
            return [];
        }

        model:BankRate[] normalizedRates = [];
        foreach SampathExchangeRateEntry entry in dataEntries {
            string currCode = entry.CurrCode;
            if currCode.trim() == "" {
                continue;
            }
            string normalizedCurrency = currCode.trim().toUpperAscii();
            string? asOf = entry.RateWEF;

            decimal? ttBuy = self.parseDecimalOrNull(entry.TTBUY);
            decimal? ttSell = self.parseDecimalOrNull(entry.TTSEL);
            if ttBuy is decimal || ttSell is decimal {
                normalizedRates.push({
                    bank: "SAMPATH",
                    currency: normalizedCurrency,
                    rateType: "TT",
                    buy: ttBuy,
                    sell: ttSell,
                    asOf,
                    fetchedAt
                });
            }

            decimal? draftBuy = self.parseDecimalOrNull(entry.ODBUY);
            if draftBuy is decimal {
                normalizedRates.push({
                    bank: "SAMPATH",
                    currency: normalizedCurrency,
                    rateType: "DRAFT",
                    buy: draftBuy,
                    sell: (),
                    asOf,
                    fetchedAt
                });
            }
        }
        return normalizedRates;
    }

    private isolated function fetchCurrencyRatesBestEffort(string fetchedAt) returns model:BankRate[] {
        SampathCurrencyRatesResponse|error response = self.httpClient->get(CURRENCY_RATES_PATH, headers = browserHeaders);
        if response is error {
            log:printWarn("Sampath currency-rates (notes) endpoint failed; continuing without NOTES rates", 'error = response);
            return [];
        }
        SampathCurrencyRateEntry[]? dataEntries = response.data;
        if dataEntries is () || dataEntries.length() == 0 {
            log:printWarn("Sampath currency-rates response had no data; schema may have changed");
            return [];
        }

        model:BankRate[] normalizedRates = [];
        foreach SampathCurrencyRateEntry entry in dataEntries {
            string currCode = entry.CurrCode;
            if currCode.trim() == "" {
                continue;
            }
            decimal? notesBuy = self.parseDecimalOrNull(entry.ByOVC);
            if notesBuy is decimal {
                normalizedRates.push({
                    bank: "SAMPATH",
                    currency: currCode.trim().toUpperAscii(),
                    rateType: "NOTES",
                    buy: notesBuy,
                    sell: (),
                    asOf: entry.RateWEF,
                    fetchedAt
                });
            }
        }
        return normalizedRates;
    }

    private isolated function parseDecimalOrNull(string? value) returns decimal? {
        if value is () {
            return ();
        }
        string trimmed = value.trim();
        if trimmed == "" {
            return ();
        }
        decimal|error parsed = decimal:fromString(trimmed);
        if parsed is error {
            return ();
        }
        return parsed;
    }
}
