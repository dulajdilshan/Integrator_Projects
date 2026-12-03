// modules/boc/boc_parser.bal
// Pure HTML parsing logic for BOC's rates-tariff page, kept isolated from the
// HTTP fetching so a site redesign only requires changes in this one file and
// can be verified against a saved fixture in tests.

import myorg/sample.model;
import ballerina/lang.regexp;

// Matches the "as at: <date> <time>" portion of the exchange-rate heading, e.g.
// "as at: 03.12.2026 04:50:04 AM".
final string:RegExp ASOF_PATTERN = re `as at:\s*([0-9]{2}\.[0-9]{2}\.[0-9]{4}\s+[0-9]{2}:[0-9]{2}:[0-9]{2}\s*[AP]M)`;

// Isolates the first <table ...>...</table> block (non-greedy, newline-tolerant).
final string:RegExp TABLE_PATTERN = re `(?s:<table[^>]*>([^\u0000]*?)</table>)`;

// Splits a table body into <tr>...</tr> row blocks.
final string:RegExp ROW_PATTERN = re `(?s:<tr[^>]*>([^\u0000]*?)</tr>)`;

// Extracts <th ...>...</th> cell content.
final string:RegExp TH_PATTERN = re `(?s:<th[^>]*>([^\u0000]*?)</th>)`;

// Extracts <td ...>...</td> cell content.
final string:RegExp TD_PATTERN = re `(?s:<td[^>]*>([^\u0000]*?)</td>)`;

// Strips any remaining HTML tags (e.g. the flag <img> before a currency code).
final string:RegExp TAG_PATTERN = re `<[^>]*>`;

// One column of the exchange-rate table, after mapping its header text.
type ColumnMapping record {|
    model:RateType rateType;
    string side;
|};

# Parses the "as at" timestamp from the exchange-rate heading.
# + html - the raw HTML of the rates-tariff page
# + return - the as-of timestamp string, or () if the heading could not be found
public isolated function parseAsOfTimestamp(string html) returns string? {
    regexp:Groups? asOfGroups = ASOF_PATTERN.findGroups(html);
    if asOfGroups is regexp:Groups {
        regexp:Span? asOfSpan = asOfGroups[1];
        if asOfSpan is regexp:Span {
            return asOfSpan.substring().trim();
        }
    }
    return ();
}

# Parses BOC's exchange-rate table into normalized bank rates.
# + html - the raw HTML of the rates-tariff page
# + fetchedAt - the timestamp to stamp on every parsed rate
# + return - the normalized rates, or an error if the table/headers could not be mapped
public isolated function parseBankRates(string html, string fetchedAt) returns model:BankRate[]|error {
    string? asOfDate = parseAsOfTimestamp(html);

    regexp:Groups? tableGroups = TABLE_PATTERN.findGroups(html);
    if tableGroups is () {
        return error("BOC: could not locate the exchange-rate <table> in the page; site layout may have changed");
    }
    regexp:Span? tableBodySpan = tableGroups[1];
    if tableBodySpan is () {
        return error("BOC: exchange-rate table was found but had no body content");
    }
    string tableHtml = tableBodySpan.substring();

    regexp:Groups[] rowMatches = ROW_PATTERN.findAllGroups(tableHtml);
    if rowMatches.length() < 3 {
        return error("BOC: expected at least two header rows and one data row; found " + rowMatches.length().toString());
    }

    string[] headerGroupRow = extractCells(rowMatches[0], TH_PATTERN);
    string[] headerSubRow = extractCells(rowMatches[1], TH_PATTERN);
    if headerGroupRow.length() == 0 || headerSubRow.length() == 0 {
        return error("BOC: could not read header cells; site layout may have changed");
    }

    ColumnMapping?[] columnMappings = check mapColumns(headerGroupRow, headerSubRow);

    model:BankRate[] normalizedRates = [];
    foreach int rowIndex in 2 ... rowMatches.length() - 1 {
        string[] dataCells = extractCells(rowMatches[rowIndex], TD_PATTERN);
        if dataCells.length() == 0 {
            continue;
        }
        string currencyCell = dataCells[0];
        string currencyCode = TAG_PATTERN.replaceAll(currencyCell, "").trim().toUpperAscii();
        if currencyCode == "" {
            continue;
        }

        map<decimal> buyByRateType = {};
        map<decimal> sellByRateType = {};
        int columnIndex = 1;
        while columnIndex < dataCells.length() && columnIndex < columnMappings.length() {
            ColumnMapping? mapping = columnMappings[columnIndex];
            if mapping is ColumnMapping {
                string cellText = dataCells[columnIndex].trim();
                if cellText != "-" && cellText != "" {
                    decimal|error parsedValue = decimal:fromString(cellText);
                    if parsedValue is decimal {
                        if mapping.side == "buy" {
                            buyByRateType[mapping.rateType] = parsedValue;
                        } else {
                            sellByRateType[mapping.rateType] = parsedValue;
                        }
                    }
                }
            }
            columnIndex += 1;
        }

        string[] rateTypeKeys = buyByRateType.keys().clone();
        foreach string sellKey in sellByRateType.keys() {
            if rateTypeKeys.indexOf(sellKey) is () {
                rateTypeKeys.push(sellKey);
            }
        }
        foreach string rateTypeKey in rateTypeKeys {
            model:RateType rateType = <model:RateType>rateTypeKey;
            decimal? buy = buyByRateType[rateTypeKey];
            decimal? sell = sellByRateType[rateTypeKey];
            normalizedRates.push({
                bank: "BOC",
                currency: currencyCode,
                rateType,
                buy,
                sell,
                asOf: asOfDate,
                fetchedAt
            });
        }
    }
    return normalizedRates;
}

isolated function extractCells(regexp:Groups rowGroups, string:RegExp cellPattern) returns string[] {
    regexp:Span? rowSpan = rowGroups[1];
    if rowSpan is () {
        return [];
    }
    string rowHtml = rowSpan.substring();
    regexp:Groups[] cellMatches = cellPattern.findAllGroups(rowHtml);
    string[] cells = [];
    foreach regexp:Groups cellGroup in cellMatches {
        regexp:Span? cellSpan = cellGroup[1];
        string cellText = cellSpan is regexp:Span ? TAG_PATTERN.replaceAll(cellSpan.substring(), "").trim() : "";
        cells.push(cellText);
    }
    return cells;
}

isolated function mapColumns(string[] headerGroupRow, string[] headerSubRow) returns ColumnMapping?[]|error {
    ColumnMapping?[] mappings = [];
    // Column 0 is always the currency code column.
    mappings.push(());

    // The grouping header row has fewer cells than the sub-header row because
    // group headers span two columns each (colspan=2). Expand it so both rows
    // align positionally with headerSubRow.
    string[] expandedGroups = [];
    foreach string label in headerGroupRow {
        expandedGroups.push(label);
        expandedGroups.push(label);
    }

    int subIndex = 1;
    while subIndex < headerSubRow.length() {
        string sideLabel = headerSubRow[subIndex].toLowerAscii();
        string side;
        if sideLabel.includes("buy") {
            side = "buy";
        } else if sideLabel.includes("sell") {
            side = "sell";
        } else {
            return error("BOC: could not map header column '" + headerSubRow[subIndex] + "' to buy/sell; site layout may have changed");
        }

        string groupLabel = subIndex < expandedGroups.length() ? expandedGroups[subIndex].toLowerAscii() : "";
        model:RateType rateType;
        if groupLabel.includes("draft") {
            rateType = "DRAFT";
        } else if groupLabel.includes("telegraphic") {
            rateType = "TT";
        } else {
            // The first group (plain "Currency" / currency notes column) has no
            // distinguishing keyword; treat it as currency-notes (NOTES).
            rateType = "NOTES";
        }

        mappings.push({rateType, side});
        subIndex += 1;
    }
    return mappings;
}
