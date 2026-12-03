// main.bal
import ballerina/http;
import ballerina/log;
import ballerina/task;
import myorg/sample.model;

configurable int listenerPort = 8080;

listener http:Listener fxListener = new (listenerPort);

# Background job that refreshes every bank's cached rates on the configured TTL.
isolated class RefreshJob {
    *task:Job;

    public function execute() {
        refreshAllBanks();
    }
}

function init() returns error? {
    // Startup connectivity check: confirm each bank endpoint answers from a server
    // (not blocked by a WAF/CORS-only setup) before relying on it.
    checkEndpointReachable("HNB", hnbHttpClient, "/api/get_exchange_rates_contents_web?lang=en");
    checkEndpointReachable("SAMPATH", sampathHttpClient, "/api/exchange-rates");
    checkEndpointReachable("COMBANK", combankHttpClient, "/api/exchange-rates/");
    checkEndpointReachable("BOC", bocHttpClient, "/rates-tariff");

    // Fetch once synchronously so the first requests don't see an empty cache.
    refreshAllBanks();

    // Keep rates fresh on the configured TTL for as long as the service runs.
    _ = check task:scheduleJobRecurByFrequency(new RefreshJob(), cacheTtlSeconds);
    log:printInfo(string `FX-rate service started; refreshing rates every ${cacheTtlSeconds} seconds`);
}

service /v1 on fxListener {

    # Converts an amount from one currency to another, per bank.
    #
    # + from - source currency ISO code
    # + to - target currency ISO code
    # + amount - amount to convert
    # + rateType - rate type to use (defaults to TT)
    # + banks - optional comma separated list of banks to restrict to
    # + return - conversion results per bank, or an error
    resource function get convert(string 'from, string to, decimal amount, model:RateType rateType = "TT", string? banks = ())
            returns ConvertResponse|http:BadRequest|http:NotFound {
        string|error fromCurrency = normalizeCurrencyCode('from);
        if fromCurrency is error {
            return <http:BadRequest>{body: {message: fromCurrency.message()}};
        }
        string|error toCurrency = normalizeCurrencyCode(to);
        if toCurrency is error {
            return <http:BadRequest>{body: {message: toCurrency.message()}};
        }
        if amount <= 0d {
            return <http:BadRequest>{body: {message: "amount must be greater than zero"}};
        }
        model:Bank[]|error requestedBanks = parseBanksParam(banks);
        if requestedBanks is error {
            return <http:BadRequest>{body: {message: requestedBanks.message()}};
        }

        BankConversionResult[] results = [];
        foreach model:Bank bank in requestedBanks {
            results.push(computeBankConversion(bank, fromCurrency, toCurrency, amount, rateType));
        }

        boolean anyAvailable = results.some(result => result.available);
        if !anyAvailable {
            return <http:NotFound>{body: {message: string `No bank supports converting ${fromCurrency} to ${toCurrency} for rate type ${rateType}`}};
        }

        model:Bank? best = pickBestBank(results);
        ConvertResponse response = {
            'from: fromCurrency,
            to: toCurrency,
            amount,
            rateType,
            banks: results,
            best
        };
        return response;
    }

    # Returns normalized rates, optionally filtered by bank and rate type.
    #
    # + bank - optional bank filter
    # + rateType - optional rate type filter
    # + return - the list of normalized rates, or an error
    resource function get rates(model:Bank? bank = (), model:RateType? rateType = ())
            returns RatesResponse|http:BadRequest {
        model:Bank[] banksToQuery;
        if bank is model:Bank {
            banksToQuery = [bank];
        } else {
            banksToQuery = allBanks;
        }

        model:BankRate[] allRates = [];
        foreach model:Bank currentBank in banksToQuery {
            record {| model:BankRate[] rates; boolean stale; |}? cached = rateCache.get(currentBank);
            if cached is () {
                continue;
            }
            foreach model:BankRate rate in cached.rates {
                if rateType is () || rate.rateType == rateType {
                    allRates.push(rate);
                }
            }
        }
        return {rates: allRates};
    }

    # Returns which currencies and rate types each bank currently supports.
    # + return - per bank currency/rate type support
    resource function get currencies() returns CurrenciesResponse {
        return buildCurrenciesResponse();
    }
}

service / on fxListener {

    # Returns per-bank fetch status, last successful fetch time, and staleness.
    # + return - health information
    resource function get health() returns HealthResponse {
        BankFetchStatus[] statuses = rateCache.healthSnapshot(allBanks);
        boolean allHealthy = statuses.every(status => status.lastFetchSuccess && !status.stale);
        string overallStatus = allHealthy ? "UP" : "DEGRADED";
        return {status: overallStatus, banks: statuses};
    }
}
