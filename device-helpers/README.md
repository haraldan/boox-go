# One-off helper scripts from the Go

These were pushed to `/data/local/tmp` on the Go during the November 2026 restore and run there with `sh`.
Kept as worked examples; the reusable versions are in `lib\library.ps1`.

| File | What it did |
| --- | --- |
| `q.sh` | Query: progress, reading status and `extraAttributes` of «Слушаю и повинуюсь» |
| `u.sh` | Update: restored «Слушаю и повинуюсь» to the Go's own position 420/531 (progress + extraAttributes), escaped for `content update --bind` |
| `t.sh` | Test of the `\:` escape on a non-existent row (`id=-1`), changes nothing |
| `dbg.sh`, `t2.sh` | Debugging how sh splits the long `--bind` argument (prints the arguments instead of running anything) |

`u.sh` writes a fixed value to whichever row matches its where clause; don't run it on a re-created
library without checking the where clause first.
