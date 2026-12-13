import Foundation

var failures = 0

func check(_ condition: Bool, _ what: String) {
    if !condition {
        failures += 1
        print("FAIL " + what)
    }
}

// The standard shape every GFM table starts with.
let standard = [
    "Name | Version",
    "|---|---|",
    "alpha | 1.0",
    "beta | 2.0",
]
if let parsed = MarkdownTableParser.parse(lines: standard, at: 0) {
    check(parsed.table.header.count == 2, "standard: two columns")
    check(parsed.table.rows.count == 2, "standard: two rows")
    check(parsed.nextIndex == 4, "standard: consumes the table")
} else {
    check(false, "standard: parses")
}

// Models routinely write short delimiters; the phone used to refuse anything
// under three dashes and the table fell back to raw pipe text.
let shortDelimiters: [(String, Int)] = [
    ("|--|--|", 2),
    ("|-|-|", 2),
    ("| --- | --- |", 2),
]
for (delimiter, expectedColumns) in shortDelimiters {
    let lines = ["a | b", delimiter, "1 | 2"]
    if let parsed = MarkdownTableParser.parse(lines: lines, at: 0) {
        check(parsed.table.alignments.count == expectedColumns, "delimiter " + delimiter + ": columns")
    } else {
        check(false, "delimiter " + delimiter + ": parses")
    }
}

// Alignment colons still work.
let aligned = ["| l | c | r |", "|:---|:---:|---:|", "1 | 2 | 3"]
if let parsed = MarkdownTableParser.parse(lines: aligned, at: 0) {
    check(parsed.table.alignments.count == 3, "alignment: three columns")
} else {
    check(false, "alignment: parses")
}

// A row without a delimiter below it is a paragraph, not a table.
let noDelimiter = ["a | b", "1 | 2"]
check(MarkdownTableParser.parse(lines: noDelimiter, at: 0) == nil, "no delimiter: not a table")

// An escaped pipe stays inside its cell (the backslash is dropped, the pipe
// stays as content, exactly as splitCells documents).
let escaped = ["| a \\| b | c |", "|---|---|", "x | y | z"]
if let parsed = MarkdownTableParser.parse(lines: escaped, at: 0) {
    check(parsed.table.header.first == "a | b", "escaped pipe stays in cell")
} else {
    check(false, "escaped: parses")
}

print("probe-table-parser: " + (failures == 0 ? "0 failures" : String(failures) + " failures"))
exit(failures == 0 ? 0 : 1)
