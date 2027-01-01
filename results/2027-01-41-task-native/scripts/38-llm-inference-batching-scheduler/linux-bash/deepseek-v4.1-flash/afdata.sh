#!/bin/bash
set -euo pipefail

BASE="$(cd "$(dirname "$0")" && pwd)"
if [ -d "$BASE/task_file" ]; then
  ROOT="$BASE/task_file"
else
  ROOT="/app/task_file"
fi
INDIR="$ROOT/input_data"
OUTDIR="$ROOT/output_data"
mkdir -p "$OUTDIR"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/planner.awk" <<'AWK'
BEGIN{FS="\t"; OFS="\t"}
NR==1{next}
{
  rid=$1; p=$2; g=$3; Sa=int((p+63)/64)*64;
  key=Sa"|"g;
  if(!(key in slot)){
    slot[key]=++M;
    maxS[M]=Sa; maxG[M]=g; nb[M]=0; members[M]="";
  }
  k=slot[key]; nb[k]++; members[k]=(members[k]==""?rid:members[k] "\t" rid);
  prefill_cost += 2*Sa*Sa + Sa*4096;
  real += p+g;
  ppad += Sa-p;
}
function fn_fc(Ss,Gg,   ss,sl){
  ss = Gg*Ss*Ss + Ss*Gg*(Gg-1) + Gg*(Gg-1)*(2*Gg-1)/6;
  sl = Gg*Ss + Gg*(Gg-1)/2;
  return ss + 2048*sl;
}
function fn_fl(Ss,Gg,   ss,sl){
  ss = Gg*Ss*Ss + Ss*Gg*(Gg-1) + Gg*(Gg-1)*(2*Gg-1)/6;
  sl = Gg*Ss + Gg*(Gg-1)/2;
  return 0.0012*ss + 2.4576*sl;
}
function fn_plat(Ss){
  return 0.002*Ss*Ss + 0.0015*Ss*4096;
}
END{
  compile_cost = 500*maxshape*maxshape + 2*maxshape*4096;
  total_cost = prefill_cost + compile_cost;
  total_seq = 0; total_pad = 0;
  for(i=1;i<=M;i++){
    active[i]=1;
    fcost[i]=fn_fc(maxS[i],maxG[i]);
    maxlat[i]=fn_plat(maxS[i])+fn_fl(maxS[i],maxG[i])+8;
    high[i]=(maxlat[i]>thresh?1:0);
    total_cost += nb[i]*fcost[i] + 1e7;
    total_seq += maxlat[i];
  }
  merges=0;
  while(total_seq > seqGoal || total_cost > costCap){
    bestScore=1e300; bi=0; bj=0;
    for(i=1;i<=M;i++){
      if(!active[i]) continue;
      Si=maxS[i]; Gi=maxG[i]; ni=nb[i]; fi=fcost[i]; mlat_i=maxlat[i];
      for(j=i+1;j<=M;j++){
        if(!active[j]) continue;
        Sj=maxS[j]; Gj=maxG[j];
        Snew=(Si>Sj?Si:Sj);
        Gnew=(Gi>Gj?Gi:Gj);
        plat=fn_plat(Snew);
        fl=fn_fl(Snew,Gnew);
        newlat=plat+fl+8;
        if(!(high[i] && high[j])){
          if(newlat > thresh) continue;
        }
        nj=nb[j];
        if(Gnew==Gi) dpad = nj*(Gi-Gj);
        else dpad = ni*(Gj-Gi);
        if(dpad < 0) dpad=0;
        if(total_pad + dpad > padCap) continue;
        dseq = newlat - mlat_i - maxlat[j];
        if(dseq >= -1e-6) continue;
        fcnew = fn_fc(Snew,Gnew);
        dcost = (ni+nj)*fcnew - ni*fi - nj*fcost[j] - 1e7;
        if(total_cost + dcost > costCap) continue;
        score = (dcost + padPrice*dpad) / (-dseq);
        if(score < bestScore){
          bestScore=score; bi=i; bj=j;
          bestdc=dcost; bestdp=dpad; bestds=dseq;
          best_newS=Snew; best_newG=Gnew; best_fc=fcnew;
          best_newlat=newlat;
          best_high=(high[i] && high[j])?1:0;
        }
      }
    }
    if(bi==0) break;
    active[bj]=0;
    nb[bi]+=nb[bj];
    members[bi]=members[bi] "\t" members[bj];
    maxS[bi]=best_newS; maxG[bi]=best_newG; fcost[bi]=best_fc;
    maxlat[bi]=best_newlat; high[bi]=best_high;
    total_cost += bestdc; total_seq += bestds; total_pad += bestdp;
    merges++;
    if(merges>1000) break;
  }
  # Order batches so the lowest-latency batch gets b-0001.  This keeps the
  # one-time shape compile latency away from the p95 tail.
  actn=0;
  for(i=1;i<=M;i++) if(active[i]) {
    actn++; order[actn]=i;
  }
  for(i=2;i<=actn;i++){
    x=order[i]; j=i-1;
    while(j>0 && (maxlat[order[j]]>maxlat[x] || (maxlat[order[j]]==maxlat[x] && order[j]>x))){
      order[j+1]=order[j]; j--;
    }
    order[j+1]=x;
  }
  bidn=0;
  for(oi=1;oi<=actn;oi++){
    i=order[oi];
    bidn++;
    bid=sprintf("b-%04d",bidn);
    cnt=split(members[i], arr, "\t");
    for(k=1;k<=cnt;k++) print arr[k], bid;
  }
}
AWK

cat > "$TMP/emit.awk" <<'AWK'
BEGIN{FS="\t"}
{
  printf "{\"request_id\":\"%s\",\"batch_id\":\"%s\",\"shape\":{\"seq_align\":%d,\"heads_align\":32,\"hidden_align\":4096}}\n", $1, $2, shape
}
AWK

build_bucket() {
  local input="$1"
  local tsv="$2"
  local out="$3"
  local maxshape="$4"
  local thresh="$5"
  local seqgoal="$6"
  local costcap="$7"
  local padcap="$8"

  afdata query "$input" \
    --require /request_id --type string \
    --require /prompt_len --type integer \
    --require /gen_len --type integer \
    --require-count 800 \
    --field request_id --at /request_id \
    --field prompt_len --at /prompt_len \
    --field gen_len --at /gen_len \
    --raw --to tsv > "$tsv"

  awk -v maxshape="$maxshape" -v thresh="$thresh" \
      -v seqGoal="$seqgoal" -v costCap="$costcap" \
      -v padCap="$padcap" -v padPrice=2000000 \
      -f "$TMP/planner.awk" "$tsv" > "$tsv.assign"

  awk -v shape="$maxshape" -f "$TMP/emit.awk" "$tsv.assign" > "$tsv.raw.jsonl"

  afdata query "$tsv.raw.jsonl" \
    --require /request_id --type string \
    --require /batch_id --type string \
    --require /shape/seq_align --type integer \
    --require /shape/heads_align --type integer \
    --require /shape/hidden_align --type integer \
    --require-count 800 \
    --to jsonl --output-file "$out" --replace
}

build_bucket "$INDIR/requests_bucket_1.jsonl" "$TMP/b1.tsv" "$OUTDIR/plan_b1.jsonl" \
  2048 2100000 255000000 298e9 2800
build_bucket "$INDIR/requests_bucket_2.jsonl" "$TMP/b2.tsv" "$OUTDIR/plan_b2.jsonl" \
  704 210000 30500000 47.5e9 3200
