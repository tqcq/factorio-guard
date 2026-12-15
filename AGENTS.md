# factorio-guard

Zone-based protection (pure event-interception layer) + automatic permission-group
assignment for Factorio 2.1 multiplayer servers. English-only runtime strings.
Zero prototype surface: control.lua + settings.lua only, no data.lua.

## Environment
- Lua syntax gate (any Lua 5.x luac): `luac -p control.lua settings.lua`
- Optional one-shot headless smoke via docker (`factoriotools/factorio:latest`,
  `--create`+`--load`, assert no script errors in factorio-current.log);
  bench scripts live under `.bench/runs/`, never in the product tree.

## Build
- Package from a clean copy: the zip must be named `{name}_{version}.zip`
  (e.g. `factorio-guard_0.1.0.zip`) per the Factorio mod-structure spec; the folder
  inside the zip has no naming restriction. Output goes to `.bench/dist/`.

## Test
- Full = syntax gate + headless load smoke (log contains no script error raised
  by this mod) + locale discipline grep.

## Gates
- No CJK characters in product files:
  `grep -rnP '[\x{4e00}-\x{9fff}]' --include='*.lua' --include='*.cfg' --include='*.json' . | grep -v './.bench'`
  must return zero lines.
- info.json mandatory fields present: name, version, title, author, factorio_version.
- All player-facing strings resolve through locale keys (no hardcoded literals in
  captions, prints, or command descriptions).
