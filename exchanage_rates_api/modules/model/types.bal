// modules/model/types.bal
// Shared domain types used by the root service and every bank adapter submodule.

# Supported banks.
public type Bank "HNB"|"SAMPATH"|"COMBANK"|"BOC";

# Supported rate types.
public type RateType "TT"|"NOTES"|"DRAFT"|"CHEQUE";

# A single normalized rate quote from a bank, for one currency and one rate type.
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
    public function fetchRates() returns BankRate[]|error;

    # Returns the bank identifier this adapter is responsible for.
    # + return - the bank code
    public function getBank() returns Bank;
};
