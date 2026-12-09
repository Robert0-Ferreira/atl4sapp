#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/jsmine.sh
#  Mineração de JavaScript: baixa os .js em escopo (limite de quantidade/tamanho) e extrai
#  endpoints/rotas, hosts externos, sourcemaps e possíveis segredos (sempre mascarados).
#  Saídas: raw/jsmine.txt (URLs em escopo, entram no pipeline), processed/js-endpoints.txt,
#  js-hosts.txt, js-sourcemaps.txt, js-secrets.tsv e jsmine/files/ (cópias dos JS, evidência).
# =============================================================================
[[ -n "${_ATL4SAPP_JSMINE_LOADED:-}" ]] && return 0
_ATL4SAPP_JSMINE_LOADED=1

# máscara: mantém só 4 primeiros e 2 últimos caracteres
_js_mask() { local v=$1 n=${#1}; if (( n <= 8 )); then printf '****(%d)' "$n"; else printf '%s…%s(%d)' "${v:0:4}" "${v: -2}" "$n"; fi; }

js_mine() {
    (( JS_MINE )) && (( APP_ALIVE )) && have curl || return 0
    local jsl="$PROC_DIR/js.txt" d="$RUN_DIR/jsmine" fdir cfg n=0 u i=0
    [[ -s $jsl ]] || { : >"$RAW_DIR/jsmine.txt"; return 0; }
    fdir="$d/files"; mkdir -p -m 750 -- "$fdir"; cfg="$TMP_APP/jsmine.cfg"
    : >"$d/map.tsv"
    {
        printf 'silent\ninsecure\nmax-time = 25\nconnect-timeout = 8\nparallel\nparallel-max = 6\nmax-filesize = 3145728\n'
        printf 'user-agent = "Mozilla/5.0 (ATL4SAPP jsmine)"\n'
    } >"$cfg"
    while IFS= read -r u; do
        [[ $u =~ ^https?://[^[:space:][:cntrl:]\"\\]+$ ]] || continue
        [[ $u == *.map ]] && continue
        i=$((i + 1)); (( i > JS_MINE_MAX )) && break
        printf 'url = "%s"\noutput = "%s/%d.js"\n' "$u" "$fdir" "$i" >>"$cfg"
        printf '%d\t%s\n' "$i" "$u" >>"$d/map.tsv"
    done < <(sortu "$jsl")
    n=$i; (( n > JS_MINE_MAX )) && n=$JS_MINE_MAX
    (( n )) || return 0
    log_info "JS: analisando $n arquivo(s) (máx. $JS_MINE_MAX, 3 MB cada)…"
    ( cd "$fdir" && curl -K "$cfg" ) >/dev/null 2>&1
    find "$fdir" -type f -empty -delete 2>/dev/null
    local ends="$TMP_APP/js-ends.tsv" abs="$TMP_APP/js-abs.txt" sm="$TMP_APP/js-sm.txt" sec="$TMP_APP/js-sec.tsv"
    : >"$ends"; : >"$abs"; : >"$sm"; : >"$sec"
    local f num origin ju mapped rel
    while IFS=$'\t' read -r num ju; do
        f="$fdir/$num.js"; [[ -s $f ]] || continue
        origin=$(printf '%s' "$ju" | sed -E 's#^(https?://[^/]+).*#\1#')
        # 1) caminhos entre aspas: "/api/v1/x" '/rota/{id}' `/x/${id}` (e "api/v1/x" sem barra inicial)
        grep -aoE "[\"'\`]/[A-Za-z0-9_@~%.:{}\$-][A-Za-z0-9_@~%.:{}\$/+=-]{2,200}[\"'\`]" "$f" 2>/dev/null | sed -E "s/^.//; s/.\$//" \
            | grep -vE '^//|\.(png|jpe?g|gif|svg|ico|css|woff2?|ttf|eot|otf|map|mp[34]|webp)(\?|$)|^/(\*|\.)|[[:space:]]' | sed "s#^#$origin\t#" >>"$ends"
        grep -aoE "[\"'\`](api|apis|rest|v[0-9]+|graphql|services?|gateway|auth|oauth|connect)/[A-Za-z0-9_@~%.:{}\$/+=-]{2,200}[\"'\`]" "$f" 2>/dev/null | sed -E "s/^.//; s/.\$//; s#^#/#" \
            | sed "s#^#$origin\t#" >>"$ends"
        # 2) URLs absolutas
        grep -aoE "https?://[A-Za-z0-9._~:/?#@!\$&()*+,;=%{}-]{4,300}" "$f" 2>/dev/null | sed -E 's/[)\;,.]+$//' >>"$abs"
        # 3) sourcemaps
        grep -aoE "sourceMappingURL=[^[:space:]\"'*]+" "$f" 2>/dev/null | sed -E 's/^sourceMappingURL=//' | while IFS= read -r mapped; do
            if [[ $mapped =~ ^https?:// ]]; then printf '%s\n' "$mapped"; elif [[ $mapped == data:* ]]; then :; else printf '%s/%s\n' "${ju%/*}" "${mapped#./}"; fi
        done >>"$sm"
        # 4) possíveis segredos (valor mascarado)
        { grep -aoE 'AKIA[0-9A-Z]{16}' "$f" | sed 's/^/AWS-access-key\t/'
          grep -aoE 'AIza[0-9A-Za-z_-]{35}' "$f" | sed 's/^/Google-API-key\t/'
          grep -aoE 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}' "$f" | sed 's/^/JWT\t/'
          grep -aoE 'xox[baprs]-[0-9A-Za-z-]{10,}' "$f" | sed 's/^/Slack-token\t/'
          grep -aoE 'gh[pousr]_[A-Za-z0-9]{30,}' "$f" | sed 's/^/GitHub-token\t/'
          grep -aoE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$f" | sed 's/^/Private-key\t/'
          grep -aoiE "(client[_-]?secret|api[_-]?key|apikey|secret[_-]?key|access[_-]?token|auth[_-]?token|passwd|password)[\"']?[[:space:]]*[:=][[:space:]]*[\"'][^\"'[:space:]]{8,80}[\"']" "$f" \
              | sed -E "s/^([A-Za-z_-]+)[\"']?[[:space:]]*[:=][[:space:]]*[\"'](.*)[\"']\$/Hardcoded-\\1\t\\2/"
        } 2>/dev/null | LC_ALL=C sort -u | while IFS=$'\t' read -r kind val; do
            [[ -n $val ]] && printf '%s\t%s\t%s\n' "$kind" "$(_js_mask "$val")" "$ju"
        done >>"$sec"
    done <"$d/map.tsv"
    # endpoints: resolve contra a origem do JS; ordena por frequência
    LC_ALL=C awk -F'\t' '{ k=$1 $2; c[k]++ } END { for (k in c) printf "%d\t%s\n", c[k], k }' "$ends" | LC_ALL=C sort -t $'\t' -k1,1nr -k2,2 | head -n 5000 >"$PROC_DIR/js-endpoints.txt"
    # endpoints "adivinhados" não entram direto no pipeline: só os confirmados por GET (diferentes do catch-all do host)
    : >"$RAW_DIR/jsmine.txt"
    cut -f2 "$PROC_DIR/js-endpoints.txt" | sed -E 's#^https?://[^/]+##' | grep -vE '[{}$:]' | awk '!s[$0]++' | head -n "$JS_MINE_PROBE_MAX" >"$TMP_APP/js-paths.txt"
    if [[ -s $TMP_APP/js-paths.txt ]]; then
        probe_paths_strict "$TMP_APP/js-paths.txt" jsprobe "$RAW_DIR/jsmine.txt" "$PROC_DIR/js-endpoints-status.txt"
    fi
    # URLs absolutas em escopo também entram no pipeline; as de fora viram lista de hosts externos
    normalize_urls <"$abs" | scope_filter "$ROOTS_FILE" | sortu >>"$RAW_DIR/jsmine.txt"; sortu -o "$RAW_DIR/jsmine.txt" "$RAW_DIR/jsmine.txt"; touch "$PROC_DIR/js-endpoints-status.txt"
    sed -E 's#^https?://([^/:?\#]+).*#\1#' "$abs" | tr 'A-Z' 'a-z' | sortu | grep -vxF -f <(cut -f2 "$ROOTS_FILE" 2>/dev/null | sed 's/^/./;') 2>/dev/null >"$PROC_DIR/js-hosts.txt" || true
    sortu "$sm" >"$PROC_DIR/js-sourcemaps.txt"
    { printf '# tipo\tvalor (mascarado)\tarquivo JS\n'; LC_ALL=C sort -u "$sec"; } >"$PROC_DIR/js-secrets.tsv"
    chmod 640 -- "$PROC_DIR/js-secrets.tsv" "$PROC_DIR/js-endpoints.txt" 2>/dev/null
    local ns; ns=$(( $(count_lines "$PROC_DIR/js-secrets.tsv") - 1 )); (( ns < 0 )) && ns=0
    log_ok "JS: $(count_lines "$RAW_DIR/jsmine.txt") URL(s) em escopo, $(count_lines "$PROC_DIR/js-hosts.txt") host(s) referenciado(s), $(count_lines "$PROC_DIR/js-sourcemaps.txt") sourcemap(s), $ns possível(is) segredo(s) (mascarados) — processed/js-*.txt"
    (( ns )) && log_warn "possíveis segredos em JS: revise processed/js-secrets.tsv (valores mascarados; cópias dos JS em jsmine/files/)"
    return 0
}
