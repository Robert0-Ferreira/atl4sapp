#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/discovery.sh
#  Execução das ferramentas de descoberta de URLs/JS (paralelo, resiliente).
#
#  Estágio 1 (paralelo): katana, gau, waybackurls, hakrawler, xnlinkfinder
#  Estágio 2 (paralelo): subjs (usa páginas do estágio 1) + sondagem de caminhos
#                        conhecidos (swagger/graphql/openapi — apenas GET)
#
#  Ferramentas passivas (gau/waybackurls) rodam mesmo com o host fora do ar.
#  Falha de qualquer ferramenta é registrada e a execução continua.
# =============================================================================
[[ -n "${_ATL4SAPP_DISCOVERY_LOADED:-}" ]] && return 0
_ATL4SAPP_DISCOVERY_LOADED=1

discovery_stage1() {
    local live="$PROC_DIR/live-urls.txt" live_str="" scope_re h roots_join
    [[ -s $live ]] && live_str=$(<"$live")
    scope_re=$(katana_scope_regex)
    roots_join=$(awk -F'\t' '$1=="A"||$1=="E"{printf "%s%s", (n++?"|":""), $2}' "$ROOTS_FILE")
    local -a cmd=()

    # ---- katana (crawler; -do mostra URLs fora do escopo SEM visitá-las) ----
    if tool_ready_active katana; then
        tool_args katana
        cmd=("${TOOL_BIN[katana]}" -silent -nc -list "$live" -d "$CRAWL_DEPTH" -c "$THREADS" -timeout 15
             -ef "$STATIC_EXT_EXCLUDE" -cs "$scope_re" -do)
        local excl; excl=$(katana_exclude_regex)
        [[ -n $excl ]] && cmd+=(-cos "$excl")
        (( REDIRECTS == 0 )) && cmd+=(-dr)
        (( RATE_LIMIT > 0 )) && cmd+=(-rl "$RATE_LIMIT")
        for h in "${HEADERS[@]:-}"; do [[ -n $h ]] && cmd+=(-H "$h"); done
        local -a kbase=("${cmd[@]}")
        cmd+=("${TA[@]}")
        if (( ${#TA[@]} )); then
            # se os argumentos extras do perfil/CLI forem recusados pela versão instalada, repete só com o básico
            job_slot_wait "${TOOL_PARALLEL:-4}"
            ( run_tool katana "$RAW_DIR/katana.txt" "" -- "${cmd[@]}"
              if [[ ${LAST_TOOL_STATUS:-} == failed ]]; then
                  log_warn "katana: repetindo sem os argumentos extras (${TA[*]})"
                  [[ -f ${STATUS_FILE:-} ]] && sed -i '/^katana\tfailed\t/d' "$STATUS_FILE" 2>/dev/null
                  run_tool katana "$RAW_DIR/katana.txt" "" -- "${kbase[@]}"
              fi ) &
            _STAGE_PIDS+=("$!"); register_child "$!"
        else
            launch katana "$RAW_DIR/katana.txt" "" -- "${cmd[@]}"
        fi
    fi

    # ---- gau (passivo) ----
    if tool_ready gau; then
        tool_args gau
        cmd=("${TOOL_BIN[gau]}" --subs --threads "$THREADS" --timeout 45 --retries 2 --blacklist "$STATIC_EXT_EXCLUDE")
        [[ -n $GAU_PROVIDERS ]] && cmd+=(--providers "$GAU_PROVIDERS")
        cmd+=("${TA[@]}")
        launch gau "$RAW_DIR/gau.txt" "$APP_HOST" -- "${cmd[@]}"
    fi

    # ---- waybackurls (passivo) ----
    if tool_ready waybackurls; then
        tool_args waybackurls
        cmd=("${TOOL_BIN[waybackurls]}" "${TA[@]}")
        launch waybackurls "$RAW_DIR/waybackurls.txt" "$APP_HOST" -- "${cmd[@]}"
    fi

    # ---- hakrawler ----
    if tool_ready_active hakrawler; then
        tool_args hakrawler
        cmd=("${TOOL_BIN[hakrawler]}" -d "$CRAWL_DEPTH" -t "$THREADS" -u -subs -insecure -timeout 120)
        if (( ${#HEADERS[@]} )); then
            local hj=""; for h in "${HEADERS[@]}"; do hj+="${hj:+;;}$h"; done
            cmd+=(-h "$hj")
        fi
        cmd+=("${TA[@]}")
        launch hakrawler "$RAW_DIR/hakrawler.txt" "$live_str" -- "${cmd[@]}"
    fi

    # ---- xnLinkFinder ----
    if tool_ready_active xnlinkfinder; then
        tool_args xnlinkfinder
        cmd=("${TOOL_BIN[xnlinkfinder]}" -i "$live" -o cli -nb -d "$XN_DEPTH" -p "$THREADS" -t 15 -insecure -sf "$roots_join")
        for h in "${HEADERS[@]:-}"; do [[ -n $h ]] && cmd+=(-H "$h"); done
        cmd+=("${TA[@]}")
        launch xnlinkfinder "$RAW_DIR/xnlinkfinder.txt" "" -- "${cmd[@]}"
    fi

    wait_stage
}

# Páginas em escopo (não estáticas) vindas do crawling -> entrada do subjs
build_page_list() {
    local out=$1 f
    {
        [[ -s $PROC_DIR/live-urls.txt ]] && cat "$PROC_DIR/live-urls.txt"
        for f in katana hakrawler xnlinkfinder; do [[ -s $RAW_DIR/$f.txt ]] && cat "$RAW_DIR/$f.txt"; done
    } | normalize_urls | scope_filter "$ROOTS_FILE" |
        grep -Eaiv '\.(js|mjs|css|png|jpe?g|gif|svg|ico|woff2?|ttf|eot|otf|mp[34]|webp|bmp|pdf|zip|map)([?#]|$)' |
        sortu | head -n "$SUBJS_MAX_URLS" >"$out"
}

# Sondagem de caminhos conhecidos de documentação/API. Somente GET, sem payloads.
# Soft-404: respostas idênticas à de um caminho aleatório são descartadas.
probe_known_paths() {
    (( DO_DISCOVER )) && (( PROBE_KNOWN )) && (( APP_ALIVE )) || return 0
    probe_paths_strict "$ATL4SAPP_HOME/wordlists/known-paths.txt" known "$RAW_DIR/known-paths.txt" "$PROC_DIR/known-paths-status.txt"
}

# Sondagem com wordlist de descoberta de conteúdo (PT-BR, mais uma extra opcional, ex.: SecLists).
# Útil em empresas brasileiras, onde diretórios/paginas costumam ter nomes em português.
probe_content_wordlist() {
    (( DO_DISCOVER )) && (( PROBE_CONTENT )) && (( APP_ALIVE )) || return 0
    local merged="$TMP_APP/content-wordlist.txt"
    { [[ -r $CONTENT_WORDLIST ]] && cat -- "$CONTENT_WORDLIST"
      [[ -n $CONTENT_WORDLIST_EXTRA && -r $CONTENT_WORDLIST_EXTRA ]] && cat -- "$CONTENT_WORDLIST_EXTRA"
    } 2>/dev/null | grep -Eav '^[[:space:]]*(#|$)' | sortu | head -n "$CONTENT_WORDLIST_MAX" >"$merged"
    [[ -s $merged ]] || { : >"$RAW_DIR/content-wordlist.txt"; return 0; }
    probe_paths_strict "$merged" wordlist "$RAW_DIR/content-wordlist.txt" "$PROC_DIR/content-wordlist-status.txt"
}

# probe_paths_strict <lista-de-caminhos> <rotulo> <saida-urls> <saida-status>
# (usada pelos caminhos conhecidos e pelos endpoints extraídos de JS; filtra comportamento catch-all)
probe_paths_strict() {
    if [[ -z ${TOOL_BIN[httpx]:-} ]] || ! have jq; then return 0; fi
    local wl=$1 tag=$2 outu=$3 outs=$4 live="$PROC_DIR/live-urls.txt"
    [[ -r $wl && -s $wl && -s $live ]] || return 0
    local base="$TMP_APP/$tag-baseline.jsonl" hits="$TMP_APP/$tag-hits.jsonl" rnd live_str
    rnd="/atl4s-$(rand_hex 6)"
    live_str=$(<"$live")
    local -a HX=(); httpx_common_args
    # sem seguir redirects: o status é a evidência
    local -a nofollow=()
    local skip=0 x
    for x in "${HX[@]}"; do
        if (( skip )); then skip=0; continue; fi
        case $x in -fhr) continue ;; -maxr) skip=1; continue ;; esac
        nofollow+=("$x")
    done
    run_tool "$tag-baseline" "$base" "$live_str" -- "${nofollow[@]}" -path "$rnd" -hash sha256 -sc -cl -location
    run_tool "$tag-paths" "$hits" "$live_str" -- "${nofollow[@]}" -path "$wl" -hash sha256 -sc -cl -ct -title -location -mc 200,204,301,302,307,308,401,403
    [[ -s $hits ]] || { : >"$outu"; return 0; }
    jx_known_urls "$base" "$hits" | normalize_urls | sortu >"$outu"
    jx_known_status "$base" "$hits" | sortu >"$outs"
    log_ok "caminhos ($tag): $(count_lines "$outu") confirmados (soft-404/catch-all filtrado)"
}

discovery_stage2() {
    local cmd_pages="$TMP_APP/pages.txt"
    local -a cmd=()
    if tool_ready_active subjs; then
        build_page_list "$cmd_pages"
        if [[ -s $cmd_pages ]]; then
            tool_args subjs
            cmd=("${TOOL_BIN[subjs]}" -c "$THREADS" -t 15 "${TA[@]}")
            launch subjs "$RAW_DIR/subjs.txt" "$(<"$cmd_pages")" -- "${cmd[@]}"
        fi
    fi
    probe_known_paths &
    _STAGE_PIDS+=("$!"); register_child "$!"
    probe_content_wordlist &
    _STAGE_PIDS+=("$!"); register_child "$!"
    wait_stage
}
