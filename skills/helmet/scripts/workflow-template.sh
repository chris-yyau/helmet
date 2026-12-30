#!/usr/bin/env bash
# workflow-template.sh — print one of helmet's own workflows, ready to save in another repo.
#
# WHY: helmet's live workflow is the source, so there is no second copy to retype or to drift.
# Two lines are only right for helmet itself, so they are changed; a change that no longer finds
# its line is an error. It prints and does nothing else.
#
# TRUST: the workflows come from the same commit as this script, and whoever can edit one can edit
# the other. CI runs --self-test, which proves that the committed files give exactly the expected
# output. The checks at run time are for a damaged or partial copy, not for an edited workflow.
#
# USAGE:  workflow-template.sh FILE
#         workflow-template.sh --self-test
# FILE:   security.yml pinact.yml scorecard.yml scheduled-cve-scan.yml
#         dependabot-auto-merge.yml bypass-audit.yml
# EXIT:   0 = the whole workflow was printed; 2 = error. Only a failed write leaves partial output.
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 2; }

# -P: the skill folder may be a symlink into a checkout.
SRC=$(CDPATH='' cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd -P ../../../.github/workflows && pwd) \
  || die "helmet's workflows are not beside this skill (is the whole plugin installed?)"

# swap OLD NEW — replace the whole line OLD in $text. Its text must not be anywhere else.
swap() {
  local nl=$'\n'
  [[ "$text" == *"$nl$1$nl"* ]] || die "the line '$1' is not in $file"
  text="${text%%"$nl$1$nl"*}$nl$2$nl${text#*"$nl$1$nl"}"
  [[ "$text" != *"${1##*  }"* ]] || die "'${1##*  }' is in $file more than once"  # without the indent
}

render() {
  local file="$1" text
  case "$file" in
    security.yml|pinact.yml|scorecard.yml|scheduled-cve-scan.yml|dependabot-auto-merge.yml|bypass-audit.yml) ;;
    *) die "no template named '$file'" ;;
  esac
  text=$(cat "$SRC/$file") || die "cannot read $SRC/$file"
  LC_ALL=C tr -d '\000' < "$SRC/$file" | cmp -s - "$SRC/$file" || die "$SRC/$file has a NUL byte"
  text=${text//$'\r\n'/$'\n'}; text=${text%$'\r'}  # the checkout may have CRLF line ends
  [[ "$text" != *$'\r'* ]] || die "$SRC/$file has a stray carriage return"
  [[ "$text" == *$'\non:\n'*$'\njobs:\n'*$'\n# end of template (workflow-template.sh looks for this line)' ]] || die "$SRC/$file is not complete"
  case "$file" in
    security.yml)
      # helmet's zizmor config lists exceptions for its own files, so other repos do not get it.
      swap '        run: zizmor --config .zizmor.yml .github/workflows/' \
           '        run: zizmor --min-severity high --min-confidence high .github/workflows/' ;;
    scorecard.yml)
      # "true" sends the results to a public database: only the owner of a public repo decides that.
      swap '          publish_results: true' '          publish_results: false' ;;
  esac
  printf '%s\n' "$text" || die "cannot write the output"
}

self_test() {
  local fail=0 f got
  bad() { echo "FAIL: $*"; fail=1; }
  live() { tr -d '\r' < "$SRC/$1"; }  # as render does
  changes() { render "$1" | diff <(live "$1") - | grep '^[<>]' || true; }

  for f in pinact scheduled-cve-scan dependabot-auto-merge bypass-audit; do
    render "$f.yml" | cmp -s - <(live "$f.yml") || bad "$f.yml is not the live file"
  done
  got=$(changes security.yml)
  [[ "$got" == '<         run: zizmor --config .zizmor.yml .github/workflows/
>         run: zizmor --min-severity high --min-confidence high .github/workflows/' ]] || bad "security.yml: $got"
  got=$(changes scorecard.yml)
  [[ "$got" == '<           publish_results: true
>           publish_results: false' ]] || bad "scorecard.yml: $got"

  # Errors print nothing on stdout.
  refuse() { local out rc=0; out=$(render "$1" 2>/dev/null) || rc=$?; [[ "$rc" == 2 && -z "$out" ]] || bad "accepted $2"; }
  refuse release.yml "a workflow that is not a template"
  refuse ../workflows/pinact.yml "a path"

  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  SRC="$tmp" refuse scorecard.yml "a missing file"
  live scorecard.yml | sed '$d' > "$tmp/scorecard.yml";           SRC="$tmp" refuse scorecard.yml "a file that was cut short"
  live scorecard.yml | sed '/^jobs:$/d' > "$tmp/scorecard.yml";   SRC="$tmp" refuse scorecard.yml "a file without jobs"
  live scorecard.yml | sed '/^on:$/d' > "$tmp/scorecard.yml";     SRC="$tmp" refuse scorecard.yml "a file without a trigger"
  live scorecard.yml | sed 's/: true$/: yes/' > "$tmp/scorecard.yml";   SRC="$tmp" refuse scorecard.yml "a line that is gone"
  live scorecard.yml | sed 's/publish_results: true$/& # x/' > "$tmp/scorecard.yml"; SRC="$tmp" refuse scorecard.yml "a longer line"
  live scorecard.yml | sed '/publish_results/{p;}' > "$tmp/scorecard.yml"; SRC="$tmp" refuse scorecard.yml "a line that is there twice"
  live scorecard.yml | sed '/publish_results/{p;s/^/  /;}' > "$tmp/scorecard.yml"; SRC="$tmp" refuse scorecard.yml "the same text with another indent"
  { live scorecard.yml; printf '\0'; live scorecard.yml; } > "$tmp/scorecard.yml"; SRC="$tmp" refuse scorecard.yml "a NUL byte"
  live scorecard.yml | sed $'s/^on:$/# x\ron:/' > "$tmp/scorecard.yml"; SRC="$tmp" refuse scorecard.yml "a stray carriage return"
  live security.yml | sed $'s/$/\r/' > "$tmp/security.yml"
  [[ "$(SRC="$tmp" render security.yml)" == "$(render security.yml)" ]] || bad "CRLF source"

  if [[ "$fail" == 0 ]]; then echo "self-test: PASS"; else echo "self-test: FAIL"; return 1; fi
}

if [[ "${1:-}" == --self-test ]]; then self_test; exit; fi
[[ $# == 1 ]] || die "usage: workflow-template.sh FILE"
render "$1"
