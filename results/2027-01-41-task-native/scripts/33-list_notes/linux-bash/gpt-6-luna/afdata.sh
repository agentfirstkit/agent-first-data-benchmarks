#!/bin/bash

if (( $# != 1 )); then
    exit 2
fi

root=$1
if [[ -z $root ]]; then
    exit 2
fi
if [[ $root != /* ]]; then
    root=./$root
fi

if [[ ! -d $root ]]; then
    exit 1
fi
notes=$root/notes
if [[ ! -d $notes ]]; then
    exit 1
fi

index=$root/index.json
if [[ -e $index || -L $index ]]; then
    if [[ ! -f $index || -L $index ]]; then
        exit 1
    fi
fi

if LC_ALL=C afdata file list "$notes" --suffix .md --relative --output-file "$index" --replace; then
    exit 0
else
    exit 1
fi
