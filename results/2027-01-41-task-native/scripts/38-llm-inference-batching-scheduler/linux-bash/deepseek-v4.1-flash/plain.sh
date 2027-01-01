#!/bin/bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$BASE_DIR/task_file"
OUT_DIR="$ROOT/output_data"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$OUT_DIR"

cat > "$TMP/norm.awk" <<'AWKEOF'
BEGIN { FS="[:,}]" }
{
  p=0; g=0; rid="";
  for (i=1; i<=NF; i++) {
    if ($i ~ /request_id/) { rid=$(i+1); gsub(/[" ]/, "", rid) }
    if ($i ~ /prompt_len/) p=$(i+1)+0;
    if ($i ~ /gen_len/) g=$(i+1)+0;
  }
  S=int((p+63)/64)*64;
  print rid, S, g;
}
AWKEOF

cat > "$TMP/greedy.awk" <<'AWKEOF'
function sumsq(a,n){return n*a*a + a*n*(n-1) + n*(n-1)*(2*n-1)/6}
function sumlin(a,n){return n*a + n*(n-1)/2}
function D(S,G){return 1*sumsq(S,G) + 2048*sumlin(S,G)}
function P(s){return 0.002*s*s + 0.0015*s*4096}
function L(s,g){return 0.0012*sumsq(s,g)+2.4576*sumlin(s,g)}

function flush_group(g,    j,i,best,besti,c,dp,prev,k,cur_bid){
  if (m==0) return;
  dp[0]=0;
  for (j=1; j<=m; j++) {
    best=-1;
    for (i=1; i<=j; i++) {
      c=dp[i-1]+(j-i+1)*D(Sg[j],g)+W;
      if (best<0 || c<best) { best=c; besti=i }
    }
    dp[j]=best; prev[j]=besti-1;
  }
  j=m;
  while (j>0) {
    i=prev[j]+1;
    B++; cur_bid=B;
    bn[cur_bid]=j-i+1;
    bs[cur_bid]=Sg[j];
    bg[cur_bid]=g;
    bsumg[cur_bid]=0;
    bmemN[cur_bid]=0;
    bseq[cur_bid]=P(Sg[j])+L(Sg[j],g)+8;
    for (k=i; k<=j; k++) {
      bmemN[cur_bid]++;
      bmem[cur_bid, bmemN[cur_bid]]=gid[k];
      bsumg[cur_bid]+=gg[k];
    }
    j=prev[j];
  }
}

BEGIN { FS=" " }
$3 != curG && NR > 1 { flush_group(curG); curG=$3; m=0 }
{
  curG=$3; m++;
  gid[m]=$1; Sg[m]=$2; gg[m]=$3;
}
END {
  flush_group(curG);

  baseCost=0; basePad=0; baseSeq=0;
  for (b=1; b<=B; b++) {
    baseCost += bn[b]*D(bs[b],bg[b]) + 10000000;
    basePad += bn[b]*bg[b] - bsumg[b];
    baseSeq += bseq[b];
    alive[b]=1;
  }
  curCost=baseCost; curPad=basePad; curSeq=baseSeq;

  merges=0;
  while (curSeq > SEQ_TARGET && merges < 1000) {
    bestScore=1e300; bestB=0; bestA=0; bestDcost=0; bestDpad=0;
    for (b=1; b<=B; b++) {
      if (!alive[b]) continue;
      if (bseq[b] >= P95_THRESH) continue;
      for (a=1; a<=B; a++) {
        if (a==b || !alive[a]) continue;
        if (bs[a] < bs[b] || bg[a] < bg[b]) continue;
        if (bs[a]==bs[b] && bg[a]==bg[b]) continue;
        dpad = bn[b]*(bg[a]-bg[b]);
        if (curPad + dpad > PAD_LIMIT) continue;
        dcost = bn[b]*(D(bs[a],bg[a]) - D(bs[b],bg[b])) - 10000000;
        if (curCost + dcost > COST_LIMIT) continue;
        newlat = P(bs[b]) + L(bs[a],bg[a]) + 8;
        if (newlat >= P95_THRESH) continue;
        score = (dcost + PAD_LAMBDA*dpad) / bseq[b];
        if (score < bestScore) {
          bestScore=score; bestB=b; bestA=a; bestDcost=dcost; bestDpad=dpad;
        }
      }
    }
    if (bestB==0) break;

    a=bestA; b=bestB;
    for (k=1; k<=bmemN[b]; k++) {
      bmemN[a]++; bmem[a, bmemN[a]] = bmem[b,k];
    }
    bn[a]+=bn[b]; bsumg[a]+=bsumg[b];
    alive[b]=0;
    curCost += bestDcost;
    curPad += bestDpad;
    curSeq -= bseq[b];
    merges++;
  }

  gbid=0;
  for (a=1; a<=B; a++) {
    if (!alive[a]) continue;
    gbid++;
    for (k=1; k<=bmemN[a]; k++) {
      rid=bmem[a,k];
      printf "{\"request_id\": \"%s\", \"batch_id\": \"b-%04d\", \"shape\": {\"seq_align\": %d, \"heads_align\": 32, \"hidden_align\": 4096}}\n", rid, gbid, SHAPE > OUT;
    }
  }
}
AWKEOF

export LC_ALL=C

for spec in "1 2048 2050000 2.60e8 2.95e11 25200" "2 704 200000 2.9e7 4.70e10 27600"; do
  set -- $spec
  b="$1"; shape="$2"; p95="$3"; seqt="$4"; costl="$5"; padl="$6"
  in_file="$ROOT/input_data/requests_bucket_${b}.jsonl"
  out_file="$OUT_DIR/plan_b${b}.jsonl"
  awk -v OFS=' ' -f "$TMP/norm.awk" "$in_file" \
    | sort -k3,3n -k2,2n > "$TMP/b${b}.tsv"
  awk -v W=10000000 -v SEQ_TARGET="$seqt" -v COST_LIMIT="$costl" \
      -v PAD_LIMIT="$padl" -v P95_THRESH="$p95" -v PAD_LAMBDA=20000 \
      -v SHAPE="$shape" -v OUT="$out_file" \
      -f "$TMP/greedy.awk" "$TMP/b${b}.tsv"
done
