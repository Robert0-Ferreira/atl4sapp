#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/app.sh   (v1.1)
#  Orquestra UMA aplicação (um host). Etapas controladas por flags (subcomandos):
#   DO_DISCOVER  crawl/URLs/JS        DO_ASSETS  DNS/HTTP/registro/classificação
#   DO_PARSE     normalização         DO_TECH    tecnologias/favicons/whatweb
#   DO_SHOTS     screenshots + index.html
#  Etapas ausentes reaproveitam raw/ e processed/ do `latest` (salvo --no-reuse).
# =============================================================================
[[ -n "${_ATL4SAPP_APP_LOADED:-}" ]] && return 0
_ATL4SAPP_APP_LOADED=1

DO_DISCOVER=1; DO_PARSE=1; DO_ASSETS=1; DO_TECH=1; DO_SHOTS=1; NO_REUSE=0; SUBCMD=run; STAGES_RUN=""

record_result() {   # <status>
    local st=$1 dur=$((SECONDS - T0)) P=${PROC_DIR:-/nonexistent} D=${DIFF_DIR:-/nonexistent}
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$APP_ID" "$st" \
        "$(count_lines "$P/urls.txt")" "$(count_lines "$P/api.txt")" "$(count_lines "$P/graphql.txt")" "$(count_lines "$P/swagger.txt")" \
        "$(count_lines "$P/js.txt")" "$(count_lines "$P/files.txt")" "$(count_lines "$P/params.txt")" \
        "$(count_lines "$D/new-urls.txt")" "$(count_lines "$D/new-assets.txt")" "$(count_lines "$D/new-js.txt")" "$dur" "${RUN_DIR:-}" >>"$RESULTS_FILE"
}

# Reaproveita arquivos do último run completo (etapas não executadas neste subcomando)
seed_from_latest() {
    (( NO_REUSE )) && return 0
    local l="$APP_DIR/latest" f
    [[ -L $l && -d $l ]] || return 0
    if (( ! DO_DISCOVER )); then
        for f in "$l"/raw/*.txt; do [[ -f $f ]] && cp -- "$f" "$RAW_DIR/"; done
    fi
    if (( ! DO_PARSE )); then
        for f in "$l"/processed/*.txt; do [[ -f $f ]] && ! [[ -e $PROC_DIR/${f##*/} ]] && cp -- "$f" "$PROC_DIR/"; done
    fi
    return 0
}

process_app() {   # <host> <base_url|""> <port|""> <round>
    local host=$1 given_base=$2 port=$3 round=$4 app_id=$1
    [[ -n $port ]] && app_id="${host}_${port}"
    T0=$SECONDS
    APP_HOST=$host; APP_PORT=$port; APP_ID=$app_id; APP_ROUND=$round; APP_ALIVE=0; APP_TRIAGED=0
    APP_STARTED=$(iso_now); APP_STATUS=ok; PREV_RUN=""
    (( APPS_PARALLEL > 1 )) && APP_TAG="[$app_id]"
    TMP_APP="$TMP_ROOT/app-$app_id"
    mkdir -p -m 700 -- "$TMP_APP" || { log_err "tmp indisponível"; return 1; }
    if ! init_app_run "$app_id"; then record_result failed; return 1; fi
    APP_LOG="$RUN_DIR/logs/run.log"
    log_progress "$app_id — run $RUN_NAME (perfil: $PROFILE, comando: $SUBCMD)"
    if ! build_scope "$host"; then record_result failed; return 1; fi
    log_info "escopo: $SCOPE_DESC | organização: $ORG_ROOT | expand-scope: $EXPAND_SCOPE | redirects: $REDIRECTS"
    seed_from_latest
    STAGES_RUN="probe"

    # 1) probe HTTP (sempre: define alvos vivos) + tecnologias
    log_progress "[1/6] probe HTTP e tecnologias"
    probe_app "${given_base:-$host${port:+:$port}}"
    if (( DO_TECH )); then tech_report; STAGES_RUN+=",technologies"; (( ENABLE_WHATWEB )) && whatweb_run; fi
    triage_app
    if (( ! APP_ALIVE )); then APP_STATUS=partial; log_warn "sem resposta HTTP — somente fontes passivas serão usadas"; fi

    # 2-3) descoberta
    if (( DO_DISCOVER )); then
        sitemap_live_start
        log_progress "[2/6] descoberta de URLs"; discovery_stage1
        log_progress "[3/6] JavaScript e caminhos conhecidos"; discovery_stage2
        STAGES_RUN+=",crawl"
    else
        log_info "descoberta ignorada neste subcomando (reaproveitando raw/ do último run)"
    fi

    # 4) parsing
    if (( DO_PARSE )); then
        log_progress "[4/6] normalização e classificação"; parse_results; STAGES_RUN+=",parse"
        if (( DO_DISCOVER )) && (( JS_MINE )) && [[ -s $PROC_DIR/js.txt ]]; then
            js_mine; [[ -s $RAW_DIR/jsmine.txt ]] && parse_results; STAGES_RUN+=",jsmine"
        fi
    fi
    if (( DO_ASSETS || DO_PARSE )); then assets_collect; fi

    # 5) ativos e screenshots em paralelo
    if (( DO_ASSETS || DO_SHOTS )); then
        log_progress "[5/6] ativos e screenshots"
        if (( DO_ASSETS )); then ( assets_validate ) & _STAGE_PIDS+=("$!"); register_child "$!"; STAGES_RUN+=",assets"; fi
        if (( DO_SHOTS )); then take_screenshots & _STAGE_PIDS+=("$!"); register_child "$!"; STAGES_RUN+=",screenshots"; fi
        wait_stage
    fi
    if (( DO_ASSETS )); then assets_register; assets_expand; fi
    if (( DO_ASSETS || DO_TECH || DO_DISCOVER )); then assets_classify; fi

    sitemap_finalize

    # 6) fechamento
    log_progress "[6/6] comparação, baseline e consolidação"
    compare_runs
    baseline_update
    local dur=$((SECONDS - T0))
    if grep -qE $'\t(failed|timeout)\t' "$STATUS_FILE" 2>/dev/null; then [[ $APP_STATUS == ok ]] && APP_STATUS=partial; fi
    rm -f -- "$RUN_DIR/.incomplete"
    write_summary "$dur" "$APP_STATUS"
    write_manifest
    printf '%s\n' "$RUN_DIR" >>"$TMP_ROOT/done-runs"
    if (( DRY_RUN )); then
        log_info "[dry-run] nada foi gravado fora de diretório temporário"
    else
        update_latest
        history_record "$dur" "$APP_STATUS"
    fi
    record_result "$APP_STATUS"
    log_ok "concluído em $(human_dur "$dur") — ${RUN_DIR#"$OUT_BASE"/}"
    APP_LOG=""
    if (( PRESERVE && ! DRY_RUN )); then preserve_run; fi
    return 0
}

# ----------------------------------------------------------------------------
# Alvos
# ----------------------------------------------------------------------------
add_target() {
    local rec
    if rec=$(parse_target_token "$1"); then printf '%s\n' "$rec" >>"$TARGETS_RAW"
    else log_warn "alvo inválido ignorado: $(printf '%.60s' "$1")"; INVALID_TARGETS=$((INVALID_TARGETS + 1)); fi
}

ingest_file() {
    local f=$1 line tok n=0 size
    f=$(readlink -f -- "$f") || return 1
    [[ -f $f && -r $f ]] || { log_err "arquivo de alvos ilegível ou não regular: $f"; return 1; }
    size=$(stat -c %s -- "$f")
    (( size <= MAX_TARGET_FILE_BYTES )) || { log_err "arquivo de alvos grande demais ($size > $MAX_TARGET_FILE_BYTES)"; return 1; }
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        (( n > MAX_INPUT_LINES )) && { log_warn "limite de $MAX_INPUT_LINES linhas atingido em $f"; break; }
        line=${line%$'\r'}; line=${line%%#*}
        line=${line#"${line%%[![:space:]]*}"}
        tok=${line%%[[:space:],]*}
        [[ -z $tok ]] && continue
        add_target "$tok"
    done <"$f"
}

# Alvos explícitos (-u/-t): precisam existir antes de resolver o projeto (nome derivado)
stage_explicit_targets() {
    TARGETS_RAW="$TMP_ROOT/targets.raw"; : >"$TARGETS_RAW"; INVALID_TARGETS=0
    local h
    for h in "${HOSTS[@]:-}"; do [[ -n $h ]] && add_target "$h"; done
    [[ -n $TARGET_FILE ]] && { ingest_file "$TARGET_FILE" || exit 1; }
    # snapshot só dos explícitos (-u/-t): finalize_targets() acrescenta ao MESMO $TARGETS_RAW os alvos
    # do inputs/$INPUT_FILE do projeto quando ele estava vazio, então depois disso não dá mais pra
    # distinguir quem era explícito. persist_explicit_targets() usa este snapshot, não $TARGETS_RAW.
    cp -- "$TARGETS_RAW" "$TMP_ROOT/targets-explicit.raw"
    return 0
}

# Se não houver alvos explícitos, usa inputs do projeto (ou legado)
finalize_targets() {
    local f
    if [[ ! -s $TARGETS_RAW ]]; then
        if f=$(project_inputs_file); then
            log_info "alvos do projeto: ${f#"$PROJECT_ROOT"/}"
            ingest_file "$f" || exit 1
        fi
    fi
    TARGETS_FILE="$TMP_ROOT/targets.tsv"
    awk -F'|' '!seen[$1 "_" $3]++' "$TARGETS_RAW" >"$TARGETS_FILE"
    drop_denied_targets
    TARGET_COUNT=$(count_lines "$TARGETS_FILE")
    (( TARGET_COUNT > 0 )) || die "Nenhum alvo válido (inválidos ignorados: $INVALID_TARGETS). Use -u/-t ou coloque inputs/$INPUT_FILE no projeto"
    (( TARGET_COUNT <= MAX_TOTAL_APPS )) || die "$TARGET_COUNT alvos excedem MAX_TOTAL_APPS=$MAX_TOTAL_APPS"
    TARGET_HOSTS_FILE="$TMP_ROOT/target-hosts.txt"
    cut -d'|' -f1 "$TARGETS_FILE" | sortu >"$TARGET_HOSTS_FILE"
}

# Quando o usuário passa alvos explícitos (-u/-t), eles só entravam nessa execução: uma run "cheia"
# seguinte (sem -u/-t) voltava a ler só inputs/$INPUT_FILE e esquecia os hosts adicionados na mão.
# Persiste os hosts novos nesse arquivo (o mesmo que o projeto já usa — raiz ou inputs/, conforme
# project_inputs_file()), então runs futuras sem -u/-t já os incluem automaticamente.
persist_explicit_targets() {
    (( DRY_RUN )) && return 0
    [[ -s "$TMP_ROOT/targets-explicit.raw" ]] || return 0
    local f existing="$TMP_ROOT/inputs-existing.txt" added=0 host base port line
    if ! f=$(project_inputs_file); then
        if (( PROJECT_LEGACY )); then f="$PROJECT_ROOT/$INPUT_FILE"
        else f="$PROJECT_ROOT/inputs/$INPUT_FILE"; mkdir -p -- "$PROJECT_ROOT/inputs" 2>/dev/null; fi
    fi
    [[ -L $f ]] && { log_warn "$f é um symlink — não persistindo alvos explícitos"; return 0; }
    : >"$existing"
    if [[ -f $f ]]; then
        while IFS= read -r line || [[ -n $line ]]; do
            line=${line%$'\r'}; line=${line%%#*}
            line=${line#"${line%%[![:space:]]*}"}; line=${line%"${line##*[![:space:]]}"}
            [[ -n $line ]] && printf '%s\n' "${line,,}" >>"$existing"
        done <"$f"
    fi
    while IFS='|' read -r host base port; do
        [[ -n $host ]] || continue
        line=${base:-$host}
        if ! grep -qxF -- "${line,,}" "$existing" 2>/dev/null && ! grep -qxF -- "${host,,}" "$existing" 2>/dev/null; then
            printf '%s\n' "$line" >>"$f"
            printf '%s\n' "${line,,}" >>"$existing"
            added=$((added + 1))
        fi
    done <"$TMP_ROOT/targets-explicit.raw"
    (( added > 0 )) && log_info "alvo(s) explícito(s) somado(s) a ${f#"$PROJECT_ROOT"/} ($added) — uma próxima run sem -u/-t já inclui"
    return 0
}

prepare_out_base() {
    if (( DRY_RUN )); then OUT_BASE="$TMP_ROOT/dryrun-out"; mkdir -p -- "$OUT_BASE"; return 0; fi
    ensure_layout "$PROJECT_ROOT" || die "não foi possível preparar o projeto: $PROJECT_ROOT"
    if [[ ! -f $PROJECT_ROOT/$PROJECT_MARKER ]] && (( ! PROJECT_LEGACY )); then
        _write_project_marker "$PROJECT_ROOT" "$PROJECT_NAME" || true
    fi
    OUT_BASE=$(cd -- "$PROJECT_ROOT" && pwd -P)
    [[ -w $OUT_BASE ]] || die "sem permissão de escrita em $OUT_BASE"
}

run_queue() {   # <fila> <rodada>
    local q=$1 round=$2 host base port
    NEXT_QUEUE="$TMP_ROOT/queue.r$((round + 1)).tsv"; : >"$NEXT_QUEUE"
    while IFS='|' read -r host base port; do
        [[ -n $host ]] || continue
        local key="${host}_${port}"
        [[ -n ${SEEN[$key]:-} ]] && continue
        SEEN[$key]=1
        if (( APPS_TOTAL >= MAX_TOTAL_APPS )); then log_warn "MAX_TOTAL_APPS atingido — demais alvos ignorados"; break; fi
        APPS_TOTAL=$((APPS_TOTAL + 1))
        job_slot_wait "$APPS_PARALLEL"
        ( process_app "$host" "$base" "$port" "$round" ) &
        register_child "$!"
    done <"$q"
    wait 2>/dev/null
    return 0
}

run_all() {
    local round=0 queue="$TMP_ROOT/queue.r0.tsv"
    SEEN=(); APPS_TOTAL=0; : >"$RESULTS_FILE"
    cp -- "$TARGETS_FILE" "$queue"
    while [[ -s $queue ]]; do
        log_progress "rodada $round: $(count_lines "$queue") alvo(s)"
        run_queue "$queue" "$round"
        (( round >= MAX_EXPAND_ROUNDS )) && break
        round=$((round + 1)); queue="$NEXT_QUEUE"
        [[ -s $queue ]] && sort -u -o "$queue" "$queue"
    done
    history_rebuild
    sitemap_project_index
    inventory_build
    export_reports
}
