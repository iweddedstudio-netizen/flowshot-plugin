#!/usr/bin/env bash
# Sends files from this computer to FlowShot. The link comes from the flowshot_start_upload tool: it works for
# one upload in one studio for 24 hours and can do nothing else. Files go straight to FlowShot's storage on
# addresses FlowShot signs. Uses bash 3.2, curl, dd and cksum only. Run the same command again to resume.
#
#   flowshot-upload.sh [--check] [--skip-failed] '<upload link>' <file or folder>...
set -u
LC_ALL=C; export LC_ALL
TAB=$(printf '\t')
WORKERS=4

fail() { printf 'FlowShot upload: %s\n' "$1" >&2; exit 1; }
say() { printf '%s\n' "$1"; }
# Git Bash on Windows (only it has cygpath) hands curl a path it can open only when the path is an argument of its own
# and fits the system code page. So the script works inside its own folder and curl only ever sees short local names.
WINDOWS=0; command -v cygpath >/dev/null 2>&1 && WINDOWS=1
START=$PWD
# full_path <path> : the same path, valid from any folder.
full_path() {
  local path=$1
  if [ $WINDOWS = 1 ]; then
    path=${path//\\//}
    case "$path" in [A-Za-z]:/*) printf '%s' "$path"; return ;; esac
  fi
  case "$path" in /*) printf '%s' "$path" ;; *) printf '%s/%s' "${START%/}" "$path" ;; esac
}

CHECK=0; SKIP_FAILED=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK=1; shift ;;
    --skip-failed) SKIP_FAILED=1; shift ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || fail "usage: flowshot-upload.sh '<upload link>' <file or folder>..."
command -v curl >/dev/null 2>&1 || fail "curl is not installed"

LINK=$1; shift
ENDPOINT=${LINK%%#*}
TICKET=${LINK#*#}
UPLOAD_ID=$(printf '%s' "$TICKET" | sed -n 's/^fsg_upload_\([a-f0-9]\{32\}\)_[A-Za-z0-9_-]\{43\}$/\1/p')
[ -n "$UPLOAD_ID" ] || fail "the upload link is damaged; copy it whole, in single quotes"
# The ticket is only ever sent to FlowShot (or to a local stand while testing).
case "$ENDPOINT" in
  https://flowshot-chatgpt.web.app/chatgpt/upload|https://app.flowshot.space/chatgpt/upload|https://flowshot-c87b7.web.app/chatgpt/upload) ;;
  *) printf '%s' "$ENDPOINT" | grep -Eq '^http://(localhost|127\.0\.0\.1):[0-9]+/chatgpt/upload$' || fail "this is not a FlowShot upload link" ;;
esac
STATE="${TMPDIR:-/tmp}"; STATE="${STATE%/}/flowshot-upload-$UPLOAD_ID"
(umask 077 && mkdir -p "$STATE") || fail "cannot write to the temporary folder"
[ -O "$STATE" ] || fail "the temporary folder belongs to another user"
cd "$STATE" || fail "cannot open the temporary folder"
FOLDER=$PWD; STATE=.
trap 'rm -f "${STATE:?}"/tmp.* 2>/dev/null' EXIT
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM

# curl_trouble <exit code> : sets REASON when curl failed on this computer (options, reading, writing, memory), not on the network.
curl_trouble() {
  case "$1" in
    2|23|26|27|43) REASON="curl could not read or write a file on this computer (curl error $1)"; return 0 ;;
  esac
  return 1
}

# api <output file> <curl arguments>... : one FlowShot request, retried while the network or server is busy.
api() {
  local out=$1 try=0 code trouble; shift
  while :; do
    trouble=0
    code=$(printf 'header = "Authorization: Bearer %s"\n' "$TICKET" \
      | curl -sS -K - --connect-timeout 20 --max-time 120 -o "$out" -w '%{http_code}' "$@" "$ENDPOINT" 2>/dev/null) || { trouble=$?; code=000; }
    curl_trouble $trouble && return 1
    case "$code" in 200) return 0 ;; 000|408|429|5??) ;; *) break ;; esac
    try=$((try + 1)); [ $try -ge 7 ] && break
    sleep $((try * try))
  done
  if [ "$code" = 000 ]; then REASON="no connection to FlowShot (curl error $trouble)"; else REASON=$(sed -n "1s/^error$TAB[^$TAB]*$TAB//p" "$out"); fi
  [ -n "$REASON" ] || REASON="FlowShot answered $code"
  return 1
}

# put <signed address> <file> <header file> [content type] : the bytes, straight to storage. PUT_ERROR keeps curl's exit code.
put() {
  local code
  PUT_ERROR=0
  code=$({ printf 'url = "%s"\nheader = "Expect:"\n' "$1"; [ -n "${4:-}" ] && printf 'header = "Content-Type: %s"\n' "$4"; true; } \
    | curl -sS -K - --connect-timeout 20 --speed-limit 1000 --speed-time 60 -X PUT --upload-file "$2" -D "$3" -o /dev/null -w '%{http_code}' 2>/dev/null) || { PUT_ERROR=$?; return 1; }
  [ "$code" = 200 ]
}

modified() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }
size_of() { wc -c < "$1" | tr -d ' '; }

# send_part <file> <server file id> <part number> <part bytes>
send_part() {
  local file=$1 id=$2 n=$3 bytes=$4 try=0 etag url
  local dir="${STATE:?}/$id" tmp="${STATE:?}/tmp.$id.$n"
  while [ $try -lt 6 ]; do
    url=
    [ $try -eq 0 ] && url=$(cat "$dir/$n.url" 2>/dev/null)
    if [ -z "$url" ]; then
      api "$tmp.api" --data-urlencode op=parts --data-urlencode "file=$id" --data-urlencode "parts=$n" || { printf '%s' "$REASON" > "$dir/failed"; return 1; }
      url=$(cut -f3 "$tmp.api")
    fi
    dd if="$file" of="$tmp" bs=1048576 skip=$(((n - 1) * (bytes / 1048576))) count=$((bytes / 1048576)) 2>/dev/null \
      || { printf 'cannot copy a part of the file; check free disk space' > "$dir/failed"; return 1; }
    if put "$url" "$tmp" "$tmp.head"; then
      etag=$(sed -n 's/^[Ee][Tt][Aa][Gg]: *//p' "$tmp.head" | tr -d '\r\n')
      if [ -n "$etag" ]; then
        printf '%s' "$etag" > "$dir/$n.etag"
        rm -f "$tmp" "$tmp.api" "$tmp.head"
        return 0
      fi
    fi
    curl_trouble $PUT_ERROR && { printf '%s' "$REASON" > "$dir/failed"; return 1; }
    try=$((try + 1)); sleep $((try * 2))
  done
  rm -f "$tmp" "$tmp.api" "$tmp.head"
  printf 'part %s did not go through; check the connection' "$n" > "$dir/failed"; return 1
}

# send_video <file> <server file id> <part bytes> <parts>
send_video() {
  local file=$1 id=$2 bytes=$3 total=$4 n todo count shown=-1 percent running etags url
  local dir="${STATE:?}/$id" tmp="${STATE:?}/tmp.$id"
  mkdir -p "$dir"; rm -f "$dir/failed"
  while :; do
    todo=; count=0; n=1
    while [ $n -le "$total" ] && [ $count -lt $((WORKERS * 2)) ]; do
      [ -s "$dir/$n.etag" ] || { todo="$todo $n"; count=$((count + 1)); }
      n=$((n + 1))
    done
    [ $count -eq 0 ] && break
    api "$tmp.urls" --data-urlencode op=parts --data-urlencode "file=$id" --data-urlencode "parts=$(printf '%s' "${todo# }" | tr ' ' ',')" || return 1
    while IFS="$TAB" read -r _ n url; do printf '%s' "$url" > "$dir/$n.url"; done < "$tmp.urls"
    running=0
    for n in $todo; do
      send_part "$file" "$id" "$n" "$bytes" &
      running=$((running + 1))
      [ $running -eq $WORKERS ] && { wait; running=0; }
    done
    wait
    for n in $todo; do rm -f "$dir/$n.url"; done
    [ -f "$dir/failed" ] && { REASON=$(cat "$dir/failed"); return 1; }
    percent=$(($(ls "$dir" | grep -c '\.etag$') * 100 / total))
    [ $((percent / 10)) -ne $((shown / 10)) ] && say "  $percent% sent"
    shown=$percent
  done
  etags=; n=1
  while [ $n -le "$total" ]; do etags="$etags,$n:$(cat "$dir/$n.etag")"; n=$((n + 1)); done
  printf '%s' "${etags#,}" > "$tmp.etags"
  api "$tmp.done" --data-urlencode op=done --data-urlencode "file=$id" --data-urlencode "etags@$tmp.etags"
}

# give_up <position> <name> : keeps the reason and tells the user.
give_up() { rm -f "$STATE/tmp.f$1.body"; printf '%s' "$REASON" > "$STATE/$1.bad"; printf 'FAILED %s: %s\n' "$2" "$REASON" >&2; return 1; }

# send_file <file> <position> : leaves "id" or "id:width:height" in the state folder.
send_file() {
  local file=$1 index=$2 bytes key step id third fourth try=0 name body=$1 out="${STATE:?}/tmp.f$2"
  name=$(basename "$file"); bytes=$(size_of "$file")
  # Name, size and date recognise the file on the next run without reading gigabytes.
  key="k$(printf '%s|%s' "$name" "$(modified "$file")" | cksum | cut -d' ' -f1)x${bytes}"
  # The name goes through a file: on Windows an argument would lose letters outside the system code page.
  printf '%s' "$name" > "$out.name"
  reserve() { api "$out" --data-urlencode op=file --data-urlencode "name@$out.name" --data-urlencode "bytes=$bytes" --data-urlencode "key=$key"; }
  reserve || { give_up "$index" "$name"; return 1; }
  IFS="$TAB" read -r step id third fourth < "$out"
  case "$WINDOWS$step" in
    1put|1send)
      body="$out.body"
      cp "$file" "$body" 2>/dev/null || { REASON="cannot copy the file; check free disk space"; give_up "$index" "$name"; return 1; } ;;
  esac
  case "$step" in
    uploaded) ;;
    multipart)
      say "$name: $((bytes / 1048576)) MB in $fourth part(s)"
      send_video "$file" "$id" "$third" "$fourth" || { give_up "$index" "$name"; return 1; }
      printf '%s' "$id" > "$STATE/$index.ok"; say "sent $name"; return 0 ;;
    put)
      until put "$fourth" "$body" "$out.head" "$third"; do
        curl_trouble $PUT_ERROR && { give_up "$index" "$name"; return 1; }
        try=$((try + 1))
        [ $try -ge 5 ] && { REASON="the file did not go through; check the connection"; give_up "$index" "$name"; return 1; }
        sleep $((try * 2))
        reserve || { give_up "$index" "$name"; return 1; }
        IFS="$TAB" read -r step id third fourth < "$out"
        [ "$step" = uploaded ] && break
      done ;;
    send) api "$out" --max-time 600 -H 'Content-Type: application/octet-stream' -H "X-FlowShot-File: $id" --data-binary "@$body" || { give_up "$index" "$name"; return 1; } ;;
    *) REASON="unexpected answer from FlowShot"; give_up "$index" "$name"; return 1 ;;
  esac
  rm -f "$out.body"
  # Repeating this step is safe; after a resumed run it returns the photo size again.
  api "$out" --data-urlencode op=done --data-urlencode "file=$id" --data-urlencode "index=$index" || { give_up "$index" "$name"; return 1; }
  IFS="$TAB" read -r _ id third fourth < "$out"
  [ -n "${fourth:-}" ] && id="$id:$third:$fourth"
  printf '%s' "$id" > "$STATE/$index.ok"
  say "sent $name"
}

REASON=
api "$STATE/tmp.hello" --data-urlencode op=hello || fail "$REASON"
IFS="$TAB" read -r _ TARGET MAX TYPES < "$STATE/tmp.hello"

FILES=()
accepts() {
  local ext; ext=$(printf '%s' "${1##*.}" | tr 'A-Z' 'a-z')
  case " $TYPES " in *" $ext "*) return 0 ;; esac
  return 1
}
for item in "$@"; do
  item=$(full_path "$item")
  if [ -d "$item" ]; then
    # A folder gives its own files of a suitable type, by name; subfolders are left out.
    for entry in "${item%/}"/*; do
      if [ -f "$entry" ] && accepts "$entry"; then FILES[${#FILES[@]}]=$entry; fi
    done
  elif [ -f "$item" ] && [ -r "$item" ]; then
    accepts "$item" || fail "$(basename "$item"): $TARGET takes $TYPES"
    [ -s "$item" ] || fail "$(basename "$item") is empty"
    FILES[${#FILES[@]}]=$item
  else
    fail "no such file: $item"
  fi
done
COUNT=${#FILES[@]}
if [ "$COUNT" -eq 0 ]; then
  [ $CHECK = 1 ] || fail "no files to send ($TARGET takes $TYPES)"
  say "The link works: $TARGET, up to $MAX file(s) ($TYPES)."; exit 0
fi
[ "$COUNT" -le "$MAX" ] || fail "$TARGET takes at most $MAX file(s), you gave $COUNT"
if [ $CHECK = 1 ]; then
  for item in "${FILES[@]}"; do say "$(size_of "$item") bytes  $item"; done
  say "Ready to send $COUNT file(s) to $TARGET."; exit 0
fi

rm -f "${STATE:?}"/*.ok "${STATE:?}"/*.bad
case "$TARGET" in
  # One at a time: a film already uses every worker, and these targets change one shared record per file.
  *_video|team_board|venue_cover|gallery_music|gallery_photo_replacement)
    index=0
    for item in "${FILES[@]}"; do send_file "$item" $index; index=$((index + 1)); done ;;
  *)
    worker=0
    while [ $worker -lt $WORKERS ]; do
      ( index=$worker; while [ $index -lt "$COUNT" ]; do send_file "${FILES[$index]}" $index; index=$((index + WORKERS)); done ) &
      worker=$((worker + 1))
    done
    wait ;;
esac

LIST=; BAD=0; index=0
while [ $index -lt "$COUNT" ]; do
  if [ -s "$STATE/$index.ok" ]; then LIST="$LIST,$(cat "$STATE/$index.ok")"; else BAD=$((BAD + 1)); fi
  index=$((index + 1))
done
if [ $BAD -gt 0 ] && { [ $SKIP_FAILED = 0 ] || [ -z "$LIST" ]; }; then
  fail "$BAD of $COUNT file(s) were not sent. Run the same command again: finished files are skipped. Add --skip-failed to go on without them."
fi
printf '%s' "${LIST#,}" > "$STATE/tmp.files"
api "$STATE/tmp.finish" --data-urlencode op=finish --data-urlencode "files@$STATE/tmp.files" || fail "$REASON"
say "Done. $((COUNT - BAD)) of $COUNT file(s) sent."
cat "$STATE/tmp.finish"
trap - EXIT
cd / && rm -rf "${FOLDER:?}"
