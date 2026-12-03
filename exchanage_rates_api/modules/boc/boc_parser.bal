// modules/boc/boc_parser.bal
// Pure HTML parsing logic for BOC's rates-tariff page, kept isolated from the
// HTTP fetching so a site redesign only requires changes in this one file and
// can be verified against a saved fixture in tests.
//
// Mirrors the reference Python implementation: scope to the #exchange-rates
// table, read header row 2 (group: Currency/Drafts/Telegraphic Transfers) and
// header row 3 (Buying/Selling) to build a column map, then walk the body rows.

import myorg/sample.model;
import ballerina/lang.regexp;

// Matches the "as at: <date> <time>" portion of the exchange-rate heading, e.g.
// "as at: 03.12.2026 04:50:04 AM". Tolerates an HTML tag (e.g. <b>) and/or
// whitespace between "as at:" and the date, since the date is often wrapped
// in its own inline element.
final string:RegExp ASOF_PATTERN = re `(?s:as at:(?:\s|<[^>]*>)*([0-9]{2}\.[0-9]{2}\.[0-9]{4}\s+[0-9]{1,2}:[0-9]{2}:[0-9]{2}\s*[AP]M))`;

// Isolates the #exchange-rates container first, so an unrelated table elsewhere
// on the page is never picked up by mistake.
final string:RegExp EXCHANGE_RATES_SECTION_PATTERN = re `(?s:id="exchange-rates"(.*?)</table>)`;

// Isolates the <table ...>...</table> block within that section (non-greedy, newline-tolerant).
final string:RegExp TABLE_PATTERN = re `(?s:<table[^>]*>(.*?)</table>)`;

// Isolates the <thead ...>...</thead> and <tbody ...>...</tbody> blocks.
final string:RegExp THEAD_PATTERN = re `(?s:<thead[^>]*>(.*?)</thead>)`;
final string:RegExp TBODY_PATTERN = re `(?s:<tbody[^>]*>(.*?)</tbody>)`;

// Splits a table section into <tr>...</tr> row blocks.
final string:RegExp ROW_PATTERN = re `(?s:<tr[^>]*>(.*?)</tr>)`;

// Extracts <th ...>...</th> cell content, capturing any colspan attribute.
final string:RegExp TH_PATTERN = re `(?s:<th(?:\s[^>]*)?>(.*?)</th>)`;
final string:RegExp COLSPAN_PATTERN = re `colspan="?([0-9]+)"?`;

// Extracts <td ...>...</td> cell content.
final string:RegExp TD_PATTERN = re `(?s:<td[^>]*>(.*?)</td>)`;

// Strips any remaining HTML tags (e.g. the flag <img> before a currency code).
final string:RegExp TAG_PATTERN = re `<[^>]*>`;

// Strips thousands separators from numeric cell text, e.g. "1,234.50" -> "1234.50".
final string:RegExp THOUSANDS_SEPARATOR_PATTERN = re `,`;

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

# Parses a numeric table cell, stripping thousands separators. "-" or blank means not quoted.
# + cellText - the raw (tag-stripped, trimmed) cell text
# + return - the parsed decimal, or () if the cell means "not quoted"
isolated function parseRateCell(string cellText) returns decimal? {
    if cellText == "" || cellText == "-" {
        return ();
    }
    string withoutSeparators = THOUSANDS_SEPARATOR_PATTERN.replaceAll(cellText, "");
    decimal|error parsedValue = decimal:fromString(withoutSeparators);
    if parsedValue is error {
        return ();
    }
    return parsedValue;
}

# Parses BOC's exchange-rate table into normalized bank rates.
# + html - the raw HTML of the rates-tariff page
# + fetchedAt - the timestamp to stamp on every parsed rate
# + return - the normalized rates, or an error if the table/headers could not be mapped
public isolated function parseBankRates(string html, string fetchedAt) returns model:BankRate[]|error {
    if !html.includes("exchange-rates") {
        return error("BOC: got a page but no rates table marker was found; it may be blocked by a firewall/bot check");
    }

    string? asOfDate = parseAsOfTimestamp(html);

    // Scope to the #exchange-rates section first so an unrelated table on the
    // page is never picked up, then isolate the <table> within it.
    regexp:Groups? sectionGroups = EXCHANGE_RATES_SECTION_PATTERN.findGroups(html);
    string searchScope = html;
    if sectionGroups is regexp:Groups {
        regexp:Span? sectionSpan = sectionGroups[0];
        if sectionSpan is regexp:Span {
            searchScope = sectionSpan.substring();
        }
    }

    regexp:Groups? tableGroups = TABLE_PATTERN.findGroups(searchScope);
    if tableGroups is () {
        return error("BOC: could not locate the #exchange-rates <table> in the page; site layout may have changed");
    }
    regexp:Span? tableBodySpan = tableGroups[1];
    if tableBodySpan is () {
        return error("BOC: exchange-rate table was found but had no body content");
    }
    string tableHtml = tableBodySpan.substring();

    // Header rows live in <thead>; body rows live in <tbody>, matching the reference parser.
    regexp:Groups? theadGroups = THEAD_PATTERN.findGroups(tableHtml);
    regexp:Groups? tbodyGroups = TBODY_PATTERN.findGroups(tableHtml);
    if theadGroups is () || tbodyGroups is () {
        return error("BOC: expected <thead> and <tbody> sections; site layout may have changed");
    }
    regexp:Span? theadSpan = theadGroups[1];
    regexp:Span? tbodySpan = tbodyGroups[1];
    if theadSpan is () || tbodySpan is () {
        return error("BOC: <thead>/<tbody> sections were empty; site layout may have changed");
    }

    regexp:Groups[] headerRowMatches = ROW_PATTERN.findAllGroups(theadSpan.substring());
    if headerRowMatches.length() < 2 {
        return error("BOC: expected at least two header rows; found " + headerRowMatches.length().toString());
    }
    // Header row 1 is the title/"as at" row; row 2 is the group row (Currency/Drafts/TT);
    // row 3 is the Buying/Selling row. Some pages combine rows 1 and 2; locate them by content.
    int groupRowIndex = headerRowMatches.length() >= 3 ? 1 : 0;
    int sideRowIndex = groupRowIndex + 1;
    if sideRowIndex >= headerRowMatches.length() {
        return error("BOC: could not find the buying/selling header row; site layout may have changed");
    }

    string[] headerGroupRow = extractCells(headerRowMatches[groupRowIndex], TH_PATTERN);
    string[] headerColspans = extractColspans(headerRowMatches[groupRowIndex]);
    string[] headerSideRow = extractCells(headerRowMatches[sideRowIndex], TH_PATTERN);
    if headerGroupRow.length() == 0 || headerSideRow.length() == 0 {
        return error("BOC: could not read header cells; site layout may have changed");
    }

    ColumnMapping[] columnMappings = check mapColumns(headerGroupRow, headerColspans, headerSideRow);

    model:BankRate[] normalizedRates = [];
    regexp:Groups[] bodyRowMatches = ROW_PATTERN.findAllGroups(tbodySpan.substring());
    foreach regexp:Groups rowGroups in bodyRowMatches {
        string[] dataCells = extractCells(rowGroups, TD_PATTERN);
        // A valid row has exactly one currency cell plus one cell per mapped column.
        if dataCells.length() != columnMappings.length() + 1 {
            continue;
        }
        string currencyCode = dataCells[0].toUpperAscii();
        if currencyCode == "" {
            continue;
        }

        map<decimal> buyByRateType = {};
        map<decimal> sellByRateType = {};
        foreach int columnIndex in 0 ..< columnMappings.length() {
            ColumnMapping mapping = columnMappings[columnIndex];
            decimal? parsedValue = parseRateCell(dataCells[columnIndex + 1]);
            if parsedValue is decimal {
                if mapping.side == "buy" {
                    buyByRateType[mapping.rateType] = parsedValue;
                } else {
                    sellByRateType[mapping.rateType] = parsedValue;
                }
            }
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
            if buy is () && sell is () {
                continue;
            }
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
    if normalizedRates.length() == 0 {
        return error("BOC: table parsed but no rates found");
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

// Extracts the colspan attribute (as a string count, defaulting to "1") of each <th> in a header row.
isolated function extractColspans(regexp:Groups rowGroups) returns string[] {
    regexp:Span? rowSpan = rowGroups[1];
    if rowSpan is () {
        return [];
    }
    string rowHtml = rowSpan.substring();
    // Re-match full <th ...> opening tags (not just their content) to read the colspan attribute.
    string:RegExp thOpenTagPattern = re `(?s:<th(\s[^>]*)?>)`;
    regexp:Groups[] thMatches = thOpenTagPattern.findAllGroups(rowHtml);
    string[] colspans = [];
    foreach regexp:Groups thGroup in thMatches {
        regexp:Span? attrSpan = thGroup[1];
        string colspan = "1";
        if attrSpan is regexp:Span {
            regexp:Groups? colspanGroups = COLSPAN_PATTERN.findGroups(attrSpan.substring());
            if colspanGroups is regexp:Groups {
                regexp:Span? colspanValueSpan = colspanGroups[1];
                if colspanValueSpan is regexp:Span {
                    colspan = colspanValueSpan.substring();
                }
            }
        }
        colspans.push(colspan);
    }
    return colspans;
}

isolated function mapColumns(string[] headerGroupRow, string[] headerColspans, string[] headerSideRow) returns ColumnMapping[]|error {
    // Expand the group header row using each cell's actual colspan, so it aligns
    // positionally with the buying/selling row (group headers span 2 columns each).
    string[] expandedGroups = [];
    foreach int groupIndex in 0 ..< headerGroupRow.length() {
        int span = 1;
        if groupIndex < headerColspans.length() {
            int|error parsedSpan = int:fromString(headerColspans[groupIndex]);
            if parsedSpan is int {
                span = parsedSpan;
            }
        }
        foreach int 'repeat in 0 ..< span {
            expandedGroups.push(headerGroupRow[groupIndex]);
        }
    }

    // The first header-row cell is the currency column itself (e.g. "Currency"); skip it.
    int sideStartIndex = 0;
    if headerSideRow.length() > 0 && !headerSideRow[0].toLowerAscii().includes("buy")
            && !headerSideRow[0].toLowerAscii().includes("sell") {
        sideStartIndex = 1;
    }

    ColumnMapping[] mappings = [];
    int sideIndex = sideStartIndex;
    int groupOffset = 0;
    while sideIndex < headerSideRow.length() {
        string sideLabel = headerSideRow[sideIndex].toLowerAscii();
        string side;
        if sideLabel.includes("buy") {
            side = "buy";
        } else if sideLabel.includes("sell") {
            side = "sell";
        } else {
            return error("BOC: could not map header column '" + headerSideRow[sideIndex] + "' to buy/sell; site layout may have changed");
        }

        string groupLabel = groupOffset < expandedGroups.length() ? expandedGroups[groupOffset].toLowerAscii() : "";
        model:RateType rateType;
        if groupLabel.includes("telegraphic") {
            rateType = "TT";
        } else if groupLabel.includes("draft") {
            rateType = "DRAFT";
        } else if groupLabel.includes("currency") || groupLabel.includes("note") {
            rateType = "NOTES";
        } else {
            return error("BOC: unknown column group '" + groupLabel + "'; site layout may have changed");
        }

        mappings.push({rateType, side});
        sideIndex += 1;
        groupOffset += 1;
    }
    return mappings;
}
