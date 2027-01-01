$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -lt 1) { throw 'A ROOT directory argument is required.' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }
    $srcPath = [System.IO.Path]::Combine($rootPath, 'src')
    if (-not [System.IO.Directory]::Exists($srcPath)) { throw 'ROOT must contain a src directory.' }

    $parserCode = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

public sealed class StandaloneTomlReader {
    private sealed class Table {
        public readonly Dictionary<string, object> Values = new Dictionary<string, object>(StringComparer.Ordinal);
        public bool Explicit;
        public bool Dotted;
        public bool Inline;
    }
    private sealed class TableArray {
        public readonly List<Table> Items = new List<Table>();
    }

    private readonly string text;
    private int pos;
    private readonly Table root = new Table();
    private Table current;

    private StandaloneTomlReader(string source) {
        text = source;
        current = root;
    }

    public static string ReadProjectName(string source) {
        var parser = new StandaloneTomlReader(source);
        Table parsed = parser.ParseDocument();
        object projectValue;
        if (!parsed.Values.TryGetValue("project", out projectValue) || !(projectValue is Table))
            throw new FormatException("Missing project table.");
        object nameValue;
        if (!((Table)projectValue).Values.TryGetValue("name", out nameValue) || !(nameValue is string) || ((string)nameValue).Length == 0)
            throw new FormatException("project.name must be a nonempty string.");
        return (string)nameValue;
    }

    private Table ParseDocument() {
        if (text.Length > 0 && text[0] == '\uFEFF') pos++;
        while (true) {
            SkipHorizontal();
            if (AtEnd()) break;
            if (Peek() == '#' || IsNewline(Peek())) { SkipLine(); continue; }
            if (Peek() == '[') ParseHeader();
            else ParseKeyValue(current, false);
            SkipHorizontal();
            if (!AtEnd() && Peek() == '#') SkipComment();
            if (!AtEnd() && !IsNewline(Peek())) Fail("Expected a line break.");
            ConsumeNewline();
        }
        return root;
    }

    private void ParseHeader() {
        Take('[');
        bool arrayHeader = false;
        if (!AtEnd() && Peek() == '[') { pos++; arrayHeader = true; }
        SkipHorizontal();
        List<string> path = ParseKeyPath();
        SkipHorizontal();
        if (arrayHeader) { Take(']'); Take(']'); }
        else Take(']');
        current = SelectHeader(path, arrayHeader);
    }

    private Table SelectHeader(List<string> path, bool arrayHeader) {
        Table parent = root;
        for (int i = 0; i < path.Count - 1; i++) {
            object value;
            if (!parent.Values.TryGetValue(path[i], out value)) {
                var created = new Table();
                parent.Values.Add(path[i], created);
                parent = created;
            } else if (value is Table) {
                parent = (Table)value;
            } else if (value is TableArray && ((TableArray)value).Items.Count > 0) {
                parent = ((TableArray)value).Items[((TableArray)value).Items.Count - 1];
            } else Fail("A table path conflicts with a value.");
            if (parent.Inline || parent.Dotted) Fail("A table path conflicts with a previously defined table.");
        }
        string last = path[path.Count - 1];
        object existing;
        if (arrayHeader) {
            TableArray collection = null;
            if (!parent.Values.TryGetValue(last, out existing)) {
                collection = new TableArray();
                parent.Values.Add(last, collection);
            } else if (existing is TableArray) collection = (TableArray)existing;
            else Fail("An array-of-tables conflicts with an existing value.");
            var item = new Table();
            item.Explicit = true;
            collection.Items.Add(item);
            return item;
        }
        if (!parent.Values.TryGetValue(last, out existing)) {
            var created = new Table();
            created.Explicit = true;
            parent.Values.Add(last, created);
            return created;
        }
        if (!(existing is Table)) Fail("A table conflicts with an existing value.");
        Table target = (Table)existing;
        if (target.Explicit || target.Dotted || target.Inline) Fail("A table is defined more than once.");
        target.Explicit = true;
        return target;
    }

    private void ParseKeyValue(Table target, bool insideInline) {
        List<string> path = ParseKeyPath();
        SkipHorizontal();
        Take('=');
        SkipValueWhitespace(insideInline);
        object value = ParseValue(insideInline);
        Assign(target, path, value, insideInline);
    }

    private void Assign(Table target, List<string> path, object value, bool insideInline) {
        Table node = target;
        for (int i = 0; i < path.Count - 1; i++) {
            object prior;
            if (!node.Values.TryGetValue(path[i], out prior)) {
                var created = new Table();
                created.Dotted = true;
                created.Inline = insideInline;
                node.Values.Add(path[i], created);
                node = created;
            } else if (prior is Table) {
                node = (Table)prior;
                if (node.Inline && !insideInline) Fail("An inline table cannot be extended.");
            } else Fail("A dotted key conflicts with an existing value.");
        }
        string finalKey = path[path.Count - 1];
        if (node.Values.ContainsKey(finalKey)) Fail("A key is defined more than once.");
        node.Values.Add(finalKey, value);
    }

    private List<string> ParseKeyPath() {
        var result = new List<string>();
        result.Add(ParseKey());
        while (true) {
            SkipHorizontal();
            if (AtEnd() || Peek() != '.') break;
            pos++;
            SkipHorizontal();
            result.Add(ParseKey());
        }
        return result;
    }

    private string ParseKey() {
        if (AtEnd()) Fail("Expected a key.");
        if (Peek() == '"' || Peek() == '\'') {
            return ParseString(false);
        }
        int start = pos;
        while (!AtEnd()) {
            char c = Peek();
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-') pos++;
            else break;
        }
        if (start == pos) Fail("Invalid bare key.");
        return text.Substring(start, pos - start);
    }

    private object ParseValue(bool insideInline) {
        if (AtEnd()) Fail("Expected a value.");
        char c = Peek();
        if (c == '"' || c == '\'') return ParseString(true);
        if (c == '[') return ParseArray();
        if (c == '{') return ParseInlineTable();
        int start = pos;
        while (!AtEnd()) {
            c = Peek();
            if (c == ',' || c == ']' || c == '}' || c == '#' || IsNewline(c) || c == ' ' || c == '\t') break;
            pos++;
        }
        if (start == pos) Fail("Invalid value.");
        string token = text.Substring(start, pos - start);
        if (Regex.IsMatch(token, @"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z") && pos + 2 < text.Length && Peek() == ' ' && char.IsDigit(text[pos + 1]) && char.IsDigit(text[pos + 2])) {
            pos++;
            int timeStart = pos;
            while (!AtEnd() && Peek() != ',' && Peek() != ']' && Peek() != '}' && Peek() != '#' && !IsNewline(Peek()) && Peek() != ' ' && Peek() != '\t') pos++;
            token += " " + text.Substring(timeStart, pos - timeStart);
        }
        if (token == "true" || token == "false") return token;
        if (IsTomlNumberOrDate(token)) return new object();
        Fail("Invalid TOML value.");
        return null;
    }

    private List<object> ParseArray() {
        Take('[');
        var values = new List<object>();
        SkipValueWhitespace(false);
        if (!AtEnd() && Peek() == ']') { pos++; return values; }
        while (true) {
            values.Add(ParseValue(false));
            SkipValueWhitespace(false);
            if (!AtEnd() && Peek() == ',') {
                pos++;
                SkipValueWhitespace(false);
                if (!AtEnd() && Peek() == ']') { pos++; return values; }
                continue;
            }
            Take(']');
            return values;
        }
    }

    private Table ParseInlineTable() {
        Take('{');
        var table = new Table();
        table.Inline = true;
        SkipInlineWhitespace();
        if (!AtEnd() && Peek() == '}') { pos++; return table; }
        while (true) {
            ParseKeyValue(table, true);
            SkipInlineWhitespace();
            if (!AtEnd() && Peek() == ',') {
                pos++;
                SkipInlineWhitespace();
                if (!AtEnd() && Peek() == '}') Fail("Trailing comma in inline table.");
                continue;
            }
            Take('}');
            return table;
        }
    }

    private string ParseString(bool allowMultiline) {
        char quote = Peek();
        bool basic = quote == '"';
        pos++;
        bool multi = false;
        if (allowMultiline && !AtEnd() && Peek() == quote && pos + 1 < text.Length && text[pos + 1] == quote) {
            pos += 2;
            multi = true;
        }
        var output = new StringBuilder();
        if (multi && !AtEnd() && Peek() == '\r') { pos++; if (!AtEnd() && Peek() == '\n') pos++; }
        else if (multi && !AtEnd() && Peek() == '\n') pos++;
        while (!AtEnd()) {
            char c = Peek();
            if (c == quote) {
                if (!multi) { pos++; return output.ToString(); }
                int run = 0;
                while (pos + run < text.Length && text[pos + run] == quote) run++;
                if (run >= 3) {
                    int extras = run - 3;
                    if (extras > 2) Fail("Invalid quote run in multiline string.");
                    for (int i = 0; i < extras; i++) output.Append(quote);
                    pos += extras + 3;
                    return output.ToString();
                }
                for (int i = 0; i < run; i++) output.Append(quote);
                pos += run;
                continue;
            }
            if (basic && c == '\\') {
                pos++;
                if (AtEnd()) Fail("Incomplete string escape.");
                char escaped = Peek();
                if (multi && IsNewline(escaped)) {
                    ConsumeNewline();
                    while (!AtEnd() && (Peek() == ' ' || Peek() == '\t' || IsNewline(Peek()))) {
                        if (IsNewline(Peek())) ConsumeNewline(); else pos++;
                    }
                    continue;
                }
                pos++;
                switch (escaped) {
                    case 'b': output.Append('\b'); break;
                    case 't': output.Append('\t'); break;
                    case 'n': output.Append('\n'); break;
                    case 'f': output.Append('\f'); break;
                    case 'r': output.Append('\r'); break;
                    case '"': output.Append('"'); break;
                    case '\\': output.Append('\\'); break;
                    case 'u': AppendUnicodeEscape(output, 4); break;
                    case 'U': AppendUnicodeEscape(output, 8); break;
                    default: Fail("Invalid string escape."); break;
                }
                continue;
            }
            if (IsNewline(c)) {
                if (!multi) Fail("Newline in single-line string.");
                ConsumeNewline();
                output.Append('\n');
                continue;
            }
            if ((c < 0x20 && c != '\t') || (c >= 0x7f && c <= 0x9f)) Fail("Control character in string.");
            output.Append(c);
            pos++;
        }
        Fail("Unterminated string.");
        return null;
    }

    private void AppendUnicodeEscape(StringBuilder output, int digits) {
        if (pos + digits > text.Length) Fail("Incomplete Unicode escape.");
        uint scalar = 0;
        for (int i = 0; i < digits; i++) {
            int digit = HexValue(text[pos++]);
            if (digit < 0) Fail("Invalid Unicode escape.");
            scalar = (scalar << 4) | (uint)digit;
        }
        if (scalar > 0x10ffff || (scalar >= 0xd800 && scalar <= 0xdfff)) Fail("Invalid Unicode scalar value.");
        if (scalar <= 0xffff) output.Append((char)scalar);
        else {
            scalar -= 0x10000;
            output.Append((char)(0xd800 + (scalar >> 10)));
            output.Append((char)(0xdc00 + (scalar & 0x3ff)));
        }
    }

    private static int HexValue(char c) {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    }

    private bool IsTomlNumberOrDate(string token) {
        const string integer = "[+-]?(?:0|[1-9](?:_?[0-9])*)";
        if (Regex.IsMatch(token, @"\A[+-]?(?:inf|nan)\z")) return true;
        if (Regex.IsMatch(token, @"\A" + integer + @"\z")) return true;
        if (Regex.IsMatch(token, @"\A0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*\z") ||
            Regex.IsMatch(token, @"\A0o[0-7](?:_?[0-7])*\z") ||
            Regex.IsMatch(token, @"\A0b[01](?:_?[01])*\z")) return true;
        string decimalInt = "[+-]?(?:0|[1-9](?:_?[0-9])*)";
        string fraction = @"\.[0-9](?:_?[0-9])*";
        string exponent = @"[eE][+-]?[0-9](?:_?[0-9])*";
        if (Regex.IsMatch(token, @"\A" + decimalInt + "(?:" + fraction + "(?:" + exponent + ")?|" + exponent + @")\z")) return true;
        string date = @"[0-9]{4}-[0-9]{2}-[0-9]{2}";
        string time = @"(?:[01][0-9]|2[0-3]):[0-5][0-9]:(?:[0-5][0-9]|60)(?:\.[0-9]+)?";
        if (Regex.IsMatch(token, @"\A" + date + @"\z")) return ValidDate(token.Substring(0, 10));
        if (Regex.IsMatch(token, @"\A" + time + @"\z")) return true;
        if (Regex.IsMatch(token, @"\A" + time + @"(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])\z")) return true;
        if (Regex.IsMatch(token, @"\A" + date + "[Tt ]" + time + @"(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])\z")) {
            return ValidDate(token.Substring(0, 10));
        }
        if (Regex.IsMatch(token, @"\A" + date + "[Tt ]" + time + @"\z")) return ValidDate(token.Substring(0, 10));
        return false;
    }

    private static bool ValidDate(string value) {
        int year = int.Parse(value.Substring(0, 4), CultureInfo.InvariantCulture);
        int month = int.Parse(value.Substring(5, 2), CultureInfo.InvariantCulture);
        int day = int.Parse(value.Substring(8, 2), CultureInfo.InvariantCulture);
        try { new DateTime(year, month, day); return true; } catch { return false; }
    }

    private void SkipInlineWhitespace() {
        while (!AtEnd() && (Peek() == ' ' || Peek() == '\t')) pos++;
        if (!AtEnd() && (IsNewline(Peek()) || Peek() == '#')) Fail("Newline or comment in inline table.");
    }

    private void SkipValueWhitespace(bool inline) {
        while (!AtEnd()) {
            if (Peek() == ' ' || Peek() == '\t') { pos++; continue; }
            if (inline && IsNewline(Peek())) Fail("Newline in inline table.");
            if (!inline && IsNewline(Peek())) { ConsumeNewline(); continue; }
            if (!inline && Peek() == '#') { SkipComment(); continue; }
            break;
        }
    }

    private void SkipHorizontal() { while (!AtEnd() && (Peek() == ' ' || Peek() == '\t')) pos++; }
    private void SkipLine() { if (!AtEnd() && Peek() == '#') SkipComment(); ConsumeNewline(); }
    private void SkipComment() {
        while (!AtEnd() && !IsNewline(Peek())) {
            char c = Peek();
            if ((c < 0x20 && c != '\t') || (c >= 0x7f && c <= 0x9f)) Fail("Control character in comment.");
            pos++;
        }
    }
    private void ConsumeNewline() {
        if (AtEnd()) return;
        if (Peek() == '\r') { pos++; if (!AtEnd() && Peek() == '\n') pos++; }
        else if (Peek() == '\n') pos++;
    }
    private static bool IsNewline(char c) { return c == '\r' || c == '\n'; }
    private bool AtEnd() { return pos >= text.Length; }
    private char Peek() { return text[pos]; }
    private void Take(char expected) { if (AtEnd() || Peek() != expected) Fail("Expected '" + expected + "'."); pos++; }
    private void Fail(string message) { throw new FormatException(message + " (character " + pos.ToString(CultureInfo.InvariantCulture) + ")"); }
}
'@
    Add-Type -TypeDefinition $parserCode -Language CSharp -ErrorAction Stop

    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $names = New-Object 'System.Collections.Generic.List[string]'
    $pendingDirectories = New-Object 'System.Collections.Generic.Stack[string]'
    $pendingDirectories.Push($srcPath)
    while ($pendingDirectories.Count -gt 0) {
        $directoryPath = $pendingDirectories.Pop()
        foreach ($childDirectory in [System.IO.Directory]::GetDirectories($directoryPath)) {
            $pendingDirectories.Push($childDirectory)
        }
        foreach ($filePath in [System.IO.Directory]::GetFiles($directoryPath)) {
            if ([System.String]::Equals([System.IO.Path]::GetFileName($filePath), 'pyproject.toml', [System.StringComparison]::Ordinal)) {
                try {
                    $fileBytes = [System.IO.File]::ReadAllBytes($filePath)
                    $tomlText = $utf8Strict.GetString($fileBytes)
                    $projectName = [StandaloneTomlReader]::ReadProjectName($tomlText)
                    $names.Add($projectName)
                } catch {
                    throw ('Invalid project file: ' + $filePath + ' : ' + $_.Exception.Message)
                }
            }
        }
    }

    $names.Sort([System.StringComparer]::Ordinal)
    $jsonBuilder = New-Object System.Text.StringBuilder
    [void]$jsonBuilder.Append('[')
    for ($index = 0; $index -lt $names.Count; $index++) {
        if ($index -gt 0) { [void]$jsonBuilder.Append(',') }
        [void]$jsonBuilder.Append('"')
        $name = $names[$index]
        for ($charIndex = 0; $charIndex -lt $name.Length; $charIndex++) {
            $character = $name[$charIndex]
            switch ([int]$character) {
                34 { [void]$jsonBuilder.Append('\"') }
                92 { [void]$jsonBuilder.Append('\\') }
                8 { [void]$jsonBuilder.Append('\b') }
                9 { [void]$jsonBuilder.Append('\t') }
                10 { [void]$jsonBuilder.Append('\n') }
                12 { [void]$jsonBuilder.Append('\f') }
                13 { [void]$jsonBuilder.Append('\r') }
                default {
                    if ([int]$character -lt 32) { [void]$jsonBuilder.Append(('\u{0:x4}' -f [int]$character)) }
                    else { [void]$jsonBuilder.Append($character) }
                }
            }
        }
        [void]$jsonBuilder.Append('"')
    }
    [void]$jsonBuilder.Append(']')
    $outputBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($jsonBuilder.ToString())
    $outputPath = [System.IO.Path]::Combine($rootPath, 'names.json')
    [System.IO.File]::WriteAllBytes($outputPath, $outputBytes)
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
