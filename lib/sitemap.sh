#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/sitemap.sh   (v1.2)
#  Mapa HTML do site (por app = domínio/subdomínio): pastas / organograma / lista.
#   apps/<app>/sitemap/
#     index.html           interface (gerada do template; CSP com hash do script)
#     sitemap-data.js      dados (reescrito durante a descoberta -> a página atualiza sozinha)
#     sitemap-edits.tsv    edições manuais (ADD/DEL/TREE/NOTE) — SUA; nunca é sobrescrito
#     seen.tsv             estado acumulado: url, 1ª vez, última vez, tipos
#     sitemap-urls.txt     lista final = descobertas − removidas + adicionadas
#  Segurança: dados só entram na página via textContent; links só http/https;
#  edições passam por validação + escopo antes de valer.
# =============================================================================
[[ -n "${_ATL4SAPP_SITEMAP_LOADED:-}" ]] && return 0
_ATL4SAPP_SITEMAP_LOADED=1

ENABLE_SITEMAP=${ENABLE_SITEMAP:-1}; SITEMAP_LIVE=${SITEMAP_LIVE:-1}
SITEMAP_INTERVAL=${SITEMAP_INTERVAL:-5}; SITEMAP_MAX_URLS=${SITEMAP_MAX_URLS:-100000}
SITEMAP_CHECK_TIMEOUT=${SITEMAP_CHECK_TIMEOUT:-10}; SITEMAP_CHECK_MAX=${SITEMAP_CHECK_MAX:-5000}
SM_PID=""; SM_N=0; SM_MAN=0; SM_REM=0; SM_OK=0; SM_DEAD=0; SM_UNK=0

sitemap_dir() { printf '%s/sitemap' "$APP_DIR"; }

sitemap_prepare() {
    local d; d=$(sitemap_dir)
    [[ -L $d ]] && { log_warn "sitemap: $d é symlink — ignorado"; return 1; }
    mkdir -p -m 750 -- "$d" 2>/dev/null || { log_warn "sitemap: não foi possível criar $d"; return 1; }
    return 0
}

_sm_note() { local n=${1-}; n=${n//[$'\t\r\n']/ }; printf '%s' "${n:0:200}"; }

# sitemap_collect <rawdir> <procdir> <out> [live]  ->  url<TAB>tipos   (somente URLs em escopo)
sitemap_collect() {
    local raw=$1 proc=$2 out=$3 live=${4:-0} f w="$TMP_APP/sm"
    mkdir -p -- "$w"
    {
        for f in "$raw"/*.txt; do
            [[ -f $f ]] || continue
            if (( live )); then sed '$d' -- "$f"; else cat -- "$f"; fi   # ao vivo: descarta a última linha (pode estar incompleta)
        done
        for f in urls-all.txt live-urls.txt js.txt api.txt graphql.txt swagger.txt files.txt; do
            [[ -f $proc/$f ]] && cat -- "$proc/$f"
        done
    } | normalize_urls | scope_filter "$ROOTS_FILE" | LC_ALL=C sort -u | \
    SM_J=$proc/js.txt SM_A=$proc/api.txt SM_G=$proc/graphql.txt SM_S=$proc/swagger.txt SM_F=$proc/files.txt SM_L=$proc/live-urls.txt \
    LC_ALL=C awk '
    BEGIN { n=split("j a g s f l", K, " ")
        for (i=1;i<=n;i++) { f=ENVIRON["SM_" toupper(K[i])]; if (f != "") { while ((getline line < f) > 0) mem[K[i] SUBSEP line]=1; close(f) } } }
    { u=$0; lu=tolower(u); pn=lu; sub(/^https?:\/\/[^\/?#]*/, "", pn); sub(/[?#].*$/, "", pn)
      h=lu; sub(/^https?:\/\//, "", h); sub(/[\/?#].*$/, "", h)
      out=""
      if (h ~ /^(api|apis|rest|gateway|gw)[.-]/ || pn ~ /(^|\/)(api|apis|rest|v[0-9]+|graphql|graphiql|gql|swagger|swagger-ui|openapi|api-docs|apidocs|redoc)([\/._-]|$)/ || ("a" SUBSEP u) in mem) out=out "a"
      if (lu ~ /(graphql|graphiql)/ || pn ~ /(^|\/)gql(\/|$)/ || ("g" SUBSEP u) in mem) out=out "g"
      if (lu ~ /(swagger|openapi|api-docs|apidocs|redoc)/ || ("s" SUBSEP u) in mem) out=out "s"
      if (pn ~ /\.(js|mjs|jsx)$/ || ("j" SUBSEP u) in mem) out=out "j"
      if (pn ~ /\.(pdf|docx?|xlsx?|csv|json|zip|7z|sql|bak|old|conf|config|env|tar|gz|tgz|rar|log|ya?ml|ini)$/ || pn ~ /(^|\/)\.env$/ || pn ~ /(^|\/)\.git(\/|$)/ || ("f" SUBSEP u) in mem) out=out "f"
      if (index(u, "?")) out=out "p"
      if (("l" SUBSEP u) in mem) out=out "l"
      print u "\t" out }' >"$out"
}

# sitemap_merge <cur.tsv> : acumula em seen.tsv (atômico)
sitemap_merge() {
    local cur=$1 d seen tmp; d=$(sitemap_dir); seen="$d/seen.tsv"; tmp="$d/.seen.$$"
    [[ -f $seen ]] || : >"$seen"
    LC_ALL=C awk -F'\t' -v run="$RUN_NAME" '
        FILENAME == ARGV[1] { if (NF >= 3) { first[$1]=$2; last[$1]=$3; kinds[$1]=$4; all[$1]=1 } next }
        { u=$1; if (!(u in all)) { first[u]=run; all[u]=1 } last[u]=run; kinds[u]=$2 }
        END { for (u in all) printf "%s\t%s\t%s\t%s\n", u, first[u], last[u], kinds[u] }' "$seen" "$cur" | \
        LC_ALL=C sort -t $'\t' -k1,1 | head -n "$SITEMAP_MAX_URLS" >"$tmp" && mv -f -- "$tmp" "$seen"
    [[ -f $tmp ]] && rm -f -- "$tmp"
    return 0
}

# edições: valida, normaliza, aplica escopo -> canônico em <out>
sitemap_edits_clean() {
    local out=$1 src n=0 op a b norm bad=0
    src="$(sitemap_dir)/sitemap-edits.tsv"; : >"$out"
    [[ -f $src && ! -L $src ]] || return 0
    (( $(stat -c %s -- "$src") <= 2097152 )) || { log_warn "sitemap-edits.tsv grande demais (>2 MiB) — ignorado"; return 0; }
    while IFS=$'\t' read -r op a b || [[ -n ${op:-} ]]; do
        op=${op%$'\r'}; a=${a%$'\r'}
        [[ -z $op || $op == \#* ]] && continue
        n=$((n + 1)); (( n > 20000 )) && { log_warn "sitemap-edits.tsv: limite de 20000 linhas"; break; }
        case $op in
            ADD)
                norm=$(printf '%s\n' "$a" | normalize_urls | scope_filter "$ROOTS_FILE" 2>/dev/null)
                if [[ -n $norm ]]; then printf 'ADD\t%s\t%s\n' "$norm" "$(_sm_note "${b-}")" >>"$out"; else bad=$((bad + 1)); fi ;;
            DEL|TREE|NOTE)
                if [[ $a =~ ^https?://[^[:space:][:cntrl:]]+$ ]]; then
                    [[ $op == TREE && ${#a} -gt 9 ]] && a=${a%/}
                    if [[ $op == NOTE ]]; then printf 'NOTE\t%s\t%s\n' "$a" "$(_sm_note "${b-}")" >>"$out"; else printf '%s\t%s\n' "$op" "$a" >>"$out"; fi
                else bad=$((bad + 1)); fi ;;
            *) bad=$((bad + 1)) ;;
        esac
    done <"$src"
    (( bad )) && log_warn "sitemap: $bad edição(ões) ignorada(s) (URL inválida ou fora do escopo)"
    return 0
}

# lista final: (seen − DEL − TREE) ∪ ADD
sitemap_final_urls() {   # <edits.clean> <out>
    local d; d=$(sitemap_dir)
    LC_ALL=C awk -F'\t' '
        FILENAME == ARGV[1] { if ($1=="ADD") add[$2]=1; else if ($1=="DEL") del[$2]=1; else if ($1=="TREE") tree[$2]=1; next }
        { u=$1; if (u in add) next; if (u in del) next
          p=u; sub(/\?.*/, "", p); b=index(p, "//")+1; rm=0
          for (;;) { if (p in tree) { rm=1; break }
                     i=0; for (j=length(p); j>b; j--) if (substr(p,j,1)=="/") { i=j; break }
                     if (i<=b) break; p=substr(p,1,i-1) }
          if (!rm) print u }
        END { for (u in add) print u }' "$1" "$d/seen.tsv" | LC_ALL=C sort -u >"$2"
}

_SM_JE='function je(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, "\\t", s); gsub(/\r/, "\\r", s); gsub(/\n/, "\\n", s); gsub(/<\//, "<\\/", s); gsub(/[\001-\010\013\014\016-\037]/, "", s); return s }'

sitemap_write_data() {   # <status> <edits.clean>
    local status=$1 ec=$2 d tmp allow rx=false; d=$(sitemap_dir); tmp="$d/.data.$$"
    allow=$(LC_ALL=C awk -F'\t' -v je_unused=1 "$_SM_JE"' $1=="A"{printf "%s\"s:%s\"", (n++?",":""), je($2)} $1=="E"{printf "%s\"e:%s\"", (n++?",":""), je($2)}' "$ROOTS_FILE")
    grep -q $'^R\t' "$ROOTS_FILE" && rx=true
    {
        printf 'window.ATL4S_SITEMAP={"schema":"atl4s.sitemap/1","status":%s,\n' "$(json_str "$status")"
        printf '"app":%s,"host":%s,"project":%s,"run":%s,"updated":%s,"dirHint":%s,"regexScope":%s,"allow":[%s],\n' \
            "$(json_str "$APP_ID")" "$(json_str "$APP_HOST")" "$(json_str "${PROJECT_NAME:-}")" "$(json_str "$RUN_NAME")" "$(json_str "$(iso_now)")" \
            "$(json_str "apps/$APP_ID/sitemap/")" "$rx" "$allow"
        printf '"urls":['
        LC_ALL=C awk -F'\t' "$_SM_JE"' { printf "%s\n[\"%s\",\"%s\",\"%s\"]", (NR>1?",":""), je($1), je($4), je($2) }' "$d/seen.tsv"
        printf '\n],"edits":{"add":['
        LC_ALL=C awk -F'\t' "$_SM_JE"' $1=="ADD"{printf "%s[\"%s\",\"%s\"]", (n++?",":""), je($2), je($3)}' "$ec"
        printf '],"del":['
        LC_ALL=C awk -F'\t' "$_SM_JE"' $1=="DEL"{printf "%s\"%s\"", (n++?",":""), je($2)}' "$ec"
        printf '],"tree":['
        LC_ALL=C awk -F'\t' "$_SM_JE"' $1=="TREE"{printf "%s\"%s\"", (n++?",":""), je($2)}' "$ec"
        printf '],"notes":['
        LC_ALL=C awk -F'\t' "$_SM_JE"' $1=="NOTE"{printf "%s[\"%s\",\"%s\"]", (n++?",":""), je($2), je($3)}' "$ec"
        printf ']},\n"checks":['
        [[ -f $d/checks.tsv ]] && LC_ALL=C awk -F'\t' "$_SM_JE"' NF>=3 { printf "%s[\"%s\",%d,%d,\"%s\",\"%s\",\"%s\",\"%s\",%d,\"%s\",\"%s\",\"%s\",\"%s\",\"%s\"]", (n++?",":""), je($1), $2+0, $3+0, je($4), je($5), je($6), je($7), $8+0, je($9), je($10), je($11), je($12), je($13) }' "$d/checks.tsv"
        printf '],"shots":{"base":%s,"files":[' "$(json_str "../runs/$RUN_NAME/screenshots/")"
        local sd="${SHOT_DIR:-$APP_DIR/runs/$RUN_NAME/screenshots}"
        [[ -d $sd ]] && find "$sd" -maxdepth 1 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) -printf '%f\n' 2>/dev/null | LC_ALL=C sort | head -n 2000 | \
            LC_ALL=C awk "$_SM_JE"' { printf "%s\"%s\"", (NR>1?",":""), je($0) }'
        printf ']}};\n'
    } >"$tmp" && mv -f -- "$tmp" "$d/sitemap-data.js"
    [[ -f $tmp ]] && rm -f -- "$tmp"
    return 0
}

sitemap_write_html() {
    local tpl="$ATL4SAPP_HOME/templates/sitemap.html" d html script hash="" csp; d=$(sitemap_dir)
    [[ -r $tpl ]] || { log_warn "sitemap: template ausente ($tpl)"; return 1; }
    html=$(<"$tpl")
    script=${html#*'<script id="app">'}; script=${script%%'</script><!--APP-END-->'*}
    if have openssl; then hash=$(printf '%s' "$script" | openssl dgst -sha256 -binary 2>/dev/null | base64 -w0 2>/dev/null)
    elif have xxd && have base64; then hash=$(printf '%s' "$script" | sha256sum | cut -d' ' -f1 | xxd -r -p | base64 -w0); fi
    if [[ -n $hash ]]; then csp="default-src 'none'; script-src 'sha256-$hash' 'self' file:; style-src 'unsafe-inline'; connect-src 'self'; img-src data: 'self'; base-uri 'none'; form-action 'none'"
    else csp="default-src 'none'; script-src 'unsafe-inline' 'self' file:; style-src 'unsafe-inline'; connect-src 'self'; img-src data: 'self'; base-uri 'none'; form-action 'none'"; fi
    printf '%s\n' "${html//__CSP__/$csp}" >"$d/.index.$$" && mv -f -- "$d/.index.$$" "$d/index.html"
}

# sitemap_build <status> <rawdir> <procdir> [live]
sitemap_build() {
    local status=$1 raw=$2 proc=$3 live=${4:-0} d cur ec fin
    sitemap_prepare || return 1
    d=$(sitemap_dir); mkdir -p -- "$TMP_APP/sm"
    cur="$TMP_APP/sm/cur.tsv"; ec="$TMP_APP/sm/edits.clean"; fin="$TMP_APP/sm/final.txt"
    sitemap_collect "$raw" "$proc" "$cur" "$live"
    sitemap_import_probe "$raw"
    sitemap_merge "$cur"
    sitemap_edits_clean "$ec"
    sitemap_write_data "$status" "$ec"
    [[ -f $d/index.html ]] && (( live )) || sitemap_write_html
    if (( ! live )); then
        sitemap_final_urls "$ec" "$fin"
        cp -- "$fin" "$d/sitemap-urls.txt"
        sitemap_apply_checks "$fin"
        SM_N=$(count_lines "$fin"); SM_MAN=$(grep -c '^ADD' "$ec" 2>/dev/null); SM_REM=$(grep -cE '^(DEL|TREE)' "$ec" 2>/dev/null)
    fi
    return 0
}

# ---- validação de acesso -----------------------------------------------------------------
# acessível = 2xx/3xx/401/403/405 (o servidor respondeu); inacessível = 000/404/410/5xx/demais
sitemap_is_alive() { local c=$1; (( (c >= 200 && c < 400) || c == 401 || c == 403 || c == 405 )); }

# grava sitemap-alive/dead/unchecked.txt a partir da lista final e de checks.tsv; sincroniza processed/live-urls.txt
sitemap_apply_checks() {   # <final.txt>
    local fin=$1 d lu tmp; d=$(sitemap_dir)
    [[ -f $d/checks.tsv ]] || : >"$d/checks.tsv"
    : >"$d/.alive.$$"; : >"$d/.dead.$$"; : >"$d/.unk.$$"
    LC_ALL=C awk -F'\t' -v A="$d/.alive.$$" -v D="$d/.dead.$$" -v U="$d/.unk.$$" '
        FILENAME == ARGV[1] { c=$2+0; if (NF >= 3) code[$1]=c; next }
        { u=$1; if (!(u in code)) { print u > U; next } c=code[u]
          if ((c >= 200 && c < 400) || c == 401 || c == 403 || c == 405) print u > A; else print u > D }' \
        "$d/checks.tsv" "$fin"
    local f; for f in alive dead unk; do
        LC_ALL=C sort -u "$d/.$f.$$" >"$d/.$f.s.$$"; mv -f -- "$d/.$f.s.$$" "$d/sitemap-$([[ $f == unk ]] && echo unchecked || echo $f).txt"; rm -f -- "$d/.$f.$$"
    done
    SM_OK=$(count_lines "$d/sitemap-alive.txt"); SM_DEAD=$(count_lines "$d/sitemap-dead.txt"); SM_UNK=$(count_lines "$d/sitemap-unchecked.txt")
    # processed/live-urls.txt: + acessíveis, − inacessíveis (só o que foi validado)
    lu="$PROC_DIR/live-urls.txt"
    if [[ -d $PROC_DIR && -f $d/checks.tsv ]] && (( SM_OK + SM_DEAD > 0 )); then
        tmp="$PROC_DIR/.live.$$"
        { [[ -f $lu ]] && cat -- "$lu"; cat -- "$d/sitemap-alive.txt"; } | LC_ALL=C sort -u | LC_ALL=C grep -vxFf "$d/sitemap-dead.txt" >"$tmp"; mv -f -- "$tmp" "$lu"
    fi
}

# ---- coleta de informações das páginas ---------------------------------------------------
# checks.tsv (uma linha por URL): url code ts note title server tech size ctype location rtime ip cdn
_sm_clean() { local v=${1-}; v=${v//[$'\t\r\n']/ }; printf '%s' "${v:0:200}"; }

# upsert: stdin = linhas no formato acima; a linha mais recente (ts) de cada URL vale
sitemap_checks_upsert() {
    local d tmp; d=$(sitemap_dir); tmp="$d/.checks.$$"; [[ -f $d/checks.tsv ]] || : >"$d/checks.tsv"
    LC_ALL=C awk -F'\t' -v OFS='\t' '
        FILENAME == ARGV[1] { if ($1 ~ /^https?:\/\//) { row[$1]=$0; ts[$1]=$3+0 } next }
        $1 ~ /^https?:\/\// && $2 ~ /^[0-9]+$/ { if (!($1 in row) || ($3+0) >= ts[$1]) { row[$1]=$0; ts[$1]=$3+0 } }
        END { for (u in row) print row[u] }' "$d/checks.tsv" - | LC_ALL=C sort >"$tmp" && mv -f -- "$tmp" "$d/checks.tsv"
    [[ -f $tmp ]] && rm -f -- "$tmp"
    return 0
}

# importa o que o httpx do pipeline já coletou (HTTP e HTTPS separados) para o mapa
sitemap_import_probe() {   # <rawdir>
    local jl="$1/httpx.jsonl" ts
    [[ -s $jl ]] && have jq || return 0
    ts=$(stat -c %Y -- "$jl" 2>/dev/null || date +%s)
    jx_pages_tsv "$jl" | LC_ALL=C awk -F'\t' -v OFS='\t' -v ts="$ts" '{ print $1, $2, ts, "httpx", $3, $4, $5, $6, $7, $8, $9, $10, $11 }' | \
        LC_ALL=C awk -F'\t' -v OFS='\t' '{ u=$1; if (u ~ /^https?:\/\/[^\/?#]+$/) u=u "/"; $1=u; print }' | sitemap_checks_upsert
}

# probe de URLs (stdin: uma URL por linha, já filtradas pelo escopo) -> upsert em checks.tsv
# com httpx (título, tecnologias, tamanho…) quando disponível; senão curl
sitemap_probe() {
    local d sel out now n; d=$(sitemap_dir); sel="$TMP_APP/sm/probe.in"; out="$TMP_APP/sm/probe.rows"; now=$(date +%s)
    cat >"$sel"; n=$(count_lines "$sel"); : >"$out"
    (( n )) || return 0
    if [[ -n ${TOOL_BIN[httpx]:-} ]] && have jq; then sitemap_probe_httpx "$sel" "$out" "$now"
    elif have curl; then sitemap_probe_curl "$sel" "$out" "$now"
    else log_err "validação requer httpx ou curl"; return 1; fi
    sitemap_checks_upsert <"$out"
}

sitemap_probe_httpx() {   # <sel> <out> <now>
    local sel=$1 out=$2 now=$3 raw="$TMP_APP/sm/probe.jsonl"
    timeout $(( SITEMAP_CHECK_TIMEOUT * ( $(count_lines "$sel") / 20 + 2 ) + 60 )) \
        "${TOOL_BIN[httpx]}" -silent -nc -json -duc -nfs -l "$sel" -t 25 -timeout "$SITEMAP_CHECK_TIMEOUT" -retries 1 \
        -sc -title -td -server -cl -ct -rt -ip -cdn -location >"$raw" 2>/dev/null
    jx_pages_tsv "$raw" | LC_ALL=C awk -F'\t' -v OFS='\t' -v ts="$now" '{ u=$1; if (u ~ /^https?:\/\/[^\/?#]+$/) u=u "/"; print u, $2, ts, "httpx", $3, $4, $5, $6, $7, $8, $9, $10, $11 }' >"$out"
    # URLs sem resposta -> código 0
    LC_ALL=C awk -F'\t' -v OFS='\t' -v ts="$now" 'FILENAME == ARGV[1] { got[$1]=1; next } { u=$0; k=u; if (k ~ /^https?:\/\/[^\/?#]+$/) k=k "/"; if (!(k in got) && !(u in got)) print k, 0, ts, "sem resposta" }' "$out" "$sel" >>"$out"
}

sitemap_probe_curl() {   # <sel> <out> <now>
    local sel=$1 out=$2 now=$3 cfg="$TMP_APP/sm/curl.cfg" bd="$TMP_APP/sm/bodies" raw="$TMP_APP/sm/curl.out" u i=0 n=0
    rm -rf -- "$bd"; mkdir -p -- "$bd"; : >"$raw"
    {
        printf 'silent\nshow-error\ninsecure\nmax-time = %s\nconnect-timeout = 5\nparallel\nparallel-max = 8\nmax-filesize = 524288\n' "$SITEMAP_CHECK_TIMEOUT"
        printf 'user-agent = "ATL4SAPP-sitemap-check"\nwrite-out = "%%{url_effective}\\t%%{http_code}\\t%%{redirect_url}\\t%%{size_download}\\t%%{content_type}\\t%%{time_total}\\t%%{remote_ip}\\t%%header{server}\\t%%header{x-powered-by}\\t%%{filename_effective}\\n"\n'
    } >"$cfg"
    declare -A idx=()
    while IFS= read -r u; do
        if [[ $u =~ ^https?://[^[:space:][:cntrl:]\"\\]+$ ]]; then i=$((i + 1)); idx[$bd/$i]=$u; printf 'url = "%s"\noutput = "%s/%s"\n' "$u" "$bd" "$i" >>"$cfg"; n=$((n + 1))
        else printf '%s\t0\t%s\tURL inválida\n' "$u" "$now" >>"$out"; fi
    done <"$sel"
    (( n )) && curl -K "$cfg" >"$raw" 2>/dev/null
    local url code loc size ctype tt ip srv xpb fn title tech
    while IFS=$'\t' read -r url code loc size ctype tt ip srv xpb fn; do
        [[ $url == http* ]] || continue
        [[ $srv == '%header'* ]] && srv=""; [[ $xpb == '%header'* ]] && xpb=""
        title=""; [[ -s $fn ]] && title=$(LC_ALL=C tr '\n\r\t' '   ' <"$fn" | sed -n 's/.*<[tT][iI][tT][lL][eE][^>]*>\([^<]*\)<.*/\1/p' | head -n1)
        tech=${xpb:+$xpb}
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$url" "${code:-0}" "$now" "curl" "$(_sm_clean "$title")" "$(_sm_clean "$srv")" "$(_sm_clean "$tech")" "${size:-0}" "$(_sm_clean "$ctype")" "$(_sm_clean "$loc")" "${tt:-}" "$ip" "" >>"$out"
    done <"$raw"
    LC_ALL=C awk -F'\t' -v OFS='\t' -v ts="$now" 'FILENAME == ARGV[1] { got[$1]=1; next } !($0 in got) { print $0, 0, ts, "sem resposta" }' "$out" "$sel" >>"$out" 2>/dev/null
    rm -rf -- "$bd"
}

# executa as validações pedidas (SM_CHECK_MODE: new|all; SM_CHECK: URLs explícitas) sobre a lista final atual
sitemap_run_checks() {
    (( ${#SM_CHECK[@]} )) || [[ -n $SM_CHECK_MODE ]] || return 0
    local d fin sel; d=$(sitemap_dir); fin="$TMP_APP/sm/final.txt"; sel="$TMP_APP/sm/sel.txt"
    sitemap_build done "$RAW_DIR" "$PROC_DIR" 0 || return 1        # garante seen/ADD atualizados
    [[ -f $d/checks.tsv ]] || : >"$d/checks.tsv"
    : >"$sel"
    if (( ${#SM_CHECK[@]} )); then printf '%s\n' "${SM_CHECK[@]}" | normalize_urls | scope_filter "$ROOTS_FILE" >"$sel"
        (( $(count_lines "$sel") < ${#SM_CHECK[@]} )) && log_warn "algumas URLs foram ignoradas (inválidas ou fora do escopo)"
    elif [[ $SM_CHECK_MODE == all ]]; then cp -- "$fin" "$sel"
    else LC_ALL=C awk -F'\t' 'FILENAME == ARGV[1] { done[$1]=1; next } !($0 in done)' "$d/checks.tsv" "$fin" >"$sel"; fi
    if (( SITEMAP_CHECK_BOTH )); then    # testa também o outro esquema (http<->https) das mesmas URLs
        { cat -- "$sel"; sed -E 's#^http://([^/:?\#]+)([/?\#]|$)#https://\1\2#;t;s#^https://([^/:?\#]+)([/?\#]|$)#http://\1\2#;t;d' "$sel"; } | LC_ALL=C sort -u >"$sel.b"; mv -f -- "$sel.b" "$sel"
    fi
    head -n "$SITEMAP_CHECK_MAX" "$sel" >"$sel.h"; mv -f -- "$sel.h" "$sel"
    local n; n=$(count_lines "$sel"); (( n )) || { log_info "nenhuma URL para validar"; return 0; }
    log_info "validando $n URL(s) (timeout ${SITEMAP_CHECK_TIMEOUT}s, sem seguir redirecionamentos)…"
    sitemap_probe <"$sel"
    SM_CHECK=(); SM_CHECK_MODE=""
}

# ---- ao vivo (durante a descoberta) -----------------------------------------
sitemap_live_loop() {
    local sig last="" iv=$SITEMAP_INTERVAL t0 sp=""
    TMP_APP="$TMP_APP/live"; mkdir -p -- "$TMP_APP"
    trap '[[ -n $sp ]] && kill "$sp" 2>/dev/null; exit 0' TERM INT
    while :; do
        sleep "$iv" & sp=$!; wait "$sp" 2>/dev/null; sp=""
        sig=$(stat -c '%s' "$RAW_DIR"/*.txt 2>/dev/null | tr '\n' ' ' | cksum)
        [[ $sig == "$last" ]] && continue
        last=$sig; t0=$SECONDS
        sitemap_build running "$RAW_DIR" "$PROC_DIR" 1 2>/dev/null
        iv=$(( SECONDS - t0 )); (( iv = iv * 2 )); (( iv < SITEMAP_INTERVAL )) && iv=$SITEMAP_INTERVAL
    done
}

sitemap_live_start() {
    (( ENABLE_SITEMAP && SITEMAP_LIVE )) || return 0
    (( DRY_RUN )) && return 0
    sitemap_prepare || return 0
    # primeira versão já com o histórico acumulado e status "running"
    sitemap_build running "$RAW_DIR" "$PROC_DIR" 1 || return 0
    printf '%s\n' "$(sitemap_dir)" >>"$TMP_ROOT/active-sitemaps"
    ( sitemap_live_loop ) &
    SM_PID=$!; register_child "$SM_PID"
    log_info "mapa do site (ao vivo): ${APP_DIR#"$OUT_BASE"/}/sitemap/index.html"
}

sitemap_live_stop() {
    [[ -n $SM_PID ]] || return 0
    kill "$SM_PID" 2>/dev/null; wait "$SM_PID" 2>/dev/null; SM_PID=""
}

sitemap_finalize() {
    (( ENABLE_SITEMAP )) || return 0
    (( DRY_RUN )) && { log_info "[dry-run] mapa do site não gerado"; return 0; }
    sitemap_live_stop
    if sitemap_build done "$RAW_DIR" "$PROC_DIR" 0; then
        [[ -f $(sitemap_dir)/sitemap-urls.txt ]] && cp -- "$(sitemap_dir)/sitemap-urls.txt" "$PROC_DIR/sitemap-urls.txt"
        log_ok "mapa do site: $SM_N URLs ($SM_MAN manuais, $SM_REM remoções; acessíveis $SM_OK, inacessíveis $SM_DEAD) — ${APP_DIR#"$OUT_BASE"/}/sitemap/index.html"
    fi
}

# índice do projeto: reports/sitemap/index.html (estático)
sitemap_project_index() {
    (( ENABLE_SITEMAP )) || return 0
    (( DRY_RUN )) && return 0
    [[ -d $OUT_BASE/apps ]] || return 0
    local d app n out rows=""
    d="$OUT_BASE/reports/sitemap"
    safe_mkdir "$OUT_BASE/reports" && safe_mkdir "$d" || return 0
    out="$d/.index.$$"
    for app in $(find "$OUT_BASE/apps" -mindepth 2 -maxdepth 2 -type d -name sitemap -printf '%h\n' 2>/dev/null | LC_ALL=C sort); do
        local id=${app##*/}; [[ -f $app/sitemap/seen.tsv ]] || continue
        n=$(count_lines "$app/sitemap/seen.tsv")
        rows+="<tr><td><a href=\"../../apps/$(printf '%s' "$id" | html_escape)/sitemap/index.html\">$(printf '%s' "$id" | html_escape)</a></td><td>$n</td></tr>"
    done
    {
        printf '<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src '"'none'"'; style-src '"'unsafe-inline'"'">'
        printf '<meta name="viewport" content="width=device-width,initial-scale=1"><title>Mapas do site — %s</title>' "$(printf '%s' "${PROJECT_NAME:-}" | html_escape)"
        printf '<style>:root{color-scheme:light dark}body{font:14px system-ui,sans-serif;margin:1.5rem}table{border-collapse:collapse}td,th{border:1px solid #8886;padding:4px 12px}</style></head><body>'
        printf '<h1>Mapas do site — %s</h1><p>Um mapa por domínio/subdomínio (abra pelo navegador; as páginas usam apenas arquivos locais).</p>' "$(printf '%s' "${PROJECT_NAME:-}" | html_escape)"
        printf '<table><tr><th>App</th><th>URLs mapeadas</th></tr>%s</table></body></html>\n' "$rows"
    } >"$out" && mv -f -- "$out" "$d/index.html"
}

# ---- subcomando `sitemap` (reconstrói a partir do último run + edições) -----------------
declare -a SM_OPS=() SM_CHECK=()
SM_CHECK_MODE=""
SM_SERVE=0; SM_IMPORT=""; SM_KEEP_DEAD=0

# ---- importar lista de URLs (txt) e distribuir pelos apps ---------------------------------
# sitemap_import_split <arquivo> : separa por host -> $IMP_DIR/<app>.txt ; relatório em IMP_RES
IMP_DIR=""; IMP_RES=""; IMP_IDS=()
sitemap_import_split() {
    local f=$1 line u host port id n=0 bad=0 base; IMP_IDS=()
    [[ -f $f && -r $f && ! -L $f ]] || { log_err "arquivo de URLs inválido (inexistente, ilegível ou symlink): $f"; return 1; }
    (( $(stat -c %s -- "$f" 2>/dev/null || echo 0) <= 10485760 )) || { log_err "arquivo grande demais (máx. 10 MB)"; return 1; }
    IMP_DIR="$TMP_ROOT/imp"; rm -rf -- "$IMP_DIR"; mkdir -p -m 700 -- "$IMP_DIR"; IMP_RES="$IMP_DIR/results.tsv"; : >"$IMP_RES"
    local -A known=()
    for id in "${@:2}"; do known[$id]=1; done
    local -a cand=()
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}; line=${line#"${line%%[![:space:]]*}"}; line=${line%"${line##*[![:space:]]}"}
        [[ -z $line || $line == \#* ]] && continue
        line=${line%%[[:space:]]*}                       # só o 1º campo (ignora comentários na linha)
        (( ++n > 50000 )) && { log_warn "limite de 50000 linhas — o restante foi ignorado"; break; }
        if [[ $line =~ ^https?:// ]]; then cand+=("$line")
        elif [[ $line == *://* ]]; then printf '%s\t-\tinválida (esquema não suportado)\t\n' "$line" >>"$IMP_RES"; continue
        else cand+=("https://$line" "http://$line"); fi
    done <"$f"
    local rx='^https?://([^/?#@]*@)?([A-Za-z0-9._-]+)(:([0-9]+))?([/?#].*)?$' sch
    while IFS= read -r u; do
        [[ -n $u ]] || continue
        if [[ ! $u =~ $rx ]]; then printf '%s\t-\tinválida\t\n' "$u" >>"$IMP_RES"; bad=$((bad + 1)); continue; fi
        host=${BASH_REMATCH[2],,}; port=${BASH_REMATCH[4]}; sch=${u%%://*}
        [[ $port == 80 && $sch == http || $port == 443 && $sch == https ]] && port=""
        id=$host; [[ -n $port ]] && id="${host}_$port"
        if [[ -z ${known[$id]:-} ]]; then printf '%s\t%s\tsem app\trode: atl4sapp -u %s\n' "$u" "$id" "$host" >>"$IMP_RES"; continue; fi
        printf '%s\n' "$u" >>"$IMP_DIR/$id.txt"
    done < <(printf '%s\n' "${cand[@]}" | normalize_urls | LC_ALL=C sort -u)
    for f in "$IMP_DIR"/*.txt; do [[ -e $f ]] || continue; base=${f##*/}; IMP_IDS+=("${base%.txt}"); done
    log_info "lista lida: $(( ${#cand[@]} )) entradas → ${#IMP_IDS[@]} app(s) com URLs; $(grep -c $'\tsem app\t' "$IMP_RES") sem app; $bad inválidas"
    return 0
}

# aplica ao app atual (contexto de escopo já montado): valida HTTP/HTTPS e adiciona as acessíveis
sitemap_import_apply() {
    local list="$IMP_DIR/$APP_ID.txt" d f u code norm inscope="$TMP_APP/imp-in.txt" n_add=0 n_dead=0 n_out=0 note
    [[ -s $list ]] || return 0; d=$(sitemap_dir); f="$d/sitemap-edits.tsv"
    note="import:$(basename -- "$SM_IMPORT")"
    scope_filter "$ROOTS_FILE" <"$list" >"$inscope"
    while IFS= read -r u; do grep -qxF -- "$u" "$inscope" || { printf '%s\t%s\tfora do escopo\t\n' "$u" "$APP_ID" >>"$IMP_RES"; n_out=$((n_out + 1)); }; done <"$list"
    [[ -s $inscope ]] || return 0
    mapfile -t SM_CHECK <"$inscope"
    sitemap_run_checks
    [[ -L $f ]] && { log_err "sitemap-edits.tsv é symlink"; return 1; }
    [[ -f $f ]] || printf '# atl4s.sitemap-edits/1 app=%s\n' "$APP_ID" >"$f"
    while IFS= read -r u; do
        norm=$u; [[ $u =~ ^https?://[^/?#]+$ ]] && norm="$u/"
        code=$(LC_ALL=C awk -F'\t' -v a="$u" -v b="$norm" '$1==a || $1==b { c=$2 } END { print c+0 }' "$d/checks.tsv")
        if LC_ALL=C awk -F'\t' -v u="$u" '$1=="ADD" && $2==u { f=1 } END { exit !f }' "$f"; then
            printf '%s\t%s\tjá estava no mapa\t%s\n' "$u" "$APP_ID" "$code" >>"$IMP_RES"
        elif sitemap_is_alive "$code"; then
            printf 'ADD\t%s\t%s\n' "$u" "$(_sm_note "$note")" | safe_append "$f"; n_add=$((n_add + 1))
            printf '%s\t%s\tadicionada\t%s\n' "$u" "$APP_ID" "$code" >>"$IMP_RES"
        elif (( SM_KEEP_DEAD )); then
            printf 'ADD\t%s\t%s\n' "$u" "$(_sm_note "$note (inacessível)")" | safe_append "$f"; n_add=$((n_add + 1))
            printf '%s\t%s\tadicionada (inacessível)\t%s\n' "$u" "$APP_ID" "$code" >>"$IMP_RES"
        else
            n_dead=$((n_dead + 1)); printf '%s\t%s\tdescartada (inacessível)\t%s\n' "$u" "$APP_ID" "$code" >>"$IMP_RES"
        fi
    done <"$inscope"
    log_ok "import [$APP_ID]: $n_add adicionada(s), $n_dead descartada(s) por inacessíveis, $n_out fora do escopo"
}

sitemap_import_report() {
    [[ -s $IMP_RES ]] || return 0
    local out="$OUT_BASE/reports/sitemap"; mkdir -p -- "$out"; out="$out/import-$(date +%Y-%m-%d_%H-%M-%S).tsv"
    { printf '# url\tapp\tresultado\thttp\n'; LC_ALL=C sort -t $'\t' -k3,3 -k1,1 "$IMP_RES"; } >"$out"
    chmod 640 -- "$out" 2>/dev/null
    log_info "resumo da importação:"
    LC_ALL=C awk -F'\t' '{ n[$3]++ } END { for (k in n) printf "    %-28s %d\n", k, n[k] }' "$IMP_RES" | LC_ALL=C sort >&2
    log_ok "relatório: ${out#"$OUT_BASE"/}"
}

sitemap_cmd() {
    local -a ids=(); local id host port rec n=0 app_dir latest
    if [[ -s ${TARGETS_RAW:-/nonexistent} ]]; then
        while IFS='|' read -r host _ port; do [[ -n $host ]] && ids+=("${host}${port:+_$port}"); done <"$TARGETS_FILE"
    else
        while IFS= read -r id; do ids+=("$id"); done < <(find "$OUT_BASE/apps" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | LC_ALL=C sort)
    fi
    (( ${#ids[@]} )) || die "nenhum app encontrado em $OUT_BASE/apps — rode uma análise primeiro"
    if [[ -n $SM_IMPORT ]]; then
        sitemap_import_split "$SM_IMPORT" "${ids[@]}" || exit 1
        ids=("${IMP_IDS[@]}")
        if (( ! ${#ids[@]} )); then sitemap_import_report; die "nenhuma URL da lista pertence a um app existente"; fi
    fi
    if (( ${#SM_OPS[@]} || ${#SM_CHECK[@]} || SM_SERVE )) && (( ${#ids[@]} != 1 )); then die "--add/--remove/--verify/--serve exigem exatamente um app (use -u host)"; fi
    for id in "${ids[@]}"; do
        app_dir="$OUT_BASE/apps/$id"; latest="$app_dir/latest"
        [[ -d $app_dir ]] || { log_warn "app sem dados: $id"; continue; }
        APP_ID=$id; APP_DIR=$app_dir; APP_HOST=$id
        [[ $id =~ ^(.*)_([0-9]+)$ ]] && APP_HOST=${BASH_REMATCH[1]}
        TMP_APP="$TMP_ROOT/sm-$id"; mkdir -p -m 700 -- "$TMP_APP"
        build_scope "$APP_HOST" || continue
        if [[ -L $latest && -d $latest ]]; then RUN_NAME=$(basename -- "$(readlink -f -- "$latest")"); RAW_DIR="$latest/raw"; PROC_DIR="$latest/processed"
        else RUN_NAME=manual; RAW_DIR="$TMP_APP/none"; PROC_DIR="$TMP_APP/none"; mkdir -p -- "$RAW_DIR"; fi
        sitemap_prepare || continue
        [[ -n $SM_IMPORT ]] && sitemap_import_apply
        sitemap_apply_ops
        sitemap_run_checks
        sitemap_build done "$RAW_DIR" "$PROC_DIR" 0
        [[ -f $PROC_DIR/live-urls.txt && -d $PROC_DIR ]] && cp -- "$(sitemap_dir)/sitemap-urls.txt" "$PROC_DIR/sitemap-urls.txt" 2>/dev/null
        log_ok "mapa do site: $id — $SM_N URLs ($SM_MAN manuais, $SM_REM remoções; acessíveis $SM_OK, inacessíveis $SM_DEAD, sem validar $SM_UNK) → $(sitemap_dir)/index.html"
        n=$((n + 1))
    done
    (( n )) || die "nenhum mapa gerado"
    sitemap_project_index
    [[ -n $SM_IMPORT ]] && sitemap_import_report
    if (( SM_SERVE )); then sitemap_serve; fi
}

# --add/--remove/--remove-tree pela linha de comando (gravam em sitemap-edits.tsv)
sitemap_apply_ops() {
    (( ${#SM_OPS[@]} )) || return 0
    local f op u note norm; f="$(sitemap_dir)/sitemap-edits.tsv"
    [[ -L $f ]] && { log_err "sitemap-edits.tsv é symlink"; return 1; }
    [[ -f $f ]] || printf '# atl4s.sitemap-edits/1 app=%s\n' "$APP_ID" >"$f"
    for rec in "${SM_OPS[@]}"; do
        IFS=$'\t' read -r op u note <<<"$rec"
        case $op in
            ADD) norm=$(printf '%s\n' "$u" | normalize_urls | scope_filter "$ROOTS_FILE")
                 [[ -n $norm ]] || { log_warn "ignorado (inválida ou fora do escopo): $u"; continue; }
                 printf 'ADD\t%s\t%s\n' "$norm" "$(_sm_note "$note")" | safe_append "$f" ;;
            DEL|TREE) [[ $u =~ ^https?://[^[:space:][:cntrl:]]+$ ]] || { log_warn "URL inválida: $u"; continue; }
                 printf '%s\t%s\n' "$op" "$u" | safe_append "$f" ;;
        esac
    done
    SM_OPS=()
}

sitemap_serve() {
    have python3 || die "--serve requer python3"
    local py="$ATL4SAPP_HOME/lib/sitemap_server.py" tok; [[ -r $py ]] || die "sitemap_server.py ausente"
    tok=$(rand_hex 16)
    log_info "servidor local do mapa (somente 127.0.0.1) — Ctrl+C encerra"
    python3 -I "$py" --dir "$(sitemap_dir)" --token "$tok" -- \
        "$ATL4SAPP_HOME/bin/atl4sapp" sitemap --project "$PROJECT_ROOT" -u "$APP_HOST${APP_PORT:+:$APP_PORT}" --no-banner -q
}
