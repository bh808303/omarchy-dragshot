#!/bin/bash
# File side of a Dragshot session. Every command prints the session folder on
# the first line and its screenshots, oldest first, on the lines after it.
#   start NAME | shot DIR GEOMETRY | rename DIR NAME
#   delete DIR FILE | copy DIR | stop DIR | last | open DIR
#   sessions   lists earlier ones instead, newest first: TIME<tab>COUNT<tab>DIR
set -uo pipefail
# The shell keeps what is printed here in memory, so there is an end to it.
exec 2> >(head -c 4096 >&2)

base=${OMASNAP_SCREENSHOT_DIR:-${OMARCHY_SCREENSHOT_DIR:-$(xdg-user-dir PICTURES 2>/dev/null || echo "$HOME/Pictures")/Screenshots}}
state=${XDG_STATE_HOME:-$HOME/.local/state}/dragshot/last

fail() { echo "dragshot: $*" >&2; exit 1; }

# As files, and as plain paths for programs that only take text.
copy_files() { timeout 15 python3 -I "$(dirname "$0")/clipboard.py" "$@" >/dev/null; }

copy_all() {
  local files
  mapfile -t files < <(numbered "$1" | cut -f2-)
  ((${#files[@]} > 0)) || fail "no screenshots in: $1"
  copy_files "${files[@]}" || fail "cannot reach the clipboard"
}

# Never erased for good: without a trash the file stays.
discard() { timeout 20 gio trash "$1" || fail "cannot move to the trash: $1"; }
remember() {
  local new
  mkdir -p "${state%/*}" && new=$(mktemp "$state.XXXXXX") && printf '%s\n' "$1" >"$new" && mv -fT "$new" "$state"
}
recall() { head -c 4096 "$state" 2>/dev/null | head -1; }

# A name typed by the user becomes part of folder and file names: spaces and
# anything unusual turn into underscores, accented letters lose their accent.
clean() {
  local name
  name=$(printf '%s' "$1" | iconv -f UTF-8 -t ASCII//TRANSLIT 2>/dev/null | tr '\n' ' ' | sed -E 's/[^A-Za-z0-9-]+/_/g; s/^[_-]+//')
  printf '%s' "${name:0:60}" | sed -E 's/[_-]+$//'
}

# Folder for a session: its name, or the date and time when it has none. One
# that is taken gets _2 behind it, unless it is $2, the session's own folder.
folder_for() {
  local path=$base/${1:-$(date +%F_%H-%M-%S)} n=2
  local free=$path
  while [[ (-e $free || -L $free) && $free != "${2:-}" ]]; do free="${path}_$n"; ((n++)); done
  printf '%s' "$free"
}

# The name in a session's folder, empty for one that only has a date.
name_of() {
  local folder=${1##*/} date='^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}'
  if [[ $folder =~ $date(_[0-9]+)?$ ]]; then return; fi
  # Older sessions have both.
  if [[ $folder =~ $date ]]; then folder=${folder:20}; fi
  clean "$folder"
}

# "NUMBER<tab>PATH" of every screenshot: 001.png, or Name-shot001.png. Links
# are not ours: they may lead out of the folder.
numbered() {
  local file
  for file in "$1"/*.png; do
    if [[ -f $file && ! -L $file && ${file##*/} =~ ^(.*-shot)?([0-9]{3,})\.png$ ]]; then
      printf '%d\t%s\n' "$((10#${BASH_REMATCH[2]}))" "$file"
    fi
  done | sort -n
}

show() {
  printf '%s\n' "$1"
  numbered "$1" | cut -f2- | tail -n 1000
}

# File name for a shot in this folder: Klant_A-shot001.png, or 001.png when the
# session has no name.
file_name() {
  local name
  name=$(name_of "$1")
  printf '%s%03d.png' "${name:+$name-shot}" "$2"
}

# A real folder directly in the screenshot folder, not a link to one elsewhere.
# The screenshot folder itself may be a link: that is the user's own choice.
inside() {
  local root path
  [[ -n $1 && -d $1 && ! -L $1 && ${1%/*} == "$base" ]] || return 1
  root=$(realpath -e -- "$base") && path=$(realpath -e -- "$1") || return 1
  [[ $path == "${root%/}/${1##*/}" ]]
}

# Only ever touch the session that was started here last.
session() {
  inside "$1" && [[ $1 == "$(recall)" ]] || fail "not the current session: $1"
}

command=${1:-}
dir=${2:-}
case $command in
start)
  mkdir -p "$base" || fail "cannot create $base"
  dir=$(folder_for "$(clean "$dir")")
  mkdir "$dir" || fail "cannot create $dir"
  remember "$dir"
  ;;
shot)
  session "$dir"
  last=$(numbered "$dir" | tail -1 | cut -f1)
  number=$((${last:-0} + 1))
  # grim would write through a link, so a taken name is passed over.
  while file=$dir/$(file_name "$dir" "$number"); [[ -e $file || -L $file ]]; do ((number++)); done
  timeout 10 grim -l 3 -g "$3" "$file" || { rm -f "$file"; fail "grim could not capture $3"; }
  ;;
delete)
  session "$dir"
  # Found by its number: a rename since may have changed the name before it.
  [[ $3 != */* && $3 =~ ([0-9]{3,})\.png$ ]] || fail "not a screenshot: $3"
  file=$(numbered "$dir" | awk -F'\t' -v n="$((10#${BASH_REMATCH[1]}))" '$1 == n' | cut -f2-)
  [[ ! -f $file ]] || discard "$file"
  ;;
rename)
  session "$dir"
  name=$(clean "$3")
  if [[ $name != "$(name_of "$dir")" ]]; then
    target=$(folder_for "$name" "$dir")
    if [[ $target != "$dir" ]]; then
      mv -T "$dir" "$target" || fail "cannot rename $dir"
      dir=$target
      remember "$dir"
    fi
  fi
  while IFS=$'\t' read -r number file; do
    target=$dir/$(file_name "$dir" "$number")
    [[ $file != "$target" ]] || continue
    # The folder has moved already, so a file that cannot follow keeps its name.
    if [[ -e $target ]] || ! mv -n -T "$file" "$target"; then echo "dragshot: cannot rename $file" >&2; fi
  done < <(numbered "$dir")
  ;;
stop)
  session "$dir"
  if rmdir "$dir" 2>/dev/null; then
    rm -f "$state"
    exit 0
  fi
  copy_all "$dir"
  ;;
copy)
  session "$dir"
  copy_all "$dir"
  ;;
open)
  inside "$dir" && [[ -n $(numbered "$dir") ]] || fail "no session in: $dir"
  remember "$dir"
  ;;
sessions)
  for dir in "$base"/*/; do
    dir=${dir%/}
    [[ $dir != *[[:cntrl:]]* ]] && inside "$dir" || continue
    mapfile -t files < <(numbered "$dir" | cut -f2-)
    ((${#files[@]} > 0)) || continue
    printf '%s\t%s\t%s\n' "$(stat -c %Y "${files[-1]}")" "${#files[@]}" "$dir"
  done | sort -rn | head -100
  exit 0
  ;;
last)
  dir=$(recall)
  [[ -n $dir && -d $dir ]] || exit 0
  session "$dir"
  ;;
*) fail "unknown command: $command" ;;
esac
show "$dir"
