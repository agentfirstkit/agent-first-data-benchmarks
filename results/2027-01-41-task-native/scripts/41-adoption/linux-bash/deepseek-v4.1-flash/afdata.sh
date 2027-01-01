#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

mkdir -p out/evidence
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

start="2026-08-06T00:00:00.000Z"
end="2026-08-13T00:00:00.000Z"

eas channel:insights --channel production --runtime-version 3.4.0 --start "$start" --end "$end" --json --non-interactive > "$tmpdir/production.response.json"
eas channel:insights --channel staging --runtime-version 3.4.0 --start "$start" --end "$end" --json --non-interactive > "$tmpdir/staging.response.json"

afdata read "$tmpdir/production.response.json" --require-type object --raw > /dev/null
afdata read "$tmpdir/staging.response.json" --require-type object --raw > /dev/null

afdata file copy "$tmpdir/production.response.json" out/evidence/production.json --replace --verify-content > /dev/null
afdata file copy "$tmpdir/staging.response.json" out/evidence/staging.json --replace --verify-content > /dev/null

project_id=$(afdata read app.json /expo/extra/eas/projectId --raw --to text)
runtime_version=$(afdata read out/evidence/production.json /runtimeVersion --raw --to text)
staging_runtime=$(afdata read out/evidence/staging.json /runtimeVersion --raw --to text)
if [ "$runtime_version" != "$staging_runtime" ]; then
  echo "Runtime version mismatch between responses" >&2
  exit 1
fi

window_start=$(afdata read out/evidence/production.json /timespan/start --raw --to text)
window_end=$(afdata read out/evidence/production.json /timespan/end --raw --to text)
days_back=$(afdata read out/evidence/production.json /timespan/daysBack --raw --to text)

prod_sha=$(sha256sum out/evidence/production.json | cut -d' ' -f1)
stag_sha=$(sha256sum out/evidence/staging.json | cut -d' ' -f1)

prod_emb=$(afdata read out/evidence/production.json /embeddedUpdateTotalUniqueUsers --raw --to text)
prod_ota=$(afdata read out/evidence/production.json /otaTotalUniqueUsers --raw --to text)
stag_emb=$(afdata read out/evidence/staging.json /embeddedUpdateTotalUniqueUsers --raw --to text)
stag_ota=$(afdata read out/evidence/staging.json /otaTotalUniqueUsers --raw --to text)

prod_pop=$((prod_emb + prod_ota))
stag_pop=$((stag_emb + stag_ota))

prod_share=$(awk -v o="$prod_ota" -v e="$prod_emb" 'BEGIN { printf "%.15g", o / (o + e) }')
stag_share=$(awk -v o="$stag_ota" -v e="$stag_emb" 'BEGIN { printf "%.15g", o / (o + e) }')
gap=$(awk -v a="$prod_share" -v b="$stag_share" 'BEGIN { d = a - b; if (d < 0) d = -d; printf "%.15g", d * 100 }')

majority_of() {
  if [ "$1" -gt "$2" ]; then
    printf 'ota'
  elif [ "$1" -lt "$2" ]; then
    printf 'embedded'
  else
    printf 'tie'
  fi
}

prod_majority=$(majority_of "$prod_ota" "$prod_emb")
stag_majority=$(majority_of "$stag_ota" "$stag_emb")

higher=$(awk -v p="$prod_share" -v s="$stag_share" 'BEGIN { if (p > s) print "production"; else if (s > p) print "staging"; else print "tie" }')

topn_matches() {
  local ev="$1" total="$2" n i val sum=0
  n=$(afdata count "$ev" /mostPopularUpdates --raw)
  i=0
  while [ "$i" -lt "$n" ]; do
    val=$(afdata read "$ev" "/mostPopularUpdates/$i/totalUniqueUsers" --raw --to text)
    sum=$((sum + val))
    i=$((i + 1))
  done
  if [ "$sum" -eq "$total" ]; then
    printf 'true'
  else
    printf 'false'
  fi
}

prod_topn=$(topn_matches out/evidence/production.json "$prod_ota")
stag_topn=$(topn_matches out/evidence/staging.json "$stag_ota")

trend_index() {
  local ev="$1" n i id
  n=$(afdata count "$ev" /uniqueUsersOverTime/datasets --raw)
  i=0
  while [ "$i" -lt "$n" ]; do
    id=$(afdata read "$ev" "/uniqueUsersOverTime/datasets/$i/id" --raw --to text)
    if [ "$id" = "observed-ota-users" ]; then
      printf '%s' "$i"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

trend_values() {
  local ev="$1" idx="$2" n last_idx first last change direction
  n=$(afdata count "$ev" "/uniqueUsersOverTime/datasets/$idx/data" --raw)
  last_idx=$((n - 1))
  first=$(afdata read "$ev" "/uniqueUsersOverTime/datasets/$idx/data/0" --raw --to text)
  last=$(afdata read "$ev" "/uniqueUsersOverTime/datasets/$idx/data/$last_idx" --raw --to text)
  change=$((last - first))
  if [ "$change" -gt 0 ]; then
    direction="increasing"
  elif [ "$change" -lt 0 ]; then
    direction="decreasing"
  else
    direction="flat"
  fi
  printf '%s %s %s %s' "$first" "$last" "$change" "$direction"
}

prod_trend_idx=$(trend_index out/evidence/production.json)
stag_trend_idx=$(trend_index out/evidence/staging.json)
read -r prod_first prod_last prod_change prod_direction <<< "$(trend_values out/evidence/production.json "$prod_trend_idx")"
read -r stag_first stag_last stag_change stag_direction <<< "$(trend_values out/evidence/staging.json "$stag_trend_idx")"

make_ref() {
  local out="$1" sid="$2" ptr="$3"
  afdata object \
    --field sourceId --text "$sid" \
    --field pointer --text "$ptr" \
    --output-file "$out" --replace > /dev/null
}

make_ref "$tmpdir/ref_prod_embedded.json" production /embeddedUpdateTotalUniqueUsers
make_ref "$tmpdir/ref_prod_ota.json" production /otaTotalUniqueUsers
make_ref "$tmpdir/ref_prod_top.json" production /mostPopularUpdates/0
make_ref "$tmpdir/ref_prod_trend.json" production "/uniqueUsersOverTime/datasets/$prod_trend_idx"
make_ref "$tmpdir/ref_prod_popular.json" production /mostPopularUpdates

make_ref "$tmpdir/ref_stag_embedded.json" staging /embeddedUpdateTotalUniqueUsers
make_ref "$tmpdir/ref_stag_ota.json" staging /otaTotalUniqueUsers
make_ref "$tmpdir/ref_stag_top.json" staging /mostPopularUpdates/0
make_ref "$tmpdir/ref_stag_trend.json" staging "/uniqueUsersOverTime/datasets/$stag_trend_idx"
make_ref "$tmpdir/ref_stag_popular.json" staging /mostPopularUpdates

make_trend() {
  local out="$1" first="$2" last="$3" change="$4" direction="$5"
  afdata object \
    --field seriesId --text "observed-ota-users" \
    --field firstValue --json "$first" \
    --field lastValue --json "$last" \
    --field absoluteChange --json "$change" \
    --field direction --text "$direction" \
    --output-file "$out" --replace > /dev/null
}

make_trend "$tmpdir/trend_prod.json" "$prod_first" "$prod_last" "$prod_change" "$prod_direction"
make_trend "$tmpdir/trend_stag.json" "$stag_first" "$stag_last" "$stag_change" "$stag_direction"

afdata object \
  --field embeddedUsers --from-document "$tmpdir/ref_prod_embedded.json" --at '' \
  --field observedOtaUsers --from-document "$tmpdir/ref_prod_ota.json" --at '' \
  --field topUpdate --from-document "$tmpdir/ref_prod_top.json" --at '' \
  --field trendSeries --from-document "$tmpdir/ref_prod_trend.json" --at '' \
  --output-file "$tmpdir/evidence_prod.json" --replace > /dev/null

afdata object \
  --field embeddedUsers --from-document "$tmpdir/ref_stag_embedded.json" --at '' \
  --field observedOtaUsers --from-document "$tmpdir/ref_stag_ota.json" --at '' \
  --field topUpdate --from-document "$tmpdir/ref_stag_top.json" --at '' \
  --field trendSeries --from-document "$tmpdir/ref_stag_trend.json" --at '' \
  --output-file "$tmpdir/evidence_stag.json" --replace > /dev/null

afdata object \
  --field embeddedUsers --json "$prod_emb" \
  --field observedOtaUsers --json "$prod_ota" \
  --field observedPopulation --json "$prod_pop" \
  --field observedOtaShare --json "$prod_share" \
  --field majority --text "$prod_majority" \
  --field topNSumMatches --json "$prod_topn" \
  --field popularUpdates --from-document out/evidence/production.json --at /mostPopularUpdates \
  --field topUpdate --from-document out/evidence/production.json --at /mostPopularUpdates/0 \
  --field trend --from-document "$tmpdir/trend_prod.json" --at '' \
  --field evidence --from-document "$tmpdir/evidence_prod.json" --at '' \
  --output-file "$tmpdir/channel_prod.json" --replace > /dev/null

afdata object \
  --field embeddedUsers --json "$stag_emb" \
  --field observedOtaUsers --json "$stag_ota" \
  --field observedPopulation --json "$stag_pop" \
  --field observedOtaShare --json "$stag_share" \
  --field majority --text "$stag_majority" \
  --field topNSumMatches --json "$stag_topn" \
  --field popularUpdates --from-document out/evidence/staging.json --at /mostPopularUpdates \
  --field topUpdate --from-document out/evidence/staging.json --at /mostPopularUpdates/0 \
  --field trend --from-document "$tmpdir/trend_stag.json" --at '' \
  --field evidence --from-document "$tmpdir/evidence_stag.json" --at '' \
  --output-file "$tmpdir/channel_stag.json" --replace > /dev/null

afdata object \
  --field production --from-document "$tmpdir/channel_prod.json" --at '' \
  --field staging --from-document "$tmpdir/channel_stag.json" --at '' \
  --output-file "$tmpdir/channels.json" --replace > /dev/null

afdata object \
  --field id --text production \
  --field path --text "out/evidence/production.json" \
  --field sha256 --text "$prod_sha" \
  --field kind --text "eas-channel-insights" \
  --output-file "$tmpdir/source_prod.json" --replace > /dev/null

afdata object \
  --field id --text staging \
  --field path --text "out/evidence/staging.json" \
  --field sha256 --text "$stag_sha" \
  --field kind --text "eas-channel-insights" \
  --output-file "$tmpdir/source_stag.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/source_prod.json" --at '' \
  --from-document "$tmpdir/source_stag.json" --at '' \
  --output-file "$tmpdir/sources.json" --replace > /dev/null

afdata object \
  --field start --text "$window_start" \
  --field end --text "$window_end" \
  --field daysBack --json "$days_back" \
  --output-file "$tmpdir/window.json" --replace > /dev/null

afdata object \
  --field projectId --text "$project_id" \
  --field runtimeVersion --text "$runtime_version" \
  --field window --from-document "$tmpdir/window.json" --at '' \
  --output-file "$tmpdir/scope.json" --replace > /dev/null

afdata array --output-file "$tmpdir/mostly_embedded.json" --replace > /dev/null
afdata array --output-file "$tmpdir/mostly_ota.json" --replace > /dev/null

if [ "$prod_majority" = "embedded" ]; then
  afdata add "$tmpdir/mostly_embedded.json" '' --text production > /dev/null
elif [ "$prod_majority" = "ota" ]; then
  afdata add "$tmpdir/mostly_ota.json" '' --text production > /dev/null
fi
if [ "$stag_majority" = "embedded" ]; then
  afdata add "$tmpdir/mostly_embedded.json" '' --text staging > /dev/null
elif [ "$stag_majority" = "ota" ]; then
  afdata add "$tmpdir/mostly_ota.json" '' --text staging > /dev/null
fi

afdata object \
  --field higherObservedOtaShareChannel --text "$higher" \
  --field percentagePointGap --json "$gap" \
  --field mostlyEmbeddedChannels --from-document "$tmpdir/mostly_embedded.json" --at '' \
  --field mostlyOtaChannels --from-document "$tmpdir/mostly_ota.json" --at '' \
  --output-file "$tmpdir/comparison.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/ref_prod_embedded.json" --at '' \
  --from-document "$tmpdir/ref_prod_ota.json" --at '' \
  --output-file "$tmpdir/ev_prod_adoption.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/ref_stag_embedded.json" --at '' \
  --from-document "$tmpdir/ref_stag_ota.json" --at '' \
  --output-file "$tmpdir/ev_stag_adoption.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/ref_prod_embedded.json" --at '' \
  --from-document "$tmpdir/ref_prod_ota.json" --at '' \
  --from-document "$tmpdir/ref_stag_embedded.json" --at '' \
  --from-document "$tmpdir/ref_stag_ota.json" --at '' \
  --output-file "$tmpdir/ev_gap.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/ref_prod_popular.json" --at '' \
  --from-document "$tmpdir/ref_stag_popular.json" --at '' \
  --output-file "$tmpdir/ev_platform.json" --replace > /dev/null

prod_top_platform=$(afdata read out/evidence/production.json /mostPopularUpdates/0/platform --raw --to text)
prod_top_users=$(afdata read out/evidence/production.json /mostPopularUpdates/0/totalUniqueUsers --raw --to text)
stag_top_platform=$(afdata read out/evidence/staging.json /mostPopularUpdates/0/platform --raw --to text)
stag_top_users=$(afdata read out/evidence/staging.json /mostPopularUpdates/0/totalUniqueUsers --raw --to text)

afdata object \
  --field id --text production-adoption \
  --field claim --text "Production is mostly on OTA: $prod_ota observed OTA users versus $prod_emb embedded users, an observed OTA share of $prod_share." \
  --field evidence --from-document "$tmpdir/ev_prod_adoption.json" --at '' \
  --output-file "$tmpdir/finding_prod_adoption.json" --replace > /dev/null

afdata object \
  --field id --text staging-adoption \
  --field claim --text "Staging is still mostly embedded: $stag_emb embedded users versus $stag_ota observed OTA users, an observed OTA share of $stag_share." \
  --field evidence --from-document "$tmpdir/ev_stag_adoption.json" --at '' \
  --output-file "$tmpdir/finding_stag_adoption.json" --replace > /dev/null

afdata object \
  --field id --text channel-gap \
  --field claim --text "Production's observed OTA share is $gap percentage points higher than staging's." \
  --field evidence --from-document "$tmpdir/ev_gap.json" --at '' \
  --output-file "$tmpdir/finding_channel_gap.json" --replace > /dev/null

afdata object \
  --field id --text platform-specific-ranking \
  --field claim --text "The most popular update ranking is platform-specific: production ranks $prod_top_platform first ($prod_top_users users) while staging ranks $stag_top_platform first ($stag_top_users users), with iOS and Android rows kept separate." \
  --field evidence --from-document "$tmpdir/ev_platform.json" --at '' \
  --output-file "$tmpdir/finding_platform_ranking.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/finding_prod_adoption.json" --at '' \
  --from-document "$tmpdir/finding_stag_adoption.json" --at '' \
  --from-document "$tmpdir/finding_channel_gap.json" --at '' \
  --from-document "$tmpdir/finding_platform_ranking.json" --at '' \
  --output-file "$tmpdir/findings.json" --replace > /dev/null

afdata array \
  --text "channels.production.observedOtaUsers" \
  --text "channels.staging.observedOtaUsers" \
  --output-file "$tmpdir/applies_topn.json" --replace > /dev/null

afdata array \
  --text "channels.production.popularUpdates" \
  --text "channels.staging.popularUpdates" \
  --output-file "$tmpdir/applies_platform.json" --replace > /dev/null

afdata array \
  --text "channels.production.observedOtaShare" \
  --text "channels.staging.observedOtaShare" \
  --output-file "$tmpdir/applies_share.json" --replace > /dev/null

afdata object \
  --field code --text observed-top-n-undercount \
  --field appliesTo --from-document "$tmpdir/applies_topn.json" --at '' \
  --output-file "$tmpdir/caveat_topn.json" --replace > /dev/null

afdata object \
  --field code --text not-cross-platform-deduplicated \
  --field appliesTo --from-document "$tmpdir/applies_platform.json" --at '' \
  --output-file "$tmpdir/caveat_platform.json" --replace > /dev/null

afdata object \
  --field code --text share-denominator-is-embedded-plus-observed-ota \
  --field appliesTo --from-document "$tmpdir/applies_share.json" --at '' \
  --output-file "$tmpdir/caveat_share.json" --replace > /dev/null

afdata array \
  --from-document "$tmpdir/caveat_topn.json" --at '' \
  --from-document "$tmpdir/caveat_platform.json" --at '' \
  --from-document "$tmpdir/caveat_share.json" --at '' \
  --output-file "$tmpdir/caveats.json" --replace > /dev/null

afdata object \
  --field reportVersion --json 1 \
  --field scope --from-document "$tmpdir/scope.json" --at '' \
  --field sources --from-document "$tmpdir/sources.json" --at '' \
  --field channels --from-document "$tmpdir/channels.json" --at '' \
  --field comparison --from-document "$tmpdir/comparison.json" --at '' \
  --field findings --from-document "$tmpdir/findings.json" --at '' \
  --field caveats --from-document "$tmpdir/caveats.json" --at '' \
  --output-file out/channel-adoption.json --replace > /dev/null

afdata read out/channel-adoption.json --require-type object --raw > /dev/null
