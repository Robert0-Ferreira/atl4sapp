#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/inventory.sh — inventário global do projeto (v1.1)
#  Consolida o `latest` de cada app em reports/inventory/<ts>/ (nunca sobrescreve)
#  + symlink reports/inventory/latest. Formato linha-a-linha, pronto p/ ATL4SVULN.
# =============================================================================
[[ -n "${_ATL4SAPP_INVENTORY_LOADED:-}" ]] && return 0
_ATL4SAPP_INVENTORY_LOADED=1

inventory_build() {
    (( DRY_RUN )) && return 0
    [[ -d $OUT_BASE/apps ]] || return 0
    local ts inv base="$OUT_BASE/reports/inventory" d app kv name src
    ts=$(ts_run); inv="$base/$ts"
    safe_mkdir "$OUT_BASE/reports" && safe_mkdir "$base" || return 0
    mkdir -m 750 -- "$inv" 2>/dev/null || inv="$base/$ts-$(rand_hex 2)" && mkdir -m 750 -p -- "$inv" || return 0
    local -a pairs=(all-urls:processed/urls.txt all-js:processed/js.txt all-api:processed/api.txt all-graphql:processed/graphql.txt
                    all-swagger:processed/swagger.txt all-files:processed/files.txt all-params:processed/params.txt
                    all-assets:assets/discovered-subs.txt all-external-hosts:assets/external-hosts.txt)
    for kv in "${pairs[@]}"; do
        name=${kv%%:*}; src=${kv#*:}
        : >"$inv/$name.txt"
        for d in "$OUT_BASE"/apps/*/latest; do
            [[ -L $d && -f $d/$src ]] && cat -- "$d/$src"
        done | sortu >"$inv/$name.txt"
    done
    # hosts-vivos do projeto + apps analisados
    for d in "$OUT_BASE"/apps/*/latest; do [[ -L $d ]] && basename -- "$(dirname -- "$d")"; done | sortu >"$inv/all-apps.txt"
    # asset-types consolidado (JSON concatenado em array)
    {
        printf '{"schema":"atl4s.inventory/1","generated":%s,"project":%s,"counts":{' "$(json_str "$(iso_now)")" "$(json_str "${PROJECT_NAME:-}")"
        local f=1
        for kv in "${pairs[@]}"; do name=${kv%%:*}; (( f )) || printf ','; f=0; printf '%s:%s' "$(json_str "$name")" "$(_n "$inv/$name.txt")"; done
        printf ',"apps":%s},"asset_types":[' "$(_n "$inv/all-apps.txt")"
        f=1
        for d in "$OUT_BASE"/apps/*/latest/assets/asset-types.json; do
            [[ -f $d ]] || continue
            (( f )) || printf ','; f=0; cat -- "$d" | tr -d '\n'
        done
        printf ']}\n'
    } >"$inv/inventory.json"
    ln -s "$ts" "$base/.l.$$" 2>/dev/null && mv -Tf -- "$base/.l.$$" "$base/latest" 2>/dev/null
    [[ -e $base/latest ]] || true
    INVENTORY_DIR=$inv
    log_ok "inventário global: ${inv#"$OUT_BASE"/} ($(_n "$inv/all-urls.txt") URLs, $(_n "$inv/all-assets.txt") ativos, $(_n "$inv/all-js.txt") JS)"
}
