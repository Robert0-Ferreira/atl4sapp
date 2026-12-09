#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/jsonx.sh
#  Toda interação com JSON fica aqui:
#   - LEITURA de saídas de ferramentas (httpx/whatweb) via jq, com filtros
#     nomeados (# F:<nome>) — única superfície dependente do formato JSON;
#   - ESCRITA de JSON próprio em bash/awk puro (sem jq), com escape correto.
# =============================================================================
[[ -n "${_ATL4SAPP_JSONX_LOADED:-}" ]] && return 0
_ATL4SAPP_JSONX_LOADED=1

json_str() {
    local s=${1-}
    s=${s//\\/\\\\}; s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}; s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}
    s=$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')
    printf '"%s"' "$s"
}

json_lines_array() {   # arquivo -> ["l1","l2"]
    if [[ -s ${1:-} ]]; then
        LC_ALL=C awk 'BEGIN{printf "["} { gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/,"\\t"); gsub(/[\001-\037]/,""); printf "%s\"%s\"", (NR>1?",":""), $0 } END{printf "]"}' "$1"
    else
        printf '[]'
    fi
}

html_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&#39;/g"; }

jx_probe_live() { jq -r '# F:probe_live
    select(.status_code != null) | .url' "$1" 2>/dev/null; }
# info da página por endpoint (uma linha por URL sondada, HTTP e HTTPS separados):
# url code title server tech size ctype location rtime ip cdn   (tabs/quebras removidos)
jx_pages_tsv() { jq -r '# F:pages_tsv
    def d: if . == null or . == "" then "" else (tostring | gsub("[\t\r\n]+"; " ") | .[0:200]) end;
    select(.status_code != null and (.url // "") != "")
    | [ (.url|d), (.status_code|tostring), (.title|d), (.webserver|d), (((.tech // []) | join(";"))|d),
        ((.content_length // 0)|tostring), (.content_type|d), (.location|d), ((.time // .response_time // "")|d),
        ((.host_ip // (.a // [] | .[0]) // "")|d), (.cdn_name|d) ] | @tsv' "$1" 2>/dev/null; }
jx_locations() { jq -r '# F:locations
    .location // empty' "$1" 2>/dev/null; }
jx_tech_tsv() { jq -r '# F:tech_tsv
    def d: if . == null or . == "" then "-" else . end;
    [(.url|d), (.status_code // 0 | tostring), (.webserver|d), (.cdn_name|d), (.cdn_type|d),
     (((.tech // []) | join(";"))|d), (.title|d), ((.favicon // empty | tostring)|d)] | @tsv' "$1" 2>/dev/null; }
jx_assets_http() { jq -r '# F:assets_http
    select(.status_code != null) | [(.input // .host), (.status_code|tostring), (.title // "-")] | @tsv' "$1" 2>/dev/null; }
jx_favicons() { jq -r '# F:favicons
    select(.favicon != null) | [(.input // .url), (.favicon|tostring), (.favicon_url // "-")] | @tsv' "$1" 2>/dev/null; }
jx_whatweb() { jq -r '# F:whatweb
    (if type == "array" then .[] else . end) | select(type == "object")
    | [(.target // "-"), (((.plugins // {}) | keys) | join(";"))] | @tsv' "$1" 2>/dev/null; }
# caminhos conhecidos: só entra o que NÃO é o comportamento "catch-all" do host
# (mesmo status e mesmo hash/tamanho de um caminho aleatório; redirects genéricos http->https ou "tudo redireciona")
# A junção é pelo HOST (scheme+authority extraído de .url), nunca por .input: o httpx grava em
# .input o alvo original, e dependendo da versão isso pode já incluir o -path usado (o aleatório na
# baseline, o da wordlist nos hits) — nesse caso as duas chamadas NUNCA compartilham o mesmo .input e
# o baseline vira sempre null, fazendo todo caminho (até os inexistentes) parecer "confirmado".
_JX_KNOWN='# F:known
    def nl: (. // "") | ascii_downcase | sub("^https?://"; "") | sub("/+$"; "");
    def redir: . >= 300 and . < 400;
    def auth: nl | split("/")[0];
    def host_key: (.url | nl | split("/")[0]);
    def sizediff($x; $y): if $x == 0 or $y == 0 then true else (($x - $y) | fabs) > (0.05 * ([$x, $y] | max)) end;
    ($b | map({key: host_key, value: .}) | from_entries) as $bl
    | select(.status_code != null)
    | ($bl[host_key] // null) as $z
    | select(
        if (.status_code | redir) then
            ((.location | nl) != (.url | nl)) and (($z == null) or (($z.status_code | redir) | not) or ((.location | auth) != ($z.location | auth)))
        else
            ($z == null) or (.status_code != $z.status_code)
            or (((.hash.body_sha256 // "x") != ($z.hash.body_sha256 // "none")) and sizediff((.content_length // 0); ($z.content_length // 0)))
        end)'
jx_known_urls() { jq -r --slurpfile b "$1" "$_JX_KNOWN | .url" "$2" 2>/dev/null; }
jx_known_status() { jq -r --slurpfile b "$1" "$_JX_KNOWN | \"\(.status_code)\t\(.content_type // \"-\")\t\(.url)\"" "$2" 2>/dev/null; }
