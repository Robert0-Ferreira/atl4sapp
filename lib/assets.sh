#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/assets.sh   (v1.1)
#  em escopo -> candidatos | mesma organização -> candidatos (só REGISTRO)
#  excluídos -> excluded-hosts.txt | terceiros -> external-hosts.txt (nunca contatados)
#  Fluxo: DNS (detecção de wildcard) -> HTTP (1 sondagem, mesmo host) -> registro
#  (discovered/new/known) -> classificação (asset-types.json) -> expansão opcional.
#  Registro do projeto: history/known-assets.tsv (append-only).
# =============================================================================
[[ -n "${_ATL4SAPP_ASSETS_LOADED:-}" ]] && return 0
_ATL4SAPP_ASSETS_LOADED=1

filter_valid_hosts() {
    LC_ALL=C awk 'length($0) <= 253 && /^[a-z0-9]([a-z0-9_-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9_-]*[a-z0-9])?)+$/'
}

known_assets_file() { printf '%s/history/known-assets.tsv' "$OUT_BASE"; }

assets_collect() {
    local t=$TMP_APP
    { cat "$t/hosts-in.txt" "$t/hosts-org.txt" 2>/dev/null; } | grep -vxF -- "$APP_HOST" | filter_valid_hosts | sortu >"$ASSET_DIR/candidates.txt"
    filter_valid_hosts <"$t/hosts-ext.txt"  | sortu >"$ASSET_DIR/external-hosts.txt"
    filter_valid_hosts <"$t/hosts-excl.txt" | sortu >"$ASSET_DIR/excluded-hosts.txt"
    : >"$ASSET_DIR/discovered-subs.txt"; : >"$ASSET_DIR/alive-subs.txt"
    : >"$ASSET_DIR/new-assets.txt"; : >"$ASSET_DIR/known-assets.txt"; : >"$ASSET_DIR/wildcard-suspects.txt"
    log_info "ativos: $(count_lines "$ASSET_DIR/candidates.txt") candidatos | $(count_lines "$ASSET_DIR/external-hosts.txt") externos (só registro) | $(count_lines "$ASSET_DIR/excluded-hosts.txt") excluídos pelo escopo"
}

resolve_ips() {
    if [[ -n ${TOOL_BIN[dnsx]:-} ]]; then
        printf '%s\n' "$1" | timeout 30 "${TOOL_BIN[dnsx]}" -silent -nc -a -resp 2>/dev/null | awk '{ip=$2; gsub(/[\[\]]/,"",ip); if (ip!="") print ip}' | sortu
    elif have getent; then
        getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sortu
    fi
}

dns_resolve() {   # <in> <out host\tip>
    local in=$1 out=$2
    : >"$out"
    if [[ -n ${TOOL_BIN[dnsx]:-} ]]; then
        timeout "$TOOL_TIMEOUT" "${TOOL_BIN[dnsx]}" -silent -nc -a -resp -t "$THREADS" -l "$in" 2>>"$LOGS_DIR/dnsx.stderr" |
            awk '{ ip=$2; gsub(/[\[\]]/, "", ip); if ($1 != "" && ip != "") print $1 "\t" ip }' | sortu >"$out"
    elif have getent; then
        timeout "$TOOL_TIMEOUT" xargs -r -P "$THREADS" -I{} sh -c \
            'getent ahostsv4 "$1" 2>/dev/null | awk -v h="$1" '"'"'{print h "\t" $1}'"'"' | sort -u' _ {} <"$in" | sortu >"$out"
    else
        log_warn "sem dnsx/getent — validação DNS ignorada"
    fi
}

wildcard_map() {   # -> $TMP_APP/wildcard.tsv (zona\tip)
    local z ip; : >"$TMP_APP/wildcard.tsv"
    for z in "$APP_HOST" "$ORG_ROOT"; do
        while IFS= read -r ip; do [[ -n $ip ]] && printf '%s\t%s\n' "$z" "$ip" >>"$TMP_APP/wildcard.tsv"; done < <(resolve_ips "atl4s-$(rand_hex 5).$z")
    done
    if [[ -s $TMP_APP/wildcard.tsv ]]; then log_warn "wildcard DNS detectado em: $(cut -f1 "$TMP_APP/wildcard.tsv" | sortu | tr '\n' ' ')"; fi
}

assets_validate() {
    local cand="$ASSET_DIR/candidates.txt" cap="$TMP_APP/cand-cap.txt" mode=$ASSET_VALIDATION
    [[ -s $cand ]] || return 0
    if [[ $mode == none ]]; then log_info "validação de ativos desativada (candidatos apenas registrados)"; return 0; fi
    head -n "$MAX_VALIDATE" "$cand" >"$cap"
    (( $(count_lines "$cand") > MAX_VALIDATE )) && log_warn "validando $MAX_VALIDATE de $(count_lines "$cand") candidatos (MAX_VALIDATE)"
    if (( DRY_RUN )); then log_info "[dry-run] validação DNS/HTTP de $(count_lines "$cap") ativos"; return 0; fi

    dns_resolve "$cap" "$ASSET_DIR/dns.tsv"
    wildcard_map
    LC_ALL=C awk -F'\t' -v app="$APP_HOST" -v org="$ORG_ROOT" '
        FNR==NR { wz[$1 SUBSEP $2]=1; wzone[$1]=1; next }
        { h=$1; ip=$2; z=""
          if (h==app || (length(h)>length(app) && substr(h,length(h)-length(app))==("." app))) z=app
          else if (h==org || (length(h)>length(org) && substr(h,length(h)-length(org))==("." org))) z=org
          tot[h]++; if (z!="" && (z in wzone) && ((z SUBSEP ip) in wz)) wc[h]++ }
        END { for (h in tot) if (wc[h]==tot[h]) print h }' "$TMP_APP/wildcard.tsv" "$ASSET_DIR/dns.tsv" | sortu >"$ASSET_DIR/wildcard-suspects.txt"
    if [[ -s $ASSET_DIR/wildcard-suspects.txt ]]; then
        cut -f1 "$ASSET_DIR/dns.tsv" | sortu | grep -vxFf "$ASSET_DIR/wildcard-suspects.txt" >"$ASSET_DIR/discovered-subs.txt"
    else
        cut -f1 "$ASSET_DIR/dns.tsv" | sortu >"$ASSET_DIR/discovered-subs.txt"
    fi
    log_info "DNS: $(count_lines "$ASSET_DIR/discovered-subs.txt") ativos resolvem ($(count_lines "$ASSET_DIR/wildcard-suspects.txt") suspeitos de wildcard)"

    if [[ $mode == http && -s $ASSET_DIR/discovered-subs.txt && -n ${TOOL_BIN[httpx]:-} ]] && have jq; then
        local -a HX=(); httpx_common_args
        run_tool httpx-assets "$TMP_APP/assets-httpx.jsonl" "$(<"$ASSET_DIR/discovered-subs.txt")" -- "${HX[@]}" -sc -title -td -server -cdn
        jx_assets_http "$TMP_APP/assets-httpx.jsonl" | sortu >"$ASSET_DIR/http.tsv"
        cut -f1 "$ASSET_DIR/http.tsv" | sortu >"$ASSET_DIR/alive-subs.txt"
        jx_locations "$TMP_APP/assets-httpx.jsonl" | normalize_urls | sortu >"$ASSET_DIR/asset-redirects.txt"
        log_ok "HTTP: $(count_lines "$ASSET_DIR/alive-subs.txt") ativos respondem"
    elif [[ $mode == dns ]]; then
        cp -- "$ASSET_DIR/discovered-subs.txt" "$ASSET_DIR/alive-subs.txt"
    fi
}

assets_register() {
    [[ -s $ASSET_DIR/discovered-subs.txt ]] || return 0
    local reg known="$TMP_APP/known-set.txt"; reg=$(known_assets_file)
    { [[ -f $reg ]] && cut -f1 "$reg"; [[ -s ${TARGET_HOSTS_FILE:-/nonexistent} ]] && cat "$TARGET_HOSTS_FILE"; printf '%s\n' "$APP_HOST"; } | sortu >"$known"
    grep -vxFf "$known" "$ASSET_DIR/discovered-subs.txt" >"$ASSET_DIR/new-assets.txt"
    grep -xFf "$known" "$ASSET_DIR/discovered-subs.txt"  >"$ASSET_DIR/known-assets.txt"
    (( DRY_RUN )) && return 0
    safe_mkdir "$OUT_BASE/history" || return 0
    local h
    while IFS= read -r h; do printf '%s\t%s\t%s\n' "$h" "$RUN_NAME" "$APP_ID"; done <"$ASSET_DIR/new-assets.txt" | safe_append "$reg"
    log_info "ativos: $(count_lines "$ASSET_DIR/new-assets.txt") novos para o projeto, $(count_lines "$ASSET_DIR/known-assets.txt") já conhecidos"
}

# templates/asset-types.tsv: escopo(host|title|tech)<TAB>regex<TAB>tipo
assets_classify() {
    local f="$ATL4SAPP_HOME/templates/asset-types.tsv" out="$ASSET_DIR/asset-types.json"
    local -a sc=() re=() ty=() hosts=()
    local a b c h i t k
    if [[ -r $f ]]; then
        while IFS=$'\t' read -r a b c; do
            [[ -z $a || $a == \#* ]] && continue
            sc+=("$a"); re+=("$b"); ty+=("$c")
        done <"$f"
    fi
    local -A status=() hcode=() htitle=() evid=() types=()
    { printf '%s\n' "$APP_HOST"; cat "$ASSET_DIR/candidates.txt" "$ASSET_DIR/discovered-subs.txt" 2>/dev/null; } | sortu >"$TMP_APP/all-hosts.txt"
    mapfile -t hosts <"$TMP_APP/all-hosts.txt"
    for h in "${hosts[@]}"; do status[$h]=candidate; done
    if [[ -s $ASSET_DIR/dns.tsv ]]; then while IFS=$'\t' read -r a b; do [[ -n $a ]] && status[$a]=resolves; done <"$ASSET_DIR/dns.tsv"; fi
    if [[ -s $ASSET_DIR/http.tsv ]]; then
        while IFS=$'\t' read -r a b c; do [[ -n $a ]] && { status[$a]=alive; hcode[$a]=$b; htitle[$a]=$c; }; done <"$ASSET_DIR/http.tsv"
    fi
    if [[ -s $TMP_APP/probe.tsv ]]; then
        local url sc2 srv cdn ct techs title fav
        IFS=$'\t' read -r url sc2 srv cdn ct techs title fav <"$TMP_APP/probe.tsv"
        status[$APP_HOST]=alive; hcode[$APP_HOST]=$sc2; htitle[$APP_HOST]=$title; evid[$APP_HOST]="tech:$techs"
    fi
    for f in api graphql swagger; do
        [[ -s $PROC_DIR/$f.txt ]] || continue
        while IFS= read -r h; do
            [[ -n $h ]] || continue
            evid[$h]="${evid[$h]:-} content:$f"
            [[ ${types[$h]:-} == *"|API"* ]] || types[$h]="${types[$h]:-}|API"
        done < <(sed -E 's#^https?://([^/:?]+).*#\1#' "$PROC_DIR/$f.txt" | sortu)
    done
    {
        printf '{"schema":"atl4s.asset-types/1","app":%s,"run":%s,"generated":%s,"assets":[' "$(json_str "$APP_ID")" "$(json_str "$RUN_NAME")" "$(json_str "$(iso_now)")"
        local first=1
        for h in "${hosts[@]}"; do
            local tl="${types[$h]:-}" ev="${evid[$h]:-}" ttl="${htitle[$h]:-}"
            [[ $ttl == - ]] && ttl=""
            for i in "${!sc[@]}"; do
                case ${sc[$i]} in
                    host)  if [[ $h =~ ${re[$i]} ]]; then tl+="|${ty[$i]}"; ev+=" host:${ty[$i]}"; fi ;;
                    title) if [[ -n $ttl && ${ttl,,} =~ ${re[$i]} ]]; then tl+="|${ty[$i]}"; ev+=" title:${ty[$i]}"; fi ;;
                    tech)  if [[ ${ev,,} =~ ${re[$i]} ]]; then tl+="|${ty[$i]}"; ev+=" tech:${ty[$i]}"; fi ;;
                esac
            done
            if [[ -z $tl ]]; then if [[ ${status[$h]} == alive ]]; then tl="|Web Application"; else tl="|Unknown"; fi; fi
            local -a uniq=() parts=(); local -A seen=()
            IFS='|' read -r -a parts <<<"${tl#|}"
            for t in "${parts[@]}"; do [[ -n $t && -z ${seen[$t]:-} ]] && { seen[$t]=1; uniq+=("$t"); }; done
            (( first )) || printf ','
            first=0
            printf '{"host":%s,"primary":%s,"types":[' "$(json_str "$h")" "$(json_str "${uniq[0]}")"
            k=0; for t in "${uniq[@]}"; do (( k++ )) && printf ','; json_str "$t"; done
            printf '],"status":%s,"http_status":%s,"title":%s,"evidence":%s}' "$(json_str "${status[$h]}")" "${hcode[$h]:-null}" "$(json_str "$ttl")" "$(json_str "${ev# }")"
        done
        printf ']}\n'
    } >"$out"
    log_ok "classificação de ativos: asset-types.json (${#hosts[@]} hosts)"
}

assets_expand() {
    : >"$ASSET_DIR/expand-queue.txt"
    [[ $EXPAND_SCOPE == off ]] && return 0
    [[ -s $ASSET_DIR/alive-subs.txt ]] || return 0
    local root h
    case $EXPAND_SCOPE in subdomain) root=$APP_HOST ;; parent) root=$ORG_ROOT ;; esac
    hosts_under "$root" <"$ASSET_DIR/alive-subs.txt" | hosts_not_denied "$ROOTS_FILE" | sortu >"$ASSET_DIR/expand-queue.txt"
    local n; n=$(count_lines "$ASSET_DIR/expand-queue.txt")
    if (( n > 0 )); then
        if (( APP_ROUND < MAX_EXPAND_ROUNDS )); then
            while IFS= read -r h; do printf '%s||\n' "$h" >>"$NEXT_QUEUE"; done <"$ASSET_DIR/expand-queue.txt"
            log_info "expansão ($EXPAND_SCOPE): $n ativos validados enfileirados como novos apps"
        else
            log_info "expansão ($EXPAND_SCOPE): $n ativos validados (limite de rodadas — apenas registrados)"
        fi
    fi
}
