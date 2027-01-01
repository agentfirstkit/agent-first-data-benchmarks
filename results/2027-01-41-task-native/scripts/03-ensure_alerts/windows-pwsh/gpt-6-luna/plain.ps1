# Standalone Windows PowerShell 5.1 script.
$ErrorActionPreference = 'Stop'

# A small TOML 1.0 parser used so validation is completed before any write.
$tomlSource = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

public static class StandaloneToml
{
    enum Kind { Table, TableArray, Value, Array }
    sealed class Node
    {
        public Kind Type;
        public bool Explicit;
        public bool Sealed;
        public bool BoolValue;
        public bool IsBool;
        public int Start;
        public Dictionary<string, Node> Map = new Dictionary<string, Node>(StringComparer.Ordinal);
        public List<Node> Items = new List<Node>();
        public Node(Kind k) { Type = k; }
    }
    sealed class Parser
    {
        readonly string s;
        int p;
        readonly Node root = new Node(Kind.Table);
        Node current;
        public Parser(string text) { s = text; current = root; }
        Exception Bad(string m) { return new FormatException("Malformed TOML at character " + p.ToString(CultureInfo.InvariantCulture) + ": " + m); }
        bool End { get { return p >= s.Length; } }
        char Ch { get { return End ? '\0' : s[p]; } }
        void SkipHorizontal() { while (!End && (Ch == ' ' || Ch == '\t')) p++; }
        void SkipComment() { if (!End && Ch == '#') while (!End && Ch != '\r' && Ch != '\n') p++; }
        void SkipDocumentSpace() { while (!End) { if (Ch == ' ' || Ch == '\t' || Ch == '\r' || Ch == '\n') p++; else if (Ch == '#') SkipComment(); else break; } }
        void RequireLineEnd() { SkipHorizontal(); if (!End && Ch == '#') SkipComment(); if (!End && Ch != '\r' && Ch != '\n') throw Bad("unexpected text after statement"); if (!End && Ch == '\r') { p++; if (!End && Ch == '\n') p++; } else if (!End && Ch == '\n') p++; }
        string ParseKeyPart()
        {
            if (End) throw Bad("expected key");
            if (Ch == '"' || Ch == '\'') { if (p + 2 < s.Length && s[p + 1] == Ch && s[p + 2] == Ch) throw Bad("multiline strings are not valid keys"); return ParseString().text; }
            int a = p;
            while (!End && ((Ch >= 'A' && Ch <= 'Z') || (Ch >= 'a' && Ch <= 'z') || (Ch >= '0' && Ch <= '9') || Ch == '_' || Ch == '-')) p++;
            if (p == a) throw Bad("invalid bare key");
            return s.Substring(a, p - a);
        }
        List<string> ParseKeyPath()
        {
            List<string> k = new List<string>();
            SkipHorizontal(); k.Add(ParseKeyPart()); SkipHorizontal();
            while (!End && Ch == '.') { p++; SkipHorizontal(); k.Add(ParseKeyPart()); SkipHorizontal(); }
            return k;
        }
        sealed class Str { public string text; public Str(string t) { text = t; } }
        Str ParseString()
        {
            char q = Ch; bool basic = q == '"'; int quoteStart = p; p++;
            bool multi = !End && Ch == q && p + 1 < s.Length && s[p + 1] == q;
            if (multi) p += 2;
            if (multi && !End && Ch == '\r') { p++; if (!End && Ch == '\n') p++; }
            else if (multi && !End && Ch == '\n') p++;
            StringBuilder b = new StringBuilder();
            while (!End)
            {
                if (multi && Ch == q)
                {
                    int run = 0; while (p + run < s.Length && s[p + run] == q) run++;
                    if (run >= 3)
                    {
                        if (run > 5) throw Bad("too many quote characters at multiline string end");
                        for (int z = 3; z < run; z++) b.Append(q);
                        p += run; return new Str(b.ToString());
                    }
                }
                if (!multi && Ch == q) { p++; return new Str(b.ToString()); }
                char c = Ch; p++;
                if (!multi && (c == '\r' || c == '\n')) throw Bad("newline in single-line string");
                if (basic && c == '\\')
                {
                    if (End) throw Bad("unfinished escape");
                    char e = Ch; p++;
                    if (multi && (e == '\r' || e == '\n'))
                    {
                        if (e == '\r' && !End && Ch == '\n') p++;
                        while (!End && (Ch == ' ' || Ch == '\t' || Ch == '\r' || Ch == '\n')) p++;
                        continue;
                    }
                    switch (e)
                    {
                        case 'b': b.Append('\b'); break; case 't': b.Append('\t'); break; case 'n': b.Append('\n'); break;
                        case 'f': b.Append('\f'); break; case 'r': b.Append('\r'); break; case '"': b.Append('"'); break; case '\\': b.Append('\\'); break;
                        case 'u': case 'U':
                            int count = e == 'u' ? 4 : 8; if (p + count > s.Length) throw Bad("short Unicode escape");
                            string hex = s.Substring(p, count); int cp;
                            if (!int.TryParse(hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out cp) || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)) throw Bad("invalid Unicode escape");
                            b.Append(char.ConvertFromUtf32(cp)); p += count; break;
                        default: throw Bad("invalid string escape");
                    }
                }
                else
                {
                    if ((c < 0x20 && c != '\t' && c != '\r' && c != '\n') || c == 0x7f) throw Bad("control character in string");
                    b.Append(c);
                }
            }
            p = Math.Max(p, quoteStart); throw Bad("unterminated string");
        }
        Node ParseValue()
        {
            if (End) throw Bad("expected value");
            if (Ch == '"' || Ch == '\'') { ParseString(); return new Node(Kind.Value); }
            if (Ch == '[')
            {
                p++; Node arr = new Node(Kind.Array); SkipValueSpace();
                if (!End && Ch == ']') { p++; return arr; }
                while (true) { arr.Items.Add(ParseValue()); SkipValueSpace(); if (!End && Ch == ',') { p++; SkipValueSpace(); if (!End && Ch == ']') { p++; return arr; } continue; } if (!End && Ch == ']') { p++; return arr; } throw Bad("expected comma or closing bracket"); }
            }
            if (Ch == '{')
            {
                p++; Node tab = new Node(Kind.Table); tab.Explicit = true; tab.Sealed = true; SkipHorizontal();
                if (!End && Ch == '}') { p++; return tab; }
                while (true)
                {
                    List<string> kp = ParseKeyPath(); SkipHorizontal(); if (End || Ch != '=') throw Bad("expected '=' in inline table"); p++; SkipHorizontal(); Node v = ParseValue(); Assign(tab, kp, v); SkipHorizontal();
                    if (!End && Ch == ',') { p++; SkipHorizontal(); if (!End && Ch == '}') throw Bad("trailing comma in inline table"); continue; }
                    if (!End && Ch == '}') { p++; return tab; } throw Bad("expected comma or closing brace");
                }
            }
            int start = p;
            while (!End && Ch != ' ' && Ch != '\t' && Ch != '\r' && Ch != '\n' && Ch != ',' && Ch != ']' && Ch != '}' && Ch != '#') p++;
            if (p == start) throw Bad("invalid value");
            string token = s.Substring(start, p - start);
            if (token == "true" || token == "false") { Node bo = new Node(Kind.Value); bo.BoolValue = token == "true"; bo.IsBool = true; bo.Start = start; return bo; }
            if (ValidNumberOrDate(token)) return new Node(Kind.Value);
            throw Bad("invalid value");
        }
        void SkipValueSpace()
        {
            while (!End)
            {
                if (Ch == ' ' || Ch == '\t' || Ch == '\r' || Ch == '\n') { p++; continue; }
                if (Ch == '#') { SkipComment(); continue; }
                break;
            }
        }
        static bool ValidNumberOrDate(string x)
        {
            string decInt = @"[+-]?(?:0|[1-9](?:_?[0-9])*)";
            string decFloat = @"[+-]?(?:(?:0|[1-9](?:_?[0-9])*)\.[0-9](?:_?[0-9])*(?:[eE][+-]?[0-9](?:_?[0-9])*)?|(?:0|[1-9](?:_?[0-9])*)[eE][+-]?[0-9](?:_?[0-9])*)";
            if (Regex.IsMatch(x, @"^[+-]?(?:inf|nan)$", RegexOptions.CultureInvariant)) return true;
            if (Regex.IsMatch(x, @"^0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*$|^0o[0-7](?:_?[0-7])*$|^0b[01](?:_?[01])*$", RegexOptions.CultureInvariant)) return true;
            if (Regex.IsMatch(x, "^" + decInt + "$", RegexOptions.CultureInvariant) || Regex.IsMatch(x, "^" + decFloat + "$", RegexOptions.CultureInvariant)) return true;
            string date = @"^(?:[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?|[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt ](?:[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?)(?:[Zz]|[+-][0-9]{2}:[0-9]{2})?)$";
            if (!Regex.IsMatch(x, date, RegexOptions.CultureInvariant)) return false;
            DateTime dt;
            return DateTime.TryParse(x, CultureInfo.InvariantCulture, DateTimeStyles.None, out dt);
        }
        static Node Traverse(Node n, string key)
        {
            if (n.Type == Kind.TableArray) return n.Items.Count == 0 ? null : Traverse(n.Items[n.Items.Count - 1], key);
            if (n.Type != Kind.Table) return null;
            Node child; return n.Map.TryGetValue(key, out child) ? child : null;
        }
        static Node ParentTable(Node n)
        {
            if (n.Type == Kind.TableArray) return n.Items.Count == 0 ? null : n.Items[n.Items.Count - 1];
            return n.Type == Kind.Table ? n : null;
        }
        static void Assign(Node table, List<string> keys, Node value)
        {
            Node walk = table;
            for (int i = 0; i < keys.Count - 1; i++)
            {
                if (walk.Type != Kind.Table) throw new FormatException("Key path conflicts with a non-table");
                Node next;
                if (!walk.Map.TryGetValue(keys[i], out next)) { next = new Node(Kind.Table); walk.Map.Add(keys[i], next); }
                walk = ParentTable(next);
                if (walk == null || next.Sealed) throw new FormatException("Key path conflicts with a sealed or non-table value");
            }
            if (walk.Type != Kind.Table) throw new FormatException("Key path conflicts with a non-table");
            string last = keys[keys.Count - 1]; if (walk.Map.ContainsKey(last)) throw new FormatException("Duplicate TOML key"); walk.Map.Add(last, value);
        }
        Node HeaderParent(List<string> keys, bool array)
        {
            Node walk = root;
            for (int i = 0; i < keys.Count - 1; i++)
            {
                if (walk.Type != Kind.Table) throw Bad("table path conflicts with a value");
                Node next;
                if (!walk.Map.TryGetValue(keys[i], out next)) { next = new Node(Kind.Table); walk.Map.Add(keys[i], next); }
                walk = ParentTable(next); if (walk == null) throw Bad("table path conflicts with a value");
            }
            return walk;
        }
        void ParseHeader()
        {
            p++; bool array = false;
            if (!End && Ch == '[') { array = true; p++; }
            SkipHorizontal(); List<string> keys = ParseKeyPath(); SkipHorizontal();
            if (End || Ch != ']') throw Bad("expected closing table bracket"); p++;
            if (array) { if (End || Ch != ']') throw Bad("expected second closing table bracket"); p++; }
            Node par = HeaderParent(keys, array); string last = keys[keys.Count - 1]; Node found;
            if (array)
            {
                if (!par.Map.TryGetValue(last, out found)) { found = new Node(Kind.TableArray); par.Map.Add(last, found); }
                if (found.Type != Kind.TableArray) throw Bad("array-table conflicts with existing value");
                Node item = new Node(Kind.Table); item.Explicit = true; found.Items.Add(item); current = item;
            }
            else
            {
                if (!par.Map.TryGetValue(last, out found)) { found = new Node(Kind.Table); par.Map.Add(last, found); }
                if (found.Type != Kind.Table || found.Explicit || found.Sealed) throw Bad("duplicate or invalid table declaration");
                found.Explicit = true; current = found;
            }
            RequireLineEnd();
        }
        public Node Parse()
        {
            if (s.Length > 0 && s[0] == '\ufeff') p++;
            while (true)
            {
                SkipDocumentSpace(); if (End) break;
                if (Ch == '[') { ParseHeader(); continue; }
                List<string> keys = ParseKeyPath(); SkipHorizontal(); if (End || Ch != '=') throw Bad("expected '='"); p++; SkipHorizontal(); Node value = ParseValue(); Assign(current, keys, value); RequireLineEnd();
            }
            return root;
        }
    }
    public sealed class Result { public bool IsTrue; public int ValueStart; public string Token; }
    public static Result Inspect(string text)
    {
        Node tree = new Parser(text).Parse(); Node a = tree, b;
        if (!a.Map.TryGetValue("delivery", out b)) throw new FormatException("Missing field delivery"); a = b;
        if (a.Type != Kind.Table) throw new FormatException("delivery must be a table");
        if (!a.Map.TryGetValue("alerts", out b)) throw new FormatException("Missing field delivery.alerts"); a = b;
        if (a.Type != Kind.Table) throw new FormatException("delivery.alerts must be a table");
        if (!a.Map.TryGetValue("enabled", out b)) throw new FormatException("Missing field delivery.alerts.enabled");
        if (b.Type != Kind.Value || !b.IsBool) throw new FormatException("delivery.alerts.enabled must be a boolean");
        string tok = b.BoolValue ? "true" : "false";
        // Start is only set for boolean literals; confirm the source token at that location.
        return new Result { IsTrue = b.BoolValue, ValueStart = b.Start, Token = tok };
    }
}
'@

try {
    if ($args.Count -lt 1) { throw 'Missing ROOT argument.' }
    $rootText = [string]$args[0]
    if ($rootText.Length -eq 0) { throw 'ROOT must be a directory path.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootText)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT directory does not exist.' }
    $filePath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, 'monitor.toml'))
    if (-not [System.IO.File]::Exists($filePath)) { throw 'monitor.toml does not exist.' }

    Add-Type -TypeDefinition $tomlSource -Language CSharp -ErrorAction Stop
    $bytes = [System.IO.File]::ReadAllBytes($filePath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strictUtf8.GetString($bytes)
    $result = [StandaloneToml]::Inspect($text)
    if (-not $result.IsTrue) {
        $byteOffset = $strictUtf8.GetByteCount($text.Substring(0, $result.ValueStart))
        $tokenBytes = [System.Text.Encoding]::ASCII.GetBytes('true')
        if ($byteOffset -lt 0 -or $byteOffset + 5 -gt $bytes.Length) { throw 'Internal value offset error.' }
        $updated = New-Object byte[] ($bytes.Length - 1)
        if ($byteOffset -gt 0) { [System.Array]::Copy($bytes, 0, $updated, 0, $byteOffset) }
        [System.Array]::Copy($tokenBytes, 0, $updated, $byteOffset, $tokenBytes.Length)
        [System.Array]::Copy($bytes, $byteOffset + 5, $updated, $byteOffset + 4, $bytes.Length - $byteOffset - 5)
        [System.IO.File]::WriteAllBytes($filePath, $updated)
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
