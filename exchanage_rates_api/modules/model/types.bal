// modules/model/types.bal
// Shared domain types used by the root service and every bank adapter submodule.

# Supported banks.
public type Bank "HNB"|"SAMPATH"|"COMBANK"|"BOC";

# Supported rate types.
public type RateType "TT"|"NOTES"|"DRAFT"|"CHEQUE";

# A single normalized rate quote from a bank, for one currency and one rate type.
#
# + bank - the bank that published this rate
# + currency - ISO 4217 currency code (trimmed, upper-case)
# + rateType - the rate type this quote applies to
# + buy - LKR the bank pays per 1 unit of the currency (customer sells), or () if not quoted
# + sell - LKR the bank charges per 1 unit of the currency (customer buys), or () if not quoted
# + asOf - timestamp published by the bank for this rate, or () if unknown
# + fetchedAt - timestamp when this rate was fetched by this service
public type BankRate record {|
    Bank bank;
    string currency;
    RateType rateType;
    decimal? buy;
    decimal? sell;
    string? asOf;
    string fetchedAt;
|};

# Common interface every bank adapter implements, so a new bank can be added
# without changing any other module.
public type BankAdapter object {
    # Fetches and normalizes this bank's currently published rates.
    # + return - the normalized rates, or an error if the bank could not be reached/parsed
    public isolated function fetchRates() returns BankRate[]|error;

    # Returns the bank identifier this adapter is responsible for.
    # + return - the bank code
    public isolated function getBank() returns Bank;
};
