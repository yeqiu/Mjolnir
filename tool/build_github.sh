#!/usr/bin/env bash
# Dispatch the GitHub Actions build that runs macOS and Windows in parallel.
# Usage: ./tool/build_github.sh [--apk] [--wait] [--no-release] [--repo owner/name] [--ref main]
set -euo pipefail

repo="${GITHUB_REPOSITORY:-yeqiu/Mjolnir}"
ref="${GITHUB_REF_NAME:-main}"
build_apk=false
publish_release=true
wait_for_run=false

while (($#)); do
  case "$1" in
    --apk) build_apk=true ;;
    --no-apk) build_apk=false ;;
    --no-release) publish_release=false ;;
    --wait) wait_for_run=true ;;
    --repo) shift; [[ $# -gt 0 ]] || { echo '--repo requires owner/name' >&2; exit 2; }; repo="$1" ;;
    --ref) shift; [[ $# -gt 0 ]] || { echo '--ref requires a branch or tag' >&2; exit 2; }; ref="$1" ;;
    -h|--help)
      sed -n '2,4p' "$0"
      cat <<'HELP'

Options:
  --apk          Build the Android APK in addition to macOS and Windows.
  --no-apk       Do not build the Android APK (default).
  --no-release   Keep the outputs as Actions artifacts; do not create a Release.
  --wait         Wait for the dispatched run and return its result.
  --repo NAME    GitHub repository (default: GITHUB_REPOSITORY or yeqiu/Mjolnir).
  --ref REF      Branch or tag to build (default: GITHUB_REF_NAME or main).
HELP
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

command -v gh >/dev/null || { echo 'GitHub CLI (gh) is required. Run gh auth login first.' >&2; exit 1; }
gh workflow run build.yml --repo "$repo" --ref "$ref" \
  -f build_apk="$build_apk" -f publish_release="$publish_release"
sleep 2
run_id="$(gh run list --repo "$repo" --workflow build.yml --branch "$ref" --limit 1 --json databaseId --jq '.[0].databaseId')"
[[ -n "$run_id" ]] || { echo 'Unable to find the dispatched workflow run.' >&2; exit 1; }
printf 'GitHub Actions run: https://github.com/%s/actions/runs/%s\n' "$repo" "$run_id"
if $wait_for_run; then
  gh run watch "$run_id" --repo "$repo" --exit-status
fi
