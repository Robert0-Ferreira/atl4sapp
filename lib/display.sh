#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/display.sh
#  Cores, logs, animação do planeta Atlas, banner estático fixo no topo,
#  --help, --version e --check.
# =============================================================================
[[ -n "${_ATL4SAPP_DISPLAY_LOADED:-}" ]] && return 0
_ATL4SAPP_DISPLAY_LOADED=1

QUIET=0; VERBOSE=0; COLOR=1; ANIM=0; SHOW_BANNER=1
LOG_FILE=""; APP_LOG=""; APP_TAG=""
BANNER_H=0; PINNED=0; PLANET_R=6

init_colors() {
    if [[ -t 1 && -z ${NO_COLOR:-} && ${COLOR:-1} == 1 ]]; then
        C_RST=$'\033[0m'; C_BLD=$'\033[1m'; C_DIM=$'\033[2m'
        C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
        C_BLU=$'\033[34m'; C_MAG=$'\033[35m'; C_CYN=$'\033[36m'
    else
        C_RST=""; C_BLD=""; C_DIM=""; C_RED=""; C_GRN=""; C_YEL=""; C_BLU=""; C_MAG=""; C_CYN=""
    fi
}
init_colors

# ----------------------------------------------------------------------------
# Logs (arquivo global + log da execução do app + terminal)
# ----------------------------------------------------------------------------
_logfile() {
    local ts; ts=$(date '+%F %T')
    [[ -n $LOG_FILE ]] && printf '%s [%s] %s%s\n' "$ts" "$1" "$APP_TAG" "$2" 2>/dev/null >>"$LOG_FILE"
    [[ -n $APP_LOG ]]  && printf '%s [%s] %s%s\n' "$ts" "$1" "$APP_TAG" "$2" 2>/dev/null >>"$APP_LOG"
    return 0
}
log_info()     { _logfile INFO  "$*"; (( QUIET )) || printf '%s[*]%s %s%s\n' "$C_BLU" "$C_RST" "${APP_TAG:+$APP_TAG }" "$*"; return 0; }
log_ok()       { _logfile OK    "$*"; (( QUIET )) || printf '%s[+]%s %s%s\n' "$C_GRN" "$C_RST" "${APP_TAG:+$APP_TAG }" "$*"; return 0; }
log_warn()     { _logfile WARN  "$*"; (( QUIET )) || printf '%s[!]%s %s%s\n' "$C_YEL" "$C_RST" "${APP_TAG:+$APP_TAG }" "$*" >&2; return 0; }
log_err()      { _logfile ERROR "$*"; printf '%s[x]%s %s%s\n' "$C_RED" "$C_RST" "${APP_TAG:+$APP_TAG }" "$*" >&2; return 0; }
log_progress() { _logfile STEP  "$*"; printf '%s[>]%s %s%s\n' "$C_CYN" "$C_RST" "${APP_TAG:+$APP_TAG }" "$*"; return 0; }
log_dbg()      { _logfile DEBUG "$*"; (( VERBOSE )) && printf '%s[~] %s%s%s\n' "$C_DIM" "${APP_TAG:+$APP_TAG }" "$*" "$C_RST"; return 0; }

# ----------------------------------------------------------------------------
# Planeta Atlas
# ----------------------------------------------------------------------------
builtin_planet() {
cat <<'EOF'
            .-""""-.
         .-"        "-.
       .'              '.
      /                  \
     |       ATL4SAPP     |
      \                  /
       '.              .'
         '-.______.-'
EOF
}

# Procura o arquivo oficial: ~/.atl4s/ (suíte) -> templates/ da instalação
planet_find() {   # <nome> -> caminho
    local n=$1 d
    for d in "${ATL4S_TEMPLATES:-}" "$HOME/.atl4s/templates" "$HOME/.atl4s" "$ATL4SAPP_HOME/templates"; do
        [[ -n $d && -f $d/$n && -r $d/$n && ! -L $d/$n ]] && { printf '%s\n' "$d/$n"; return 0; }
    done
    return 1
}

# Globo estático do banner: gerado por fórmula (simétrico), 21x9, centralizado em 47 colunas.
# Um planet.txt próprio em ~/.atl4s/templates (ou ATL4S_TEMPLATES) tem prioridade, se couber no terminal.
planet_static() {
    local f cols d; cols=$(tput cols 2>/dev/null || echo 80)
    for d in "${ATL4S_TEMPLATES:-}" "$HOME/.atl4s/templates" "$HOME/.atl4s"; do
        f="$d/planet.txt"
        if [[ -n $d && -f $f && -r $f && ! -L $f && $(wc -c <"$f") -lt 8192 ]] && \
           LC_ALL=C awk -v c="$cols" 'length>c{bad=1} END{exit bad}' "$f" 2>/dev/null; then cat -- "$f"; return 0; fi
    done
    PLANET_R=4 planet_frame 0.9 | sed 's/^/             /; s/[[:space:]]*$//'
}

# Quadro do globo girando (projeção ortográfica + textura procedural).
planet_frame() {   # $1 = deslocamento de longitude (rad)
    LC_ALL=C awk -v off="$1" -v R="$PLANET_R" 'BEGIN{
        for (y=-R; y<=R; y++) {
            line=""
            for (x=-2*R-2; x<=2*R+2; x++) {
                rx=x/(2*R+2); ry=y/(R+0.6); d=rx*rx+ry*ry
                if (d>1) { line=line " "; continue }
                z=sqrt(1-d); lon=atan2(rx,z)+off; lat=atan2(ry,sqrt(1-ry*ry))
                v=sin(2*lon+1)+cos(3*lat)*sin(3*lon-1)+0.6*sin(5*lon+4*lat)
                if (d>0.9) ch=":"; else if (v>0.55) ch="#"; else ch="."
                line=line ch
            }
            print line
        }
    }'
}

# Se templates/planet-frames.txt existir (quadros separados por ---FRAME---),
# ele é usado no lugar da animação procedural — cole ali o globo do ATL4SDNS.
planet_animate_custom() {
    local f line cur="" fr cols rows maxw=0 maxh=0 h
    local -a frames=()
    f=$(planet_find planet-frames.txt) || return 1
    [[ $(wc -c <"$f") -lt 524288 ]] || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line == '---FRAME---' ]]; then frames+=("$cur"); cur=""; else cur+="$line"$'\n'; fi
    done <"$f"
    [[ -n $cur ]] && frames+=("$cur")
    (( ${#frames[@]} )) || return 1
    cols=$(tput cols 2>/dev/null || echo 80); rows=$(tput lines 2>/dev/null || echo 24)
    for fr in "${frames[@]}"; do
        h=$(printf '%s' "$fr" | wc -l); (( h > maxh )) && maxh=$h
        line=$(printf '%s' "$fr" | LC_ALL=C awk '{ if (length>m) m=length } END{print m+0}'); (( line > maxw )) && maxw=$line
    done
    (( maxw <= cols && maxh + 1 <= rows )) || return 1   # não cabe: usa o procedural
    printf '\033[2J'
    for fr in "${frames[@]}"; do printf '\033[H%s%s%s' "$C_CYN" "$fr" "$C_RST"; sleep 0.06; done
    return 0
}

planet_animate() {
    [[ -t 1 ]] || return 0
    local rows; rows=$(tput lines 2>/dev/null || echo 24)
    (( rows >= 2 * PLANET_R + 8 )) || return 0
    printf '\033[?25l'
    if ! planet_animate_custom; then
        local k off frames=${ANIM_FRAMES:-30}
        printf '\033[2J'
        for ((k = 0; k < frames; k++)); do
            off=$(awk -v k="$k" 'BEGIN{printf "%.3f", k*0.28}')
            printf '\033[H%s' "$C_CYN"
            planet_frame "$off" | sed 's/^/      /'
            printf '%s\n   %sATL4SAPP%s — Atlas Application Discovery\n' "$C_RST" "$C_BLD" "$C_RST"
            sleep 0.045
        done
    fi
    printf '\033[?25h'
}

# Wordmark ATL4S (marca da suíte + tag do módulo), já centralizado em 47 colunas.
# Cor via ATL4S_COLOR (APP = 141). Somente caracteres de largura simples (sem emoji).
atl4s_wordmark() {
cat <<'WM'
    █████╗ ████████╗██╗     ██╗  ██╗███████╗
   ██╔══██╗╚══██╔══╝██║     ██║  ██║██╔════╝
   ███████║   ██║   ██║     ███████║███████╗
   ██╔══██║   ██║   ██║     ╚════██║╚════██║
   ██║  ██║   ██║   ███████╗     ██║███████║
   ╚═╝  ╚═╝   ╚═╝   ╚══════╝     ╚═╝╚══════╝

          S E C U R I T Y   S U I T E
        ─────────────  ◆  ─────────────

                A T L 4 S A P P
            App Discovery Framework
WM
}

# centraliza texto ASCII em 47 colunas
_center47() { local t=$1 p; p=$(( (47 - ${#t}) / 2 )); (( p < 0 )) && p=0; printf '%*s%s\n' "$p" '' "$t"; }

banner_print() {
    local art line n=0 wm wmn=0
    art=$(planet_static)
    printf '%s' "$C_CYN"
    while IFS= read -r line; do printf '%s\n' "$line"; n=$((n + 1)); done <<<"$art"
    printf '%s' "$C_RST"
    wm=$(atl4s_wordmark)
    [[ -n $C_BLD ]] && printf '\033[38;5;%sm' "${ATL4S_COLOR:-141}"
    while IFS= read -r line; do printf '%s\n' "$line"; wmn=$((wmn + 1)); done <<<"$wm"
    [[ -n $C_BLD ]] && printf '\033[0m'
    printf '\n%s%s%s\n' "$C_BLD" "$(_center47 "ATL4SAPP v$ATL4SAPP_VERSION | Atlas App Discovery")" "$C_RST"
    printf '%s%s%s\n\n' "$C_DIM" "$(_center47 "Discover . Classify . Organize . Document")" "$C_RST"
    BANNER_H=$((n + wmn + 4))
}

# Fixa o banner: região de rolagem começa abaixo dele.
pin_banner() {
    [[ -t 1 ]] || return 0
    local rows; rows=$(tput lines 2>/dev/null) || return 0
    (( rows > BANNER_H + 10 )) || return 0
    printf '\033[%d;%dr\033[%d;1H' $((BANNER_H + 1)) "$rows" $((BANNER_H + 1))
    PINNED=1
}

unpin_banner() {
    if (( PINNED )) && [[ -t 1 ]]; then
        local rows; rows=$(tput lines 2>/dev/null || echo 24)
        printf '\033[r\033[%d;1H\n' "$rows"
    fi
    PINNED=0
}

show_banner() {
    (( QUIET || ! SHOW_BANNER )) && return 0
    if [[ -t 1 ]]; then
        (( ANIM )) && planet_animate
        printf '\033[2J\033[H'
        banner_print
        pin_banner
    else
        banner_print
    fi
}

# ----------------------------------------------------------------------------
# Resumo final
# ----------------------------------------------------------------------------
print_final_summary() {
    local rf=$1 elapsed=$2
    [[ -s $rf ]] || { log_warn "Nenhum app processado."; return 0; }
    printf '\n%s== Resumo ATL4SAPP ==%s\n' "$C_BLD" "$C_RST"
    printf '%-44s %-8s %7s %6s %6s %6s %8s %8s\n' APP STATUS URLS API GQL JS NEW-URL TEMPO
    local app st urls api gql swg js files params nu na nj dur dir
    while IFS=$'\t' read -r app st urls api gql swg js files params nu na nj dur dir; do
        local col=$C_GRN; [[ $st != ok ]] && col=$C_YEL; [[ $st == failed ]] && col=$C_RED
        printf '%-44.44s %s%-8s%s %7s %6s %6s %6s %8s %8s\n' "$app" "$col" "$st" "$C_RST" "$urls" "$api" "$gql" "$js" "$nu" "$(human_dur "$dur")"
    done <"$rf"
    [[ -n ${PROJECT_NAME:-} ]] && printf '\nProjeto: %s (%s)\n' "$PROJECT_NAME" "$PROJECT_ROOT"
    printf 'Saídas em: %s\n' "$OUT_BASE/apps/"
    printf 'Log: %s\n' "$LOG_FILE"
    printf 'Tempo total: %s\n' "$(human_dur "$elapsed")"
}

# ----------------------------------------------------------------------------
# --help / --version / --check
# ----------------------------------------------------------------------------
show_help() {
cat <<EOF
ATL4SAPP v$ATL4SAPP_VERSION — Atlas Application Discovery (módulo 2 da suíte ATL4S)

USO
  atl4sapp init NOME                 cria um projeto (config/ inputs/ apps/ reports/ findings/)
  atl4sapp [run] [opções] [alvos]    pipeline completo
  atl4sapp crawl|assets|technologies|screenshots [opções]   etapa isolada
  atl4sapp report [--json --csv --html]                     reexporta relatórios
  atl4sapp sitemap [-u HOST] [--serve]                      (re)gera o mapa HTML do site e aplica edições

PROJETO (sem caminhos fixos; prioridade: 1 > 2 > 3 > 4 > 5)
      --project DIR|NOME    1) projeto explícito (DIR com atl4s.project)
      --workspace DIR       2) pasta que contém projetos (NOME = subpasta)
                            3) variável ATL4S_WORKSPACE   4) WORKSPACE= no config global
                            5) diretório atual (se houver atl4s.project)
      --legacy-root DIR     raiz de layout legado (all-alive.txt) — nunca assumida
      --where               mostra qual projeto/origem seria usado e sai
  -o, --output DIR          alias de --project

ENTRADA
  -u, --url HOST            host/URL alvo (repetível)
  -t, --targets ARQ         arquivo de alvos
  -c, --company NOME        nome do projeto/empresa (legado: lê all-alive.txt)
  (sem alvos: usa inputs/all-alive.txt do projeto)

PERFIS
  -p, --profile P           light | normal (padrão) | aggressive | deep
      --light --normal --aggressive --deep
      --global-rl N         orçamento global de requisições/s (dividido entre jobs)
      --global-threads N    orçamento global de threads

ESCOPO (obrigatório; nunca segue google/cloudflare/akamai/microsoft…)
      --parent-domain[=DOM] escopo = *.dominio-pai
      --scope-file ARQ      regras: *.dom, host exato, !exclusão, /regex/
      --scope-regex RE      regex ERE adicional de inclusão
      --scope-exclude RE    regex de exclusão (vence sempre)
      --no-default-scope    não gerar escopo padrão *.alvo
      --expand-scope[=MODO] off (padrão) | subdomain | parent
      --validate MODO       none | dns | http

FERRAMENTAS (args extras são ACRESCENTADOS aos do perfil)
      --katana "ARGS" --gau "ARGS" --waybackurls "ARGS" --hakrawler "ARGS"
      --xnlinkfinder "ARGS" --subjs "ARGS" --gowitness "ARGS" --httpx "ARGS" --whatweb "ARGS"
      --only a,b,c   --skip a,b,c   --no-screenshots   --no-probe   --no-uro
      --whatweb-on          liga o WhatWeb opcional     --no-favicon
      --no-reuse            etapas parciais não reaproveitam o último run
  -H, --header "K: V"       cabeçalho extra
      --threads N --rate-limit N --tool-timeout SEG --apps-parallel N

MODOS
  -v, --verbose   -q, --quiet   --dry-run
      --preserve            forense: manifesto SHA-256 + run somente-leitura
      --continuous          repete a cada continuous.interval (ex.: 6h)
      --interval DUR        intervalo (30s|15m|6h|1d)   --max-runs N
      --json --csv --html   exporta relatórios em reports/<ts>/
      --no-banner --no-color  (animação do planeta: só com --animation)

MAPA DO SITE (apps/<app>/sitemap/index.html — pastas, organograma e lista; editável)
      --no-sitemap          não gera o mapa           --sitemap-interval SEG  atualização ao vivo (padrão 5)
      sitemap --add URL [--note TXT] | --remove URL | --remove-tree PREFIXO   edita pela linha de comando
      sitemap --verify URL | --verify-new | --verify-all   valida se as URLs respondem e atualiza os .txt (alive/dead/unchecked)
      sitemap --serve       abre o mapa num servidor local (127.0.0.1) que salva as edições direto no projeto

MANUTENÇÃO
      --install-deps        instala katana gau waybackurls hakrawler xnlinkfinder subjs uro unfurl gowitness
      --update              atualiza dependências   -y/--yes  sem perguntas
      --check               dependências e status   --version  versões   -h, --help

EXEMPLOS
  atl4sapp init empresa --workspace ~/projetos
  atl4sapp --project ~/projetos/empresa --aggressive --html
  cd ~/projetos/empresa && atl4sapp -u portal.empresa.com --expand-scope=subdomain
  atl4sapp crawl -u app.empresa.com --deep
  atl4sapp --continuous --interval 6h --json
EOF
}

print_version() {
    printf 'ATL4SAPP v%s\n' "$ATL4SAPP_VERSION"
    resolve_tools 2>/dev/null
    local t v
    for t in "${TOOLS_DISCOVERY[@]}" "${TOOLS_AUX[@]}"; do
        if [[ -n ${TOOL_BIN[$t]:-} ]]; then v=$(tool_version "$t" "${TOOL_BIN[$t]}"); else v="não instalado"; fi
        printf '  %-14s %s\n' "$t" "$v"
    done
}

run_check() {
    local fail=0 miss_disc=0 t p v c f
    init_colors
    printf '%sATL4SAPP v%s — verificação de dependências%s\n\n' "$C_BLD" "$ATL4SAPP_VERSION" "$C_RST"
    printf '%-14s %-10s %-12s %s\n' FERRAMENTA TIPO VERSÃO CAMINHO
    for c in curl awk timeout sort comm sha256sum; do
        if p=$(command -v "$c" 2>/dev/null); then
            printf '%-14s %-10s %s%-12s%s %s\n' "$c" obrigatória "$C_GRN" OK "$C_RST" "$p"
        else
            printf '%-14s %-10s %s%-12s%s\n' "$c" obrigatória "$C_RED" AUSENTE "$C_RST"; fail=1
        fi
    done
    for c in jq flock pgrep; do
        if p=$(command -v "$c" 2>/dev/null); then
            printf '%-14s %-10s %s%-12s%s %s\n' "$c" recomendada "$C_GRN" OK "$C_RST" "$p"
        else
            printf '%-14s %-10s %s%-12s%s\n' "$c" recomendada "$C_YEL" AUSENTE "$C_RST"
        fi
    done
    resolve_tools 2>/dev/null
    for t in "${TOOLS_DISCOVERY[@]}" "${TOOLS_AUX[@]}"; do
        local kind=opcional
        case $t in katana|httpx) kind=essencial ;; gau|waybackurls|hakrawler|xnlinkfinder|subjs) kind=discovery ;; esac
        if [[ -n ${TOOL_BIN[$t]:-} ]]; then
            v=$(tool_version "$t" "${TOOL_BIN[$t]}")
            printf '%-14s %-10s %s%-12s%s %s\n' "$t" "$kind" "$C_GRN" "OK $v" "$C_RST" "${TOOL_BIN[$t]}"
        else
            local col=$C_YEL
            [[ $kind == essencial ]] && col=$C_RED
            printf '%-14s %-10s %s%-12s%s\n' "$t" "$kind" "$col" AUSENTE "$C_RST"
            [[ $kind == essencial ]] && fail=1
            [[ $kind == discovery ]] && miss_disc=$((miss_disc + 1))
        fi
    done
    printf '\n'
    printf 'bash: %s | home: %s\n' "$BASH_VERSION" "$ATL4SAPP_HOME"
    if f=$(planet_find planet.txt); then printf 'planet.txt: %s\n' "$f"; else printf 'planet.txt: embutido (fallback)\n'; fi
    if f=$(planet_find planet-frames.txt); then printf 'planet-frames.txt: %s\n' "$f"; else printf 'planet-frames.txt: animação procedural (fallback)\n'; fi
    (( fail )) && { printf '\n%sStatus: dependências essenciais ausentes.%s\n' "$C_RED" "$C_RST"; return 1; }
    printf '\n%sStatus: pronto.%s\n' "$C_GRN" "$C_RST"
    return 0
}
