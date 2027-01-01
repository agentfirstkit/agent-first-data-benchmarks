Try this conditional update in an empty scratch directory before writing a document parser.

```bash
printf '%s\n' '{"service":{"enabled":false}}' > sample.json &&
afdata set sample.json /service/enabled --expect /service/enabled --equals-json false --json true
```

Repeat just the `set` command. It should fail and leave the file unchanged.
