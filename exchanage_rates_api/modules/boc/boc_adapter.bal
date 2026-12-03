// modules/boc/boc_adapter.bal
// Adapter for Bank of Ceylon, which has no rates API: the rates-tariff page is
// scraped. All HTML parsing logic lives in boc_parser.bal so a site redesign
// only requires changes there, verifiable against a saved fixture in tests.

import myorg/sample.model;
import ballerina/http;
import ballerina/time;

const string RATES_PAGE_PATH = "/rates-tariff";

final map<string|string[]> & readonly browserHeaders = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9"
};

# Adapter that scrapes and normalizes Bank of Ceylon's published exchange rates.
public isolated class BocAdapter {
    *model:BankAdapter;

    private final http:Client httpClient;

    public isolated function init(http:Client httpClient) {
        self.httpClient = httpClient;
    }

    public isolated function getBank() returns model:Bank {
        return "BOC";
    }

    public isolated function fetchRates() returns model:BankRate[]|error {
        string htmlPage = check self.httpClient->get(RATES_PAGE_PATH, headers = browserHeaders);
        string fetchedAt = time:utcToString(time:utcNow());
        return parseBankRates(htmlPage, fetchedAt);
    }
}
