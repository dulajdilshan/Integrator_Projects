// modules/hnb/hnb_adapter.bal
// Adapter for HNB's public exchange-rate JSON endpoints.

import myorg/sample.model;
import ballerina/http;
import ballerina/log;
import ballerina/time;

const string RATES_PATH = "/api/get_exchange_rates_contents_web?lang=en";
const string LAST_UPDATE_PATH = "/api/get_exchange_rate_last_update_date_contents";

final map<string|string[]> & readonly browserHeaders = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36",
    "Accept": "application/json, text/plain, */*"
};

# One row of HNB's rates JSON response.
#
# + currency - human readable currency name
# + currencyCode - ISO currency code
# + buyingRate - TT buying rate
# + sellingRate - TT selling rate
# + displayOrder - display order used by HNB's website
type HnbRateEntry record {
    string currency;
    string currencyCode;
    decimal buyingRate?;
    decimal sellingRate?;
    int displayOrder?;
};

# One row of HNB's last-update-date JSON response.
#
# + lastUpdatedDate - the date HNB last updated its published rates
type HnbLastUpdateEntry record {
    string lastUpdatedDate?;
};

# Adapter that fetches and normalizes HNB's telegraphic transfer (TT) rates.
public isolated class HnbAdapter {
    *model:BankAdapter;

    private final http:Client httpClient;

    public isolated function init(http:Client httpClient) {
        self.httpClient = httpClient;
    }

    public isolated function getBank() returns model:Bank {
        return "HNB";
    }

    public isolated function fetchRates() returns model:BankRate[]|error {
        HnbRateEntry[] rateEntries = check self.httpClient->get(RATES_PATH, headers = browserHeaders);
        if rateEntries.length() == 0 {
            log:printWarn("HNB rates response was an empty list; schema may have changed");
        }

        string? asOfDate = check self.fetchLastUpdateDate();

        time:Utc fetchedAtUtc = time:utcNow();
        string fetchedAt = time:utcToString(fetchedAtUtc);

        model:BankRate[] normalizedRates = [];
        foreach HnbRateEntry entry in rateEntries {
            string? currencyCode = entry.currencyCode;
            if currencyCode is () || currencyCode.trim() == "" {
                log:printWarn("HNB rate entry missing currencyCode; skipping", currency = entry.currency);
                continue;
            }
            string normalizedCurrency = currencyCode.trim().toUpperAscii();
            decimal? buy = entry.buyingRate;
            decimal? sell = entry.sellingRate;
            normalizedRates.push({
                bank: "HNB",
                currency: normalizedCurrency,
                rateType: "TT",
                buy,
                sell,
                asOf: asOfDate,
                fetchedAt
            });
        }
        return normalizedRates;
    }

    private isolated function fetchLastUpdateDate() returns string?|error {
        HnbLastUpdateEntry[]|error lastUpdateEntries = self.httpClient->get(LAST_UPDATE_PATH, headers = browserHeaders);
        if lastUpdateEntries is error {
            log:printWarn("HNB last-update-date endpoint failed; proceeding without asOf", 'error = lastUpdateEntries);
            return ();
        }
        if lastUpdateEntries.length() == 0 {
            log:printWarn("HNB last-update-date response was an empty list; schema may have changed");
            return ();
        }
        return lastUpdateEntries[0].lastUpdatedDate;
    }
}
