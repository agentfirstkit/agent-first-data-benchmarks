#!/bin/bash
# Update ROOT/queue.json using the load counts in ROOT/loads.json.

if (( $# != 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi
if ! cd -- "$1"; then
    printf '%s\n' 'invalid ROOT' >&2
    exit 2
fi
ROOT=$(pwd -P) || exit 2
export LC_ALL=C
set -o pipefail

queue_file="$ROOT/queue.json"
loads_file="$ROOT/loads.json"
if [[ ! -f $queue_file || ! -r $queue_file ]]; then
    printf '%s\n' 'queue.json must be a readable regular file' >&2
    exit 2
fi

# Bash variables cannot contain NUL. Detect it before reading the queue.
qhex=$(od -An -v -t x1 "$queue_file" | tr -d ' \n')
status=$?
if (( status != 0 )); then exit "$status"; fi
if [[ $qhex == *00* ]]; then
    printf '%s\n' 'malformed queue.json' >&2
    exit 2
fi
q=''
if IFS= read -r -d '' q < "$queue_file"; then
    printf '%s\n' 'malformed queue.json' >&2
    exit 2
fi
qfinal=0
if [[ $q == *$'\n' ]]; then qfinal=1; fi

# A private scratch directory is created under ROOT and always removed.
tmpdir=$(mktemp -d "$ROOT/.queue-update.XXXXXX")
status=$?
if (( status != 0 )); then exit "$status"; fi
trap 'rm -rf -- "$tmpdir"' EXIT HUP INT TERM

cat > "$tmpdir/parser.awk" <<'AWK'
BEGIN { for (oi=1;oi<256;oi++) ordmap[sprintf("%c",oi)]=oi }
function fail() { failed=1; exit 2 }
function byteval(c) { return ordmap[c]+0 }
function hexval(c, x) {
    x=index("0123456789abcdef", tolower(c))-1
    if (x < 0) fail()
    return x
}
function hex4(pos,    a,b,c,d) {
    if (pos+3 > n) fail()
    a=hexval(substr(s,pos,1)); b=hexval(substr(s,pos+1,1))
    c=hexval(substr(s,pos+2,1)); d=hexval(substr(s,pos+3,1))
    return ((a*16+b)*16+c)*16+d
}
function utf8(cp) {
    if (cp < 128) return sprintf("%c",cp)
    if (cp < 2048) return sprintf("%c%c",192+int(cp/64),128+(cp%64))
    if (cp < 65536) return sprintf("%c%c%c",224+int(cp/4096),128+(int(cp/64)%64),128+(cp%64))
    return sprintf("%c%c%c%c",240+int(cp/262144),128+(int(cp/4096)%64),128+(int(cp/64)%64),128+(cp%64))
}
function ws() {
    while (p <= n) {
        c=substr(s,p,1)
        if (c==" " || c=="\t" || c=="\n" || c=="\r") p++
        else break
    }
}
function string_token(    c,e,cp,lo,b1,b2,b3,b4,start) {
    start=p
    if (substr(s,p,1)!="\"") fail()
    p++; out=""
    while (p<=n) {
        c=substr(s,p,1)
        if (c=="\"") {
            strval=out; strstart=start; strend=p; p++; return
        }
        b1=byteval(c)
        if (b1 < 32) fail()
        if (c=="\\") {
            p++
            if (p>n) fail()
            e=substr(s,p,1)
            if (e=="\"" || e=="\\" || e=="/") out=out e
            else if (e=="b") out=out sprintf("%c",8)
            else if (e=="f") out=out sprintf("%c",12)
            else if (e=="n") out=out "\n"
            else if (e=="r") out=out "\r"
            else if (e=="t") out=out "\t"
            else if (e=="u") {
                cp=hex4(p+1); p+=4
                if (cp>=55296 && cp<=56319) {
                    if (substr(s,p+1,2)!="\\u" || p+6>n) fail()
                    lo=hex4(p+3)
                    if (lo<56320 || lo>57343) fail()
                    cp=65536+(cp-55296)*1024+(lo-56320); p+=6
                } else if (cp>=56320 && cp<=57343) fail()
                out=out utf8(cp)
            } else fail()
            p++
            continue
        }
        if (b1<128) { out=out c; p++; continue }
        # Strictly validate UTF-8 in unescaped string content.
        if (b1>=194 && b1<=223) {
            if (p+1>n) fail(); b2=byteval(substr(s,p+1,1))
            if (b2<128 || b2>191) fail()
            out=out substr(s,p,2); p+=2
        } else if (b1>=224 && b1<=239) {
            if (p+2>n) fail(); b2=byteval(substr(s,p+1,1)); b3=byteval(substr(s,p+2,1))
            if (b2<128 || b2>191 || b3<128 || b3>191) fail()
            if ((b1==224 && b2<160) || (b1==237 && b2>159)) fail()
            out=out substr(s,p,3); p+=3
        } else if (b1>=240 && b1<=244) {
            if (p+3>n) fail(); b2=byteval(substr(s,p+1,1)); b3=byteval(substr(s,p+2,1)); b4=byteval(substr(s,p+3,1))
            if (b2<128 || b2>191 || b3<128 || b3>191 || b4<128 || b4>191) fail()
            if ((b1==240 && b2<144) || (b1==244 && b2>143)) fail()
            out=out substr(s,p,4); p+=4
        } else fail()
    }
    fail()
}
function keyhex(x,    i,c) {
    x=""
    for (i=1;i<=length(strval);i++) {
        c=byteval(substr(strval,i,1))
        x=x sprintf("%02x",c)
    }
    return x
}
function number_token(    start,c) {
    start=p
    if (substr(s,p,1)=="-") p++
    if (substr(s,p,1)=="0") p++
    else {
        c=substr(s,p,1)
        if (c<"1" || c>"9") fail()
        while (substr(s,p,1)>="0" && substr(s,p,1)<="9") p++
    }
    if (substr(s,p,1)==".") {
        p++
        if (substr(s,p,1)<"0" || substr(s,p,1)>"9") fail()
        while (substr(s,p,1)>="0" && substr(s,p,1)<="9") p++
    }
    c=substr(s,p,1)
    if (c=="e" || c=="E") {
        p++
        c=substr(s,p,1)
        if (c=="+" || c=="-") p++
        if (substr(s,p,1)<"0" || substr(s,p,1)>"9") fail()
        while (substr(s,p,1)>="0" && substr(s,p,1)<="9") p++
    }
    vraw=substr(s,start,p-start); vtype="number"
}
function array_value(    c) {
    if (++depth>512) fail()
    p++; ws()
    if (substr(s,p,1)=="]") { p++; depth--; return }
    while (1) {
        value(); ws(); c=substr(s,p,1)
        if (c=="]") { p++; depth--; return }
        if (c!=",") fail()
        p++; ws()
    }
}
function object_value(    root,k,h,t,sv,ss,se,sr,oid) {
    if (++depth>512) fail()
    oid=++objserial
    root=(depth==1)
    p++; ws()
    if (substr(s,p,1)=="}") { p++; depth--; return }
    while (1) {
        if (substr(s,p,1)!="\"") fail()
        string_token(); k=strval; h=keyhex(k)
        if ((oid SUBSEP h) in seen) fail()
        seen[oid SUBSEP h]=1
        ws(); if (substr(s,p,1)!=":") fail(); p++; ws()
        value(); t=vtype; sv=vstr; sr=vraw; ss=vstart; se=vend
        if (root) {
            if (mode=="queue" && k=="state") {
                qcount++; qtype=t; qstate=sv; qstart=ss; qend=se
            }
            if (mode=="loads" && (k=="left" || k=="right" || k=="limit")) {
                if (k=="left") { lcount++; ltype=t; lraw=sr }
                if (k=="right") { rcount++; rtype=t; rraw=sr }
                if (k=="limit") { mcount++; mtype=t; mraw=sr }
            }
        }
        ws();
        if (substr(s,p,1)=="}") { p++; depth--; return }
        if (substr(s,p,1)!=",") fail()
        p++; ws()
    }
}
function value(    c,start) {
    ws(); start=p; c=substr(s,p,1)
    vstr=""; vraw=""; vstart=0; vend=0
    if (c=="\"") {
        string_token(); vtype="string"; vstr=strval; vstart=strstart; vend=strend
    } else if (c=="{") {
        object_value(); vtype="object"
    } else if (c=="[") {
        array_value(); vtype="array"
    } else if (c=="t" && substr(s,p,4)=="true") { p+=4; vtype="boolean" }
    else if (c=="f" && substr(s,p,5)=="false") { p+=5; vtype="boolean" }
    else if (c=="n" && substr(s,p,4)=="null") { p+=4; vtype="null" }
    else if (c=="-" || (c>="0" && c<="9")) { number_token() }
    else fail()
}
function integer4(x) {
    if (x !~ /^(0|[1-9][0-9]*)$/ || length(x)>4) return 0
    return (x+0)<=9999
}
{
    # Reconstruct the byte stream from awk records; final tells whether the
    # source ended in LF, which ordinary awk record input does not retain.
    s=s $0 "\n"
}
END {
    if (failed) exit 2
    if (NR==0) s=""
    if (!final && length(s)>0) s=substr(s,1,length(s)-1)
    n=length(s); p=1; ws()
    if (substr(s,p,1)!="{") fail()
    value(); ws()
    if (p<=n) fail()
    if (mode=="queue") {
        if (qcount!=1 || qtype!="string") fail()
        if (qstate!="closed" && qstate!="open" && qstate!="full") fail()
        printf "%s\t%d\t%d\n",qstate,qstart,qend
    } else {
        if (lcount!=1 || rcount!=1 || mcount!=1) fail()
        if (ltype!="number" || rtype!="number" || mtype!="number") fail()
        if (!integer4(lraw) || !integer4(rraw) || !integer4(mraw)) fail()
        printf "%s\t%s\t%s\n",lraw,rraw,mraw
    }
}
AWK
status=$?
if (( status != 0 )); then exit "$status"; fi

qresult=$(printf '%s' "$q" | awk -v mode=queue -v final="$qfinal" -f "$tmpdir/parser.awk")
status=$?
if (( status != 0 )); then
    printf '%s\n' 'malformed queue.json' >&2
    exit 2
fi
IFS=$'\t' read -r oldstate qstart qend <<< "$qresult"
if [[ $oldstate == closed ]]; then
    exit 0
fi

if [[ ! -f $loads_file || ! -r $loads_file ]]; then
    printf '%s\n' 'loads.json must be a readable regular file' >&2
    exit 2
fi
lhex=$(od -An -v -t x1 "$loads_file" | tr -d ' \n')
status=$?
if (( status != 0 )); then exit "$status"; fi
if [[ $lhex == *00* ]]; then
    printf '%s\n' 'malformed loads.json' >&2
    exit 2
fi
loads=''
if IFS= read -r -d '' loads < "$loads_file"; then
    printf '%s\n' 'malformed loads.json' >&2
    exit 2
fi
lfinal=0
if [[ $loads == *$'\n' ]]; then lfinal=1; fi

lresult=$(printf '%s' "$loads" | awk -v mode=loads -v final="$lfinal" -f "$tmpdir/parser.awk")
status=$?
if (( status != 0 )); then
    printf '%s\n' 'malformed loads.json' >&2
    exit 2
fi
IFS=$'\t' read -r left right limit <<< "$lresult"
if (( left + right >= limit )); then
    newstate=full
else
    newstate=open
fi

# The old state was validated above as open/full. Replace only its exact
# string-token span, and leave the file byte-for-byte alone if state is unchanged.
old_token=${q:qstart-1:qend-qstart+1}
if [[ $old_token != \"*\" ]]; then
    printf '%s\n' 'internal state token check failed' >&2
    exit 2
fi
if [[ $oldstate == "$newstate" ]]; then
    exit 0
fi
prefix=${q:0:qstart-1}
suffix=${q:qend}
printf '%s"%s"%s' "$prefix" "$newstate" "$suffix" > "$tmpdir/newqueue"
status=$?
if (( status != 0 )); then exit "$status"; fi
mv -f -- "$tmpdir/newqueue" "$queue_file"
status=$?
if (( status != 0 )); then exit "$status"; fi
exit 0
