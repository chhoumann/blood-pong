#!/bin/sh
# Builds the film rig from the game as it stands. Then: MODE=0 SEEDS=n scouts matches, MODE=1 SEED=n
# lists one match, MODE=2 SEED=n SHOTS=file SIZE=px OUT=file shoots it.
set -eu
here=$(cd "$(dirname "$0")" && pwd); export WORK="${WORK:-/tmp/pong-launch}"; export LOG="${LOG:-$WORK/log.txt}"
mkdir -p "$WORK/game"
if [ "${BUILD:-1}" = 1 ]; then
  rsync -a --delete --exclude .blood --exclude .git --exclude /pong --exclude /launch --exclude /screenshots "$here/../" "$WORK/game/"
  cp "$here/film.blood" "$WORK/game/src/"; cp "$here/film.m" "$WORK/game/native/"
  cd "$WORK/game"
  sed -i '' 's#native/stage.m#native/film.m#; s#entry: "pong.main"#entry: "pong.film.main"#' package.blood
  # The end card is more boxes than Metal takes inline.
  perl -pi -e 's/\[e setBytes:lit length:lit_n \* sizeof \*lit atIndex:1\]/[e setBuffer:[S.device newBufferWithBytes:lit length:lit_n * sizeof *lit options:0] offset:0 atIndex:1]/; s/\[e setFragmentBytes:lit length:k->count \* sizeof \*lit atIndex:1\];//' native/stage.m
  blood build --release pong.film.main -o "$WORK/film" > "$WORK/build.txt" 2>&1 || { cat "$WORK/build.txt"; exit 1; }
fi
exec "$WORK/film"
