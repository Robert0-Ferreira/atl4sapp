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
        # headless + crawl de JS: alcança rotas client-side (hash routes de SPA) e XHR dinâmicos
        (( ${KATANA_HEADLESS:-0} )) && cmd+=(-headless -jc -no-sandbox)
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
# Primeira wordlist do SecLists (se instalado) que exista, na ordem dada (maior cobertura primeiro).
# big.txt vem primeiro: é a lista mais completa do SecLists para esse fim (combina raft/dirb/outras
# fontes), e na prática (gobuster manual do usuário) foi a que mais achou coisa — vale a demora.
_seclists_content_wordlist() {
    local f cands=(
        "/usr/share/seclists/Discovery/Web-Content/big.txt"
        "/usr/share/seclists/Discovery/Web-Content/raft-large-words-lowercase.txt"
        "/usr/share/seclists/Discovery/Web-Content/raft-large-directories.txt"
        "/usr/share/seclists/Discovery/Web-Content/directory-list-2.3-medium.txt"
        "/usr/share/seclists/Discovery/Web-Content/common.txt"
    )
    for f in "${cands[@]}"; do [[ -r $f ]] && { printf '%s' "$f"; return 0; }; done
    return 1
}

# Soma wordlists técnicas (ORDS/APEX, JBoss/WildFly, PHP, ASP.NET, JSP/Tomcat, WordPress, phpMyAdmin...)
# quando o fingerprint do host (technologies.txt) bate. As de ORDS/APEX e JBoss/WildFly vêm com o
# ATL4SAPP; as demais (mais pesadas) só entram se existirem em CONTENT_WORDLIST_DIR (pasta própria
# do usuário, configurável — ver CONTENT_WORDLIST_DIR em config/atl4sapp.conf).
# Mapa tecnologia->seeds (templates/tech-seed-map.tsv), carregado uma vez.
declare -ga _TS_RE=() _TS_SEEDS=()
_load_tech_seed_map() {
    (( ${#_TS_RE[@]} )) && return 0
    local f="$ATL4SAPP_HOME/templates/tech-seed-map.tsv" re seeds
    [[ -r $f ]] || return 0
    while IFS=$'\t' read -r re seeds; do
        [[ -z $re || $re == \#* ]] && continue
        _TS_RE+=("$re"); _TS_SEEDS+=("$seeds")
    done <"$f"
    return 0
}

# _cat_seed <nome>: imprime wordlists/seeds/<nome>.txt (ou legado wordlists/tech-<nome>.txt), se existir.
_cat_seed() {
    local n=$1 f
    for f in "$ATL4SAPP_HOME/wordlists/seeds/$n.txt" "$ATL4SAPP_HOME/wordlists/tech-$n.txt"; do
        [[ -r $f ]] && { cat -- "$f"; return 0; }
    done
    return 0
}

# Soma seeds por tecnologia, orientado a dados (tech-seed-map.tsv) casando contra o fingerprint
# (technologies.txt). __always__ entra em todo app. As wordlists grandes externas do usuário
# (CONTENT_WORDLIST_DIR) continuam somando por tecnologia logo abaixo.
_tech_wordlists_for_app() {
    (( TECH_WORDLIST )) || return 0
    local tf="$RUN_DIR/technologies/technologies.txt" sig d="${CONTENT_WORDLIST_DIR:-}" f
    [[ -r $tf ]] || return 0
    sig=$(tr '[:upper:]' '[:lower:]' <"$tf")
    _load_tech_seed_map
    local i s; local -a ss=()
    for i in "${!_TS_RE[@]}"; do
        if [[ ${_TS_RE[$i]} == __always__ ]] || [[ $sig =~ ${_TS_RE[$i]} ]]; then
            IFS=',' read -ra ss <<<"${_TS_SEEDS[$i]}"
            for s in "${ss[@]}"; do [[ -n $s ]] && _cat_seed "$s"; done
        fi
    done
    [[ -n $d && -d $d ]] || return 0
    if [[ $sig == *wordpress* || $sig == *wp-content* ]]; then
        for f in wp-content.txt wp-plugins.fuzz.txt wordpress.fuzz.txt wordpress-random.txt; do
            [[ -r "$d/$f" ]] && cat -- "$d/$f"
        done
    fi
    if [[ $sig == *php* ]]; then
        for f in php_files_only.txt Filenames_PHP_All.wordlist Filenames_PHP_Extra.wordlist Backup-wp-config.php-WordList.txt; do
            [[ -r "$d/$f" ]] && cat -- "$d/$f"
        done
    fi
    if [[ $sig == *"asp.net"* || $sig == *aspx* || $sig == *"microsoft-iis"* || $sig == *" iis"* ]]; then
        for f in aspx.txt asp_files_only.txt dll_files.txt; do
            [[ -r "$d/$f" ]] && cat -- "$d/$f"
        done
    fi
    if [[ $sig == *jsp* || $sig == *tomcat* || $sig == *jboss* || $sig == *wildfly* ]]; then
        [[ -r "$d/jsp.txt" ]] && cat -- "$d/jsp.txt"
    fi
    if [[ $sig == *phpmyadmin* ]]; then
        for f in phpmyadmin.txt phpmyadmin-locations.txt; do
            [[ -r "$d/$f" ]] && cat -- "$d/$f"
        done
    fi
    return 0
}

# Wordlists "universais" do usuário (pequenas, sempre úteis p/ descoberta de conteúdo: admin, api,
# backup, config, cgi, logs...) — somam ao conjunto bulk sempre que existirem em CONTENT_WORDLIST_DIR.
# Ficam de fora de propósito: listas de senha/credencial (rockyou.txt, passwords/), payloads de
# exploração (SQL.txt, LFI-WordList-Linux, All_attack.txt) e listas de subdomínio (essas servem ao
# ATL4SDNS, não a descoberta de conteúdo de app) — nada disso é "descoberta de URL/conteúdo".
_CONTENT_WORDLIST_DIR_BULK_FILES=(
    admin.txt api.txt api_seen_in_wild.txt backup_files_only.txt backup_files_with_path.txt
    cgi-bin.txt cgi-files.txt config.txt env.txt fuzz.txt log_files_only.txt log.txt
    phpmyadmin.txt phpmyadmin-locations.txt webconfig.txt yaml.txt words_and_files_top5000.txt
    short-wordlist.txt wordlist.dict
)
_user_wordlist_dir_bulk() {
    [[ -n ${CONTENT_WORDLIST_DIR:-} && -d $CONTENT_WORDLIST_DIR ]] || return 0
    local f
    for f in "${_CONTENT_WORDLIST_DIR_BULK_FILES[@]}"; do
        [[ -r "$CONTENT_WORDLIST_DIR/$f" ]] && cat -- "$CONTENT_WORDLIST_DIR/$f"
    done
    return 0
}

# Wordlist PT-BR extra do usuário (ex.: pt-wordlist.txt) — entra no conjunto PRIORITÁRIO (nunca cortado
# pelo teto), junto com a nossa content-pt-br.txt.
_user_wordlist_dir_priority() {
    [[ -n ${CONTENT_WORDLIST_DIR:-} && -r "$CONTENT_WORDLIST_DIR/pt-wordlist.txt" ]] && cat -- "$CONTENT_WORDLIST_DIR/pt-wordlist.txt"
    return 0
}

probe_content_wordlist() {
    (( DO_DISCOVER )) && (( PROBE_CONTENT )) && (( APP_ALIVE )) || return 0
    # CONTENT_WORDLIST_MAX=0 continua significando "sem sondagem de wordlist" (perfil light).
    if (( CONTENT_WORDLIST_MAX <= 0 )); then
        : >"$RAW_DIR/content-wordlist.txt"
        return 0
    fi
    local priority="$TMP_APP/content-wordlist-priority.txt" base="$TMP_APP/content-wordlist-base.txt" \
          bulk="$TMP_APP/content-wordlist-bulk.txt" extra="$TMP_APP/content-wordlist-bulk-extra.txt" \
          merged="$TMP_APP/content-wordlist.txt" seclist=""
    # 1) Conjunto prioritário: nossas wordlists (PT-BR + técnicas por fingerprint + PT-BR extra do
    #    usuário, se houver), nunca cortadas pelo teto.
    { [[ -r $CONTENT_WORDLIST ]] && cat -- "$CONTENT_WORDLIST"
      _tech_wordlists_for_app
      _user_wordlist_dir_priority
    } 2>/dev/null | grep -Eav '^[[:space:]]*(#|$)' | awk '!seen[$0]++' >"$base"
    if (( EXT_PERMUTE )) && [[ -s $base ]]; then
        local ext IFS=','; local -a exts=($EXT_PERMUTE_LIST); unset IFS
        { cat -- "$base"
          while IFS= read -r w; do
              [[ $w == *.* ]] && continue
              for ext in "${exts[@]}"; do printf '%s.%s\n' "$w" "$ext"; done
          done <"$base"
        } | awk '!seen[$0]++' >"$priority"
    else
        cp -- "$base" "$priority"
    fi
    # 2) Conjunto genérico (bulk): wordlist externa explícita (--wordlist) ou, por padrão, a maior
    #    disponível do SecLists (big.txt primeiro — ver _seclists_content_wordlist), MAIS as listas
    #    universais da pasta própria do usuário (CONTENT_WORDLIST_DIR), se configurada. Tudo soma ao
    #    conjunto prioritário; nada o substitui.
    # As listas curadas pequenas (universais do usuário) entram primeiro no bulk — assim, se o teto
    # for apertado, é o excedente da lista genérica gigante (SecLists/extra) que fica de fora, nunca
    # as nossas.
    : >"$bulk"
    if [[ -n ${CONTENT_WORDLIST_DIR:-} && -d $CONTENT_WORDLIST_DIR ]]; then
        _user_wordlist_dir_bulk 2>/dev/null | grep -Eav '^[[:space:]]*(#|$)' >>"$bulk"
    fi
    if [[ -n $CONTENT_WORDLIST_EXTRA && -r $CONTENT_WORDLIST_EXTRA ]]; then
        grep -Eav '^[[:space:]]*(#|$)' -- "$CONTENT_WORDLIST_EXTRA" 2>/dev/null >>"$bulk"
    elif (( CONTENT_WORDLIST_AUTO )) && seclist=$(_seclists_content_wordlist); then
        grep -Eav '^[[:space:]]*(#|$)' -- "$seclist" 2>/dev/null >>"$bulk"
        log_info "wordlist: somando $(basename "$seclist") (SecLists) — $(count_lines "$seclist") palavras"
    fi
    [[ -s $bulk ]] && awk '!seen[$0]++' "$bulk" >"$bulk.u" && mv -- "$bulk.u" "$bulk"
    # 3) Mescla: prioridade inteira + o que sobrar do teto preenchido com entradas do bulk que a
    #    prioridade ainda não tem (sem recorte alfabético arbitrário no meio das nossas palavras).
    if [[ -s $bulk ]]; then
        local prio_n budget
        prio_n=$(count_lines "$priority")
        budget=$(( CONTENT_WORDLIST_MAX > prio_n ? CONTENT_WORDLIST_MAX - prio_n : 0 ))
        if (( budget > 0 )); then
            grep -Fxv -f "$priority" -- "$bulk" 2>/dev/null | head -n "$budget" >"$extra"
            cat -- "$priority" "$extra" >"$merged"
        else
            cp -- "$priority" "$merged"
        fi
    else
        cp -- "$priority" "$merged"
    fi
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
