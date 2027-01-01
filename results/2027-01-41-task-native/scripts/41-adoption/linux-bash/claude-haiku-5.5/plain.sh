#!/bin/bash
# Compare SignalRoute runtime 3.4.0 channel adoption (production vs staging).
# Produces out/evidence/{production,staging}.json and out/channel-adoption.json.
set -euo pipefail
LC_ALL=C

script_dir=${BASH_SOURCE[0]%/*}
[[ $script_dir != "${BASH_SOURCE[0]}" ]] || script_dir=.
cd -- "$script_dir"

START='2026-08-06T00:00:00.000Z'
END='2026-08-13T00:00:00.000Z'
RUNTIME='3.4.0'
EVID='out/evidence'
REPORT='out/channel-adoption.json'
CHANNELS=(production staging)

declare -gA BLK=() EMB=() OTA=() POP=() MAJ=() SHR=() TOPPLAT=()

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Streaming JSON parser (awk). Emits: "#<pointer>\t<type>\t<compact raw JSON>"
# for every node. Pointers are RFC 6901 (~0, ~1 escapes). Exits 1 on bad JSON.
read -r -d '' FLAT_AWK <<'AWK' || true
function skipws(   c) {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == " " || c == "\t" || c == "\r" || c == "\n") p++
    else break
  }
}
function emit(ptr, t, v) { print "#" ptr "\t" t "\t" v }
function err(msg) { print "json error: " msg " at " p > "/dev/stderr"; exit 1 }
function pstr(   st, c, raw) {
  st = p; p++
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\\") p += 2
    else if (c == "\"") break
    else p++
  }
  if (p > n) err("unterminated string")
  raw = substr(s, st, p - st + 1)
  p++
  return raw
}
function unesc(k) {
  gsub(/\\\//, "/", k); gsub(/\\"/, "\"", k); gsub(/\\\\/, "\\", k)
  return k
}
function esc(k) { gsub(/~/, "~0", k); gsub(/\//, "~1", k); return k }
function pval(ptr,   c, res, raw, key, child, first, idx, st, t) {
  skipws()
  c = substr(s, p, 1)
  if (c == "{") {
    p++; res = "{"; first = 1
    skipws()
    if (substr(s, p, 1) == "}") { p++ }
    else {
      for (;;) {
        skipws()
        if (substr(s, p, 1) != "\"") err("expected key")
        raw = pstr()
        key = unesc(substr(raw, 2, length(raw) - 2))
        skipws()
        if (substr(s, p, 1) != ":") err("expected colon")
        p++
        child = pval(ptr "/" esc(key))
        if (!first) res = res ","
        res = res raw ":" child
        first = 0
        skipws()
        c = substr(s, p, 1); p++
        if (c == "}") break
        if (c != ",") err("expected , or }")
      }
    }
    res = res "}"
    emit(ptr, "object", res)
    return res
  }
  if (c == "[") {
    p++; res = "["; first = 1; idx = 0
    skipws()
    if (substr(s, p, 1) == "]") { p++ }
    else {
      for (;;) {
        child = pval(ptr "/" idx)
        if (!first) res = res ","
        res = res child
        first = 0; idx++
        skipws()
        c = substr(s, p, 1); p++
        if (c == "]") break
        if (c != ",") err("expected , or ]")
      }
    }
    res = res "]"
    emit(ptr, "array", res)
    return res
  }
  if (c == "\"") {
    raw = pstr()
    emit(ptr, "string", raw)
    return raw
  }
  st = p
  while (p <= n) {
    c = substr(s, p, 1)
    if (index(",]} \t\r\n", c)) break
    p++
  }
  raw = substr(s, st, p - st)
  if (raw == "") err("empty value")
  if (raw ~ /^-?[0-9]/) t = "number"
  else if (raw == "true" || raw == "false") t = "boolean"
  else if (raw == "null") t = "null"
  else err("bad literal " raw)
  emit(ptr, t, raw)
  return raw
}
{ s = s $0 "\n" }
END {
  n = length(s); p = 1
  skipws()
  if (substr(s, p, 1) != "{") err("root must be an object")
  pval("")
  skipws()
  if (p <= n) err("trailing data")
}
AWK

# flatten NAME FILE: fills associative arrays NAME_T (types) and NAME_V (raw values).
flatten() {
  local name=$1 file=$2 ptr typ val tmp
  declare -gA "${name}_T=()" "${name}_V=()"
  local -n _T="${name}_T"
  local -n _V="${name}_V"
  tmp=$(mktemp)
  if ! awk "$FLAT_AWK" "$file" > "$tmp"; then
    rm -f "$tmp"; die "cannot parse JSON: $file"
  fi
  while IFS=$'\t' read -r ptr typ val; do
    ptr=${ptr#\#}
    _T["#$ptr"]=$typ
    _V["#$ptr"]=$val
  done < "$tmp"
  rm -f "$tmp"
}

has() { local -n _h="${1}_V"; [[ -n ${_h["#$2"]+x} ]]; }
getv() {
  local -n _g="${1}_V"
  [[ -n ${_g["#$2"]+x} ]] || die "missing $2 in $1 response"
  printf '%s' "${_g["#$2"]}"
}
gtype() { local -n _t="${1}_T"; printf '%s' "${_t["#$2"]:-}"; }
isint() { [[ $1 =~ ^-?[0-9]+$ ]]; }
unquote() { local s=$1; s=${s#\"}; s=${s%\"}; printf '%s' "$s"; }
jstr() { local s=$1; s=${s//\\/\\\\}; s=${s//\"/\\\"}; printf '"%s"' "$s"; }
ref() { printf '{"sourceId":%s,"pointer":%s}' "$(jstr "$1")" "$(jstr "$2")"; }

build_channel() {
  local c=$1 E O P majority i=0 tu sum=0 k m idx=-1 first last absd dir topsum
  local -a rows=()
  E=$(getv "$c" /embeddedUpdateTotalUniqueUsers)
  O=$(getv "$c" /otaTotalUniqueUsers)
  isint "$E" && isint "$O" || die "non-integer user counts in $c"
  P=$((E + O))
  (( P > 0 )) || die "empty population in $c"

  while has "$c" "/mostPopularUpdates/$i"; do
    [[ $(gtype "$c" "/mostPopularUpdates/$i") == object ]] || die "popular row $i in $c is not an object"
    tu=$(getv "$c" "/mostPopularUpdates/$i/totalUniqueUsers")
    isint "$tu" || die "non-integer totalUniqueUsers in $c row $i"
    sum=$((sum + tu))
    rows+=("$(getv "$c" "/mostPopularUpdates/$i")")
    i=$((i + 1))
  done
  (( i > 0 )) || die "no mostPopularUpdates rows in $c"
  topsum=false
  if (( sum == O )); then topsum=true; fi

  local share
  share=$(awk -v o="$O" -v p="$P" 'BEGIN{printf "%.15g", o/p}')
  if (( O > E )); then majority=ota
  elif (( E > O )); then majority=embedded
  else majority=tie; fi

  k=0
  while has "$c" "/uniqueUsersOverTime/datasets/$k"; do
    if [[ $(getv "$c" "/uniqueUsersOverTime/datasets/$k/id") == '"observed-ota-users"' ]]; then
      idx=$k; break
    fi
    k=$((k + 1))
  done
  (( idx >= 0 )) || die "no observed-ota-users dataset in $c"
  m=0
  while has "$c" "/uniqueUsersOverTime/datasets/$idx/data/$m"; do m=$((m + 1)); done
  (( m > 0 )) || die "empty observed-ota-users series in $c"
  first=$(getv "$c" "/uniqueUsersOverTime/datasets/$idx/data/0")
  last=$(getv "$c" "/uniqueUsersOverTime/datasets/$idx/data/$((m - 1))")
  isint "$first" && isint "$last" || die "non-integer trend values in $c"
  absd=$((last - first))
  if (( absd > 0 )); then dir=increasing
  elif (( absd < 0 )); then dir=decreasing
  else dir=flat; fi

  local popJ topJ
  popJ=$(IFS=,; printf '%s' "${rows[*]}")
  topJ=${rows[0]}

  EMB[$c]=$E; OTA[$c]=$O; POP[$c]=$P; MAJ[$c]=$majority; SHR[$c]=$share
  TOPPLAT[$c]=$(unquote "$(getv "$c" /mostPopularUpdates/0/platform)")

  BLK[$c]=$(printf '{"embeddedUsers":%s,"observedOtaUsers":%s,"observedPopulation":%s,"observedOtaShare":%s,"majority":"%s","topNSumMatches":%s,"popularUpdates":[%s],"topUpdate":%s,"trend":{"seriesId":"observed-ota-users","firstValue":%s,"lastValue":%s,"absoluteChange":%s,"direction":"%s"},"evidence":{"embeddedUsers":%s,"observedOtaUsers":%s,"topUpdate":%s,"trendSeries":%s}}' \
    "$E" "$O" "$P" "$share" "$majority" "$topsum" "$popJ" "$topJ" \
    "$first" "$last" "$absd" "$dir" \
    "$(ref "$c" /embeddedUpdateTotalUniqueUsers)" \
    "$(ref "$c" /otaTotalUniqueUsers)" \
    "$(ref "$c" /mostPopularUpdates/0)" \
    "$(ref "$c" "/uniqueUsersOverTime/datasets/$idx")")
}

# ---- 1. Save unmodified EAS responses -------------------------------------
mkdir -p "$EVID"
for c in "${CHANNELS[@]}"; do
  tmp="$EVID/$c.json.tmp"
  eas channel:insights --channel "$c" --runtime-version "$RUNTIME" \
    --start "$START" --end "$END" --json --non-interactive > "$tmp" \
    || { rm -f "$tmp"; die "eas channel:insights failed for $c"; }
  mv -f "$tmp" "$EVID/$c.json"
done

# ---- 2. Parse inputs --------------------------------------------------------
flatten app app.json
[[ $(gtype app /expo/extra/eas/projectId) == string ]] || die "projectId missing from app.json"
PROJECT_ID=$(getv app /expo/extra/eas/projectId)

for c in "${CHANNELS[@]}"; do
  flatten "$c" "$EVID/$c.json"
  [[ $(getv "$c" /channel) == "\"$c\"" ]] || die "response channel mismatch for $c"
  [[ $(getv "$c" /runtimeVersion) == "\"$RUNTIME\"" ]] || die "runtime mismatch for $c"
  [[ $(getv "$c" /timespan/start) == "\"$START\"" ]] || die "window start mismatch for $c"
  [[ $(getv "$c" /timespan/end) == "\"$END\"" ]] || die "window end mismatch for $c"
done
DAYS=$(getv production /timespan/daysBack)
isint "$DAYS" || die "daysBack not an integer"
[[ $(getv staging /timespan/daysBack) == "$DAYS" ]] || die "daysBack differs between channels"

# ---- 3. Per-channel metrics -------------------------------------------------
for c in "${CHANNELS[@]}"; do build_channel "$c"; done
P_=production; S_=staging

# Exact cross-multiplied share comparison.
diff=$(( OTA[$P_] * POP[$S_] - OTA[$S_] * POP[$P_] ))
if (( diff > 0 )); then higher="\"$P_\""
elif (( diff < 0 )); then higher="\"$S_\""
else higher=null; fi

gap=$(awk -v op="${OTA[$P_]}" -v pp="${POP[$P_]}" -v os="${OTA[$S_]}" -v ps="${POP[$S_]}" \
  'BEGIN{d=op/pp-os/ps; if(d<0)d=-d; printf "%.15g", d*100}')

mostly_emb=(); mostly_ota=()
for c in "${CHANNELS[@]}"; do
  case ${MAJ[$c]} in
    embedded) mostly_emb+=("\"$c\"") ;;
    ota) mostly_ota+=("\"$c\"") ;;
  esac
done
join() { local IFS=,; printf '%s' "$*"; }
EMB_LIST=$(join "${mostly_emb[@]+"${mostly_emb[@]}"}")
OTA_LIST=$(join "${mostly_ota[@]+"${mostly_ota[@]}"}")

# ---- 4. Sources -------------------------------------------------------------
src_entry() {
  local c=$1 sha
  sha=$(sha256sum "$EVID/$c.json" | awk '{print $1}')
  printf '{"id":%s,"path":%s,"sha256":%s,"kind":"eas-channel-insights"}' \
    "$(jstr "$c")" "$(jstr "$EVID/$c.json")" "$(jstr "$sha")"
}
SOURCES="$(src_entry $P_),$(src_entry $S_)"

# ---- 5. Findings & caveats --------------------------------------------------
f_prod=$(printf 'Production has %s embedded and %s observed OTA unique users (observed OTA share %s, majority %s).' \
  "${EMB[$P_]}" "${OTA[$P_]}" "${SHR[$P_]}" "${MAJ[$P_]}")
f_stg=$(printf 'Staging has %s embedded and %s observed OTA unique users (observed OTA share %s, majority %s).' \
  "${EMB[$S_]}" "${OTA[$S_]}" "${SHR[$S_]}" "${MAJ[$S_]}")
if (( diff > 0 )); then ahead=production
elif (( diff < 0 )); then ahead=staging
else ahead=neither; fi
f_gap=$(printf 'Observed OTA share gap is %s percentage points; %s is further along.' "$gap" "$ahead")
f_plat=$(printf 'Top popular-update rows are per platform: production top row is %s, staging top row is %s; rows are not deduplicated across platforms.' \
  "${TOPPLAT[$P_]}" "${TOPPLAT[$S_]}")

FINDINGS=$(printf '[{"id":"production-adoption","claim":%s,"evidence":[%s,%s]},{"id":"staging-adoption","claim":%s,"evidence":[%s,%s]},{"id":"channel-gap","claim":%s,"evidence":[%s,%s,%s,%s]},{"id":"platform-specific-ranking","claim":%s,"evidence":[%s,%s]}]' \
  "$(jstr "$f_prod")" \
  "$(ref $P_ /embeddedUpdateTotalUniqueUsers)" "$(ref $P_ /otaTotalUniqueUsers)" \
  "$(jstr "$f_stg")" \
  "$(ref $S_ /embeddedUpdateTotalUniqueUsers)" "$(ref $S_ /otaTotalUniqueUsers)" \
  "$(jstr "$f_gap")" \
  "$(ref $P_ /embeddedUpdateTotalUniqueUsers)" "$(ref $P_ /otaTotalUniqueUsers)" \
  "$(ref $S_ /embeddedUpdateTotalUniqueUsers)" "$(ref $S_ /otaTotalUniqueUsers)" \
  "$(jstr "$f_plat")" \
  "$(ref $P_ /mostPopularUpdates)" "$(ref $S_ /mostPopularUpdates)")

CAVEATS='[{"code":"observed-top-n-undercount","appliesTo":["channels.production.observedOtaUsers","channels.staging.observedOtaUsers"]},{"code":"not-cross-platform-deduplicated","appliesTo":["channels.production.popularUpdates","channels.staging.popularUpdates"]},{"code":"share-denominator-is-embedded-plus-observed-ota","appliesTo":["channels.production.observedOtaShare","channels.staging.observedOtaShare"]}]'

# ---- 6. Assemble and validate report ---------------------------------------
REPORT_TMP="$REPORT.tmp"
printf '{"reportVersion":1,"scope":{"projectId":%s,"runtimeVersion":%s,"window":{"start":%s,"end":%s,"daysBack":%s}},"sources":[%s],"channels":{"production":%s,"staging":%s},"comparison":{"higherObservedOtaShareChannel":%s,"percentagePointGap":%s,"mostlyEmbeddedChannels":[%s],"mostlyOtaChannels":[%s]},"findings":%s,"caveats":%s}\n' \
  "$PROJECT_ID" "$(jstr "$RUNTIME")" "$(jstr "$START")" "$(jstr "$END")" "$DAYS" \
  "$SOURCES" "${BLK[$P_]}" "${BLK[$S_]}" \
  "$higher" "$gap" "$EMB_LIST" "$OTA_LIST" \
  "$FINDINGS" "$CAVEATS" > "$REPORT_TMP"

# The report must itself be well-formed JSON.
flatten report "$REPORT_TMP"
mv -f "$REPORT_TMP" "$REPORT"
printf 'wrote %s and %s/{production,staging}.json\n' "$REPORT" "$EVID"
