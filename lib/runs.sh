#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/runs.sh
#  Versionamento: cada execução cria apps/<app>/runs/<timestamp>/ via mkdir
#  atômico (nunca sobrescreve). `latest` é um symlink trocado atomicamente.
#  Comparação com o run anterior, summary.json e modo --preserve (forense).
# =============================================================================
[[ -n "${_ATL4SAPP_RUNS_LOADED:-}" ]] && return 0
_ATL4SAPP_RUNS_LOADED=1

# init_app_run <app_id> : cria o run e define as variáveis de diretório
init_app_run() {
    local id=$1 ts name n=0
    safe_mkdir "$OUT_BASE/apps"            || return 1
    safe_mkdir "$OUT_BASE/apps/$id"        || return 1
    safe_mkdir "$OUT_BASE/apps/$id/runs"   || return 1
    APP_DIR="$OUT_BASE/apps/$id"
    ts=$(ts_run); name=$ts
    until mkdir -m 750 -- "$APP_DIR/runs/$name" 2>/dev/null; do
        n=$((n + 1))
        (( n > 99 )) && { log_err "não foi possível criar run para $id"; return 1; }
        name="${ts}-$n"
    done
    RUN_NAME=$name
    RUN_DIR="$APP_DIR/runs/$name"
    RAW_DIR="$RUN_DIR/raw"; PROC_DIR="$RUN_DIR/processed"; ASSET_DIR="$RUN_DIR/assets"
    TECH_DIR="$RUN_DIR/technologies"; SHOT_DIR="$RUN_DIR/screenshots"
    DIFF_DIR="$RUN_DIR/diff"; LOGS_DIR="$RUN_DIR/logs"
    mkdir -m 750 -- "$RAW_DIR" "$PROC_DIR" "$ASSET_DIR" "$TECH_DIR" "$SHOT_DIR" "$DIFF_DIR" "$LOGS_DIR" || return 1
    STATUS_FILE="$RUN_DIR/.tools-status.tsv"
    : >"$STATUS_FILE"; : >"$RUN_DIR/commands.txt"
    printf '%s\n' "$RUN_NAME" >"$RUN_DIR/.incomplete"   # removido ao concluir
    printf '%s\n' "$RUN_DIR" >>"$TMP_ROOT/active-runs"
    return 0
}

# previous_run : último run COMPLETO anterior ao atual
previous_run() {
    local d
    while IFS= read -r d; do
        [[ $d == "$RUN_NAME" ]] && continue
        [[ $d < $RUN_NAME ]] || continue
        if [[ -f $APP_DIR/runs/$d/summary.json && ! -e $APP_DIR/runs/$d/.incomplete ]]; then
            printf '%s\n' "$d"; return 0
        fi
    done < <(find "$APP_DIR/runs" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | LC_ALL=C sort -r)
    return 1
}

_diff_new() {   # <anterior|""> <atual> <saida>
    if [[ -n $1 && -f $1 ]]; then LC_ALL=C comm -13 "$1" "$2" >"$3"; else cp -- "$2" "$3"; fi
}

compare_runs() {
    PREV_RUN=""
    PREV_RUN=$(previous_run) || PREV_RUN=""
    local pd="" 
    [[ -n $PREV_RUN ]] && pd="$APP_DIR/runs/$PREV_RUN"
    _diff_new "${pd:+$pd/processed/urls.txt}"          "$PROC_DIR/urls.txt"             "$DIFF_DIR/new-urls.txt"
    _diff_new "${pd:+$pd/assets/discovered-subs.txt}"  "$ASSET_DIR/discovered-subs.txt" "$DIFF_DIR/new-assets.txt"
    _diff_new "${pd:+$pd/processed/js.txt}"            "$PROC_DIR/js.txt"               "$DIFF_DIR/new-js.txt"
    _diff_new "${pd:+$pd/processed/api.txt}"           "$PROC_DIR/api.txt"              "$DIFF_DIR/new-api.txt"
    _diff_new "${pd:+$pd/processed/graphql.txt}"       "$PROC_DIR/graphql.txt"          "$DIFF_DIR/new-graphql.txt"
    _diff_new "${pd:+$pd/processed/swagger.txt}"       "$PROC_DIR/swagger.txt"          "$DIFF_DIR/new-swagger.txt"
    _diff_new "${pd:+$pd/processed/files.txt}"         "$PROC_DIR/files.txt"            "$DIFF_DIR/new-files.txt"
    _diff_new "${pd:+$pd/processed/params.txt}"        "$PROC_DIR/params.txt"           "$DIFF_DIR/new-params.txt"
    if [[ -n $PREV_RUN ]]; then
        log_ok "comparação com $PREV_RUN: +$(count_lines "$DIFF_DIR/new-urls.txt") URLs, +$(count_lines "$DIFF_DIR/new-assets.txt") ativos, +$(count_lines "$DIFF_DIR/new-js.txt") JS"
    else
        log_info "primeiro run deste app — tudo é considerado novo (baseline)"
    fi
}

_n() { count_lines "$1"; }

# summary.json — escrito em bash puro (sem jq). Schema: atl4s.app-summary/1
write_summary() {
    local dur=$1 status=$2 f="$RUN_DIR/summary.json" r st sec ln first=1
    {
        printf '{\n "schema":"atl4s.app-summary/1","tool":"ATL4SAPP","version":%s,\n' "$(json_str "$ATL4SAPP_VERSION")"
        printf ' "project":%s,"subcommand":%s,"stages":%s,\n' "$(json_str "${PROJECT_NAME:-}")" "$(json_str "${SUBCMD:-run}")" "$(json_str "${STAGES_RUN:-}")"
        printf ' "app":%s,"host":%s,"run":%s,"previous_run":%s,\n' "$(json_str "$APP_ID")" "$(json_str "$APP_HOST")" "$(json_str "$RUN_NAME")" \
            "$([[ -n ${PREV_RUN:-} ]] && json_str "$PREV_RUN" || printf null)"
        printf ' "profile":%s,"status":%s,"started":%s,"finished":%s,"duration_seconds":%s,\n' "$(json_str "$PROFILE")" "$(json_str "$status")" \
            "$(json_str "$APP_STARTED")" "$(json_str "$(iso_now)")" "${dur:-0}"
        printf ' "http_alive":%s,"triaged":%s,"expansion_round":%s,\n' "$([[ ${APP_ALIVE:-0} == 1 ]] && echo true || echo false)" "$([[ ${APP_TRIAGED:-0} == 1 ]] && echo true || echo false)" "${APP_ROUND:-0}"
        printf ' "scope":{"roots":%s,"organization_root":%s,"parent_domain":%s,"expand_scope":%s,"max_redirects":%s},\n' \
            "$(awk -F"\t" '{t=$1; k=(t=="A"?"allow-suffix":t=="E"?"allow-host":t=="R"?"allow-regex":t=="a"?"deny-suffix":t=="e"?"deny-host":t=="r"?"deny-regex":"org-root"); print k ":" $2}' "$ROOTS_FILE" >"$TMP_APP/roots.txt"; json_lines_array "$TMP_APP/roots.txt")" "$(json_str "$ORG_ROOT")" "$(json_str "${PARENT_MODE:-off}")" "$(json_str "$EXPAND_SCOPE")" "${REDIRECTS:-0}"
        printf ' "counts":{"urls":%s,"urls_all":%s,"paths":%s,"params":%s,"js":%s,"api":%s,"graphql":%s,"swagger":%s,"files":%s},\n' \
            "$(_n "$PROC_DIR/urls.txt")" "$(_n "$PROC_DIR/urls-all.txt")" "$(_n "$PROC_DIR/paths.txt")" "$(_n "$PROC_DIR/params.txt")" "$(_n "$PROC_DIR/js.txt")" \
            "$(_n "$PROC_DIR/api.txt")" "$(_n "$PROC_DIR/graphql.txt")" "$(_n "$PROC_DIR/swagger.txt")" "$(_n "$PROC_DIR/files.txt")"
        printf ' "assets":{"candidates":%s,"discovered":%s,"alive":%s,"new":%s,"known":%s,"external":%s,"excluded":%s,"wildcard_suspects":%s},\n' \
            "$(_n "$ASSET_DIR/candidates.txt")" "$(_n "$ASSET_DIR/discovered-subs.txt")" "$(_n "$ASSET_DIR/alive-subs.txt")" "$(_n "$ASSET_DIR/new-assets.txt")" \
            "$(_n "$ASSET_DIR/known-assets.txt")" "$(_n "$ASSET_DIR/external-hosts.txt")" "$(_n "$ASSET_DIR/excluded-hosts.txt")" "$(_n "$ASSET_DIR/wildcard-suspects.txt")"
        printf ' "technologies":%s,"favicons":%s,"screenshots":%s,\n' "$(_n "$TECH_DIR/technologies.txt")" "$(_n "$TECH_DIR/favicons.txt")" \
            "$(find "$SHOT_DIR" -maxdepth 2 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) 2>/dev/null | wc -l | tr -d ' ')"
        printf ' "new_since_previous":{"urls":%s,"assets":%s,"js":%s,"api":%s},\n' \
            "$(_n "$DIFF_DIR/new-urls.txt")" "$(_n "$DIFF_DIR/new-assets.txt")" "$(_n "$DIFF_DIR/new-js.txt")" "$(_n "$DIFF_DIR/new-api.txt")"
        printf ' "sitemap":{"enabled":%s,"urls":%s,"manual":%s,"removed":%s,"path":%s},\n' \
            "$([[ ${ENABLE_SITEMAP:-1} == 1 ]] && echo true || echo false)" "${SM_N:-0}" "${SM_MAN:-0}" "${SM_REM:-0}" "$(json_str "apps/$APP_ID/sitemap/index.html")"
        printf ' "tools":['
        if [[ -s $STATUS_FILE ]]; then
            while IFS=$'\t' read -r r st sec ln; do
                [[ -n $r ]] || continue
                [[ $sec =~ ^[0-9]+$ ]] || sec=0; [[ $ln =~ ^[0-9]+$ ]] || ln=0
                (( first )) || printf ','
                first=0
                printf '{"tool":%s,"status":%s,"seconds":%s,"lines":%s}' "$(json_str "$r")" "$(json_str "$st")" "$sec" "$ln"
            done <"$STATUS_FILE"
        fi
        printf ']\n}\n'
    } >"$f"
}

# baseline: registro append-only por tipo (history/baseline.tsv: kind, valor, run, app) + baseline.json do run
baseline_update() {
    local reg="$OUT_BASE/history/baseline.tsv" kinds="urls:urls.txt js:js.txt api:api.txt graphql:graphql.txt swagger:swagger.txt files:files.txt params:params.txt" kv kind file known="$TMP_APP/bl-known.txt" new=0
    safe_mkdir "$OUT_BASE/history" || return 0
    local out="$RUN_DIR/baseline.json" first=1
    {
        printf '{"schema":"atl4s.baseline/1","app":%s,"run":%s,"first_seen":{' "$(json_str "$APP_ID")" "$(json_str "$RUN_NAME")"
        for kv in $kinds; do
            kind=${kv%%:*}; file=$PROC_DIR/${kv#*:}
            : >"$TMP_APP/bl-new-$kind.txt"
            if [[ -s $file ]]; then
                if [[ -f $reg ]]; then awk -F'\t' -v k="$kind" '$1==k {print $2}' "$reg" | LC_ALL=C sort -u >"$known"; else : >"$known"; fi
                LC_ALL=C comm -13 "$known" <(LC_ALL=C sort -u "$file") >"$TMP_APP/bl-new-$kind.txt"
                if (( ! DRY_RUN )); then
                    while IFS= read -r v; do printf '%s\t%s\t%s\t%s\n' "$kind" "$v" "$RUN_NAME" "$APP_ID"; done <"$TMP_APP/bl-new-$kind.txt" | safe_append "$reg"
                fi
            fi
            (( first )) || printf ','
            first=0
            printf '%s:%s' "$(json_str "$kind")" "$(_n "$TMP_APP/bl-new-$kind.txt")"
        done
        printf '},"known_total":%s}\n' "$([[ -f $reg ]] && _n "$reg" || echo 0)"
    } >"$out"
}

# manifest.json — contrato para consumo futuro (ATL4SVULN): role/path/linhas/sha256
write_manifest() {
    local f="$RUN_DIR/manifest.json" first=1 p role rel
    {
        printf '{"schema":"atl4s.manifest/1","tool":"ATL4SAPP","version":%s,"app":%s,"host":%s,"run":%s,"files":[' \
            "$(json_str "$ATL4SAPP_VERSION")" "$(json_str "$APP_ID")" "$(json_str "$APP_HOST")" "$(json_str "$RUN_NAME")"
        for rel in processed/urls.txt processed/paths.txt processed/params.txt processed/js.txt processed/api.txt processed/graphql.txt processed/swagger.txt \
                   processed/files.txt processed/sitemap-urls.txt assets/discovered-subs.txt assets/new-assets.txt assets/external-hosts.txt assets/asset-types.json \
                   technologies/technologies.txt technologies/favicons.txt baseline.json summary.json; do
            p="$RUN_DIR/$rel"; [[ -f $p ]] || continue
            role=${rel##*/}; role=${role%.*}
            (( first )) || printf ','
            first=0
            printf '{"role":%s,"path":%s,"lines":%s,"sha256":%s}' "$(json_str "$role")" "$(json_str "$rel")" "$(_n "$p")" "$(json_str "$(sha256sum "$p" | cut -d' ' -f1)")"
        done
        printf ']}\n'
    } >"$f"
}

# history/runs.tsv (append-only): 17 campos
history_record() {
    local dur=$1 status=$2
    (( DRY_RUN )) && return 0
    safe_mkdir "$OUT_BASE/history" || return 0
    printf '%s\n' "$(printf '%s\t' "$APP_ID" "$RUN_NAME" "$status" "$(iso_now)" "${dur:-0}" "$PROFILE" \
        "$(_n "$PROC_DIR/urls.txt")" "$(_n "$PROC_DIR/js.txt")" "$(_n "$PROC_DIR/api.txt")" "$(_n "$ASSET_DIR/discovered-subs.txt")" \
        "$(_n "$DIFF_DIR/new-urls.txt")" "$(_n "$DIFF_DIR/new-assets.txt")" "$(_n "$DIFF_DIR/new-js.txt")" "$(_n "$PROC_DIR/params.txt")" \
        "$(_n "$PROC_DIR/graphql.txt")" "$(_n "$PROC_DIR/swagger.txt")" "${PREV_RUN:--}" | sed 's/\t$//')" | safe_append "$OUT_BASE/history/runs.tsv"
}

# snapshot imutável + symlink history/apps-history.json
history_rebuild() {
    local tsv="$OUT_BASE/history/runs.tsv" ts snap link="$OUT_BASE/history/apps-history.json"
    [[ -s $tsv ]] || return 0
    (( DRY_RUN )) && return 0
    ts=$(ts_run); snap="apps-history-$ts.json"
    local -a F; local first=1 line
    {
        printf '{"schema":"atl4s.apps-history/1","generated":%s,"project":%s,"runs":[' "$(json_str "$(iso_now)")" "$(json_str "${PROJECT_NAME:-}")"
        while IFS= read -r line; do
            IFS=$'\t' read -r -a F <<<"$line"
            [[ -n ${F[1]:-} ]] || continue
            (( first )) || printf ','
            first=0
            printf '{"app":%s,"run":%s,"status":%s,"finished":%s,"duration":%s,"profile":%s,"urls":%s,"js":%s,"api":%s,"assets":%s,"new_urls":%s,"new_assets":%s,"new_js":%s,"params":%s,"graphql":%s,"swagger":%s,"previous":%s}' \
                "$(json_str "${F[0]}")" "$(json_str "${F[1]}")" "$(json_str "${F[2]:-}")" "$(json_str "${F[3]:-}")" "${F[4]:-0}" "$(json_str "${F[5]:-}")" \
                "${F[6]:-0}" "${F[7]:-0}" "${F[8]:-0}" "${F[9]:-0}" "${F[10]:-0}" "${F[11]:-0}" "${F[12]:-0}" "${F[13]:-0}" "${F[14]:-0}" "${F[15]:-0}" "$(json_str "${F[16]:--}")"
        done <"$tsv"
        printf ']}\n'
    } >"$OUT_BASE/history/$snap"
    ln -s "$snap" "$OUT_BASE/history/.ah.$$" && mv -Tf -- "$OUT_BASE/history/.ah.$$" "$link"
}

update_latest() {
    local link="$APP_DIR/latest" tmp="$APP_DIR/.latest.$$"
    if [[ -e $link && ! -L $link ]]; then log_warn "'latest' existe e não é symlink — mantido sem alteração"; return 1; fi
    (
        have flock && flock -w 15 9
        ln -s "runs/$RUN_NAME" "$tmp" && mv -Tf -- "$tmp" "$link"
    ) 9>"$APP_DIR/.lock"
}

# Modo forense: manifesto SHA-256 + somente-leitura. Nada é apagado jamais.
preserve_run() {
    ( cd "$RUN_DIR" && find . -type f ! -name MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum >MANIFEST.sha256 )
    printf '%s\n' "$RUN_NAME $(iso_now) $(sha256sum "$RUN_DIR/MANIFEST.sha256" | cut -d' ' -f1)" >>"$APP_DIR/runs.history"
    chmod -R a-w -- "$RUN_DIR"
}
