#!/usr/bin/env bash
# Gets the movie suggester's code before Docker starts it. Run again to update.
# The code is in a private repo, so it comes over SSH with a read-only deploy
# key (~/.ssh/movies_deploy, ssh nickname github-movies). See README.md.
set -euo pipefail
cd "$(dirname "$0")"

# ./data holds your ratings and TMDB key: make it yours and private before
# Docker sees it (if Docker made it, root would own it).
install -d -m 700 data

if [[ -d app/.git ]]; then
  git -C app pull --ff-only
else
  git clone git@github-movies:tmaio1/movie-suggester.git app
fi
