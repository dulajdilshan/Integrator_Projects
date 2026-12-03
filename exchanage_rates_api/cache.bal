// cache.bal
// Per-bank rate cache with a configurable TTL. Serves stale data (marked as such)
// when a refresh fails, so one bank's outage never fails the whole response.

import myorg/sample.model;
import ballerina/time;
import ballerina/log;

configurable decimal cacheTtlSeconds = 900;

type CacheEntry record {|
    model:BankRate[] rates;
    time:Utc fetchedAt;
    boolean lastFetchSuccess;
    string? lastSuccessfulFetchTime;
    string? lastErrorMessage;
|};

# Thread-safe cache holding the latest normalized rates per bank.
public isolated class RateCache {
    private map<CacheEntry> entries = {};

    # Returns the cached rates for a bank together with whether they are stale.
    # + bank - the bank to look up
    # + return - the cached entry if present
    public isolated function get(model:Bank bank) returns record {| model:BankRate[] rates; boolean stale; |}? {
        lock {
            CacheEntry? entry = self.entries[bank];
            if entry is () {
                return ();
            }
            decimal ageSeconds = time:utcDiffSeconds(time:utcNow(), entry.fetchedAt);
            boolean isStale = ageSeconds > cacheTtlSeconds;
            return {rates: entry.rates.clone(), stale: isStale};
        }
    }

    # Stores a successful fetch result for a bank.
    # + bank - the bank the rates belong to
    # + rates - the freshly fetched normalized rates
    public isolated function putSuccess(model:Bank bank, model:BankRate[] rates) {
        time:Utc now = time:utcNow();
        string nowString = time:utcToString(now);
        lock {
            self.entries[bank] = {
                rates: rates.clone(),
                fetchedAt: now,
                lastFetchSuccess: true,
                lastSuccessfulFetchTime: nowString,
                lastErrorMessage: ()
            };
        }
    }

    # Records a failed fetch for a bank, keeping any previously cached rates so
    # they can still be served (marked stale).
    # + bank - the bank that failed to refresh
    # + errorMessage - a short description of the failure
    public isolated function putFailure(model:Bank bank, string errorMessage) {
        lock {
            CacheEntry? existing = self.entries[bank];
            if existing is CacheEntry {
                self.entries[bank] = {
                    rates: existing.rates,
                    fetchedAt: existing.fetchedAt,
                    lastFetchSuccess: false,
                    lastSuccessfulFetchTime: existing.lastSuccessfulFetchTime,
                    lastErrorMessage: errorMessage
                };
            } else {
                self.entries[bank] = {
                    rates: [],
                    fetchedAt: [0, 0],
                    lastFetchSuccess: false,
                    lastSuccessfulFetchTime: (),
                    lastErrorMessage: errorMessage
                };
            }
        }
        log:printError(string `Failed to refresh rates for bank ${bank}`, errorDetail = errorMessage);
    }

    # Returns a health snapshot for every bank known to the cache.
    # + allBanks - the full list of banks the service supports
    # + return - per-bank fetch status
    public isolated function healthSnapshot(model:Bank[] allBanks) returns BankFetchStatus[] {
        model:Bank[] banksCopy = allBanks.clone();
        BankFetchStatus[] statuses = [];
        foreach model:Bank bank in banksCopy {
            record {| boolean lastFetchSuccess; string? lastSuccessfulFetchTime; string? lastErrorMessage; boolean isStale; |}? snapshot = ();
            lock {
                CacheEntry? entry = self.entries[bank];
                if entry is CacheEntry {
                    decimal ageSeconds = time:utcDiffSeconds(time:utcNow(), entry.fetchedAt);
                    snapshot = {
                        lastFetchSuccess: entry.lastFetchSuccess,
                        lastSuccessfulFetchTime: entry.lastSuccessfulFetchTime,
                        lastErrorMessage: entry.lastErrorMessage,
                        isStale: ageSeconds > cacheTtlSeconds
                    };
                }
            }
            if snapshot is () {
                statuses.push({
                    bank,
                    lastFetchSuccess: false,
                    lastSuccessfulFetchTime: (),
                    stale: true,
                    lastErrorMessage: "not fetched yet"
                });
            } else {
                statuses.push({
                    bank,
                    lastFetchSuccess: snapshot.lastFetchSuccess,
                    lastSuccessfulFetchTime: snapshot.lastSuccessfulFetchTime,
                    stale: snapshot.isStale,
                    lastErrorMessage: snapshot.lastErrorMessage
                });
            }
        }
        return statuses;
    }
}
