# Fix log

Symptom, cause, fix — and the rule to carry forward.

## OrbStack commands showed Size on Disk 0 (2026-12-14, M1)

- Symptom: `docker`, `orb`, `orbctl` scanned with size 0 ("—") while
  other symlinked commands showed real sizes.
- Cause: the scanner resolved only one symlink hop. OrbStack chains
  links (`/usr/local/bin/docker → …/xbin/docker → docker-tools`), so
  the one-hop destination was itself a symlink, not a regular file.
- Fix: follow the destination chain (up to 10 hops, relative hops
  against each link's folder) in `FolderScanner`; a missing final
  target keeps its lexical path for broken-link classification.
- Rule: never trust one hop of a symlink — resolve the whole chain,
  and let a broken end report its target path instead of vanishing.
