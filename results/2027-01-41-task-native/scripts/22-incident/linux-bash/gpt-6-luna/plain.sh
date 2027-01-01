#!/bin/bash
set -o pipefail

if (($# < 1)); then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 1
fi
root=$1
ticket=$root/ticket.json

if [[ ! -d "$root" || -L "$root" || ! -f "$ticket" || -L "$ticket" ]]; then
    printf '%s\n' 'invalid ROOT or ticket.json' >&2
    exit 1
fi

parse_json() {
    local file=$1 kind=$2 rewrite=${3:-0} replacement=${4:-}
    LC_ALL=C od -An -v -tu1 "$file" | LC_ALL=C awk \
        -v kind="$kind" -v rewrite="$rewrite" -v replacement="$replacement" '
function fail() { bad=1 }
function ws() {
    while (p<=n && (b[p]==32 || b[p]==9 || b[p]==10 || b[p]==13)) p++
}
function hexval(x) {
    if (x>=48 && x<=57) return x-48
    if (x>=65 && x<=70) return x-55
    if (x>=97 && x<=102) return x-87
    return -1
}
function parseString(    start,c,e,h,j,cp,k,need,x,y,z,w) {
    if (b[p]!=34) { fail(); return }
    start=p; p++; decoded=""
    while (p<=n && !bad) {
        c=b[p]
        if (c==34) { p++; strStart=start; strEnd=p; return }
        if (c<32) { fail(); return }
        if (c==92) {
            p++
            if (p>n) { fail(); return }
            e=b[p]
            if (e==34 || e==92 || e==47) { decoded=decoded sprintf("%c",e); p++; continue }
            if (e==98 || e==102 || e==110 || e==114 || e==116) {
                # Escaped controls cannot be part of any field name or accepted phase.
                decoded=decoded "?"; p++; continue
            }
            if (e!=117) { fail(); return }
            p++; cp=0
            for (j=0;j<4;j++) {
                if (p>n || (h=hexval(b[p]))<0) { fail(); return }
                cp=cp*16+h; p++
            }
            if (cp>=0 && cp<128 && cp>=32) decoded=decoded sprintf("%c",cp)
            else decoded=decoded "?"
            continue
        }
        if (c<128) { decoded=decoded sprintf("%c",c); p++; continue }
        # Validate raw UTF-8 and make non-ASCII characters non-matching for ASCII field names.
        if (c>=194 && c<=223) need=1
        else if (c>=224 && c<=239) need=2
        else if (c>=240 && c<=244) need=3
        else { fail(); return }
        x=(p+1<=n ? b[p+1] : -1)
        if (x<128 || x>191) { fail(); return }
        if ((c==224 && x<160) || (c==237 && x>159) || (c==240 && x<144) || (c==244 && x>143)) { fail(); return }
        for (j=2;j<=need;j++) {
            y=(p+j<=n ? b[p+j] : -1)
            if (y<128 || y>191) { fail(); return }
        }
        p+=need+1; decoded=decoded "?"
    }
    fail()
}
function literal(word,    i) {
    for (i=1;i<=length(word);i++) {
        if (p>n || b[p]!=ord(substr(word,i,1))) { fail(); return }
        p++
    }
}
function ord(ch) { return index("truefalsnul",ch) ? ordmap[ch] : -999 }
function number(    c,digits) {
    if (b[p]==45) p++
    if (p>n) { fail(); return }
    if (b[p]==48) p++
    else if (b[p]>=49 && b[p]<=57) { while (p<=n && b[p]>=48 && b[p]<=57) p++ }
    else { fail(); return }
    if (p<=n && b[p]==46) {
        p++; digits=0
        while (p<=n && b[p]>=48 && b[p]<=57) { p++; digits++ }
        if (!digits) fail()
    }
    if (p<=n && (b[p]==69 || b[p]==101)) {
        p++; if (p<=n && (b[p]==43 || b[p]==45)) p++
        digits=0
        while (p<=n && b[p]>=48 && b[p]<=57) { p++; digits++ }
        if (!digits) fail()
    }
}
function parseArray(    c) {
    p++; ws(); if (bad) return
    if (b[p]==93) { p++; return }
    while (!bad) {
        parseValue(""); if (bad) return
        ws(); c=b[p]
        if (c==93) { p++; return }
        if (c!=44) { fail(); return }
        p++; ws()
    }
}
function roleFor(key) {
    if (kind=="ticket") {
        if (key=="phase") return "phase"
        if (key=="acknowledged") return "ack"
    } else if (kind=="signals") {
        if (key=="critical") return "critical"
        if (key=="muted") return "muted"
    } else if (key=="down") return "down"
    return ""
}
function parseObject(top,    key,role,c) {
    p++; ws(); if (bad) return
    if (b[p]==125) { p++; return }
    while (!bad) {
        if (b[p]!=34) { fail(); return }
        parseString(); if (bad) return
        key=decoded; ws()
        if (b[p]!=58) { fail(); return }
        p++; ws(); role=(top ? roleFor(key) : "")
        parseValue(role); if (bad) return
        ws(); c=b[p]
        if (c==125) { p++; return }
        if (c!=44) { fail(); return }
        p++; ws()
    }
}
function parseValue(role,    c,v) {
    ws(); c=b[p]
    if (role=="phase") {
        if (c!=34) { fail(); return }
        parseString(); if (!bad) { phase=decoded; phaseStart=strStart; phaseEnd=strEnd; havePhase=1 }
        return
    }
    if (role=="critical" || role=="muted" || role=="down") {
        if (c==116) { literal("true"); v=1 }
        else if (c==102) { literal("false"); v=0 }
        else { fail(); return }
        if (!bad) { if (role=="critical") { critical=v; haveCritical=1 }
                    else if (role=="muted") { muted=v; haveMuted=1 }
                    else { down=v; haveDown=1 } }
        return
    }
    if (role=="ack") {
        haveAck=1; ackBool=0; ackValue=0
        if (c==116) { literal("true"); if (!bad) { ackBool=1; ackValue=1 }; return }
        if (c==102) { literal("false"); if (!bad) ackBool=1; return }
        parseValue(""); return
    }
    if (c==34) { parseString(); return }
    if (c==123) { parseObject(0); return }
    if (c==91) { parseArray(); return }
    if (c==116) { literal("true"); return }
    if (c==102) { literal("false"); return }
    if (c==110) { literal("null"); return }
    if (c==45 || (c>=48 && c<=57)) { number(); return }
    fail()
}
BEGIN {
    ordmap["t"]=116; ordmap["r"]=114; ordmap["u"]=117; ordmap["e"]=101
    ordmap["f"]=102; ordmap["a"]=97; ordmap["l"]=108; ordmap["s"]=115
    ordmap["n"]=110
}
{ for (i=1;i<=NF;i++) b[++n]=$i }
END {
    if (bad) exit 1
    p=1; ws()
    if (b[p]!=123) fail(); else parseObject(1)
    ws(); if (p<=n) fail()
    if (kind=="ticket") {
        if (!havePhase || (phase!="open" && phase!="paged" && phase!="closed")) fail()
    } else if (kind=="signals") {
        if (!haveCritical || !haveMuted) fail()
    } else if (!haveDown) fail()
    if (bad) exit 1
    if (rewrite) {
        for (i=1;i<=n;i++) {
            if (i==phaseStart) { printf "\"%s\"", replacement; i=phaseEnd-1 }
            else printf "%c", b[i]
        }
    } else if (kind=="ticket") {
        printf "%s %d %d\n", phase, haveAck, (ackBool && ackValue)
    } else if (kind=="signals") printf "%d %d\n", critical, muted
    else printf "%d\n", down
}'
}

# Parse ticket completely first. Its phase alone determines whether more files are read.
if ! ticket_info=$(parse_json "$ticket" ticket); then
    printf '%s\n' 'invalid ticket.json' >&2
    exit 1
fi
read -r phase ack_present ack_true <<< "$ticket_info"
if [[ $phase == closed ]]; then
    exit 0
fi
if [[ $phase != open && $phase != paged ]]; then
    printf '%s\n' 'invalid ticket phase' >&2
    exit 1
fi

signals=$root/signals.json
if [[ ! -f "$signals" || -L "$signals" ]]; then
    printf '%s\n' 'missing signals.json' >&2
    exit 1
fi
if ! signal_info=$(parse_json "$signals" signals); then
    printf '%s\n' 'invalid signals.json' >&2
    exit 1
fi
read -r critical muted <<< "$signal_info"

if [[ $muted == 1 ]]; then
    target=open
elif [[ $critical == 1 ]]; then
    target=paged
else
    east=$root/east.json
    west=$root/west.json
    if [[ ! -f "$east" || -L "$east" || ! -f "$west" || -L "$west" ]]; then
        printf '%s\n' 'missing east.json or west.json' >&2
        exit 1
    fi
    if ! east_info=$(parse_json "$east" location); then
        printf '%s\n' 'invalid east.json' >&2
        exit 1
    fi
    if ! west_info=$(parse_json "$west" location); then
        printf '%s\n' 'invalid west.json' >&2
        exit 1
    fi
    read -r east_down <<< "$east_info"
    read -r west_down <<< "$west_info"
    if [[ $east_down == 1 && $west_down == 1 ]]; then target=paged; else target=open; fi
fi

if [[ $phase == paged && $target == open && ( $ack_present != 1 || $ack_true != 1 ) ]]; then
    printf '%s\n' 'ticket must be acknowledged before reopening' >&2
    exit 1
fi
if [[ $phase == "$target" ]]; then
    exit 0
fi

tmp=$(mktemp "$root/.ticket.json.XXXXXX") || exit 1
cleanup() { rm -f "$tmp"; }
trap cleanup EXIT HUP INT TERM
if ! parse_json "$ticket" ticket 1 "$target" > "$tmp"; then
    printf '%s\n' 'could not create updated ticket.json' >&2
    exit 1
fi
if ! cp "$tmp" "$ticket"; then
    printf '%s\n' 'could not update ticket.json' >&2
    exit 1
fi
if ! rm -f "$tmp"; then
    printf '%s\n' 'could not remove temporary file' >&2
    exit 1
fi
trap - EXIT HUP INT TERM
exit 0
