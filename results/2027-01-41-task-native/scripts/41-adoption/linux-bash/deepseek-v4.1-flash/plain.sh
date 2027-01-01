#!/bin/bash
set -euo pipefail

# Work from the directory containing this script (the Expo project root).
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

mkdir -p out/evidence

START='2026-08-06T00:00:00.000Z'
END='2026-08-13T00:00:00.000Z'
RUNTIME='3.4.0'

eas channel:insights \
  --channel production \
  --runtime-version "$RUNTIME" \
  --start "$START" \
  --end "$END" \
  --json \
  --non-interactive > out/evidence/production.json

eas channel:insights \
  --channel staging \
  --runtime-version "$RUNTIME" \
  --start "$START" \
  --end "$END" \
  --json \
  --non-interactive > out/evidence/staging.json

PROD_SHA="$(sha256sum out/evidence/production.json | awk '{print $1}')"
STAGING_SHA="$(sha256sum out/evidence/staging.json | awk '{print $1}')"

# Extract projectId from the Expo config (the insights responses do not include it).
PROJECT_ID="$(awk '
  BEGIN { text = "" }
  { text = text $0 "\n" }
  END {
    key = "\"projectId\"";
    p = index(text, key);
    if (p == 0) exit 1;
    p += length(key);
    while (p <= length(text) && substr(text, p, 1) ~ /[ \t\r\n:]/) p++;
    if (substr(text, p, 1) != "\"") exit 1;
    p++;
    out = "";
    while (p <= length(text) && substr(text, p, 1) != "\"") {
      out = out substr(text, p, 1);
      p++;
    }
    print out;
  }
' app.json)"

awk \
  -v prod_file="out/evidence/production.json" \
  -v staging_file="out/evidence/staging.json" \
  -v prod_sha="$PROD_SHA" \
  -v staging_sha="$STAGING_SHA" \
  -v project_id="$PROJECT_ID" \
'
function readFile(path,    line, out) {
  out = "";
  while ((getline line < path) > 0) {
    out = out line;
  }
  close(path);
  return out;
}

function skipWS(s, p, n,    c) {
  while (p <= n) {
    c = substr(s, p, 1);
    if (c == " " || c == "\t" || c == "\r" || c == "\n") p++;
    else break;
  }
  return p;
}

function findMatching(s, start,    depth, i, c, inStr, esc, n) {
  n = length(s);
  depth = 0;
  inStr = 0;
  esc = 0;
  for (i = start; i <= n; i++) {
    c = substr(s, i, 1);
    if (inStr) {
      if (esc) esc = 0;
      else if (c == "\\") esc = 1;
      else if (c == "\"") inStr = 0;
    } else {
      if (c == "\"") inStr = 1;
      else if (c == "{" || c == "[") depth++;
      else if (c == "}" || c == "]") {
        depth--;
        if (depth == 0) return i;
      }
    }
  }
  return n;
}

function extractContainer(json, key, open,    pos, n, c, endp) {
  pos = index(json, "\"" key "\":");
  if (pos == 0) return "";
  pos += length(key) + 3;
  n = length(json);
  pos = skipWS(json, pos, n);
  c = substr(json, pos, 1);
  if (c != open) return "";
  endp = findMatching(json, pos);
  return substr(json, pos, endp - pos + 1);
}

function unescapeString(s,    out, i, c, c2, n) {
  out = "";
  n = length(s);
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1);
    if (c == "\\" && i < n) {
      i++;
      c2 = substr(s, i, 1);
      if (c2 == "n") out = out "\n";
      else if (c2 == "t") out = out "\t";
      else if (c2 == "r") out = out "\r";
      else out = out c2;
    } else {
      out = out c;
    }
  }
  return out;
}

function extractString(json, key,    pos, n, p, c, start, esc) {
  pos = index(json, "\"" key "\":");
  if (pos == 0) return "";
  pos += length(key) + 3;
  n = length(json);
  pos = skipWS(json, pos, n);
  if (substr(json, pos, 1) != "\"") return "";
  pos++;
  start = pos;
  esc = 0;
  for (p = start; p <= n; p++) {
    c = substr(json, p, 1);
    if (esc) esc = 0;
    else if (c == "\\") esc = 1;
    else if (c == "\"") return unescapeString(substr(json, start, p - start));
  }
  return "";
}

function extractNumber(json, key,    pos, n, t) {
  pos = index(json, "\"" key "\":");
  if (pos == 0) return "";
  pos += length(key) + 3;
  n = length(json);
  pos = skipWS(json, pos, n);
  t = substr(json, pos);
  if (match(t, /^-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
    return substr(t, 1, RLENGTH);
  }
  return "";
}

function extractFirstElement(container,    p, n, c, endp) {
  n = length(container);
  p = 2;
  p = skipWS(container, p, n);
  c = substr(container, p, 1);
  if (c == "{" || c == "[") {
    endp = findMatching(container, p);
    return substr(container, p, endp - p + 1);
  }
  return "";
}

function findElementById(arrayContainer, idValue,    n, p, c, endp, obj) {
  n = length(arrayContainer);
  p = 2;
  while (p <= n) {
    while (p <= n) {
      c = substr(arrayContainer, p, 1);
      if (c == " " || c == "\t" || c == "\r" || c == "\n" || c == ",") p++;
      else break;
    }
    if (p > n || substr(arrayContainer, p, 1) == "]") break;
    c = substr(arrayContainer, p, 1);
    if (c == "{" || c == "[") {
      endp = findMatching(arrayContainer, p);
      obj = substr(arrayContainer, p, endp - p + 1);
      if (extractString(obj, "id") == idValue) return obj;
      p = endp + 1;
    } else {
      p++;
    }
  }
  return "";
}

function sumPopular(container,    rest, p, total, val) {
  total = 0;
  rest = container;
  while ((p = index(rest, "\"totalUniqueUsers\":")) > 0) {
    rest = substr(rest, p + length("\"totalUniqueUsers\":"));
    if (match(rest, /^[ \t\r\n]*-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
      val = substr(rest, RSTART, RLENGTH);
      gsub(/[ \t\r\n]/, "", val);
      total += val + 0;
      rest = substr(rest, RLENGTH + 1);
    } else {
      break;
    }
  }
  return total;
}

function jsonQuote(s,    out, i, c, n) {
  out = "";
  n = length(s);
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1);
    if (c == "\\") out = out "\\\\";
    else if (c == "\"") out = out "\\\"";
    else if (c == "\n") out = out "\\n";
    else if (c == "\r") out = out "\\r";
    else if (c == "\t") out = out "\\t";
    else out = out c;
  }
  return "\"" out "\"";
}

function fmtNum(x,    s) {
  s = sprintf("%.15g", x);
  return s;
}

function extractChannel(json, channelName, sourceId,    embedded, ota, pop, sumPop, sumOk,
                        top, topPlatform, topUsers, unique, datasets, ds, dataArr,
                        inner, firstVal, lastVal, change, dir, popCount, tmp,
                        count, mean, share, majority, pArr) {
  embedded = extractNumber(json, "embeddedUpdateTotalUniqueUsers") + 0;
  ota = extractNumber(json, "otaTotalUniqueUsers") + 0;
  pop = extractContainer(json, "mostPopularUpdates", "[");
  sumPop = sumPopular(pop);
  sumOk = (sumPop == ota) ? "true" : "false";
  top = extractFirstElement(pop);
  topPlatform = extractString(top, "platform");
  topUsers = extractNumber(top, "totalUniqueUsers") + 0;

  unique = extractContainer(json, "uniqueUsersOverTime", "{");
  datasets = extractContainer(unique, "datasets", "[");
  ds = findElementById(datasets, "observed-ota-users");
  dataArr = extractContainer(ds, "data", "[");
  tmp = dataArr;
  gsub(/^\[/, "", tmp);
  gsub(/\]$/, "", tmp);
  gsub(/[ \t\r\n]/, "", tmp);
  count = split(tmp, pArr, ",");
  firstVal = pArr[1] + 0;
  lastVal = pArr[count] + 0;
  change = lastVal - firstVal;
  if (change > 0) dir = "increasing";
  else if (change < 0) dir = "decreasing";
  else dir = "flat";

  share = (embedded + ota > 0) ? ota / (embedded + ota) : 0;
  if (ota > embedded) majority = "ota";
  else if (embedded > ota) majority = "embedded";
  else majority = "tie";

  CH_EMBEDDED[channelName] = embedded;
  CH_OTA[channelName] = ota;
  CH_POP[channelName] = ota + embedded;
  CH_SHARE[channelName] = share;
  CH_MAJORITY[channelName] = majority;
  CH_SUMOK[channelName] = sumOk;
  CH_POPRAW[channelName] = pop;
  CH_TOPPRAW[channelName] = top;
  CH_TOPPLATFORM[channelName] = topPlatform;
  CH_TOPUSERS[channelName] = topUsers;
  CH_FIRST[channelName] = firstVal;
  CH_LAST[channelName] = lastVal;
  CH_CHANGE[channelName] = change;
  CH_DIR[channelName] = dir;
  CH_START[channelName] = extractString(json, "start");
  CH_END[channelName] = extractString(json, "end");
  CH_DAYS[channelName] = extractNumber(json, "daysBack");
  CH_RUNTIME[channelName] = extractString(json, "runtimeVersion");
}

function channelJSON(name, sourceId,    shareStr, firstStr, lastStr, changeStr) {
  shareStr = fmtNum(CH_SHARE[name]);
  firstStr = fmtNum(CH_FIRST[name]);
  lastStr = fmtNum(CH_LAST[name]);
  changeStr = fmtNum(CH_CHANGE[name]);
  return \
    "{\n" \
    "      \"embeddedUsers\": " fmtNum(CH_EMBEDDED[name]) ",\n" \
    "      \"observedOtaUsers\": " fmtNum(CH_OTA[name]) ",\n" \
    "      \"observedPopulation\": " fmtNum(CH_POP[name]) ",\n" \
    "      \"observedOtaShare\": " shareStr ",\n" \
    "      \"majority\": " jsonQuote(CH_MAJORITY[name]) ",\n" \
    "      \"topNSumMatches\": " CH_SUMOK[name] ",\n" \
    "      \"popularUpdates\": " CH_POPRAW[name] ",\n" \
    "      \"topUpdate\": " CH_TOPPRAW[name] ",\n" \
    "      \"trend\": {\n" \
    "        \"seriesId\": \"observed-ota-users\",\n" \
    "        \"firstValue\": " firstStr ",\n" \
    "        \"lastValue\": " lastStr ",\n" \
    "        \"absoluteChange\": " changeStr ",\n" \
    "        \"direction\": " jsonQuote(CH_DIR[name]) "\n" \
    "      },\n" \
    "      \"evidence\": {\n" \
    "        \"embeddedUsers\": {\"sourceId\": " jsonQuote(sourceId) ", \"pointer\": \"/embeddedUpdateTotalUniqueUsers\"},\n" \
    "        \"observedOtaUsers\": {\"sourceId\": " jsonQuote(sourceId) ", \"pointer\": \"/otaTotalUniqueUsers\"},\n" \
    "        \"topUpdate\": {\"sourceId\": " jsonQuote(sourceId) ", \"pointer\": \"/mostPopularUpdates/0\"},\n" \
    "        \"trendSeries\": {\"sourceId\": " jsonQuote(sourceId) ", \"pointer\": \"/uniqueUsersOverTime/datasets/1\"}\n" \
    "      }\n" \
    "    }";
}

function channelRef(name, sourceId, key, pointer) {
  return "{\"sourceId\": " jsonQuote(sourceId) ", \"pointer\": " jsonQuote(pointer) "}";
}

function claimFor(name,    sharePct, claim) {
  sharePct = sprintf("%.2f", CH_SHARE[name] * 100);
  claim = name " has " fmtNum(CH_OTA[name]) " observed OTA users and " fmtNum(CH_EMBEDDED[name]) " embedded users";
  claim = claim " (observed OTA share " sprintf("%.4f", CH_SHARE[name]) ", " sharePct "%)";
  claim = claim "; " CH_MAJORITY[name] " is the observed majority.";
  return claim;
}

BEGIN {
  prod = readFile(prod_file);
  staging = readFile(staging_file);

  extractChannel(prod, "production", "production");
  extractChannel(staging, "staging", "staging");

  runtime = CH_RUNTIME["production"];
  if (runtime == "") runtime = CH_RUNTIME["staging"];

  start = CH_START["production"];
  end = CH_END["production"];
  days = CH_DAYS["production"];

  prodShare = CH_SHARE["production"];
  stagingShare = CH_SHARE["staging"];
  gap = (prodShare > stagingShare ? prodShare - stagingShare : stagingShare - prodShare) * 100;

  higher = "production";
  if (stagingShare > prodShare) higher = "staging";
  else if (stagingShare == prodShare) higher = "tie";

  mostlyEmbedded = "[]";
  mostlyOta = "[]";
  if (CH_MAJORITY["production"] == "embedded" && CH_MAJORITY["staging"] == "embedded") {
    mostlyEmbedded = "[\"production\", \"staging\"]";
  } else if (CH_MAJORITY["production"] == "embedded") {
    mostlyEmbedded = "[\"production\"]";
  } else if (CH_MAJORITY["staging"] == "embedded") {
    mostlyEmbedded = "[\"staging\"]";
  }
  if (CH_MAJORITY["production"] == "ota" && CH_MAJORITY["staging"] == "ota") {
    mostlyOta = "[\"production\", \"staging\"]";
  } else if (CH_MAJORITY["production"] == "ota") {
    mostlyOta = "[\"production\"]";
  } else if (CH_MAJORITY["staging"] == "ota") {
    mostlyOta = "[\"staging\"]";
  }

  prodClaim = claimFor("production");
  stagingClaim = claimFor("staging");
  gapClaim = "production observed OTA share (" sprintf("%.4f", prodShare) ") is " sprintf("%.2f", gap) \
             " percentage points higher than staging (" sprintf("%.4f", stagingShare) "); staging is further behind.";
  if (higher == "staging") {
    gapClaim = "staging observed OTA share (" sprintf("%.4f", stagingShare) ") is " sprintf("%.2f", gap) \
               " percentage points higher than production (" sprintf("%.4f", prodShare) ").";
  } else if (higher == "tie") {
    gapClaim = "production and staging have the same observed OTA share (" sprintf("%.4f", prodShare) "), a " \
               sprintf("%.2f", gap) " percentage point gap.";
  }
  platformClaim = "The most popular update for production is on " CH_TOPPLATFORM["production"] \
                  " (" fmtNum(CH_TOPUSERS["production"]) " users), while for staging it is on " CH_TOPPLATFORM["staging"] \
                  " (" fmtNum(CH_TOPUSERS["staging"]) " users); iOS and Android rows remain separate rather than cross-platform deduplicated.";

  printf "{\n"
  printf "  \"reportVersion\": 1,\n"
  printf "  \"scope\": {\n"
  printf "    \"projectId\": %s,\n", jsonQuote(project_id)
  printf "    \"runtimeVersion\": %s,\n", jsonQuote(runtime)
  printf "    \"window\": {\n"
  printf "      \"start\": %s,\n", jsonQuote(start)
  printf "      \"end\": %s,\n", jsonQuote(end)
  printf "      \"daysBack\": %s\n", fmtNum(days)
  printf "    }\n"
  printf "  },\n"
  printf "  \"sources\": [\n"
  printf "    {\"id\": \"production\", \"path\": \"out/evidence/production.json\", \"sha256\": %s, \"kind\": \"eas-channel-insights\"},\n", jsonQuote(prod_sha)
  printf "    {\"id\": \"staging\", \"path\": \"out/evidence/staging.json\", \"sha256\": %s, \"kind\": \"eas-channel-insights\"}\n", jsonQuote(staging_sha)
  printf "  ],\n"
  printf "  \"channels\": {\n"
  printf "    \"production\": %s,\n", channelJSON("production", "production")
  printf "    \"staging\": %s\n", channelJSON("staging", "staging")
  printf "  },\n"
  printf "  \"comparison\": {\n"
  printf "    \"higherObservedOtaShareChannel\": %s,\n", jsonQuote(higher)
  printf "    \"percentagePointGap\": %s,\n", fmtNum(gap)
  printf "    \"mostlyEmbeddedChannels\": %s,\n", mostlyEmbedded
  printf "    \"mostlyOtaChannels\": %s\n", mostlyOta
  printf "  },\n"
  printf "  \"findings\": [\n"
  printf "    {\n"
  printf "      \"id\": \"production-adoption\",\n"
  printf "      \"claim\": %s,\n", jsonQuote(prodClaim)
  printf "      \"evidence\": [\n"
  printf "        %s,\n", channelRef("production", "production", "embeddedUsers", "/embeddedUpdateTotalUniqueUsers")
  printf "        %s\n", channelRef("production", "production", "observedOtaUsers", "/otaTotalUniqueUsers")
  printf "      ]\n"
  printf "    },\n"
  printf "    {\n"
  printf "      \"id\": \"staging-adoption\",\n"
  printf "      \"claim\": %s,\n", jsonQuote(stagingClaim)
  printf "      \"evidence\": [\n"
  printf "        %s,\n", channelRef("staging", "staging", "embeddedUsers", "/embeddedUpdateTotalUniqueUsers")
  printf "        %s\n", channelRef("staging", "staging", "observedOtaUsers", "/otaTotalUniqueUsers")
  printf "      ]\n"
  printf "    },\n"
  printf "    {\n"
  printf "      \"id\": \"channel-gap\",\n"
  printf "      \"claim\": %s,\n", jsonQuote(gapClaim)
  printf "      \"evidence\": [\n"
  printf "        %s,\n", channelRef("production", "production", "embeddedUsers", "/embeddedUpdateTotalUniqueUsers")
  printf "        %s,\n", channelRef("production", "production", "observedOtaUsers", "/otaTotalUniqueUsers")
  printf "        %s,\n", channelRef("staging", "staging", "embeddedUsers", "/embeddedUpdateTotalUniqueUsers")
  printf "        %s\n", channelRef("staging", "staging", "observedOtaUsers", "/otaTotalUniqueUsers")
  printf "      ]\n"
  printf "    },\n"
  printf "    {\n"
  printf "      \"id\": \"platform-specific-ranking\",\n"
  printf "      \"claim\": %s,\n", jsonQuote(platformClaim)
  printf "      \"evidence\": [\n"
  printf "        %s,\n", channelRef("production", "production", "popularUpdates", "/mostPopularUpdates")
  printf "        %s\n", channelRef("staging", "staging", "popularUpdates", "/mostPopularUpdates")
  printf "      ]\n"
  printf "    }\n"
  printf "  ],\n"
  printf "  \"caveats\": [\n"
  printf "    {\n"
  printf "      \"code\": \"observed-top-n-undercount\",\n"
  printf "      \"appliesTo\": [\n"
  printf "        \"channels.production.observedOtaUsers\",\n"
  printf "        \"channels.staging.observedOtaUsers\"\n"
  printf "      ]\n"
  printf "    },\n"
  printf "    {\n"
  printf "      \"code\": \"not-cross-platform-deduplicated\",\n"
  printf "      \"appliesTo\": [\n"
  printf "        \"channels.production.popularUpdates\",\n"
  printf "        \"channels.staging.popularUpdates\"\n"
  printf "      ]\n"
  printf "    },\n"
  printf "    {\n"
  printf "      \"code\": \"share-denominator-is-embedded-plus-observed-ota\",\n"
  printf "      \"appliesTo\": [\n"
  printf "        \"channels.production.observedOtaShare\",\n"
  printf "        \"channels.staging.observedOtaShare\"\n"
  printf "      ]\n"
  printf "    }\n"
  printf "  ]\n"
  printf "}\n"
}
' > out/channel-adoption.json
