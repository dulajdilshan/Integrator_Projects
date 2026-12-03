// modules/combank/combank_adapter.bal
// Adapter for Commercial Bank's public exchange-rate JSON endpoint.
// Note: the trailing slash on the path is required by the server.

import myorg/sample.model;
import ballerina/http;
import ballerina/log;
import ballerina/time;

const string RATES_PATH = "/api/exchange-rates/";

final map<string|string[]> & readonly browserHeaders = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36",
    "Accept": "application/json, text/plain, */*"
};

# One row of Commercial Bank's exchange-rates response.
#
# + excode - ISO currency code
# + description - human readable currency name
# + currency_buying_rate - notes buying rate
# + currency_selling_rate - notes selling rate
# + cheque_buying_rate - cheque buying rate
# + cheque_selling_rate - cheque selling rate
# + telegraphic_transfers_buying_rate - TT buying rate
# + telegraphic_transfers_selling_rate - TT selling rate
# + sync_at - date this entry was synced
# + updated_at - timestamp this entry was last updated
type CombankRateEntry record {
    string excode;
    string description?;
    decimal? currency_buying_rate = ();
    decimal? currency_selling_rate = ();
    decimal? cheque_buying_rate = ();
    decimal? cheque_selling_rate = ();
    decimal? telegraphic_transfers_buying_rate = ();
    decimal? telegraphic_transfers_selling_rate = ();
    string sync_at?;
    string updated_at?;
};

# Adapter that fetches and normalizes Commercial Bank's notes, cheque and TT rates.
public isolated class CombankAdapter {
    *model:BankAdapter;

    private final http:Client httpClient;

    public isolated function init(http:Client httpClient) {
        self.httpClient = httpClient;
    }

    public isolated function getBank() returns model:Bank {
        return "COMBANK";
    }

    public isolated function fetchRates() returns model:BankRate[]|error {
        CombankRateEntry[] rateEntries = check self.httpClient->get(RATES_PATH, headers = browserHeaders);
        if rateEntries.length() == 0 {
            log:printWarn("Combank rates response was an empty list; schema may have changed");
        }

        string fetchedAt = time:utcToString(time:utcNow());

        model:BankRate[] normalizedRates = [];
        foreach CombankRateEntry entry in rateEntries {
            string excode = entry.excode;
            if excode.trim() == "" {
                log:printWarn("Combank rate entry missing excode; skipping", description = entry.description ?: "");
                continue;
            }
            string normalizedCurrency = excode.trim().toUpperAscii();
            string? asOf = entry.updated_at ?: entry.sync_at;

            decimal? notesBuy = self.nonZero(entry.currency_buying_rate);
            decimal? notesSell = self.nonZero(entry.currency_selling_rate);
            if notesBuy is decimal || notesSell is decimal {
                normalizedRates.push({
                    bank: "COMBANK",
                    currency: normalizedCurrency,
                    rateType: "NOTES",
                    buy: notesBuy,
                    sell: notesSell,
                    asOf,
                    fetchedAt
                });
            }

            decimal? chequeBuy = self.nonZero(entry.cheque_buying_rate);
            decimal? chequeSell = self.nonZero(entry.cheque_selling_rate);
            if chequeBuy is decimal || chequeSell is decimal {
                normalizedRates.push({
                    bank: "COMBANK",
                    currency: normalizedCurrency,
                    rateType: "CHEQUE",
                    buy: chequeBuy,
                    sell: chequeSell,
                    asOf,
                    fetchedAt
                });
            }

            decimal? ttBuy = self.nonZero(entry.telegraphic_transfers_buying_rate);
            decimal? ttSell = self.nonZero(entry.telegraphic_transfers_selling_rate);
            if ttBuy is decimal || ttSell is decimal {
                normalizedRates.push({
                    bank: "COMBANK",
                    currency: normalizedCurrency,
                    rateType: "TT",
                    buy: ttBuy,
                    sell: ttSell,
                    asOf,
                    fetchedAt
                });
            }
        }
        return normalizedRates;
    }

    // Commercial Bank represents an unavailable rate as either null or zero; treat both as absent.
    private isolated function nonZero(decimal? value) returns decimal? {
        if value is () {
            return ();
        }
        if value == 0d {
            return ();
        }
        return value;
    }
}
