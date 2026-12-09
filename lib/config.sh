#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/config.sh
#  Configuração em camadas, SEM `source` de arquivos de config:
#  os .conf são lidos linha a linha, com chaves em whitelist e valores
#  validados por regex (sem $, `, ;, |, &, <, >, aspas).
#
#  Ordem (o último vence):
#    defaults -> <install>/config/atl4sapp.conf -> ~/.atl4sapp/atl4sapp.conf
#    -> <projeto>/config/atl4sapp.conf -> <install>/config/<perfil>.conf
#    -> ~/.atl4sapp/<perfil>.conf -> <projeto>/config/<perfil>.conf -> flags da CLI
#  Chaves aceitam a forma pontuada em minúsculas: continuous.interval
# =============================================================================
[[ -n "${_ATL4SAPP_CONFIG_LOADED:-}" ]] && return 0
_ATL4SAPP_CONFIG_LOADED=1

declare -gA CUSTOM_ARGS=()
declare -ga HOSTS=()
declare -ga HEADERS=()

PROFILES_VALID=" light normal aggressive deep "

ALLOWED_CFG_KEYS=" DEFAULT_PROFILE WORKSPACE LEGACY_ROOT INPUT_FILE SCOPE_FILE LOG_DIR MAX_TOTAL_APPS
 MAX_INPUT_LINES MAX_TARGET_FILE_BYTES MAX_VALIDATE STATIC_EXT_EXCLUDE PROFILE_DESC THREADS RATE_LIMIT
 GLOBAL_RL GLOBAL_THREADS TOOL_TIMEOUT REDIRECTS CRAWL_DEPTH XN_DEPTH TOOL_PARALLEL APPS_PARALLEL
 ENABLE_KATANA ENABLE_GAU ENABLE_WAYBACKURLS ENABLE_HAKRAWLER ENABLE_XNLINKFINDER ENABLE_SUBJS
 ENABLE_GOWITNESS ENABLE_URO ENABLE_UNFURL ENABLE_WHATWEB FAVICON SOURCES_STATS KATANA_ARGS GAU_ARGS
 WAYBACKURLS_ARGS HAKRAWLER_ARGS XNLINKFINDER_ARGS SUBJS_ARGS GOWITNESS_ARGS HTTPX_ARGS WHATWEB_ARGS
 WHATWEB_MAX_URLS ENABLE_SITEMAP SITEMAP_LIVE SITEMAP_INTERVAL SITEMAP_MAX_URLS SITEMAP_CHECK_TIMEOUT SITEMAP_CHECK_MAX SITEMAP_CHECK_BOTH PROBE_BOTH_SCHEMES TRIAGE JS_MINE JS_MINE_MAX JS_MINE_PROBE_MAX PROBE_KNOWN PROBE_CONTENT CONTENT_WORDLIST CONTENT_WORDLIST_EXTRA CONTENT_WORDLIST_DIR CONTENT_WORDLIST_MAX CONTENT_WORDLIST_AUTO EXT_PERMUTE EXT_PERMUTE_LIST TECH_WORDLIST KATANA_HEADLESS SUBJS_MAX_URLS SCREENSHOT_MAX MAX_EXPAND_ROUNDS ASSET_VALIDATION
 GAU_PROVIDERS CONTINUOUS_INTERVAL CONTINUOUS_MAX_RUNS EXPORT_FORMATS "

set_defaults() {
    DEFAULT_PROFILE=normal
    WORKSPACE=""
    LEGACY_ROOT=""
    INPUT_FILE="all-alive.txt"
    SCOPE_FILE=""
    LOG_DIR="$HOME/.atl4sapp/logs"
    MAX_TOTAL_APPS=200
    MAX_INPUT_LINES=5000
    MAX_TARGET_FILE_BYTES=5242880
    MAX_VALIDATE=300
    STATIC_EXT_EXCLUDE="png,jpg,jpeg,gif,svg,ico,css,woff,woff2,ttf,eot,otf,mp3,mp4,avi,webm,webp,bmp"

    PROFILE_DESC="normal"
    THREADS=10
    RATE_LIMIT=0
    GLOBAL_RL=0
    GLOBAL_THREADS=0
    TOOL_TIMEOUT=900
    REDIRECTS=3
    CRAWL_DEPTH=3
    XN_DEPTH=2
    TOOL_PARALLEL=4
    APPS_PARALLEL=1
    ENABLE_KATANA=1 ENABLE_GAU=1 ENABLE_WAYBACKURLS=1 ENABLE_HAKRAWLER=1
    ENABLE_XNLINKFINDER=1 ENABLE_SUBJS=1 ENABLE_GOWITNESS=1 ENABLE_URO=1 ENABLE_UNFURL=1
    ENABLE_WHATWEB=0 FAVICON=1 SOURCES_STATS=1 WHATWEB_ARGS="" WHATWEB_MAX_URLS=25
    CONTINUOUS_INTERVAL=6h CONTINUOUS_MAX_RUNS=0 EXPORT_FORMATS=""
    ENABLE_SITEMAP=1 SITEMAP_LIVE=1 SITEMAP_INTERVAL=5 SITEMAP_MAX_URLS=100000 SITEMAP_CHECK_TIMEOUT=10 SITEMAP_CHECK_MAX=5000 SITEMAP_CHECK_BOTH=1 PROBE_BOTH_SCHEMES=1 TRIAGE=1 JS_MINE=1 JS_MINE_MAX=40 JS_MINE_PROBE_MAX=300
    KATANA_ARGS="" GAU_ARGS="" WAYBACKURLS_ARGS="" HAKRAWLER_ARGS=""
    XNLINKFINDER_ARGS="" SUBJS_ARGS="" GOWITNESS_ARGS="" HTTPX_ARGS=""
    PROBE_KNOWN=1
    PROBE_CONTENT=1
    CONTENT_WORDLIST="$ATL4SAPP_HOME/wordlists/content-pt-br.txt"
    CONTENT_WORDLIST_EXTRA=""
    CONTENT_WORDLIST_DIR=""
    CONTENT_WORDLIST_MAX=400
    CONTENT_WORDLIST_AUTO=1
    EXT_PERMUTE=0
    EXT_PERMUTE_LIST="php,json,xml,js,bak,zip,sql,env,config,txt,log"
    TECH_WORDLIST=1
    KATANA_HEADLESS=0
    SUBJS_MAX_URLS=200
    SCREENSHOT_MAX=25
    MAX_EXPAND_ROUNDS=1
    ASSET_VALIDATION=http
    GAU_PROVIDERS="wayback,commoncrawl,otx,urlscan"
}

# load_conf_file <arquivo> : parser seguro
load_conf_file() {
    local file=$1 line key val lineno=0
    local re_val='^[A-Za-z0-9 ._,:/=@%+*~-]*$'
    [[ -f $file && -r $file ]] || return 0
    while IFS= read -r line || [[ -n $line ]]; do
        lineno=$((lineno + 1))
        line=${line%$'\r'}
        [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
        if [[ $line =~ ^[[:space:]]*([A-Za-z][A-Za-z0-9_.]*)=(.*)$ ]]; then
            key=${BASH_REMATCH[1]^^}
            key=${key//./_}
            val=${BASH_REMATCH[2]}
            val=${val#"${val%%[![:space:]]*}"}
            val=${val%"${val##*[![:space:]]}"}
            if [[ $val == \"*\" && ${#val} -ge 2 ]]; then val=${val:1:${#val}-2}; fi
            if [[ " ${ALLOWED_CFG_KEYS//$'\n'/ } " != *" $key "* ]]; then
                log_warn "$file:$lineno: chave desconhecida ignorada: $key"; continue
            fi
            if ! [[ $val =~ $re_val ]]; then
                log_warn "$file:$lineno: valor com caracteres inválidos ignorado ($key)"; continue
            fi
            [[ $val == "~"* ]] && val="$HOME${val:1}"
            printf -v "$key" '%s' "$val"
        else
            log_warn "$file:$lineno: linha inválida ignorada"
        fi
    done <"$file"
    return 0
}

is_valid_profile() { [[ $PROFILES_VALID == *" $1 "* ]]; }

load_global_config() {
    load_conf_file "$ATL4SAPP_HOME/config/atl4sapp.conf"
    load_conf_file "$HOME/.atl4sapp/atl4sapp.conf"
}

load_project_config() {
    [[ -n ${1:-} && -d $1/config && ! -L $1/config ]] && load_conf_file "$1/config/atl4sapp.conf"
    return 0
}

load_profile_config() {   # <perfil> [raiz do projeto]
    local p=$1
    is_valid_profile "$p" || die "Perfil inválido: '$p' (use: light, normal, aggressive, deep)"
    load_conf_file "$ATL4SAPP_HOME/config/$p.conf"
    load_conf_file "$HOME/.atl4sapp/$p.conf"
    [[ -n ${2:-} && -d $2/config && ! -L $2/config ]] && load_conf_file "$2/config/$p.conf"
    return 0
}

is_uint() { [[ ${1:-} =~ ^[0-9]{1,9}$ ]]; }

# Aplica flags da CLI por cima do perfil e valida tudo que é numérico.
apply_cli_overrides() {
    [[ -n ${CLI_THREADS:-} ]]    && THREADS=$CLI_THREADS
    [[ -n ${CLI_RATE:-} ]]       && RATE_LIMIT=$CLI_RATE
    [[ -n ${CLI_TIMEOUT:-} ]]    && TOOL_TIMEOUT=$CLI_TIMEOUT
    [[ -n ${CLI_APPS_PAR:-} ]]   && APPS_PARALLEL=$CLI_APPS_PAR
    [[ -n ${CLI_VALIDATE:-} ]]   && ASSET_VALIDATION=$CLI_VALIDATE
    [[ -n ${CLI_GLOBAL_RL:-} ]]  && GLOBAL_RL=$CLI_GLOBAL_RL
    [[ -n ${CLI_GLOBAL_THR:-} ]] && GLOBAL_THREADS=$CLI_GLOBAL_THR
    [[ -n ${CLI_INTERVAL:-} ]]   && CONTINUOUS_INTERVAL=$CLI_INTERVAL
    [[ -n ${CLI_MAX_RUNS:-} ]]   && CONTINUOUS_MAX_RUNS=$CLI_MAX_RUNS
    (( CLI_WHATWEB ))            && ENABLE_WHATWEB=1
    (( NO_FAVICON ))             && FAVICON=0
    (( NO_PROBE ))               && PROBE_KNOWN=0
    (( NO_SITEMAP ))             && ENABLE_SITEMAP=0
    (( NO_TRIAGE ))              && TRIAGE=0
    (( NO_JSMINE ))              && JS_MINE=0
    (( NO_WORDLIST ))            && PROBE_CONTENT=0
    [[ -n ${CLI_WORDLIST:-} ]]   && CONTENT_WORDLIST_EXTRA=$CLI_WORDLIST
    [[ -n ${CLI_SM_INTERVAL:-} ]] && SITEMAP_INTERVAL=$CLI_SM_INTERVAL
    (( NO_SCREENSHOTS ))         && ENABLE_GOWITNESS=0
    (( NO_URO ))                 && ENABLE_URO=0

    local k
    for k in GLOBAL_RL GLOBAL_THREADS CONTINUOUS_MAX_RUNS WHATWEB_MAX_URLS FAVICON SOURCES_STATS ENABLE_WHATWEB THREADS RATE_LIMIT TOOL_TIMEOUT REDIRECTS CRAWL_DEPTH XN_DEPTH TOOL_PARALLEL APPS_PARALLEL \
             MAX_TOTAL_APPS MAX_INPUT_LINES MAX_TARGET_FILE_BYTES MAX_VALIDATE SUBJS_MAX_URLS \
             SCREENSHOT_MAX MAX_EXPAND_ROUNDS PROBE_KNOWN PROBE_CONTENT CONTENT_WORDLIST_MAX CONTENT_WORDLIST_AUTO EXT_PERMUTE TECH_WORDLIST KATANA_HEADLESS ENABLE_SITEMAP SITEMAP_LIVE SITEMAP_INTERVAL SITEMAP_MAX_URLS SITEMAP_CHECK_TIMEOUT SITEMAP_CHECK_MAX SITEMAP_CHECK_BOTH PROBE_BOTH_SCHEMES TRIAGE JS_MINE JS_MINE_MAX JS_MINE_PROBE_MAX; do
        is_uint "${!k}" || die "Configuração inválida: $k='${!k}' (esperado inteiro >= 0)"
    done
    (( SITEMAP_INTERVAL >= 1 && SITEMAP_INTERVAL <= 3600 )) || die "SITEMAP_INTERVAL deve estar entre 1 e 3600"
    (( SITEMAP_CHECK_TIMEOUT >= 1 && SITEMAP_CHECK_TIMEOUT <= 120 )) || die "SITEMAP_CHECK_TIMEOUT deve estar entre 1 e 120"
    (( SITEMAP_MAX_URLS >= 100 && SITEMAP_MAX_URLS <= 1000000 )) || die "SITEMAP_MAX_URLS deve estar entre 100 e 1000000"
    (( THREADS >= 1 && THREADS <= 500 ))   || die "THREADS deve estar entre 1 e 500"
    (( TOOL_TIMEOUT >= 10 ))               || die "TOOL_TIMEOUT deve ser >= 10"
    (( APPS_PARALLEL >= 1 && APPS_PARALLEL <= 16 )) || die "APPS_PARALLEL deve estar entre 1 e 16"
    (( TOOL_PARALLEL >= 1 && TOOL_PARALLEL <= 16 )) || die "TOOL_PARALLEL deve estar entre 1 e 16"
    [[ $ASSET_VALIDATION =~ ^(none|dns|http)$ ]]    || die "ASSET_VALIDATION inválido (none|dns|http)"
    [[ $EXPAND_SCOPE =~ ^(off|subdomain|parent)$ ]] || die "--expand-scope inválido (off|subdomain|parent)"

    CONTINUOUS_SECONDS=$(parse_duration "$CONTINUOUS_INTERVAL") || die "continuous.interval inválido: '$CONTINUOUS_INTERVAL' (ex.: 30m, 6h, 1d)"
    (( CONTINUOUS_SECONDS >= 60 )) || die "continuous.interval mínimo: 60s"

    # Orçamento GLOBAL dividido entre apps e ferramentas concorrentes
    local share=$(( APPS_PARALLEL * TOOL_PARALLEL ))
    if (( GLOBAL_THREADS > 0 )); then
        local per=$(( GLOBAL_THREADS / share )); (( per < 1 )) && per=1
        (( THREADS > per )) && THREADS=$per
    fi
    if (( GLOBAL_RL > 0 )); then
        local perrl=$(( GLOBAL_RL / share )); (( perrl < 1 )) && perrl=1
        if (( RATE_LIMIT == 0 || RATE_LIMIT > perrl )); then RATE_LIMIT=$perrl; fi
    fi

    # Seleção de ferramentas
    local t
    for t in "${TOOLS_DISCOVERY[@]}" gowitness whatweb; do
        local ev="ENABLE_${t^^}"
        TOOL_ON[$t]=${!ev}
    done
    TOOL_ON[httpx]=1; TOOL_ON[dnsx]=1
    TOOL_ON[uro]=$ENABLE_URO; TOOL_ON[unfurl]=$ENABLE_UNFURL
    local -a _sel=()
    if [[ -n ${ONLY_TOOLS:-} ]]; then
        for t in "${TOOLS_DISCOVERY[@]}"; do TOOL_ON[$t]=0; done
        IFS=',' read -r -a _sel <<<"$ONLY_TOOLS"
        for t in "${_sel[@]}"; do
            [[ " ${TOOLS_DISCOVERY[*]} " == *" $t "* ]] || die "--only: ferramenta desconhecida '$t'"
            TOOL_ON[$t]=1
        done
    fi
    if [[ -n ${SKIP_TOOLS:-} ]]; then
        IFS=',' read -r -a _sel <<<"$SKIP_TOOLS"
        for t in "${_sel[@]}"; do
            [[ " ${TOOLS_DISCOVERY[*]} ${TOOLS_AUX[*]} " == *" $t "* ]] || die "--skip: ferramenta desconhecida '$t'"
            TOOL_ON[$t]=0
        done
    fi
    for t in "${!CUSTOM_ARGS[@]}"; do
        local -a _a=()
        read -r -a _a <<<"${CUSTOM_ARGS[$t]}"
        validate_custom_args "$t" "${_a[@]}" || exit 1
    done
    return 0
}
