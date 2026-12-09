#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/technologies.sh
#  Probe HTTP inicial (httpx) -> URLs vivas + tecnologias classificadas em
#  Linguagem / Framework / WAF / CDN / Servidor / Tecnologias.
#
#  Segurança de escopo: o httpx só segue redirects no MESMO host (-fhr), então
#  nenhum request é feito a domínios externos. O destino do redirect é
#  registrado (raw/redirects.txt) e tratado pelo filtro de escopo.
# =============================================================================
[[ -n "${_ATL4SAPP_TECH_LOADED:-}" ]] && return 0
_ATL4SAPP_TECH_LOADED=1

declare -ga TM_RE=()
declare -ga TM_CAT=()

load_tech_map() {
    local f="$ATL4SAPP_HOME/templates/tech-map.tsv" re cat
    TM_RE=(); TM_CAT=()
    [[ -r $f ]] || return 0
    while IFS=$'\t' read -r re cat; do
        [[ -z $re || $re == \#* ]] && continue
        TM_RE+=("$re"); TM_CAT+=("$cat")
    done <"$f"
}

# classify_tech <nome> -> categoria
classify_tech() {
    local n=${1,,} i
    for i in "${!TM_RE[@]}"; do
        if [[ $n =~ ${TM_RE[$i]} ]]; then printf '%s\n' "${TM_CAT[$i]}"; return 0; fi
    done
    printf 'other\n'
}

# httpx_common_args -> preenche HX[] (flags comuns do httpx)
httpx_common_args() {
    HX=("${TOOL_BIN[httpx]}" -silent -nc -json -t "$THREADS" -timeout 12 -retries 1)
    (( PROBE_BOTH_SCHEMES )) && HX+=(-nf)      # HTTP e HTTPS listados separadamente (sem fallback)
    (( RATE_LIMIT > 0 )) && HX+=(-rl "$RATE_LIMIT")
    (( REDIRECTS > 0 )) && HX+=(-fhr -maxr "$REDIRECTS")
    local h
    for h in "${HEADERS[@]:-}"; do [[ -n $h ]] && HX+=(-H "$h"); done
    return 0
}

# probe_app <entrada> : define APP_ALIVE e escreve processed/live-urls.txt
# triagem: se nenhum endpoint responde 2xx/3xx/401 (só 403/404/5xx), não vale rastrear ativamente
triage_app() {
    APP_TRIAGED=0
    (( TRIAGE )) && (( APP_ALIVE )) && [[ -s $RAW_DIR/httpx.jsonl ]] && have jq || return 0
    local good; good=$(jq -r 'select(.status_code != null) | .status_code' "$RAW_DIR/httpx.jsonl" 2>/dev/null | awk '($1 >= 200 && $1 < 400) || $1 == 401 { c++ } END { print c + 0 }')
    if [[ $good == 0 ]]; then
        APP_TRIAGED=1
        log_info "triagem: nenhum endpoint com 2xx/3xx/401 (só 403/404/5xx) — rastreadores ativos (katana, hakrawler, xnlinkfinder, subjs) ignorados; fontes passivas e caminhos conhecidos continuam (--no-triage desativa)"
    fi
}

probe_app() {
    local input=$1 jl="$RAW_DIR/httpx.jsonl" live="$PROC_DIR/live-urls.txt"
    : >"$live"; : >"$RAW_DIR/redirects.txt"
    APP_ALIVE=0
    local -a extra=(-td -server -title -sc -cdn -ip -location -cl -ct -rt)
    (( PROBE_BOTH_SCHEMES )) && input=${input#*://}   # sem esquema: o httpx testa http:// e https://
    (( FAVICON )) && extra+=(-favicon)
    if (( DRY_RUN )); then
        if [[ $input == http* ]]; then printf '%s\n' "$input" >"$live"; else printf 'https://%s\n' "$input" >"$live"; fi
        APP_ALIVE=1
        local -a HX=(); httpx_common_args 2>/dev/null
        tool_ready httpx && run_tool httpx "$jl" "$input" -- "${HX[@]}" "${extra[@]}"
        return 0
    fi
    if tool_ready httpx; then
        local -a HX=()
        httpx_common_args
        tool_args httpx
        run_tool httpx "$jl" "$input" -- "${HX[@]}" "${extra[@]}" "${TA[@]}"
        if [[ -s $jl ]] && have jq; then
            jx_probe_live "$jl" | normalize_urls | sortu >"$live"
            jx_locations "$jl" | sortu >"$RAW_DIR/redirects.txt"
        fi
    else
        local scheme code u
        for scheme in https http; do
            if [[ $input == http* ]]; then u=$input; else u="$scheme://$input"; fi
            code=$(curl -sk -m 10 -o /dev/null -w '%{http_code}' -- "$u/" 2>/dev/null)
            if [[ $code =~ ^[1-5][0-9][0-9]$ ]]; then printf '%s\n' "$u" | normalize_urls >>"$live"; fi
            [[ $input == http* ]] && (( ! PROBE_BOTH_SCHEMES )) && break
            [[ $input == http* ]] && { input=${input#*://}; }
        done
    fi
    [[ -s $live ]] && APP_ALIVE=1
    return 0
}

# tech_report : httpx.jsonl -> technologies/{technologies.txt,favicons.txt} + $TMP_APP/probe.tsv
tech_report() {
    local jl="$RAW_DIR/httpx.jsonl" out="$TECH_DIR/technologies.txt" fav="$TECH_DIR/favicons.txt"
    load_tech_map
    : >"$fav"; : >"$TMP_APP/probe.tsv"
    if [[ ! -s $jl ]] || ! have jq; then
        printf '# sem dados do httpx (ferramenta ausente, host sem resposta ou jq ausente)\n' >"$out"
        return 0
    fi
    jx_tech_tsv "$jl" >"$TMP_APP/probe.tsv"
    jx_favicons "$jl" | LC_ALL=C sort -u >"$fav"
    local url sc server cdn cdn_type techs title favicon lang fw waf cdnl srv other t ccat
    {
        printf '# ATL4SAPP — tecnologias detectadas (httpx) — %s\n\n' "$APP_ID"
        while IFS=$'\t' read -r url sc server cdn cdn_type techs title favicon; do
            lang=(); fw=(); waf=(); cdnl=(); srv=(); other=()
            [[ $server == - ]] && server=""; [[ $cdn == - ]] && cdn=""; [[ $cdn_type == - ]] && cdn_type=""
            [[ $techs == - ]] && techs=""; [[ $title == - ]] && title=""; [[ $favicon == - ]] && favicon=""
            [[ -n $server ]] && srv+=("$server")
            if [[ -n $cdn ]]; then if [[ $cdn_type == waf ]]; then waf+=("$cdn"); else cdnl+=("$cdn"); fi; fi
            local -a tl=()
            IFS=';' read -r -a tl <<<"$techs"
            for t in "${tl[@]}"; do
                [[ -z $t ]] && continue
                ccat=$(classify_tech "$t")
                case $ccat in
                    language) lang+=("$t") ;; framework) fw+=("$t") ;; waf) waf+=("$t") ;;
                    cdn) cdnl+=("$t") ;; server) srv+=("$t") ;; *) other+=("$t") ;;
                esac
            done
            _j() { local o="" x; for x in "$@"; do o+="${o:+, }$x"; done; printf '%s' "${o:--}"; }
            printf '== %s  [%s]  %s\n' "$url" "$sc" "$title"
            printf '   Servidor:    %s\n' "$(_j "${srv[@]}")"
            printf '   CDN:         %s\n' "$(_j "${cdnl[@]}")"
            printf '   WAF:         %s\n' "$(_j "${waf[@]}")"
            printf '   Linguagem:   %s\n' "$(_j "${lang[@]}")"
            printf '   Framework:   %s\n' "$(_j "${fw[@]}")"
            printf '   Tecnologias: %s\n' "$(_j "${other[@]}")"
            printf '   Favicon:     %s\n\n' "${favicon:--}"
        done <"$TMP_APP/probe.tsv"
    } >"$out"
    log_ok "tecnologias: technologies/technologies.txt | favicons: $(count_lines "$fav")"
}

# whatweb_run : complemento opcional (agressividade 1 = furtivo)
whatweb_run() {
    (( DO_TECH )) || return 0
    tool_ready_active whatweb || return 0
    local list="$TMP_APP/whatweb-targets.txt" jf="$RAW_DIR/whatweb.json"
    head -n "$WHATWEB_MAX_URLS" "$PROC_DIR/live-urls.txt" >"$list"
    [[ -s $list ]] || return 0
    tool_args whatweb
    run_tool whatweb "$LOGS_DIR/whatweb.out" "" -- "${TOOL_BIN[whatweb]}" -q --no-errors -a 1 \
        --log-json="$jf" --input-file="$list" "${TA[@]}"
    if [[ -s $jf ]] && have jq; then
        {
            printf '\n# WhatWeb (complementar, agressividade 1)\n'
            jx_whatweb "$jf" | while IFS=$'\t' read -r tgt plugs; do printf '== %s\n   Plugins: %s\n' "$tgt" "${plugs//;/, }"; done
        } >>"$TECH_DIR/technologies.txt"
    fi
}
