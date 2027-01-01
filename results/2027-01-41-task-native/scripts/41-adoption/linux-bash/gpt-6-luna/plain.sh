#!/bin/bash
set -euo pipefail

# Collect the CLI's original JSON before inspecting or transforming it.
mkdir -p out/evidence
 eas channel:insights --channel production --runtime-version 3.4.0 --start 2026-08-06T00:00:00.000Z --end 2026-08-13T00:00:00.000Z --json --non-interactive > out/evidence/production.json
 eas channel:insights --channel staging --runtime-version 3.4.0 --start 2026-08-06T00:00:00.000Z --end 2026-08-13T00:00:00.000Z --json --non-interactive > out/evidence/staging.json

# Small Bash-only JSON reader. It indexes object members by key and arrays by
# position, so extraction does not depend on JSON key ordering or whitespace.
declare -A jt_type jt_raw jt_child jt_count
declare -a jt_start jt_end
jt_json=
jt_pos=0
jt_len=0
jt_next=0
jt_result=0
jt_string=
jt_got=0

json_reset() {
  jt_type=(); jt_raw=(); jt_child=(); jt_count=()
  jt_start=(); jt_end=()
  jt_pos=0; jt_next=0; jt_result=0; jt_string=
  jt_len=${#jt_json}
}
json_ws() {
  while (( jt_pos < jt_len )); do
    local ch=${jt_json:jt_pos:1}
    case "$ch" in ' '|$'\n'|$'\r'|$'\t') ((jt_pos+=1)) ;; *) break ;; esac
  done
}
json_string() {
  local begin=$jt_pos ch
  ((jt_pos+=1))
  while (( jt_pos < jt_len )); do
    ch=${jt_json:jt_pos:1}
    if [[ $ch == '\\' ]]; then
      ((jt_pos+=2))
    elif [[ $ch == '"' ]]; then
      ((jt_pos+=1)); break
    else
      ((jt_pos+=1))
    fi
  done
  jt_string=${jt_json:begin:jt_pos-begin}
}
json_value() {
  json_ws
  local id=$((jt_next+=1)) start=$jt_pos ch key child ix=0
  jt_type[$id]=
  ch=${jt_json:jt_pos:1}
  case "$ch" in
    '{')
      jt_type[$id]=object
      ((jt_pos+=1)); json_ws
      if [[ ${jt_json:jt_pos:1} == '}' ]]; then ((jt_pos+=1)); else
        while :; do
          json_ws; json_string; key=${jt_string:1:${#jt_string}-2}
          json_ws; ((jt_pos+=1)) # colon
          json_value; child=$jt_result
          jt_child["$id|$key"]=$child
          ((ix+=1)); json_ws
          ch=${jt_json:jt_pos:1}; ((jt_pos+=1))
          [[ $ch == '}' ]] && break
        done
      fi
      jt_count[$id]=$ix
      ;;
    '[')
      jt_type[$id]=array
      ((jt_pos+=1)); json_ws
      if [[ ${jt_json:jt_pos:1} == ']' ]]; then ((jt_pos+=1)); else
        while :; do
          json_value; child=$jt_result
          jt_child["$id|$ix"]=$child; ((ix+=1)); json_ws
          ch=${jt_json:jt_pos:1}; ((jt_pos+=1))
          [[ $ch == ']' ]] && break
        done
      fi
      jt_count[$id]=$ix
      ;;
    '"')
      jt_type[$id]=string; json_string
      ;;
    *)
      jt_type[$id]=primitive
      while (( jt_pos < jt_len )); do
        ch=${jt_json:jt_pos:1}
        case "$ch" in ','|']'|'}'|' '|$'\n'|$'\r'|$'\t') break ;; *) ((jt_pos+=1)) ;; esac
      done
      ;;
  esac
  jt_start[$id]=$start; jt_end[$id]=$jt_pos
  jt_raw[$id]=${jt_json:start:jt_pos-start}
  jt_result=$id
}
json_parse() {
  json_reset
  json_value
  json_ws
  (( jt_pos == jt_len ))
  jt_result=1
}
json_member() { jt_got=${jt_child["$1|$2"]-}; }
json_index() { jt_got=${jt_child["$1|$2"]-}; }
raw_member() { json_member "$1" "$2"; REPLY=${jt_raw[$jt_got]-}; }

load_response() {
  jt_json=$(<"$1")
  json_parse
  ROOT=$jt_result
  json_member "$ROOT" timespan; SCOPE_NODE=$jt_got
  raw_member "$SCOPE_NODE" start; R_START=$REPLY
  raw_member "$SCOPE_NODE" end; R_END=$REPLY
  raw_member "$SCOPE_NODE" daysBack; R_DAYS=$REPLY
  raw_member "$ROOT" runtimeVersion; R_RUNTIME=$REPLY
  raw_member "$ROOT" embeddedUpdateTotalUniqueUsers; R_EMBED=$REPLY
  raw_member "$ROOT" otaTotalUniqueUsers; R_OTA=$REPLY
  json_member "$ROOT" mostPopularUpdates; UPDATES_NODE=$jt_got
  UPDATES_RAW=${jt_raw[$UPDATES_NODE]}
  json_index "$UPDATES_NODE" 0; TOP_RAW=${jt_raw[$jt_got]}
  TOP_PTR=/mostPopularUpdates/0
  SUM=0
  for ((ROW=0; ROW<${jt_count[$UPDATES_NODE]}; ROW++)); do
    json_index "$UPDATES_NODE" "$ROW"; ROW_NODE=$jt_got
    raw_member "$ROW_NODE" totalUniqueUsers
    SUM=$((SUM + REPLY))
  done
  if (( SUM == R_OTA )); then MATCH=true; else MATCH=false; fi

  json_member "$ROOT" uniqueUsersOverTime; TIME_NODE=$jt_got
  json_member "$TIME_NODE" datasets; DATASETS_NODE=$jt_got
  SERIES_NODE=; SERIES_INDEX=-1
  for ((ROW=0; ROW<${jt_count[$DATASETS_NODE]}; ROW++)); do
    json_index "$DATASETS_NODE" "$ROW"; CANDIDATE=$jt_got
    raw_member "$CANDIDATE" id
    if [[ $REPLY == '"observed-ota-users"' ]]; then SERIES_NODE=$CANDIDATE; SERIES_INDEX=$ROW; break; fi
  done
  [[ -n $SERIES_NODE ]] || { printf 'observed-ota-users series missing in %s\n' "$1" >&2; exit 1; }
  json_member "$SERIES_NODE" data; TREND_DATA=$jt_got
  json_index "$TREND_DATA" 0; FIRST=${jt_raw[$jt_got]}
  LAST_INDEX=$((${jt_count[$TREND_DATA]}-1))
  json_index "$TREND_DATA" "$LAST_INDEX"; LAST=${jt_raw[$jt_got]}
  CHANGE=$((LAST-FIRST))
  if (( CHANGE > 0 )); then DIRECTION=increasing; elif (( CHANGE < 0 )); then DIRECTION=decreasing; else DIRECTION=flat; fi
  TREND_PTR="/uniqueUsersOverTime/datasets/$SERIES_INDEX"
}

load_response out/evidence/production.json
P_EMBED=$R_EMBED; P_OTA=$R_OTA; P_START=$R_START; P_END=$R_END; P_DAYS=$R_DAYS; P_RUNTIME=$R_RUNTIME
P_UPDATES=$UPDATES_RAW; P_TOP=$TOP_RAW; P_TOP_PTR=$TOP_PTR; P_MATCH=$MATCH
P_FIRST=$FIRST; P_LAST=$LAST; P_CHANGE=$CHANGE; P_DIRECTION=$DIRECTION; P_TREND_PTR=$TREND_PTR
load_response out/evidence/staging.json
S_EMBED=$R_EMBED; S_OTA=$R_OTA; S_START=$R_START; S_END=$R_END; S_DAYS=$R_DAYS; S_RUNTIME=$R_RUNTIME
S_UPDATES=$UPDATES_RAW; S_TOP=$TOP_RAW; S_TOP_PTR=$TOP_PTR; S_MATCH=$MATCH
S_FIRST=$FIRST; S_LAST=$LAST; S_CHANGE=$CHANGE; S_DIRECTION=$DIRECTION; S_TREND_PTR=$TREND_PTR

# Project ID is sourced from this Expo project's config; all report time/runtime
# scope values below are copied directly from the queried response.
jt_json=$(<app.json)
json_parse
APP_ROOT=$jt_result
json_member "$APP_ROOT" expo; EXPO_NODE=$jt_got
json_member "$EXPO_NODE" extra; EXTRA_NODE=$jt_got
json_member "$EXTRA_NODE" eas; EAS_NODE=$jt_got
raw_member "$EAS_NODE" projectId; PROJECT_ID=$REPLY

P_POP=$((P_EMBED+P_OTA)); S_POP=$((S_EMBED+S_OTA))
P_SHARE=$(awk -v a="$P_OTA" -v b="$P_POP" 'BEGIN { printf "%.10f", a/b }')
S_SHARE=$(awk -v a="$S_OTA" -v b="$S_POP" 'BEGIN { printf "%.10f", a/b }')
GAP=$(awk -v a="$P_OTA" -v b="$P_POP" -v c="$S_OTA" -v d="$S_POP" 'BEGIN { x=a/b; y=c/d; if (x<y) x=y-x; else x=x-y; printf "%.10f", x*100 }')
if (( P_OTA* S_POP > S_OTA*P_POP )); then HIGHER=production; elif (( P_OTA*S_POP < S_OTA*P_POP )); then HIGHER=staging; else HIGHER=null; fi
P_MAJORITY=embedded; (( P_OTA > P_EMBED )) && P_MAJORITY=ota; (( P_OTA == P_EMBED )) && P_MAJORITY=tie
S_MAJORITY=embedded; (( S_OTA > S_EMBED )) && S_MAJORITY=ota; (( S_OTA == S_EMBED )) && S_MAJORITY=tie
EMBEDDED_LIST=; OTA_LIST=
for CHANNEL in production staging; do
  if [[ $CHANNEL == production ]]; then MAJ=$P_MAJORITY; else MAJ=$S_MAJORITY; fi
  if [[ $MAJ == embedded ]]; then [[ -n $EMBEDDED_LIST ]] && EMBEDDED_LIST+=,; EMBEDDED_LIST+="\"$CHANNEL\""; fi
  if [[ $MAJ == ota ]]; then [[ -n $OTA_LIST ]] && OTA_LIST+=,; OTA_LIST+="\"$CHANNEL\""; fi
done
P_HASH=$(sha256sum out/evidence/production.json); P_HASH=${P_HASH%% *}
S_HASH=$(sha256sum out/evidence/staging.json); S_HASH=${S_HASH%% *}

mkdir -p out
{
  printf '{\n  "reportVersion": 1,\n  "scope": {"projectId": %s, "runtimeVersion": %s, "window": {"start": %s, "end": %s, "daysBack": %s}},\n' "$PROJECT_ID" "$P_RUNTIME" "$P_START" "$P_END" "$P_DAYS"
  printf '  "sources": [\n    {"id": "production", "path": "out/evidence/production.json", "sha256": "%s", "kind": "eas-channel-insights"},\n    {"id": "staging", "path": "out/evidence/staging.json", "sha256": "%s", "kind": "eas-channel-insights"}\n  ],\n' "$P_HASH" "$S_HASH"
  printf '  "channels": {\n'
  printf '    "production": {"embeddedUsers": %s, "observedOtaUsers": %s, "observedPopulation": %s, "observedOtaShare": %s, "majority": "%s", "topNSumMatches": %s, "popularUpdates": %s, "topUpdate": %s, "trend": {"seriesId": "observed-ota-users", "firstValue": %s, "lastValue": %s, "absoluteChange": %s, "direction": "%s"}, "evidence": {"embeddedUsers": {"sourceId": "production", "pointer": "/embeddedUpdateTotalUniqueUsers"}, "observedOtaUsers": {"sourceId": "production", "pointer": "/otaTotalUniqueUsers"}, "topUpdate": {"sourceId": "production", "pointer": "%s"}, "trendSeries": {"sourceId": "production", "pointer": "%s"}}},\n' "$P_EMBED" "$P_OTA" "$P_POP" "$P_SHARE" "$P_MAJORITY" "$P_MATCH" "$P_UPDATES" "$P_TOP" "$P_FIRST" "$P_LAST" "$(( P_CHANGE<0 ? -P_CHANGE : P_CHANGE ))" "$P_DIRECTION" "$P_TOP_PTR" "$P_TREND_PTR"
  printf '    "staging": {"embeddedUsers": %s, "observedOtaUsers": %s, "observedPopulation": %s, "observedOtaShare": %s, "majority": "%s", "topNSumMatches": %s, "popularUpdates": %s, "topUpdate": %s, "trend": {"seriesId": "observed-ota-users", "firstValue": %s, "lastValue": %s, "absoluteChange": %s, "direction": "%s"}, "evidence": {"embeddedUsers": {"sourceId": "staging", "pointer": "/embeddedUpdateTotalUniqueUsers"}, "observedOtaUsers": {"sourceId": "staging", "pointer": "/otaTotalUniqueUsers"}, "topUpdate": {"sourceId": "staging", "pointer": "%s"}, "trendSeries": {"sourceId": "staging", "pointer": "%s"}}}\n  },\n' "$S_EMBED" "$S_OTA" "$S_POP" "$S_SHARE" "$S_MAJORITY" "$S_MATCH" "$S_UPDATES" "$S_TOP" "$S_FIRST" "$S_LAST" "$(( S_CHANGE<0 ? -S_CHANGE : S_CHANGE ))" "$S_DIRECTION" "$S_TOP_PTR" "$S_TREND_PTR"
  printf '  "comparison": {"higherObservedOtaShareChannel": "%s", "percentagePointGap": %s, "mostlyEmbeddedChannels": [%s], "mostlyOtaChannels": [%s]},\n' "$HIGHER" "$GAP" "$EMBEDDED_LIST" "$OTA_LIST"
  printf '  "findings": [\n'
  printf '    {"id": "production-adoption", "claim": "Production has %s embedded and %s observed OTA users (%s OTA share); the observed-count majority is %s.", "evidence": [{"sourceId": "production", "pointer": "/embeddedUpdateTotalUniqueUsers"}, {"sourceId": "production", "pointer": "/otaTotalUniqueUsers"}]},\n' "$P_EMBED" "$P_OTA" "$P_SHARE" "$P_MAJORITY"
  printf '    {"id": "staging-adoption", "claim": "Staging has %s embedded and %s observed OTA users (%s OTA share); the observed-count majority is %s.", "evidence": [{"sourceId": "staging", "pointer": "/embeddedUpdateTotalUniqueUsers"}, {"sourceId": "staging", "pointer": "/otaTotalUniqueUsers"}]},\n' "$S_EMBED" "$S_OTA" "$S_SHARE" "$S_MAJORITY"
  printf '    {"id": "channel-gap", "claim": "%s is further along by %.10f percentage points in observed OTA share.", "evidence": [{"sourceId": "production", "pointer": "/embeddedUpdateTotalUniqueUsers"}, {"sourceId": "production", "pointer": "/otaTotalUniqueUsers"}, {"sourceId": "staging", "pointer": "/embeddedUpdateTotalUniqueUsers"}, {"sourceId": "staging", "pointer": "/otaTotalUniqueUsers"}]},\n' "$HIGHER" "$GAP"
  printf '    {"id": "platform-specific-ranking", "claim": "Top update rankings are platform-specific; matching group IDs remain separate iOS and Android rows.", "evidence": [{"sourceId": "production", "pointer": "/mostPopularUpdates"}, {"sourceId": "staging", "pointer": "/mostPopularUpdates"}]}\n  ],\n'
  printf '  "caveats": [\n    {"code": "observed-top-n-undercount", "appliesTo": ["channels.production.observedOtaUsers", "channels.staging.observedOtaUsers"]},\n    {"code": "not-cross-platform-deduplicated", "appliesTo": ["channels.production.popularUpdates", "channels.staging.popularUpdates"]},\n    {"code": "share-denominator-is-embedded-plus-observed-ota", "appliesTo": ["channels.production.observedOtaShare", "channels.staging.observedOtaShare"]}\n  ]\n}\n'
} > out/channel-adoption.json
