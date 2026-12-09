#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/screenshots.sh
#  Screenshots com GoWitness (compatível com v2 e v3).
#  Alvos: URLs vivas + páginas de Swagger/GraphQL descobertas (limite por perfil).
# =============================================================================
[[ -n "${_ATL4SAPP_SHOTS_LOADED:-}" ]] && return 0
_ATL4SAPP_SHOTS_LOADED=1

gowitness_is_v3() { timeout 8 "${TOOL_BIN[gowitness]}" scan --help >/dev/null 2>&1; }

take_screenshots() {
    if ! tool_ready_active gowitness; then screenshots_index; return 0; fi
    local list="$SHOT_DIR/targets.txt" cmd_out="$LOGS_DIR/gowitness.out"
    {
        cat "$PROC_DIR/live-urls.txt" 2>/dev/null
        (( ${APP_TRIAGED:-0} )) || head -n 10 "$PROC_DIR/swagger.txt" 2>/dev/null
        (( ${APP_TRIAGED:-0} )) || head -n 10 "$PROC_DIR/graphql.txt" 2>/dev/null
    } | sortu | head -n "$SCREENSHOT_MAX" >"$list"
    [[ -s $list ]] || { screenshots_index; return 0; }

    tool_args gowitness
    local -a cmd
    if (( DRY_RUN )); then
        cmd=("${TOOL_BIN[gowitness]}" scan file -f "$list" "${TA[@]}")
    elif gowitness_is_v3; then
        cmd=("${TOOL_BIN[gowitness]}" scan file -f "$list" --screenshot-path "$SHOT_DIR" --write-db --threads "$((THREADS > 8 ? 8 : THREADS))" --timeout 20 "${TA[@]}")
    else
        cmd=("${TOOL_BIN[gowitness]}" file -f "$list" -P "$SHOT_DIR" --threads "$((THREADS > 8 ? 8 : THREADS))" --timeout 20 "${TA[@]}")
    fi
    # cwd = pasta de screenshots (o gowitness grava o banco sqlite no cwd)
    ( cd "$SHOT_DIR" && run_tool gowitness "$cmd_out" "" -- "${cmd[@]}" )
    local n; n=$(find "$SHOT_DIR" -maxdepth 2 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) 2>/dev/null | wc -l)
    screenshots_index
    log_ok "screenshots: $n imagens em screenshots/ (index.html gerado)"
}

# screenshots/index.html — galeria estática (sem JS, CSP restritiva, tudo escapado)
screenshots_index() {
    local idx="$SHOT_DIR/index.html" f name cap n=0
    {
        printf '<!doctype html><html lang="pt-BR"><head><meta charset="utf-8">'
        printf '<meta http-equiv="Content-Security-Policy" content="default-src '"'none'"'; img-src '"'self'"'; style-src '"'unsafe-inline'"'">'
        printf '<meta name="viewport" content="width=device-width,initial-scale=1"><title>Screenshots — %s</title>' "$(printf '%s' "$APP_ID" | html_escape)"
        printf '<style>:root{color-scheme:light dark}body{font:14px system-ui,sans-serif;margin:1.2rem;background:Canvas;color:CanvasText}'
        printf 'h1{font-size:1.2rem}.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:12px}'
        printf 'figure{margin:0;border:1px solid #8884;border-radius:8px;overflow:hidden}img{width:100%%;display:block}'
        printf 'figcaption{padding:6px 8px;font:12px ui-monospace,monospace;word-break:break-all}</style></head><body>'
        printf '<h1>ATL4SAPP — screenshots de %s <small>(run %s)</small></h1><div class="g">' \
            "$(printf '%s' "$APP_ID" | html_escape)" "$(printf '%s' "$RUN_NAME" | html_escape)"
        while IFS= read -r f; do
            name=${f#"$SHOT_DIR"/}; cap=${name%.*}; cap=${cap//---/://}
            printf '<figure><a href="%s"><img loading="lazy" src="%s" alt=""></a><figcaption>%s</figcaption></figure>' \
                "$(printf '%s' "$name" | html_escape)" "$(printf '%s' "$name" | html_escape)" "$(printf '%s' "$cap" | html_escape)"
            n=$((n + 1))
        done < <(find "$SHOT_DIR" -maxdepth 2 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) 2>/dev/null | LC_ALL=C sort)
        (( n )) || printf '<p>Nenhuma imagem capturada.</p>'
        printf '</div></body></html>\n'
    } >"$idx"
}
