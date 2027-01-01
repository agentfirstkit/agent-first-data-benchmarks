# Side-by-Side Delivered Script Exhibits

Unmodified scripts submitted by DeepSeek V4.1 Flash during the real-VM 41-task benchmark (both arms passed every hidden test case):

| Exhibit | Plain Shell | With `afdata` | Cost & Token Delta |
|---|---|---|---|
| `packages` (macOS Zsh) | [`packages-mac-zsh-plain.zsh`](packages-mac-zsh-plain.zsh) — 1,021 lines (27,838 B), 79,422 thinking tokens, 835.3 s, $0.03463 | [`packages-mac-zsh-afdata.zsh`](packages-mac-zsh-afdata.zsh) — 41 lines (908 B), 8,051 thinking tokens, 145.6 s, $0.00443 | **−87.2% cost (7.8× cheaper)**, **9.9× fewer thinking tokens**, **25× shorter** |
| `start_alerts` (Linux Bash) | 799 lines (24,018 B), 50,838 thinking tokens, 565.0 s, $0.01997 | [`start-alerts-linux-bash-afdata.sh`](start-alerts-linux-bash-afdata.sh) — 41 lines (943 B), 3,422 thinking tokens, 78.3 s, $0.00228 | **−88.6% cost (8.8× cheaper)**, **14.9× fewer thinking tokens**, **19.5× shorter** |
