#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/parsing.sh
#  Normalização, filtro de escopo, classificação (js/api/graphql/swagger/files),
#  redução (uro) e extração de paths/params (unfurl, com fallback em awk).
# =============================================================================
[[ -n "${_ATL4SAPP_PARSING_LOADED:-}" ]] && return 0
_ATL4SAPP_PARSING_LOADED=1

# normalize_urls : stdin -> stdout
#  só http(s); remove fragmento, userinfo, porta padrão, espaços/controle;
#  host em minúsculas; garante "/" após o host; descarta lixo > 2048 chars.
normalize_urls() {
    LC_ALL=C awk '
    { gsub(/\r/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
    length($0) < 10 || length($0) > 2048 { next }
    $0 !~ /^[hH][tT][tT][pP][sS]?:\/\// { next }
    /[[:space:][:cntrl:]]/ { next }
    {
        u=$0; sub(/#.*/, "", u)
        i=index(u, "://"); scheme=tolower(substr(u, 1, i-1)); rest=substr(u, i+3)
        n=match(rest, /[\/?]/)
        if (n) { auth=substr(rest, 1, n-1); tail=substr(rest, n) } else { auth=rest; tail="" }
        sub(/^.*@/, "", auth); auth=tolower(auth); sub(/\.$/, "", auth)
        if (auth == "" || auth ~ /^\[/) next
        h=auth; p=""
        if (match(auth, /:[0-9]*$/)) { p=substr(auth, RSTART+1); h=substr(auth, 1, RSTART-1) }
        if (h !~ /^[a-z0-9]([a-z0-9._-]*[a-z0-9])?$/) next
        if (p == "" || (scheme == "http" && p == "80") || (scheme == "https" && p == "443")) p=""; else p=":" p
        if (tail == "") tail="/"; else if (substr(tail, 1, 1) == "?") tail="/" tail
        print scheme "://" h p tail
    }'
}

extract_paths() {   # stdin urls -> paths únicos
    if [[ -n ${TOOL_BIN[unfurl]:-} && ${TOOL_ON[unfurl]:-0} == 1 ]]; then
        timeout 300 "${TOOL_BIN[unfurl]}" --unique paths 2>>"$LOGS_DIR/unfurl.stderr" | sortu
    else
        LC_ALL=C awk '{ u=$0; sub(/^https?:\/\/[^\/?#]*/, "", u); sub(/[?#].*$/, "", u); if (u == "") u="/"; print u }' | sortu
    fi
}

extract_params() {  # stdin urls -> nomes de parâmetros únicos
    if [[ -n ${TOOL_BIN[unfurl]:-} && ${TOOL_ON[unfurl]:-0} == 1 ]]; then
        timeout 300 "${TOOL_BIN[unfurl]}" --unique keys 2>>"$LOGS_DIR/unfurl.stderr" | sortu
    else
        LC_ALL=C awk '{
            if (!match($0, /\?/)) next
            q=substr($0, RSTART+1); sub(/#.*/, "", q)
            n=split(q, a, "&")
            for (i=1; i<=n; i++) { k=a[i]; sub(/=.*/, "", k); if (k ~ /^[A-Za-z0-9_.-]+$/) print k }
        }' | sortu
    fi
}

# classify_urls <urls-all> <dir> : UMA passagem (awk) -> js/api/graphql/swagger/files/sourcemaps
classify_urls() {
    local src=$1 d=$2 f
    LC_ALL=C awk -v d="$d" '
    { u=tolower($0); h=u; sub(/^https?:\/\//, "", h); sub(/[\/?#].*$/, "", h)
      pn=u; sub(/^https?:\/\/[^\/?#]*/, "", pn); sub(/[?#].*$/, "", pn)
      if (pn ~ /\.(js|mjs|jsx)$/)       print $0 > (d "/js.txt")
      if (pn ~ /\.map$/)                print $0 > (d "/sourcemaps.txt")
      if (h ~ /^(api|apis|rest|gateway|gw)[.-]/ || pn ~ /(^|\/)(api|apis|rest|v[0-9]+|graphql|graphiql|gql|swagger|swagger-ui|openapi|api-docs|apidocs|redoc)([\/._-]|$)/) print $0 > (d "/api.txt")
      if (u ~ /(graphql|graphiql)/ || pn ~ /(^|\/)gql(\/|$)/) print $0 > (d "/graphql.txt")
      if (u ~ /(swagger|openapi|api-docs|apidocs|redoc)/)     print $0 > (d "/swagger.txt")
      if (pn ~ /\.(pdf|docx?|xlsx?|csv|json|zip|7z|sql|bak|old|conf|config|env|tar|gz|tgz|rar|log|ya?ml|ini)$/ || pn ~ /(^|\/)\.env$/ || pn ~ /(^|\/)\.git(\/|$)/) print $0 > (d "/files.txt")
    }' "$src"
    for f in js sourcemaps api graphql swagger files; do
        [[ -f $d/$f.txt ]] || : >"$d/$f.txt"
        sortu -o "$d/$f.txt" "$d/$f.txt"
    done
}

# source_stats : contribuição (total e únicas) de cada ferramenta
source_stats() {
    local t=$TMP_APP f bt="$t/by-tool" files=()
    mkdir -p "$bt"
    for f in katana gau waybackurls hakrawler xnlinkfinder subjs known-paths jsmine content-wordlist; do
        [[ -s $RAW_DIR/$f.txt ]] || continue
        normalize_urls <"$RAW_DIR/$f.txt" | scope_filter "$ROOTS_FILE" | sortu >"$bt/$f.txt"
        files+=("$bt/$f.txt")
    done
    : >"$PROC_DIR/sources.tsv"
    if (( ${#files[@]} )); then
        LC_ALL=C awk -F'\t' '
            { n=split(FILENAME,a,"/"); t=a[n]; sub(/\.txt$/,"",t)
              if (!((t SUBSEP $0) in seen)) { seen[t,$0]=1; tot[t]++; cnt[$0]++; first[$0]=t } }
            END { for (u in cnt) if (cnt[u]==1) uniq[first[u]]++
                  for (t in tot) printf "%s\t%d\t%d\n", t, tot[t], uniq[t]+0 }' "${files[@]}" | sort >"$PROC_DIR/sources.tsv"
    fi
    if (( VERBOSE )); then mkdir -p "$PROC_DIR/by-tool"; cp -- "$bt"/*.txt "$PROC_DIR/by-tool/" 2>/dev/null; fi
}

parse_results() {
    local t=$TMP_APP f p=$PROC_DIR merged="$TMP_APP/merged.txt"
    : >"$merged"
    for f in "$RAW_DIR"/*.txt; do [[ -f $f ]] && cat -- "$f" >>"$merged"; done
    normalize_urls <"$merged" | sortu >"$t/norm.txt"
    scope_split "$t/norm.txt" "$ROOTS_FILE" \
        "$t/in-urls.txt" "$t/hosts-in.txt" "$t/hosts-org.txt" "$t/hosts-ext.txt" "$t/hosts-excl.txt"
    sortu "$t/in-urls.txt" >"$p/urls-all.txt"
    classify_urls "$p/urls-all.txt" "$p"
    if [[ -s $RAW_DIR/subjs.txt ]]; then
        { cat "$p/js.txt"; normalize_urls <"$RAW_DIR/subjs.txt" | scope_filter "$ROOTS_FILE"; } | sortu >"$t/js.tmp"
        cp -- "$t/js.tmp" "$p/js.txt"
    fi
    if [[ -n ${TOOL_BIN[uro]:-} && ${TOOL_ON[uro]:-0} == 1 && -s $p/urls-all.txt ]]; then
        if timeout 600 "${TOOL_BIN[uro]}" <"$p/urls-all.txt" >"$t/uro.txt" 2>>"$LOGS_DIR/uro.stderr" && [[ -s $t/uro.txt ]]; then
            sortu "$t/uro.txt" >"$p/urls.txt"; tool_status uro ok 0 "$(count_lines "$p/urls.txt")"
        else
            log_warn "uro falhou — usando URLs sem redução"
            cp -- "$p/urls-all.txt" "$p/urls.txt"; tool_status uro failed 0 0
        fi
    else
        cp -- "$p/urls-all.txt" "$p/urls.txt"
    fi
    extract_paths  <"$p/urls.txt" >"$p/paths.txt"
    extract_params <"$p/urls-all.txt" >"$p/params.txt"
    (( SOURCES_STATS )) && source_stats
    log_ok "parsing: $(count_lines "$p/urls.txt") URLs | $(count_lines "$p/js.txt") JS | $(count_lines "$p/api.txt") API | $(count_lines "$p/graphql.txt") GraphQL | $(count_lines "$p/swagger.txt") Swagger | $(count_lines "$p/files.txt") arquivos | $(count_lines "$p/params.txt") params"
}
