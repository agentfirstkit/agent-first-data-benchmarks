#!/bin/bash
if (($# < 1)); then printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2; exit 2; fi
LC_ALL=C; export LC_ALL
[[ -d $1 ]] || { printf 'ROOT is not a directory\n' >&2; exit 1; }
root=$(cd -- "$1" && pwd -P) || exit 1
src=$root/src
[[ -d $src ]] || { printf 'missing src directory\n' >&2; exit 1; }
out=$root/names.json
[[ ! -e $out || -f $out ]] || { printf 'names.json is not a regular file\n' >&2; exit 1; }
shopt -s globstar dotglob nullglob
files=( "$src"/**/pyproject.toml )
records=()
for file in "${files[@]}"; do
  [[ -f $file ]] || continue
  iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1 || { printf 'invalid UTF-8: %s\n' "$file" >&2; exit 1; }
  record=$(awk '
function fail(){bad=1}
function trim(x){sub(/^[ \t]+/,"",x);sub(/[ \t]+$/,"",x);return x}
function utf8(c){if(c<128)return sprintf("%c",c);if(c<2048)return sprintf("%c%c",192+int(c/64),128+c%64);if(c<65536)return sprintf("%c%c%c",224+int(c/4096),128+int(c/64)%64,128+c%64);return sprintf("%c%c%c%c",240+int(c/262144),128+int(c/4096)%64,128+int(c/64)%64,128+c%64)}
function hexbytes(x,    i,c,k,h,r){h="0123456789ABCDEF";r="";for(i=1;i<=length(x);i++){c=substr(x,i,1);k=index(chars,c)-1;if(k<0){fail();return ""}r=r substr(h,int(k/16)+1,1) substr(h,k%16+1,1)}return r}
function strval(x, q,    i,c,e,r,j,k,cp,d){
 x=trim(x);q=substr(x,1,1);if((q!="\""&&q!="\047")||substr(x,length(x),1)!=q||length(x)<2){fail();return ""}
 r="";for(i=2;i<length(x);i++){c=substr(x,i,1);if(c==q){fail();return ""}if(q=="\047"){r=r c;continue}if(c!="\\"){if(c<" "){fail();return ""}r=r c;continue}i++;e=substr(x,i,1);if(e=="n")r=r "\n";else if(e=="r")r=r "\r";else if(e=="t")r=r "\t";else if(e=="b")r=r sprintf("%c",8);else if(e=="f")r=r sprintf("%c",12);else if(e=="\""||e=="\\")r=r e;else if(e=="u"||e=="U"){k=(e=="u"?4:8);cp=0;for(j=1;j<=k;j++){d=index("0123456789abcdefABCDEF",substr(x,i+j,1))-1;if(d<0){fail();return ""}cp=cp*16+d}if(cp>1114111||(cp>=55296&&cp<=57343)){fail();return ""}i+=k;r=r utf8(cp)}else{fail();return ""}}
 return r
}
function quote(x,    i,c,r){r="\"";for(i=1;i<=length(x);i++){c=substr(x,i,1);if(c=="\"")r=r "\\\"";else if(c=="\\")r=r "\\\\";else if(c=="\n")r=r "\\n";else if(c=="\r")r=r "\\r";else if(c=="\t")r=r "\\t";else if(c<" ")r=r sprintf("\\u%04x",index(ctrl,c));else r=r c}return r "\""}
function uncomment(x,    i,c,q,esc){q="";esc=0;for(i=1;i<=length(x);i++){c=substr(x,i,1);if(q!=""){if(q=="\""&&c=="\\"&&!esc)esc=1;else{if(c==q&&!esc)q="";esc=0}}else if(c=="\""||c=="\047")q=c;else if(c=="#")return substr(x,1,i-1)}return x}
function scancontainer(x,    i,c,q,esc){q="";esc=0;for(i=1;i<=length(x);i++){c=substr(x,i,1);if(q!=""){if(q=="\""&&c=="\\"&&!esc)esc=1;else{if(c==q&&!esc)q="";esc=0}continue}if(c=="\""||c=="\047")q=c;else if(c=="#")break;else if(c=="["||c=="{")depth++;else if(c=="]"||c=="}"){depth--;if(depth<0){fail();depth=0}}}cont=(depth>0)}
function validvalue(x,    c){x=trim(x);c=substr(x,1,1);if(c=="["||c=="{"){depth=0;scancontainer(x);return}if(c=="\""||c=="\047"){if(substr(x,1,3)==c c c)return;strval(x);return}if(x=="true"||x=="false"||x ~ /^[+-]?(inf|nan)$/||x ~ /^[+-]?(0x[0-9A-Fa-f]([0-9A-Fa-f]|_)*|0o[0-7]([0-7]|_)*|0b[01]([01]|_)*|[0-9]([0-9]|_)*)$/||x ~ /^[+-]?[0-9]([0-9]|_)*([.][0-9]([0-9]|_)*)?([eE][+-]?[0-9]([0-9]|_)*)?$/||x ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$/||x ~ /^[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?$/)return;fail()}
BEGIN{chars=sprintf("%c",0);for(i=1;i<256;i++){chars=chars sprintf("%c",i);ctrl=ctrl sprintf("%c",i)} }
{
 if(cont){scancontainer($0);next}
 line=$0;sub(/\r$/,"",line);if(NR==1)sub(/^\357\273\277/,"",line);line=trim(uncomment(line));if(line=="")next
 if(line ~ /^\[\[/){if(line !~ /^\[\[.*\]\]$/)fail();section="";next}
 if(line ~ /^\[/){if(line !~ /^\[[^][]+\]$/)fail();section=trim(substr(line,2,length(line)-2));if(substr(section,1,1)=="\""||substr(section,1,1)=="\047")section=strval(section);next}
 eq=index(line,"=");if(!eq){fail();next}
 key=trim(substr(line,1,eq-1));rhs=trim(substr(line,eq+1));if(substr(key,1,1)=="\""||substr(key,1,1)=="\047")key=strval(key);if(key==""||rhs=="")fail()
 validvalue(rhs)
 if((section=="project"&&key=="name")||(section==""&&key=="project.name")){if(found++)fail();name=strval(rhs)}
}
END{if(bad||cont||!found||name=="")exit 1;print hexbytes(name) "\t" quote(name)}
' "$file") || { printf 'invalid TOML or missing project.name: %s\n' "$file" >&2; exit 1; }
  records+=( "$record" )
done
for ((i=1;i<${#records[@]};i++)); do
  x=${records[i]}; key=${x%%$'\t'*}; j=$i
  while ((j>0)); do
    prev=${records[j-1]%%$'\t'*}
    [[ $key < $prev ]] || break
    records[j]=${records[j-1]}; ((j--))
  done
  records[j]=$x
done
tmp=$(mktemp "$root/.names.json.XXXXXX") || exit 1
trap 'rm -f -- "$tmp"' EXIT HUP INT TERM
{
  printf '['
  for ((i=0;i<${#records[@]};i++)); do ((i)) && printf ','; printf '%s' "${records[i]#*$'\t'}"; done
  printf ']\n'
} >"$tmp" || exit 1
mv -f -- "$tmp" "$out" || exit 1
trap - EXIT HUP INT TERM
exit 0
