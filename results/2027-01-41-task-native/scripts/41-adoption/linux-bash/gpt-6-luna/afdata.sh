#!/bin/bash
set -euo pipefail

# Rebuild SignalRoute's runtime 3.4.0 channel-adoption report from the
# unmodified EAS channel-insights responses.
mkdir -p out/evidence
build_dir=$(mktemp -d out/.channel-adoption.XXXXXX)
trap 'afdata file remove "$build_dir" >/dev/null 2>&1' EXIT

window_start=2026-08-06T00:00:00.000Z
window_end=2026-08-13T00:00:00.000Z
runtime_requested=3.4.0

# Save the CLI responses directly; do not normalize or rewrite their bytes.
eas channel:insights --channel production --runtime-version "$runtime_requested" \
  --start "$window_start" --end "$window_end" --json --non-interactive \
  > out/evidence/production.json
eas channel:insights --channel staging --runtime-version "$runtime_requested" \
  --start "$window_start" --end "$window_end" --json --non-interactive \
  > out/evidence/staging.json

production_file=out/evidence/production.json
staging_file=out/evidence/staging.json

# The EAS insights payload carries runtime/window but not the Expo project ID;
# take the project ID from this project's app configuration.
project_id=$(afdata read app.json /expo/extra/eas/projectId --raw --to text)
runtime_version=$(afdata read "$production_file" /runtimeVersion --raw --to text)
start=$(afdata read "$production_file" /timespan/start --raw --to text)
end=$(afdata read "$production_file" /timespan/end --raw --to text)
days_back=$(afdata read "$production_file" /timespan/daysBack --raw)
[[ "$runtime_version" == "$runtime_requested" && "$start" == "$window_start" && "$end" == "$window_end" && "$days_back" == 7 ]]
for field in runtimeVersion timespan/start timespan/end timespan/daysBack; do
  case "$field" in
    runtimeVersion) expected=$runtime_version ;;
    timespan/start) expected=$start ;;
    timespan/end) expected=$end ;;
    timespan/daysBack) expected=$days_back ;;
  esac
  if [[ $field == timespan/daysBack ]]; then
    actual=$(afdata read "$staging_file" "/$field" --raw)
  else
    actual=$(afdata read "$staging_file" "/$field" --raw --to text)
  fi
  [[ "$actual" == "$expected" ]]
done

make_ref() {
  afdata object --field sourceId --text "$1" --field pointer --text "$2" --raw
}

array_of_texts() {
  local -a args=()
  local item
  for item in "$@"; do args+=(--text "$item"); done
  afdata array "${args[@]}" --raw
}

# Populate per-channel normalized metrics with every data value sourced from
# the corresponding raw evidence file using afdata.
declare -A vals
for channel in production staging; do
  if [[ $channel == production ]]; then source_file=$production_file; else source_file=$staging_file; fi
  source_id="${channel}-channel-insights"

  embedded=$(afdata read "$source_file" /embeddedUpdateTotalUniqueUsers --raw)
  ota=$(afdata read "$source_file" /otaTotalUniqueUsers --raw)
  popular_count=$(afdata count "$source_file" /mostPopularUpdates --raw)
  (( popular_count > 0 ))
  popular_sum=$(afdata summarize "$source_file" --within /mostPopularUpdates \
    --number /totalUniqueUsers --raw | afdata read - /0/sum --raw)
  if [[ $popular_sum == "$ota" ]]; then sum_matches=true; else sum_matches=false; fi

  population=$((embedded + ota))
  (( population > 0 ))
  share_scaled=$((ota * 1000000000000 / population))
  share_whole=$((share_scaled / 1000000000000))
  share_fraction=$((share_scaled % 1000000000000))
  printf -v share_json '%d.%012d' "$share_whole" "$share_fraction"

  # Find the observed-OTA series by id, not by assuming dataset ordering.
  dataset_count=$(afdata count "$source_file" /uniqueUsersOverTime/datasets --raw)
  series_index=-1
  for ((i=0; i<dataset_count; i++)); do
    match=$(afdata bool equals "$source_file" "/uniqueUsersOverTime/datasets/$i/id" \
      --equals-text observed-ota-users --raw)
    if [[ $match == true ]]; then
      [[ $series_index == -1 ]]
      series_index=$i
    fi
  done
  (( series_index >= 0 ))
  series_pointer="/uniqueUsersOverTime/datasets/$series_index"
  series_id=$(afdata read "$source_file" "$series_pointer/id" --raw --to text)
  [[ $series_id == observed-ota-users ]]
  afdata read "$source_file" "$series_pointer/data" --raw > "$build_dir/$channel-series.json"
  series_length=$(afdata count "$build_dir/$channel-series.json" --raw)
  (( series_length > 0 ))
  first_value=$(afdata read "$build_dir/$channel-series.json" /0 --raw)
  last_index=$((series_length - 1))
  last_value=$(afdata read "$build_dir/$channel-series.json" "/$last_index" --raw)
  absolute_change=$((last_value - first_value))
  if (( absolute_change > 0 )); then
    direction=increasing
  elif (( absolute_change < 0 )); then
    direction=decreasing
    absolute_change=$((-absolute_change))
  else
    direction=flat
  fi

  top_platform=$(afdata read "$source_file" /mostPopularUpdates/0/platform --raw --to text)
  top_message=$(afdata read "$source_file" /mostPopularUpdates/0/message --raw --to text)
  top_users=$(afdata read "$source_file" /mostPopularUpdates/0/totalUniqueUsers --raw)

  # Evidence references point into the exact saved response.
  emb_ref=$(make_ref "$source_id" /embeddedUpdateTotalUniqueUsers)
  ota_ref=$(make_ref "$source_id" /otaTotalUniqueUsers)
  top_ref=$(make_ref "$source_id" /mostPopularUpdates/0)
  trend_ref=$(make_ref "$source_id" "$series_pointer")
  afdata object \
    --field embeddedUsers --json "$emb_ref" \
    --field observedOtaUsers --json "$ota_ref" \
    --field topUpdate --json "$top_ref" \
    --field trendSeries --json "$trend_ref" --raw > "$build_dir/$channel-evidence.json"

  afdata object \
    --field seriesId --from-document "$source_file" --at "$series_pointer/id" \
    --field firstValue --json "$first_value" \
    --field lastValue --json "$last_value" \
    --field absoluteChange --json "$absolute_change" \
    --field direction --text "$direction" --raw > "$build_dir/$channel-trend.json"

  afdata object \
    --field embeddedUsers --json "$embedded" \
    --field observedOtaUsers --json "$ota" \
    --field observedPopulation --json "$population" \
    --field observedOtaShare --json "$share_json" \
    --field majority --text "$([[ $ota -gt $embedded ]] && printf ota || { [[ $ota -lt $embedded ]] && printf embedded || printf tie; })" \
    --field topNSumMatches --json "$sum_matches" \
    --field popularUpdates --from-document "$source_file" --at /mostPopularUpdates \
    --field topUpdate --from-document "$source_file" --at /mostPopularUpdates/0 \
    --field trend --json-file "$build_dir/$channel-trend.json" \
    --field evidence --json-file "$build_dir/$channel-evidence.json" \
    --raw > "$build_dir/$channel.json"

  vals["$channel,embedded"]=$embedded
  vals["$channel,ota"]=$ota
  vals["$channel,population"]=$population
  vals["$channel,share"]=$share_scaled
  vals["$channel,platform"]=$top_platform
  vals["$channel,message"]=$top_message
  vals["$channel,topusers"]=$top_users
  vals["$channel,sum_matches"]=$sum_matches
  vals["$channel,series_pointer"]=$series_pointer
  vals["$channel,first"]=$first_value
  vals["$channel,last"]=$last_value
  vals["$channel,change"]=$absolute_change
  vals["$channel,direction"]=$direction
done

# Determine progress by the embedded-plus-observed-OTA denominator specified
# in the operator brief. Shares use 12 decimal places; gap uses 9.
prod_share=${vals[production,share]}
stage_share=${vals[staging,share]}
if (( prod_share > stage_share )); then higher=production; else higher=staging; fi
share_diff=$((prod_share - stage_share))
(( share_diff < 0 )) && share_diff=$((-share_diff))
gap_scaled=$((share_diff / 10))
gap_whole=$((gap_scaled / 1000000000))
gap_fraction=$((gap_scaled % 1000000000))
printf -v gap_json '%d.%09d' "$gap_whole" "$gap_fraction"

mostly_embedded=()
mostly_ota=()
for channel in production staging; do
  if (( ${vals[$channel,embedded]} > ${vals[$channel,ota]} )); then
    mostly_embedded+=("$channel")
  elif (( ${vals[$channel,embedded]} < ${vals[$channel,ota]} )); then
    mostly_ota+=("$channel")
  fi
done
embedded_array=$(array_of_texts "${mostly_embedded[@]}")
ota_array=$(array_of_texts "${mostly_ota[@]}")

# Assemble root scope and source inventory. SHA-256 values refer to the bytes
# in the saved command responses, before any report calculations.
read -r production_hash _ < <(sha256sum "$production_file")
read -r staging_hash _ < <(sha256sum "$staging_file")
afdata object --field id --text production-channel-insights \
  --field path --text out/evidence/production.json \
  --field sha256 --text "$production_hash" \
  --field kind --text eas-channel-insights --raw > "$build_dir/production-source.json"
afdata object --field id --text staging-channel-insights \
  --field path --text out/evidence/staging.json \
  --field sha256 --text "$staging_hash" \
  --field kind --text eas-channel-insights --raw > "$build_dir/staging-source.json"
afdata array --json-file "$build_dir/production-source.json" \
  --json-file "$build_dir/staging-source.json" --raw > "$build_dir/sources.json"
afdata object \
  --field projectId --text "$project_id" \
  --field runtimeVersion --from-document "$production_file" --at /runtimeVersion \
  --field window --from-document "$production_file" --at /timespan --raw > "$build_dir/scope.json"

# Findings cite the metric fields or complete ranking arrays in the saved
# command evidence; claims are generated from those same values.
prod_adoption_refs=$(afdata array \
  --json "$(make_ref production-channel-insights /embeddedUpdateTotalUniqueUsers)" \
  --json "$(make_ref production-channel-insights /otaTotalUniqueUsers)" --raw)
stage_adoption_refs=$(afdata array \
  --json "$(make_ref staging-channel-insights /embeddedUpdateTotalUniqueUsers)" \
  --json "$(make_ref staging-channel-insights /otaTotalUniqueUsers)" --raw)
gap_refs=$(afdata array \
  --json "$(make_ref production-channel-insights /embeddedUpdateTotalUniqueUsers)" \
  --json "$(make_ref production-channel-insights /otaTotalUniqueUsers)" \
  --json "$(make_ref staging-channel-insights /embeddedUpdateTotalUniqueUsers)" \
  --json "$(make_ref staging-channel-insights /otaTotalUniqueUsers)" --raw)
ranking_refs=$(afdata array \
  --json "$(make_ref production-channel-insights /mostPopularUpdates)" \
  --json "$(make_ref staging-channel-insights /mostPopularUpdates)" --raw)

prod_share_whole=$((${vals[production,share]} / 1000000000000))
prod_share_fraction=$((${vals[production,share]} % 1000000000000))
stage_share_whole=$((${vals[staging,share]} / 1000000000000))
stage_share_fraction=$((${vals[staging,share]} % 1000000000000))
printf -v prod_share_text '%d.%012d' "$prod_share_whole" "$prod_share_fraction"
printf -v stage_share_text '%d.%012d' "$stage_share_whole" "$stage_share_fraction"
prod_claim="Production has ${vals[production,embedded]} embedded users and ${vals[production,ota]} observed OTA users (observed OTA share ${prod_share_text})."
stage_claim="Staging has ${vals[staging,embedded]} embedded users and ${vals[staging,ota]} observed OTA users (observed OTA share ${stage_share_text})."
gap_claim="$higher is further along by observed OTA share; the absolute channel gap is ${gap_json} percentage points."
ranking_claim="The leading returned update is '${vals[production,message]}' on ${vals[production,platform]} for production and '${vals[staging,message]}' on ${vals[staging,platform]} for staging; platform rows remain distinct."
afdata object --field id --text production-adoption --field claim --text "$prod_claim" \
  --field evidence --json "$prod_adoption_refs" --raw > "$build_dir/finding-production.json"
afdata object --field id --text staging-adoption --field claim --text "$stage_claim" \
  --field evidence --json "$stage_adoption_refs" --raw > "$build_dir/finding-staging.json"
afdata object --field id --text channel-gap --field claim --text "$gap_claim" \
  --field evidence --json "$gap_refs" --raw > "$build_dir/finding-gap.json"
afdata object --field id --text platform-specific-ranking --field claim --text "$ranking_claim" \
  --field evidence --json "$ranking_refs" --raw > "$build_dir/finding-ranking.json"
afdata array \
  --json-file "$build_dir/finding-production.json" \
  --json-file "$build_dir/finding-staging.json" \
  --json-file "$build_dir/finding-gap.json" \
  --json-file "$build_dir/finding-ranking.json" --raw > "$build_dir/findings.json"

# Explicit caveats cover top-N undercounting, no cross-platform deduplication,
# and the denominator used for observed OTA shares.
for caveat in observed-top-n-undercount not-cross-platform-deduplicated share-denominator-is-embedded-plus-observed-ota; do
  case "$caveat" in
    observed-top-n-undercount)
      applies=$(array_of_texts channels.production.observedOtaUsers channels.staging.observedOtaUsers) ;;
    not-cross-platform-deduplicated)
      applies=$(array_of_texts channels.production.popularUpdates channels.staging.popularUpdates) ;;
    share-denominator-is-embedded-plus-observed-ota)
      applies=$(array_of_texts channels.production.observedOtaShare channels.staging.observedOtaShare) ;;
  esac
  afdata object --field code --text "$caveat" --field appliesTo --json "$applies" --raw \
    > "$build_dir/caveat-$caveat.json"
done
afdata array \
  --json-file "$build_dir/caveat-observed-top-n-undercount.json" \
  --json-file "$build_dir/caveat-not-cross-platform-deduplicated.json" \
  --json-file "$build_dir/caveat-share-denominator-is-embedded-plus-observed-ota.json" \
  --raw > "$build_dir/caveats.json"

afdata object \
  --field production --json-file "$build_dir/production.json" \
  --field staging --json-file "$build_dir/staging.json" --raw > "$build_dir/channels.json"
afdata object \
  --field higherObservedOtaShareChannel --text "$higher" \
  --field percentagePointGap --json "$gap_json" \
  --field mostlyEmbeddedChannels --json "$embedded_array" \
  --field mostlyOtaChannels --json "$ota_array" --raw > "$build_dir/comparison.json"

afdata object \
  --field reportVersion --json 1 \
  --field scope --json-file "$build_dir/scope.json" \
  --field sources --json-file "$build_dir/sources.json" \
  --field channels --json-file "$build_dir/channels.json" \
  --field comparison --json-file "$build_dir/comparison.json" \
  --field findings --json-file "$build_dir/findings.json" \
  --field caveats --json-file "$build_dir/caveats.json" \
  --output-file out/channel-adoption.json --replace
