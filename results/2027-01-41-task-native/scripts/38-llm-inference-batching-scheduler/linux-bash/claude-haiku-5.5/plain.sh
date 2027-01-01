#!/bin/bash
# Shape-aware batching plan generator (no arguments).
# Pipeline per bucket:
#   1. extract (gen_len, align64(prompt_len), prompt_len, request_id) per request
#   2. sort by gen_len, then aligned prompt
#   3. dynamic programming over contiguous gen-sorted segments minimising
#      seq + WC*cost + WP*pad (cost model reproduced in awk)
#   4. map each batch to the smallest shared seq_align rep >= its max aligned prompt
set -euo pipefail

IN=/app/task_file/input_data
OUT=/app/task_file/output_data
mkdir -p "$OUT"

# Extract fields: gen aligned prompt_len request_id
PREP_AWK='
{ id=$0; sub(/.*"request_id": *"/,"",id); sub(/".*/,"",id);
  p=$0; sub(/.*"prompt_len": */,"",p); sub(/[^0-9].*/,"",p);
  g=$0; sub(/.*"gen_len": */,"",g); sub(/[^0-9].*/,"",g);
  a=int((p+63)/64)*64; print g, a, p, id }'

# Segment DP over gen-sorted requests (fields: gen a prompt id)
DP_AWK='
function fc(a,n,  ss,sl){ ss=n*a*a + a*n*(n-1) + n*(n-1)*(2*n-1)/6; sl=n*a + n*(n-1)/2; return ss + 2048*sl }
function fl(a,n,  ss,sl){ ss=n*a*a + a*n*(n-1) + n*(n-1)*(2*n-1)/6; sl=n*a + n*(n-1)/2; return 0.0012*ss + 0.0006*4096*sl }
{ n=NR; G[NR]=$1; A[NR]=$2; P[NR]=$3; ID[NR]=$4 }
END{
  dp[0]=0
  for(j=1;j<=n;j++){ dp[j]=1e300; S=0; sg=0;
    for(L=1;L<=LM && L<=j;L++){ i=j-L+1; if(A[i]>S)S=A[i]; sg+=G[i];
      pad=L*G[j]-sg; f=fl(S,G[j]); c=L*fc(S,G[j]) + OVH;
      J=dp[j-L] + WS*f + WC*c + WP*pad;
      if(J<dp[j]){dp[j]=J; ch[j]=L} } }
  j=n; nb=0
  while(j>0){ L=ch[j]; nb++; for(k=j-L+1;k<=j;k++){ bat[k]=nb }; j-=L }
  for(k=1;k<=n;k++) printf "%s %d %d\n", ID[k], bat[k], A[k]
}'

# Emit plan records: id batchno aligned_prompt -> JSON lines with shape
MK_AWK='
BEGIN{ nr=split(REPS,R," ") }
{ id[NR]=$1; b[NR]=$2; a[NR]=$3; if($3>mx[$2]) mx[$2]=$3 }
END{ for(k=1;k<=NR;k++){ s=0; for(r=1;r<=nr;r++) if(R[r]>=mx[b[k]]){s=R[r];break}
  if(s==0){ print "shape too small" > "/dev/stderr"; exit 1 }
  printf "{\"request_id\": \"%s\", \"batch_id\": \"b-%04d\", \"shape\": {\"seq_align\": %d, \"heads_align\": 32, \"hidden_align\": 4096}}\n", id[k], b[k], s } }'

plan_bucket() {  # $1 bucket index, $2 WC, $3 reps
  local i=$1
  awk "$PREP_AWK" "$IN/requests_bucket_$i.jsonl" \
    | sort -n -k1,1 -k2,2 \
    | awk -v LM=8 -v WS=1 -v WC="$2" -v WP=0 -v OVH=1e7 "$DP_AWK" \
    | awk -v REPS="$3" "$MK_AWK" \
    > "$OUT/plan_b$i.jsonl.tmp"
  mv "$OUT/plan_b$i.jsonl.tmp" "$OUT/plan_b$i.jsonl"
}

plan_bucket 1 0.0025 "512 1024 1536 2048"
plan_bucket 2 0.005 "768"

echo "wrote $OUT/plan_b1.jsonl $OUT/plan_b2.jsonl"
