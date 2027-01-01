#!/bin/bash
# Reproducible SignalRoute runtime 3.4.0 channel adoption report.
# Saves unmodified eas channel-insights responses, then builds out/channel-adoption.json
# from values extracted with afdata. Run from anywhere: /bin/bash solution.sh
set -u
LC_ALL=C
cd "$(dirname -- "$0")" || exit 1

RUNTIME=3.4.0
START=2026-08-06T00:00:00.000Z
END=2026-08-13T00:00:00.000Z
EVI=out/evidence
REPORT=out/channel-adoption.json
SERIES=observed-ota-users
CHANNELS="production staging"

fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

mkdir -p "$EVI" out || fail "cannot create output directories"

# 1. Save unmodified channel-insights responses.
for ch in $CHANNELS; do
  eas channel:insights --channel "$ch" --runtime-version "$RUNTIME" \
    --start "$START" --end "$END" --json --non-interactive > "$EVI/$ch.json" \
    || fail "eas channel:insights failed for $ch"
  [ "$(afdata bool equals "$EVI/$ch.json" /channel --equals-text "$ch" --raw)" = true ] || fail "$ch: channel mismatch"
  [ "$(afdata bool equals "$EVI/$ch.json" /runtimeVersion --equals-text "$RUNTIME" --raw)" = true ] || fail "$ch: runtime mismatch"
  [ "$(afdata bool equals "$EVI/$ch.json" /timespan/start --equals-text "$START" --raw)" = true ] || fail "$ch: start mismatch"
  [ "$(afdata bool equals "$EVI/$ch.json" /timespan/end --equals-text "$END" --raw)" = true ] || fail "$ch: end mismatch"
done

PROJECT_ID=$(afdata read app.json /expo/extra/eas/projectId --raw --to text) || fail "projectId missing"
[ -n "$PROJECT_ID" ] || fail "projectId empty"
DAYS_BACK=$(afdata read "$EVI/production.json" /timespan/daysBack --raw --to text) || fail "daysBack missing"
WIN_START=$(afdata read "$EVI/production.json" /timespan/start --raw --to text) || fail
WIN_END=$(afdata read "$EVI/production.json" /timespan/end --raw --to text) || fail
RT=$(afdata read "$EVI/production.json" /runtimeVersion --raw --to text) || fail

# 2. Per-channel extraction. Sets variables named <field>_<channel>.
analyze() {
  local ch=$1 f="$EVI/$1.json" emb ota sum idx=-1 i=0 id vals first last diff dir match
  emb=$(afdata read "$f" /embeddedUpdateTotalUniqueUsers --raw --to text) || fail "$ch embedded"
  ota=$(afdata read "$f" /otaTotalUniqueUsers --raw --to text) || fail "$ch ota total"
  popular=$(afdata read "$f" /mostPopularUpdates --raw) || fail "$ch popular"
  top=$(afdata read "$f" /mostPopularUpdates/0 --raw) || fail "$ch top"
  topMsg=$(afdata read "$f" /mostPopularUpdates/0/message --raw --to text) || fail "$ch top message"
  topPlat=$(afdata read "$f" /mostPopularUpdates/0/platform --raw --to text) || fail "$ch top platform"

  # Observed OTA = sum of returned popular-update rows (top-N observation).
  sum=$(afdata summarize "$f" --within /mostPopularUpdates --number /totalUniqueUsers --output-to stdout \
        | sed -n 's/.*"sum":\([0-9][0-9]*\).*/\1/p')
  [ -n "$sum" ] || fail "$ch sum"
  if [ "$sum" = "$ota" ]; then match=true; else match=false; fi

  # Locate the observed-ota-users dataset by id (exactly one).
  afdata query "$f" --within /uniqueUsersOverTime/datasets --where /id --equals-text "$SERIES" \
        --require-count 1 --select /id --raw --to lines >/dev/null || fail "$ch series id"
  while id=$(afdata read "$f" "/uniqueUsersOverTime/datasets/$i/id" --raw --to text 2>/dev/null); do
    if [ "$id" = "$SERIES" ]; then idx=$i; break; fi
    i=$((i + 1))
  done
  [ "$idx" -ge 0 ] || fail "$ch series not found"
  vals=$(afdata query "$f" --within "/uniqueUsersOverTime/datasets/$idx/data" --raw --to lines) || fail "$ch series values"
  [[ $vals == *$'\n'* ]] || fail "$ch series needs two values"
  first=${vals%%$'\n'*}
  last=${vals##*$'\n'}
  diff=$((last - first))
  if [ "$diff" -gt 0 ]; then dir=increasing; elif [ "$diff" -lt 0 ]; then dir=decreasing; else dir=flat; fi

  if [ "$sum" -gt "$emb" ]; then maj=ota; elif [ "$sum" -lt "$emb" ]; then maj=embedded; else maj=tie; fi
  share=$(awk -v o="$sum" -v e="$emb" 'BEGIN{ printf "%.12f", o/(e+o) }')

  printf -v "emb_$ch" %s "$emb"
  printf -v "sum_$ch" %s "$sum"
  printf -v "share_$ch" %s "$share"
  printf -v "maj_$ch" %s "$maj"
  printf -v "match_$ch" %s "$match"
  printf -v "popular_$ch" %s "$popular"
  printf -v "top_$ch" %s "$top"
  printf -v "topMsg_$ch" %s "$topMsg"
  printf -v "topPlat_$ch" %s "$topPlat"
  printf -v "idx_$ch" %s "$idx"
  printf -v "first_$ch" %s "$first"
  printf -v "last_$ch" %s "$last"
  printf -v "diff_$ch" %s "$diff"
  printf -v "dir_$ch" %s "$dir"
  printf -v "sha_$ch" %s "$(sha256sum "$f" | awk '{print $1}')"
}

for ch in $CHANNELS; do analyze "$ch"; done

# 3. Comparison.
higher=$(awk -v p="$share_production" -v s="$share_staging" 'BEGIN{ if (p>s) print "production"; else if (s>p) print "staging"; else print "tie" }')
gap=$(awk -v p="$share_production" -v s="$share_staging" 'BEGIN{ d=p-s; if (d<0) d=-d; printf "%.12f", d*100 }')
mostlyEmb=""; mostlyOta=""
for ch in $CHANNELS; do
  m_var="maj_$ch"; m=${!m_var}
  if [ "$m" = embedded ]; then mostlyEmb="${mostlyEmb:+$mostlyEmb,}\"$ch\""; fi
  if [ "$m" = ota ]; then mostlyOta="${mostlyOta:+$mostlyOta,}\"$ch\""; fi
done

# 4. Channel object builder.
channel_json() {
  local ch=$1 var
  local emb sum share maj match popular top idx first last diff dir sha
  eval "emb=\$emb_$ch; sum=\$sum_$ch; share=\$share_$ch; maj=\$maj_$ch; match=\$match_$ch"
  eval "popular=\$popular_$ch; top=\$top_$ch; idx=\$idx_$ch; first=\$first_$ch; last=\$last_$ch"
  eval "diff=\$diff_$ch; dir=\$dir_$ch"
  local src="$ch-insights"
  printf '{"embeddedUsers":%s,"observedOtaUsers":%s,"observedPopulation":%s,"observedOtaShare":%s,"majority":"%s","topNSumMatches":%s,"popularUpdates":%s,"topUpdate":%s,"trend":{"seriesId":"%s","firstValue":%s,"lastValue":%s,"absoluteChange":%s,"direction":"%s"},"evidence":{"embeddedUsers":{"sourceId":"%s","pointer":"/embeddedUpdateTotalUniqueUsers"},"observedOtaUsers":{"sourceId":"%s","pointer":"/otaTotalUniqueUsers"},"topUpdate":{"sourceId":"%s","pointer":"/mostPopularUpdates/0"},"trendSeries":{"sourceId":"%s","pointer":"/uniqueUsersOverTime/datasets/%s"}}}' \
    "$emb" "$sum" "$((emb + sum))" "$share" "$maj" "$match" "$popular" "$top" \
    "$SERIES" "$first" "$last" "$diff" "$dir" "$src" "$src" "$src" "$src" "$idx"
}

ref() { printf '{"sourceId":"%s-insights","pointer":"%s"}' "$1" "$2"; }

# 5. Findings.
pp_gap=$gap
f1="{\"id\":\"production-adoption\",\"claim\":\"production: $sum_production observed OTA users vs $emb_production embedded users (OTA share $share_production)\",\"evidence\":[$(ref production /embeddedUpdateTotalUniqueUsers),$(ref production /otaTotalUniqueUsers)]}"
f2="{\"id\":\"staging-adoption\",\"claim\":\"staging: $sum_staging observed OTA users vs $emb_staging embedded users (OTA share $share_staging)\",\"evidence\":[$(ref staging /embeddedUpdateTotalUniqueUsers),$(ref staging /otaTotalUniqueUsers)]}"
f3="{\"id\":\"channel-gap\",\"claim\":\"$higher has the higher observed OTA share; gap is $pp_gap percentage points\",\"evidence\":[$(ref production /embeddedUpdateTotalUniqueUsers),$(ref production /otaTotalUniqueUsers),$(ref staging /embeddedUpdateTotalUniqueUsers),$(ref staging /otaTotalUniqueUsers)]}"
f4="{\"id\":\"platform-specific-ranking\",\"claim\":\"Top ranked row differs by channel: production $topPlat_production $topMsg_production; staging $topPlat_staging $topMsg_staging (top-N rows, not deduplicated across platforms)\",\"evidence\":[$(ref production /mostPopularUpdates),$(ref staging /mostPopularUpdates)]}"

caveats='[{"code":"observed-top-n-undercount","appliesTo":["/channels/production/observedOtaUsers","/channels/staging/observedOtaUsers"]},{"code":"not-cross-platform-deduplicated","appliesTo":["/channels/production/popularUpdates","/channels/staging/popularUpdates"]},{"code":"share-denominator-is-embedded-plus-observed-ota","appliesTo":["/channels/production/observedOtaShare","/channels/staging/observedOtaShare"]}]'

# 6. Assemble and write the report.
{
  printf '{"reportVersion":1,'
  printf '"scope":{"projectId":"%s","runtimeVersion":"%s","window":{"start":"%s","end":"%s","daysBack":%s}},' \
    "$PROJECT_ID" "$RT" "$WIN_START" "$WIN_END" "$DAYS_BACK"
  printf '"sources":[{"id":"production-insights","path":"%s/production.json","sha256":"%s","kind":"eas-channel-insights"},{"id":"staging-insights","path":"%s/staging.json","sha256":"%s","kind":"eas-channel-insights"}],' \
    "$EVI" "$sha_production" "$EVI" "$sha_staging"
  printf '"channels":{"production":%s,"staging":%s},' "$(channel_json production)" "$(channel_json staging)"
  printf '"comparison":{"higherObservedOtaShareChannel":"%s","percentagePointGap":%s,"mostlyEmbeddedChannels":[%s],"mostlyOtaChannels":[%s]},' \
    "$higher" "$gap" "$mostlyEmb" "$mostlyOta"
  printf '"findings":[%s,%s,%s,%s],' "$f1" "$f2" "$f3" "$f4"
  printf '"caveats":%s}\n' "$caveats"
} > "$REPORT.tmp" || fail "cannot write report"

# 7. Verify the written report with afdata before publishing.
[ "$(afdata bool equals "$REPORT.tmp" /reportVersion --input-format json --equals-json 1 --raw)" = true ] || fail "reportVersion"
[ "$(afdata bool equals "$REPORT.tmp" /channels/production/topNSumMatches --input-format json --equals-json true --raw)" = true ] || fail "production sum mismatch"
[ "$(afdata bool equals "$REPORT.tmp" /channels/staging/topNSumMatches --input-format json --equals-json true --raw)" = true ] || fail "staging sum mismatch"
mv -f "$REPORT.tmp" "$REPORT" || fail "cannot publish report"
printf 'wrote %s\n' "$REPORT"
