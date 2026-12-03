// adapters.bal
// Wires up one http:Client and one BankAdapter per bank, and performs a
// startup connectivity check so a blocked/WAF-protected endpoint is logged
// clearly instead of failing silently later.

import myorg/sample.model;
import myorg/sample.boc;
import myorg/sample.combank;
import myorg/sample.hnb;
import myorg/sample.sampath;
import ballerina/http;
import ballerina/log;

const decimal ADAPTER_TIMEOUT_SECONDS = 10;
final http:RetryConfig & readonly adapterRetryConfig = {
    count: 1,
    interval: 1,
    backOffFactor: 2.0,
    maxWaitInterval: 5
};

final http:Client hnbHttpClient = check new ("https://venus.hnb.lk", timeout = ADAPTER_TIMEOUT_SECONDS, retryConfig = adapterRetryConfig);
final http:Client sampathHttpClient = check new ("https://www.sampath.lk", timeout = ADAPTER_TIMEOUT_SECONDS, retryConfig = adapterRetryConfig);
final http:Client combankHttpClient = check new ("https://www.combank.lk", timeout = ADAPTER_TIMEOUT_SECONDS, retryConfig = adapterRetryConfig);
final http:Client bocHttpClient = check new ("https://www.boc.lk", timeout = ADAPTER_TIMEOUT_SECONDS, retryConfig = adapterRetryConfig);

final hnb:HnbAdapter hnbAdapter = new (hnbHttpClient);
final sampath:SampathAdapter sampathAdapter = new (sampathHttpClient);
final combank:CombankAdapter combankAdapter = new (combankHttpClient);
final boc:BocAdapter bocAdapter = new (bocHttpClient);

final model:BankAdapter[] allAdapters = [hnbAdapter, sampathAdapter, combankAdapter, bocAdapter];
final model:Bank[] & readonly allBanks = ["HNB", "SAMPATH", "COMBANK", "BOC"];

final RateCache rateCache = new;

# Refreshes the cached rates for a single bank, recording success or failure.
# + adapter - the bank adapter to refresh
isolated function refreshBank(model:BankAdapter adapter) {
    model:Bank bank = adapter.getBank();
    model:BankRate[]|error rates = adapter.fetchRates();
    if rates is error {
        rateCache.putFailure(bank, rates.message());
        return;
    }
    rateCache.putSuccess(bank, rates);
}

# Refreshes the cached rates for every bank. One bank failing never stops the others.
function refreshAllBanks() {
    foreach model:BankAdapter adapter in allAdapters {
        refreshBank(adapter);
    }
}

# Performs a lightweight startup connectivity check against each bank endpoint so a
# blocked endpoint (403, WAF/HTML challenge, CORS-only setup) is logged clearly
# instead of surfacing later as a confusing fetch failure.
# + bank - the bank identifier, used for logging
# + probeClient - an http client pointing at the bank's host
# + probePath - the path to probe
function checkEndpointReachable(model:Bank bank, http:Client probeClient, string probePath) {
    http:Response|error response = probeClient->get(probePath, headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36",
        "Accept": "application/json, text/html, */*"
    });
    if response is error {
        log:printError(string `Startup check: ${bank} endpoint is unreachable`, 'error = response);
        return;
    }
    int statusCode = response.statusCode;
    if statusCode == 403 {
        log:printError(string `Startup check: ${bank} endpoint returned 403 Forbidden; it may be blocking non-browser clients (WAF)`);
        return;
    }
    if statusCode >= 400 {
        log:printError(string `Startup check: ${bank} endpoint returned HTTP ${statusCode}`);
        return;
    }
    string|http:HeaderNotFoundError contentTypeResult = response.getHeader("Content-Type");
    string contentType = contentTypeResult is string ? contentTypeResult : "";
    if contentType.includes("text/html") {
        string|http:ClientError textPayloadResult = response.getTextPayload();
        string textPayload = textPayloadResult is string ? textPayloadResult : "";
        string lowerCasePayload = textPayload.toLowerAscii();
        // Look for a bot-challenge PAGE (e.g. Cloudflare/Akamai interstitials), not merely the
        // word "captcha" appearing anywhere (e.g. a reCAPTCHA script tag on an otherwise normal page).
        boolean looksLikeChallengePage = lowerCasePayload.includes("checking your browser")
            || lowerCasePayload.includes("captcha-delivery")
            || lowerCasePayload.includes("ddos protection by")
            || lowerCasePayload.includes("challenge-platform")
            || lowerCasePayload.includes("access denied");
        if looksLikeChallengePage {
            log:printError(string `Startup check: ${bank} endpoint appears to be serving a bot-challenge page instead of data`);
            return;
        }
    }
    log:printInfo(string `Startup check: ${bank} endpoint is reachable (HTTP ${statusCode})`);
}

