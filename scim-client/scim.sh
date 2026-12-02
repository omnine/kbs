#!/usr/bin/env bash
# scim.sh - minimal SCIM 2.0 (RFC 7643 / RFC 7644) client for Linux, macOS and Git Bash.
#
# Needs: bash 4+, curl 7.55+. Optional: jq or python3 for pretty-printed output.
# Auth:  bearer token from $SCIM_TOKEN; base URL from $SCIM_URL (e.g. https://idp.example.com/scim/v2).
# Run    ./scim.sh --help   for the command list.

set -euo pipefail

CT='application/scim+json'
SCHEMA_USER='urn:ietf:params:scim:schemas:core:2.0:User'
SCHEMA_GROUP='urn:ietf:params:scim:schemas:core:2.0:Group'
SCHEMA_PATCH='urn:ietf:params:scim:api:messages:2.0:PatchOp'

usage() {
  cat <<'EOF'
Usage: scim.sh <resource> <action> [args] [options]

Environment:
  SCIM_URL        SCIM base URL, e.g. https://idp.example.com/scim/v2   (required)
  SCIM_TOKEN      bearer token                                          (required)
  SCIM_INSECURE=1 skip TLS certificate verification (test servers only)

Discovery:
  config                              GET /ServiceProviderConfig
  schemas                             GET /Schemas
  resourcetypes                       GET /ResourceTypes

Users:
  users list    [--filter F] [--count N] [--start N] [--attributes A]
  users get     <id>
  users find    <userName>            filter userName eq "<userName>"
  users create  <userName> [--given G] [--family F] [--display D] [--email E] [--password P]
  users create  --json <file>         create from a full SCIM User document
  users replace <id> --json <file>    PUT (full replace)
  users patch   <id> --json <file>    PATCH with a PatchOp document
  users enable  <id>                  PATCH active=true
  users disable <id>                  PATCH active=false
  users delete  <id>

Groups:
  groups list    [--filter F] [--count N] [--start N] [--attributes A]
  groups get     <id>
  groups find    <displayName>        filter displayName eq "<displayName>"
  groups create  <displayName> [<memberUserId>...]
  groups create  --json <file>
  groups rename  <id> <newDisplayName>
  groups add-member    <groupId> <userId> [<userId>...]
  groups remove-member <groupId> <userId> [<userId>...]
  groups replace <id> --json <file>
  groups patch   <id> --json <file>
  groups delete  <id>

Anything else:
  raw <METHOD> <path> [--json <file>] [--filter F] [--count N] [--start N] [--attributes A]
      e.g.  raw GET Users/2819c223  |  raw POST Bulk --json bulk.json

Response body goes to stdout, "HTTP <status>" to stderr.
Exit code: 0 on 2xx, 1 on an HTTP error, 2 on a usage or connection error.
EOF
}

die() { echo "scim: $*" >&2; exit 2; }

# JSON string literal (escapes backslash, double quote and common control characters).
json_str() {
  local s=$1
  s=${s//\\/\\\\}; s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  printf '"%s"' "$s"
}

pretty() {
  local body=$1
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$body" | jq . 2>/dev/null && return
  elif command -v python3 >/dev/null 2>&1; then
    printf '%s' "$body" | python3 -m json.tool 2>/dev/null && return
  fi
  printf '%s\n' "$body"
}

# request METHOD PATH [BODY]
#   BODY is literal JSON or @file. Query parameters come from the global QUERY array.
#   The token is passed to curl through a here-string, so it never shows up in `ps`.
request() {
  local method=$1 path=$2 body=${3-}
  local args=(-sS -X "$method" -H @- -H "Accept: $CT" -w $'\n%{http_code}')
  [[ ${SCIM_INSECURE:-0} == 1 ]] && args+=(-k)
  if ((${#QUERY[@]})); then
    args+=(-G)
    local q; for q in "${QUERY[@]}"; do args+=(--data-urlencode "$q"); done
  fi
  [[ -n $body ]] && args+=(-H "Content-Type: $CT" --data-binary "$body")

  local out code
  out=$(curl "${args[@]}" "${SCIM_URL%/}/${path#/}" <<<"Authorization: Bearer $SCIM_TOKEN") \
    || die "curl failed (exit $?) for $method $path"
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  [[ -n $out ]] && pretty "$out"
  echo "HTTP $code" >&2
  [[ $code == 2* ]] || exit 1
}

patch_doc() {  # patch_doc '<op>' ['<op>' ...]  -> PatchOp document
  local IFS=,
  printf '{"schemas":["%s"],"Operations":[%s]}' "$SCHEMA_PATCH" "$*"
}

need() {  # need N "usage text"
  ((${#POS[@]} >= $1)) || die "usage: scim.sh $2"
}

list_query() {
  [[ -n $FILTER ]] && QUERY+=("filter=$FILTER")
  [[ -n $COUNT  ]] && QUERY+=("count=$COUNT")
  [[ -n $START  ]] && QUERY+=("startIndex=$START")
  [[ -n $ATTRS  ]] && QUERY+=("attributes=$ATTRS")
  return 0
}

json_body() {  # file given with --json, or die
  [[ -n $JSON ]] || die "$1 needs --json <file>"
  [[ -r $JSON ]] || die "cannot read $JSON"
  printf '@%s' "$JSON"
}

# ---------------------------------------------------------------- arguments
(($#)) || { usage; exit 2; }
case $1 in -h|--help|help) usage; exit 0;; esac

RESOURCE=$1; shift
ACTION=
case $RESOURCE in
  users|groups|raw) (($#)) || die "missing action for '$RESOURCE' (see --help)"; ACTION=$1; shift;;
esac

POS=() QUERY=()
FILTER= COUNT= START= ATTRS= JSON= GIVEN= FAMILY= DISPLAY= EMAIL= PASSWORD=
while (($#)); do
  case $1 in
    --filter)     FILTER=${2?--filter needs a value};     shift 2;;
    --count)      COUNT=${2?--count needs a value};       shift 2;;
    --start)      START=${2?--start needs a value};       shift 2;;
    --attributes) ATTRS=${2?--attributes needs a value};  shift 2;;
    --json)       JSON=${2?--json needs a file};          shift 2;;
    --given)      GIVEN=${2?--given needs a value};       shift 2;;
    --family)     FAMILY=${2?--family needs a value};     shift 2;;
    --display)    DISPLAY=${2?--display needs a value};   shift 2;;
    --email)      EMAIL=${2?--email needs a value};       shift 2;;
    --password)   PASSWORD=${2?--password needs a value}; shift 2;;
    -h|--help)    usage; exit 0;;
    --*)          die "unknown option $1";;
    *)            POS+=("$1"); shift;;
  esac
done

[[ -n ${SCIM_URL:-}   ]] || die "SCIM_URL is not set"
[[ -n ${SCIM_TOKEN:-} ]] || die "SCIM_TOKEN is not set"

# ---------------------------------------------------------------- commands
case "$RESOURCE:$ACTION" in
  config:)        request GET ServiceProviderConfig ;;
  schemas:)       request GET Schemas ;;
  resourcetypes:) request GET ResourceTypes ;;

  users:list)  list_query; request GET Users ;;
  users:get)   need 1 "users get <id>"; request GET "Users/${POS[0]}" ;;
  users:find)  need 1 "users find <userName>"
               FILTER="userName eq $(json_str "${POS[0]}")"; list_query; request GET Users ;;
  users:create)
    if [[ -n $JSON ]]; then
      request POST Users "$(json_body 'users create')"
    else
      need 1 "users create <userName> [--given G] [--family F] [--display D] [--email E] [--password P]"
      body="{\"schemas\":[\"$SCHEMA_USER\"],\"userName\":$(json_str "${POS[0]}"),\"active\":true"
      if [[ -n $GIVEN || -n $FAMILY ]]; then
        name=()
        [[ -n $GIVEN  ]] && name+=("\"givenName\":$(json_str "$GIVEN")")
        [[ -n $FAMILY ]] && name+=("\"familyName\":$(json_str "$FAMILY")")
        body+=",\"name\":{$(IFS=,; echo "${name[*]}")}"
      fi
      [[ -n $DISPLAY  ]] && body+=",\"displayName\":$(json_str "$DISPLAY")"
      [[ -n $EMAIL    ]] && body+=",\"emails\":[{\"value\":$(json_str "$EMAIL"),\"type\":\"work\",\"primary\":true}]"
      [[ -n $PASSWORD ]] && body+=",\"password\":$(json_str "$PASSWORD")"
      request POST Users "$body}"
    fi ;;
  users:replace) need 1 "users replace <id> --json <file>"; request PUT   "Users/${POS[0]}" "$(json_body 'users replace')" ;;
  users:patch)   need 1 "users patch <id> --json <file>";   request PATCH "Users/${POS[0]}" "$(json_body 'users patch')" ;;
  users:enable)  need 1 "users enable <id>"
                 request PATCH "Users/${POS[0]}" "$(patch_doc '{"op":"replace","path":"active","value":true}')" ;;
  users:disable) need 1 "users disable <id>"
                 request PATCH "Users/${POS[0]}" "$(patch_doc '{"op":"replace","path":"active","value":false}')" ;;
  users:delete)  need 1 "users delete <id>"; request DELETE "Users/${POS[0]}" ;;

  groups:list) list_query; request GET Groups ;;
  groups:get)  need 1 "groups get <id>"; request GET "Groups/${POS[0]}" ;;
  groups:find) need 1 "groups find <displayName>"
               FILTER="displayName eq $(json_str "${POS[0]}")"; list_query; request GET Groups ;;
  groups:create)
    if [[ -n $JSON ]]; then
      request POST Groups "$(json_body 'groups create')"
    else
      need 1 "groups create <displayName> [<memberUserId>...]"
      body="{\"schemas\":[\"$SCHEMA_GROUP\"],\"displayName\":$(json_str "${POS[0]}")"
      if ((${#POS[@]} > 1)); then
        members=(); for uid in "${POS[@]:1}"; do members+=("{\"value\":$(json_str "$uid")}"); done
        body+=",\"members\":[$(IFS=,; echo "${members[*]}")]"
      fi
      request POST Groups "$body}"
    fi ;;
  groups:rename)
    need 2 "groups rename <id> <newDisplayName>"
    request PATCH "Groups/${POS[0]}" \
      "$(patch_doc "{\"op\":\"replace\",\"path\":\"displayName\",\"value\":$(json_str "${POS[1]}")}")" ;;
  groups:add-member)
    need 2 "groups add-member <groupId> <userId> [<userId>...]"
    members=(); for uid in "${POS[@]:1}"; do members+=("{\"value\":$(json_str "$uid")}"); done
    request PATCH "Groups/${POS[0]}" \
      "$(patch_doc "{\"op\":\"add\",\"path\":\"members\",\"value\":[$(IFS=,; echo "${members[*]}")]}")" ;;
  groups:remove-member)
    need 2 "groups remove-member <groupId> <userId> [<userId>...]"
    ops=()
    for uid in "${POS[@]:1}"; do
      # path is members[value eq "<uid>"]; the inner quotes are JSON-escaped
      ops+=("{\"op\":\"remove\",\"path\":$(json_str "members[value eq \"$uid\"]")}")
    done
    request PATCH "Groups/${POS[0]}" "$(patch_doc "${ops[@]}")" ;;
  groups:replace) need 1 "groups replace <id> --json <file>"; request PUT   "Groups/${POS[0]}" "$(json_body 'groups replace')" ;;
  groups:patch)   need 1 "groups patch <id> --json <file>";   request PATCH "Groups/${POS[0]}" "$(json_body 'groups patch')" ;;
  groups:delete)  need 1 "groups delete <id>"; request DELETE "Groups/${POS[0]}" ;;

  raw:*)
    method=${ACTION^^}
    need 1 "raw <METHOD> <path> [--json <file>]"
    list_query
    body=; [[ -n $JSON ]] && body=$(json_body raw)
    request "$method" "${POS[0]}" "$body" ;;

  *) die "unknown command '$RESOURCE${ACTION:+ $ACTION}' (see --help)" ;;
esac
