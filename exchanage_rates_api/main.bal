// main.bal
import ballerina/http;
import myorg/sample.model;

configurable int listenerPort = 8080;

listener http:Listener fxListener = new (listenerPort);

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
            returns ConvertResponse|http:BadRequest|http:NotFound|http:NotImplemented {
        return http:NOT_IMPLEMENTED;
    }

    # Returns normalized rates, optionally filtered by bank and rate type.
    #
    # + bank - optional bank filter
    # + rateType - optional rate type filter
    # + return - the list of normalized rates, or an error
    resource function get rates(model:Bank? bank = (), model:RateType? rateType = ())
            returns RatesResponse|http:BadRequest|http:NotImplemented {
        return http:NOT_IMPLEMENTED;
    }

    # Returns which currencies and rate types each bank currently supports.
    # + return - per bank currency/rate type support
    resource function get currencies() returns CurrenciesResponse|http:NotImplemented {
        return http:NOT_IMPLEMENTED;
    }
}

service / on fxListener {

    # Returns per-bank fetch status, last successful fetch time, and staleness.
    # + return - health information
    resource function get health() returns HealthResponse|http:NotImplemented {
        return http:NOT_IMPLEMENTED;
    }
}
