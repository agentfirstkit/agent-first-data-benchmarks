#!/bin/bash
# Enable delivery.alerts.enabled in monitor.toml without rewriting any other bytes.
set -u
export LC_ALL=C

if (( $# < 1 )); then
    exit 2
fi
root=$1
if [[ $root != /* ]]; then root=./$root; fi
file=$root/monitor.toml
if [[ ! -d $root || -L $root || ! -f $file || -L $file ]]; then
    exit 1
fi
# A CR is permitted only as part of a CRLF line ending, not at an unterminated EOF.
while :; do
    check_line=
    if IFS= read -r check_line; then check_lf=1; else check_lf=0; fi
    if (( ! check_lf )) && [[ -z $check_line ]]; then break; fi
    if (( ! check_lf )) && [[ $check_line == *$'\r' ]]; then exit 1; fi
    (( check_lf )) || break
done < "$file"

# Parse and validate before creating or changing any file. The parser returns the
# one-based physical line and byte column of the target boolean.
location=$(awk '
function bad() { failed=1 }
function ch(    c) { c=substr(src,p,1); return c }
function hws(    c) { while (p<=n && (ch()==" " || ch()=="\t")) p++ }
function ws(    c) { while (p<=n && (ch()==" " || ch()=="\t" || ch()=="\n")) p++ }
function vws() { while (1) { ws(); if(ch()=="#") skipcomment(); else break } }
function ishex(c) { return c ~ /^[0-9A-Fa-f]$/ }
function hexval(s,    i,v,c) { v=0; for(i=1;i<=length(s);i++){c=tolower(substr(s,i,1)); v=v*16+index("0123456789abcdef",c)-1} return v }
function esc(    c,k,digits,v) {
    # p points at backslash in a basic string/key; append decoded char to dec.
    p++
    if(p>n) { bad(); return }
    c=ch(); p++
    if(c=="b") dec=dec sprintf("%c",8)
    else if(c=="t") dec=dec "\t"
    else if(c=="n") dec=dec "\n"
    else if(c=="f") dec=dec sprintf("%c",12)
    else if(c=="r") dec=dec "\r"
    else if(c=="\"" || c=="\\") dec=dec c
    else if(c=="u" || c=="U") {
        k=(c=="u"?4:8); digits=substr(src,p,k)
        if(length(digits)!=k || digits !~ /^[0-9A-Fa-f]+$/) { bad(); return }
        v=hexval(digits); p+=k
        if(v>1114111 || (v>=55296 && v<=57343)) { bad(); return }
        if(v<128) dec=dec sprintf("%c",v)
        else dec=dec "~" sprintf("%08x",v) "~"
    } else bad()
}
function keyatom(    q,m,c,start) {
    atom=""; q=ch()
    if(q=="\047" || q=="\"") {
        p++; dec=""
        while(p<=n) {
            c=ch()
            if(c==q) { p++; atom=dec; return 1 }
            if(c=="\n" || c=="\r" || c=="\000") { bad(); return 0 }
            if(c=="\t" || c ~ /[[:cntrl:]]/) { bad(); return 0 }
            if(q=="\"" && c=="\\") esc()
            else { dec=dec c; p++ }
        }
        bad(); return 0
    }
    start=p
    while(p<=n && ch() ~ /^[A-Za-z0-9_-]$/) p++
    if(p==start) { bad(); return 0 }
    atom=substr(src,start,p-start); return 1
}
function keypath(out,    count,k) {
    out=""; count=0; hws()
    while(!failed) {
        if(!keyatom()) return ""
        k=atom
        if(count++) out=out SUBSEP k; else out=k
        hws()
        if(ch()!=".") break
        p++; hws()
    }
    return out
}
function strval(    q,multi,c,run,start) {
    q=ch(); multi=(substr(src,p,3)==q q q)
    if(multi) p+=3; else p++
    # Opening newline in a multiline string is discarded.
    if(multi && ch()=="\n") p++
    while(p<=n) {
        c=ch()
        if(c=="\000" || (c ~ /[[:cntrl:]]/ && c!="\n" && c!="\t" && c!="\r")) { bad(); return "string" }
        if(multi && substr(src,p,3)==q q q) {
            run=3; while(substr(src,p+run,1)==q) run++
            if(run>5) { bad(); return "string" }
            p+=run; return "string"
        }
        if(!multi && c==q) { p++; return "string" }
        if(!multi && c=="\n") { bad(); return "string" }
        if(q=="\"" && c=="\\") {
            p++
            if(multi) {
                # A backslash followed by newline folds the newline and indentation.
                if(ch()=="\n") { p++; while(ch()==" " || ch()=="\t" || ch()=="\n") p++; continue }
                p--
            }
            dec=""; esc()
        } else p++
    }
    bad(); return "string"
}
function validdatetime(s,    y,m,d,lim,hh,mm,ss,t) {
    if(s ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\\.[0-9]+)?$/) {
        hh=substr(s,1,2)+0; mm=substr(s,4,2)+0; ss=substr(s,7,2)+0
        return hh<24 && mm<60 && ss<60
    }
    y=substr(s,1,4)+0; m=substr(s,6,2)+0; d=substr(s,9,2)+0
    if(m<1 || m>12) return 0
    lim=(m==2?28:((m==4 || m==6 || m==9 || m==11)?30:31))
    if(m==2 && (y%400==0 || (y%4==0 && y%100!=0))) lim=29
    if(d<1 || d>lim) return 0
    if(length(s)==10) return 1
    t=substr(s,12,8)
    hh=substr(t,1,2)+0; mm=substr(t,4,2)+0; ss=substr(t,7,2)+0
    if(hh>=24 || mm>=60 || ss>=60) return 0
    if(substr(s,11,1)!="T" && substr(s,11,1)!="t" && substr(s,11,1)!=" ") return 0
    if(length(s)>19 && substr(s,20,1)!="." && substr(s,20,1)!="Z" && substr(s,20,1)!="z" && substr(s,20,1)!="+" && substr(s,20,1)!="-") return 0
    return 1
}
function record(full,typ,pos) {
    if(seenAssign[full]++) bad()
    if(full=="delivery" SUBSEP "alerts" SUBSEP "enabled") {
        targetCount++
        if(targetCount>1 || typ!="bool") bad()
        else if(substr(src,pos,5)=="true") already=1
        else if(substr(src,pos,5)=="false") targetPos=pos
        else bad()
    }
}
function value(path,    c,start,tok,depth,comma,kt,save,child,itempath,typ,pos) {
    ws(); start=p; c=ch(); vpos=start
    if(c=="\"" || c=="\047") { vtype=strval(); return vtype }
    if(c=="[") {
        p++; vws()
        if(ch()=="]") { p++; vtype="array"; return vtype }
        while(!failed) {
            itempath="!ARRAY!" ++arrayCount
            value(itempath); vws()
            if(ch()==",") { p++; vws(); if(ch()=="]") { p++; break } }
            else if(ch()=="]") { p++; break }
            else { bad(); break }
        }
        vtype="array"; return vtype
    }
    if(c=="{") {
        p++; vws()
        if(ch()=="}") { p++; vtype="inline"; return vtype }
        while(!failed) {
            save=p; kt=keypath("inline"); if(p==save) { bad(); break }
            hws(); if(ch()!="=") { bad(); break }; p++
            child=(path==""?kt:path SUBSEP kt); hws(); pos=p
            typ=value(child); record(child,typ,pos); vws()
            if(ch()==",") { p++; vws(); if(ch()=="}") { p++; break } }
            else if(ch()=="}") { p++; break }
            else { bad(); break }
        }
        vtype="inline"; return vtype
    }
    start=p
    while(p<=n && ch()!=" " && ch()!="\t" && ch()!="\n" && ch()!="," && ch()!="]" && ch()!="}" && ch()!="#") p++
    tok=substr(src,start,p-start)
    if(tok=="true" || tok=="false") vtype="bool"
    else if(tok ~ /^[+-]?(0|[1-9]([0-9]|_[0-9])*)$/ || tok ~ /^0x[0-9A-Fa-f]([0-9A-Fa-f]|_[0-9A-Fa-f])*$/ || tok ~ /^0o[0-7]([0-7]|_[0-7])*$/ || tok ~ /^0b[01]([01]|_[01])*$/) vtype="number"
    else if(tok ~ /^[+-]?((0|[1-9]([0-9]|_[0-9])*)\.[0-9]([0-9]|_[0-9])*([eE][+-]?[0-9]([0-9]|_[0-9])*)?|[0-9]([0-9]|_[0-9])*[eE][+-]?[0-9]([0-9]|_[0-9])*)$/ || tok ~ /^[+-]?(inf|nan)$/) vtype="number"
    else if(tok ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]([Tt ][0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?([Zz]|[+-][0-9][0-9]:[0-9][0-9])?)?$/ || tok ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?$/) { if(validdatetime(tok)) vtype="date"; else { bad(); vtype="invalid" } }
    else { bad(); vtype="invalid" }
    if(p==start) bad()
    return vtype
}
function skipcomment() { if(ch()=="#") while(p<=n && ch()!="\n") p++ }
function eol() { hws(); skipcomment(); if(ch()=="\n") p++; else if(p<=n) bad() }
function linecol(pos,    i,l,c) { l=1; for(i=1;i<pos;i++) if(substr(src,i,1)=="\n") l++; c=pos-lineStart[l]+1; print l, c }
function document(    ctx,arr,head,k,eqpos,full,vtype0,vs,oldp,parts) {
    ctx=""; p=1
    while(p<=n && !failed) {
        ws(); if(p>n) break
        if(ch()=="#") { skipcomment(); if(ch()=="\n") p++; continue }
        if(ch()=="[") {
            p++; arr=0; if(ch()=="[") { arr=1; p++ }
            hws(); head=keypath("header"); hws()
            if(ch()!="]") { bad(); break }; p++
            if(arr) { if(ch()!="]") { bad(); break }; p++ }
            if(!arr && seenTable[head]++) bad()
            hws(); skipcomment(); if(ch()=="\n") p++
            else if(p<=n) { bad(); break }
            # Key paths use SUBSEP as an internal separator.
            ctx=head
            if(arr) ctx="!ARRAY!" SUBSEP ++arrayCount SUBSEP head
            continue
        }
        head=keypath("assignment"); if(head=="") { bad(); break }
        hws(); if(ch()!="=") { bad(); break }; p++; hws()
        full=(ctx==""?head:ctx SUBSEP head)
        vs=p; vtype0=value(full); record(full,vtype0,vs)
        hws(); skipcomment()
        if(ch()=="\n") p++
        else if(p<=n) { bad(); break }
    }
}
BEGIN { failed=0; targetCount=0; already=0; targetPos=0 }
{
    row=$0
    if(substr(row,length(row),1)=="\r") row=substr(row,1,length(row)-1)
    if(index(row,"\r")) failed=1
    for(ci=1;ci<=length(row);ci++) {
        cc=substr(row,ci,1)
        if(cc ~ /[[:cntrl:]]/ && cc!="\t") failed=1
    }
    lineStart[NR]=length(src)+1
    src=src row "\n"
}
END {
    n=length(src)
    if(!failed) document()
    if(failed || targetCount!=1 || already || !targetPos) exit 1
    linecol(targetPos)
}
' "$file") || exit 1

read -r edit_line edit_col <<< "$location"
[[ $edit_line =~ ^[0-9]+$ && $edit_col =~ ^[0-9]+$ ]] || exit 1

# The temporary file is removed on every exit path. It is created only after
# the original file has passed validation.
tmp=$(mktemp "$root/.monitor.toml.XXXXXX") || exit 1
cleanup() { rm -f -- "$tmp"; }
trap cleanup EXIT HUP INT TERM
line_no=0
while :; do
    line=
    if IFS= read -r line; then had_lf=1; else had_lf=0; fi
    if (( ! had_lf )) && [[ -z $line ]]; then break; fi
    ((line_no+=1))
    if (( line_no == edit_line )); then
        line=${line:0:$((edit_col-1))}true${line:$((edit_col+4))}
    fi
    if ! printf '%s' "$line" >> "$tmp"; then exit 1; fi
    if (( had_lf )); then
        if ! printf '\n' >> "$tmp"; then exit 1; fi
    else
        break
    fi
done < "$file"
if (( line_no < edit_line )); then exit 1; fi
if ! cp -- "$tmp" "$file"; then exit 1; fi
exit 0
