#!/bin/bash

# Refresh routes.json from the first healthy source.

if [[ $# -lt 1 || -z ${1-} ]]; then
    exit 1
fi
root=$1

# A disabled policy is a successful no-op; do not inspect any other path.
enabled=$(afdata read "$root/policy.json" /enabled --require-type boolean --raw) || exit 1
case $enabled in
    false) exit 0 ;;
    true) ;;
    *) exit 1 ;;
esac

# Only a valid boolean false permits trying the next source.
healthy=$(afdata read "$root/primary.json" /healthy --require-type boolean --raw) || exit 1
if [[ $healthy == true ]]; then
    source_dir=$root/primary
else
    healthy=$(afdata read "$root/backup.json" /healthy --require-type boolean --raw) || exit 1
    if [[ $healthy != true ]]; then
        exit 1
    fi
    source_dir=$root/backup
fi

# Validate every direct .json document, then atomically publish sorted unique
# names for the active entries. The query also includes hidden filenames.
afdata query --directory "$source_dir" --suffix .json \
    --require /live --type boolean \
    --require /name --type nonempty-string \
    --where /live --equals-json true \
    --select /name --sort --unique --to json \
    --output-file "$root/routes.json" --replace || exit 1
