#!/usr/bin/env bash
# workflow-template.sh — print one of helmet's own workflows, ready to save in another repo.
#
# WHY: helmet's live workflow is the source, so there is no second copy to retype or to drift.
# Only the per-repo differences are changed, and a change that no longer finds its text is an
# error. It prints and does nothing else: the caller decides where the text goes.
#
# USAGE:  workflow-template.sh FILE DEFAULT_BRANCH public|private|internal
#         workflow-template.sh --self-test
# FILE:   security.yml pinact.yml scorecard.yml scheduled-cve-scan.yml
#         dependabot-auto-merge.yml bypass-audit.yml
# EXIT:   0 = the whole workflow was printed; 2 = error. Only a failed write can leave partial output.
set -euo pipefail
shopt -u nocasematch  # an inherited setting would take a branch "Main" for "main"

die() { echo "ERROR: $*" >&2; exit 2; }

# -P: the skill folder may be a symlink into a checkout.
SRC=$(CDPATH='' cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd -P ../../../.github/workflows && pwd) \
  || die "helmet's workflows are not beside this skill (is the whole plugin installed?)"

# swap OLD NEW — replace OLD in $text. OLD must be there exactly once.
swap() {
  local rest="${text#*"$1"}"
  [[ "$rest" != "$text" && "$rest" != *"$1"* ]] || die "'$1' is not in $file exactly once"
  text="${text%%"$1"*}$2$rest"
}

render() {
  local file="$1" branch="$2" visibility="$3" text filter
  [[ -n "$branch" ]] || die "the branch name is empty (does the repo have a commit yet?)"
  case "$visibility" in public|private|internal) ;; *) die "visibility must be public, private or internal" ;; esac
  case "$file" in
    security.yml|pinact.yml|scorecard.yml|scheduled-cve-scan.yml|dependabot-auto-merge.yml|bypass-audit.yml) ;;
    *) die "no template named '$file'" ;;
  esac
  text=$(cat "$SRC/$file") || die "cannot read $SRC/$file"
  text=${text//$'\r'/}  # the checkout may have CRLF line ends
  [[ "$text" == *$'\njobs:\n'*$'\n# end of template (workflow-template.sh looks for this line)' ]] || die "$SRC/$file is not complete"

  case "$file" in
    security.yml)
      # helmet's zizmor config lists exceptions for its own files, so other repos do not get it.
      swap $'run: zizmor --config .zizmor.yml .github/workflows/\n' \
           $'run: zizmor --min-severity high --min-confidence high .github/workflows/\n' ;;
    scorecard.yml)
      # Publishing sends the results to a public database.
      [[ "$visibility" == public ]] || swap $'publish_results: true\n' $'publish_results: false\n' ;;
  esac
  if [[ "$branch" != main ]]; then
    case "$file" in
      security.yml|pinact.yml|bypass-audit.yml)
        # Git allows none of the first four in a branch name, and GitHub reads ${{ as an expression.
        case "$branch" in *[*?[\\]*|*'${{'*) die "branch '$branch' cannot be used in a branch filter" ;; esac
        # + and ! are pattern characters in a branch filter. YAML turns \\ into \, and \" into ".
        filter=$(sed -e 's/[+!]/\\\\&/g' -e 's/"/\\"/g' <<< "$branch") || die "cannot escape the branch name"
        swap 'branches: [main]' "branches: [\"$filter\"]" ;;
    esac
    if [[ "$file" == bypass-audit.yml ]]; then
      # The name goes into shell, jq and printf strings here.
      case "$branch" in *[%\'\"\$\`]*) die "branch '$branch' is not supported in $file" ;; esac
      swap '.base.ref == "main"' ".base.ref == \"$branch\""
      swap 'merged into main via' "merged into $branch via"
      swap 'direct push to main by' "direct push to $branch by"
      swap 'pushed directly to `main` by' "pushed directly to \`$branch\` by"
    fi
  fi
  printf '%s\n' "$text" || die "cannot write the output"
}

self_test() {
  local fail=0 f got
  bad() { echo "FAIL: $*"; fail=1; }
  live() { tr -d '\r' < "$SRC/$1"; }  # as render does

  # A public repo on main gets every file unchanged, except for one line in security.yml.
  for f in pinact scorecard scheduled-cve-scan dependabot-auto-merge bypass-audit; do
    render "$f.yml" main public | cmp -s - <(live "$f.yml") || bad "$f.yml is not the live file"
  done
  got=$(render security.yml main public | diff <(live security.yml) - | grep '^[<>]' || true)
  [[ "$got" == '<         run: zizmor --config .zizmor.yml .github/workflows/
>         run: zizmor --min-severity high --min-confidence high .github/workflows/' ]] || bad "security.yml: $got"

  got=$(render scorecard.yml main private | diff <(live scorecard.yml) - | grep '^>' || true)
  [[ "$got" == '>           publish_results: false' ]] || bad "a private repo would publish: $got"

  for f in security pinact bypass-audit; do
    got=$(render "$f.yml" release/2.x private) || bad "$f.yml failed on another branch"
    [[ "$got" == *'branches: ["release/2.x"]'* && "$got" != *'branches: [main]'* ]] || bad "$f.yml keeps main"
  done
  [[ "$got" == *'.base.ref == "release/2.x"'* ]] || bad "bypass-audit.yml still looks for PRs into main"
  got=$(grep -vE '^[[:space:]]*#' <<< "$got" | grep -wn main || true)
  [[ -z "$got" ]] || bad "bypass-audit.yml still names main: $got"

  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

  # Errors print nothing on stdout.
  refuse() { local out rc=0; out=$(render "$@" 2>/dev/null) || rc=$?; [[ "$rc" == 2 && -z "$out" ]] || bad "accepted: $*"; }
  refuse release.yml main public
  refuse ../workflows/pinact.yml main public
  # shellcheck disable=SC2016  # literal characters
  for got in 'a/*' 'a?' 'a[b' 'a\b' 'a${{b}}'; do refuse pinact.yml "$got" public; done
  # shellcheck disable=SC2016
  for got in "a'b" 'a"b' 'a$b' 'a`b' 'a%b'; do refuse bypass-audit.yml "$got" public; done
  [[ "$(render pinact.yml '開發@2' public)" == *'branches: ["開發@2"]'* ]] || bad "a plain branch name was refused"
  [[ "$(render pinact.yml "v2+x!%]'\"" public)" == *'branches: ["v2\\+x\\!%]'"'"'\""]'* ]] || bad "special characters are not escaped"
  live security.yml | sed $'s/$/\r/' > "$tmp/security.yml"
  [[ "$(SRC="$tmp" render security.yml main public)" == "$(render security.yml main public)" ]] || bad "CRLF source"
  refuse scorecard.yml '' private
  render scorecard.yml "a'b" private > /dev/null || bad "scorecard.yml does not use the branch, but was refused"
  refuse pinact.yml '' public
  refuse pinact.yml main PUBLIC

  # A swap must find its text once: not zero times, and not twice.
  live security.yml | sed 's/zizmor --config/zizmor --persona auditor --config/' > "$tmp/security.yml"
  live pinact.yml | sed 's/^    branches: \[main\]$/&\'$'\n''&/' > "$tmp/pinact.yml"
  SRC="$tmp" refuse security.yml main public
  SRC="$tmp" refuse pinact.yml trunk public
  SRC="$tmp" refuse scorecard.yml main public  # missing
  live scorecard.yml | sed '$d' > "$tmp/scorecard.yml"
  SRC="$tmp" refuse scorecard.yml main public  # cut short
  live scorecard.yml | sed '/^jobs:$/d' > "$tmp/scorecard.yml"
  SRC="$tmp" refuse scorecard.yml main public  # no jobs

  if [[ "$fail" == 0 ]]; then echo "self-test: PASS"; else echo "self-test: FAIL"; return 1; fi
}

if [[ "${1:-}" == --self-test ]]; then self_test; exit; fi
[[ $# == 3 ]] || die "usage: workflow-template.sh FILE DEFAULT_BRANCH public|private|internal"
render "$@"
