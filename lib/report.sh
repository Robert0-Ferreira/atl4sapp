#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/report.sh — exportação --json / --csv / --html (v1.1)
#  reports/<ts>/ ; CSV com proteção contra formula-injection; HTML sem JS e com CSP.
# =============================================================================
[[ -n "${_ATL4SAPP_REPORT_LOADED:-}" ]] && return 0
_ATL4SAPP_REPORT_LOADED=1

_csv_cell() { local s=${1-}; s=${s//\"/\"\"}; [[ $s =~ ^[=+@\-] ]] && s="'$s"; printf '"%s"' "$s"; }

export_reports() {
    [[ -n ${EXPORT_FORMATS:-} ]] || return 0
    (( DRY_RUN )) && return 0
    [[ -s ${RESULTS_FILE:-/nonexistent} ]] || return 0
    local ts dir fmt app st u a g s j fl p nu na nj dur rd
    ts=$(ts_run); dir="$OUT_BASE/reports/$ts"
    safe_mkdir "$OUT_BASE/reports" || return 0
    mkdir -m 750 -- "$dir" 2>/dev/null || { dir="$dir-$(rand_hex 2)"; mkdir -m 750 -p -- "$dir" || return 0; }
    for fmt in ${EXPORT_FORMATS//,/ }; do
        case $fmt in
        json)
            {
                printf '{"schema":"atl4s.report/1","generated":%s,"project":%s,"apps":[' "$(json_str "$(iso_now)")" "$(json_str "${PROJECT_NAME:-}")"
                local first=1
                while IFS=$'\t' read -r app st u a g s j fl p nu na nj dur rd; do
                    (( first )) || printf ','; first=0
                    printf '{"app":%s,"status":%s,"urls":%s,"api":%s,"graphql":%s,"swagger":%s,"js":%s,"files":%s,"params":%s,"new_urls":%s,"new_assets":%s,"new_js":%s,"duration":%s,"run_dir":%s}' \
                        "$(json_str "$app")" "$(json_str "$st")" "${u:-0}" "${a:-0}" "${g:-0}" "${s:-0}" "${j:-0}" "${fl:-0}" "${p:-0}" "${nu:-0}" "${na:-0}" "${nj:-0}" "${dur:-0}" "$(json_str "${rd#"$OUT_BASE"/}")"
                done <"$RESULTS_FILE"
                printf ']}\n'
            } >"$dir/report.json" ;;
        csv)
            {
                printf 'app,status,urls,api,graphql,swagger,js,files,params,new_urls,new_assets,new_js,duration_s\n'
                while IFS=$'\t' read -r app st u a g s j fl p nu na nj dur rd; do
                    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$(_csv_cell "$app")" "$(_csv_cell "$st")" "${u:-0}" "${a:-0}" "${g:-0}" "${s:-0}" "${j:-0}" "${fl:-0}" "${p:-0}" "${nu:-0}" "${na:-0}" "${nj:-0}" "${dur:-0}"
                done <"$RESULTS_FILE"
            } >"$dir/apps.csv"
            if [[ -n ${INVENTORY_DIR:-} && -s $INVENTORY_DIR/all-urls.txt ]]; then
                { printf 'url\n'; while IFS= read -r u; do _csv_cell "$u"; printf '\n'; done <"$INVENTORY_DIR/all-urls.txt"; } >"$dir/urls.csv"
            fi ;;
        html)
            {
                printf '<!doctype html><html lang="pt-BR"><head><meta charset="utf-8">'
                printf '<meta http-equiv="Content-Security-Policy" content="default-src '"'none'"'; style-src '"'unsafe-inline'"'">'
                printf '<meta name="viewport" content="width=device-width,initial-scale=1"><title>ATL4SAPP — relatório</title>'
                printf '<style>:root{color-scheme:light dark}body{font:14px system-ui,sans-serif;margin:1.5rem;background:Canvas;color:CanvasText}table{border-collapse:collapse}th,td{border:1px solid #8886;padding:4px 10px;text-align:right}td:first-child,th:first-child{text-align:left;font-family:ui-monospace,monospace}th{background:#8882}</style></head><body>'
                printf '<h1>ATL4SAPP v%s — projeto %s</h1><p>Gerado em %s</p>' "$ATL4SAPP_VERSION" "$(printf '%s' "${PROJECT_NAME:-}" | html_escape)" "$(iso_now)"
                printf '<table><tr><th>App</th><th>Status</th><th>URLs</th><th>API</th><th>GraphQL</th><th>Swagger</th><th>JS</th><th>Arquivos</th><th>Params</th><th>+URLs</th><th>+Ativos</th><th>+JS</th></tr>'
                while IFS=$'\t' read -r app st u a g s j fl p nu na nj dur rd; do
                    printf '<tr><td>%s</td><td>%s</td>' "$(printf '%s' "$app" | html_escape)" "$(printf '%s' "$st" | html_escape)"
                    printf '<td>%s</td>' "${u:-0}" "${a:-0}" "${g:-0}" "${s:-0}" "${j:-0}" "${fl:-0}" "${p:-0}" "${nu:-0}" "${na:-0}" "${nj:-0}"
                    printf '</tr>'
                done <"$RESULTS_FILE"
                printf '</table></body></html>\n'
            } >"$dir/report.html" ;;
        esac
    done
    log_ok "relatórios exportados (${EXPORT_FORMATS}): ${dir#"$OUT_BASE"/}"
}
