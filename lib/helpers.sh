#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/helpers.sh
#  Utilidades gerais: validação de entradas, controle de processos, traps,
#  localização de ferramentas externas e execução segura de subprocessos.
# =============================================================================
[[ -n "${_ATL4SAPP_HELPERS_LOADED:-}" ]] && return 0
_ATL4SAPP_HELPERS_LOADED=1

ATL4SAPP_VERSION="1.11.0"

declare -ga _CHILD_PIDS=()
declare -ga _STAGE_PIDS=()
declare -ga _TMP_DIRS=()
declare -gA TOOL_BIN=()
declare -gA TOOL_ON=()
declare -ga TA=()
INTERRUPTED=0
PRESERVE=0
TMP_ROOT=""

TOOLS_DISCOVERY=(katana gau waybackurls hakrawler xnlinkfinder subjs)
TOOLS_AUX=(httpx uro unfurl dnsx gowitness whatweb)

# ----------------------------------------------------------------------------
# Básicos
# ----------------------------------------------------------------------------
have()        { command -v -- "$1" >/dev/null 2>&1; }
ts_run()      { date '+%Y-%m-%d_%H-%M-%S'; }
ts_log()      { date '+%Y-%m-%d-%H-%M-%S'; }
iso_now()     { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
sortu()       { LC_ALL=C sort -u "$@"; }
human_dur()   { local s=${1:-0}; printf '%dm%02ds' $((s / 60)) $((s % 60)); }
count_lines() { if [[ -f ${1:-} ]]; then wc -l <"$1" | tr -d '[:space:]'; else printf '0'; fi; }

die() { log_err "$*"; exit 1; }

# ----------------------------------------------------------------------------
# Validação de entradas
# ----------------------------------------------------------------------------
is_ipv4() { [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }

is_valid_host() {
    local h=$1
    (( ${#h} >= 3 && ${#h} <= 253 )) || return 1
    [[ $h =~ ^[a-z0-9]([a-z0-9_-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9_-]{0,61}[a-z0-9])?)+$ ]]
}

is_valid_company() {
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] && [[ $1 != *..* ]]
}

# parse_target_token <token> -> "host|base|port"  (falha se inválido)
parse_target_token() {
    local t=$1 scheme="" auth host port="" base=""
    t=${t#"${t%%[![:space:]]*}"}
    t=${t%"${t##*[![:space:]]}"}
    [[ -n $t && ${#t} -le 2048 ]] || return 1
    [[ $t =~ [[:cntrl:]] ]] && return 1
    if [[ $t =~ ^([A-Za-z][A-Za-z0-9+.-]*)://(.*)$ ]]; then
        scheme=${BASH_REMATCH[1],,}
        t=${BASH_REMATCH[2]}
        [[ $scheme == http || $scheme == https ]] || return 1
    fi
    auth=${t%%[/?#]*}
    auth=${auth##*@}
    auth=${auth,,}
    auth=${auth%.}
    if [[ $auth =~ ^([^:]+):([0-9]{1,5})$ ]]; then
        host=${BASH_REMATCH[1]}
        port=${BASH_REMATCH[2]}
    elif [[ $auth == *:* ]]; then
        return 1
    else
        host=$auth
    fi
    is_valid_host "$host" || return 1
    if [[ -n $port ]]; then
        (( 10#$port >= 1 && 10#$port <= 65535 )) || return 1
        port=$((10#$port))
    fi
    if [[ -n $scheme ]]; then
        [[ $scheme == http && $port == 80 ]] && port=""
        [[ $scheme == https && $port == 443 ]] && port=""
        base="$scheme://$host${port:+:$port}"
    fi
    printf '%s|%s|%s\n' "$host" "$base" "$port"
}

# Flags que nunca podem ser repassadas por --<ferramenta> (quebrariam escopo
# ou o contrato de saída).
validate_custom_args() {   # <tool> args...
    local tool=$1 a deny d; shift
    case $tool in
        katana) deny="-cs -crawl-scope -cos -crawl-out-scope -fs -field-scope -ns -no-scope -o -output -sr -store-response -srd -store-response-dir -sf -store-field -sfd -store-field-dir -list -u -url" ;;
        httpx)  deny="-o -output -l -list -u -target -sr -store-response -srd -store-response-dir -json" ;;
        whatweb) deny="--log-json --log-xml --log-brief --log-verbose --log-errors --log-sql --log-mongo --log-elastic -o --input-file -i" ;;
        *)      deny="-o -output --output --o --out -i -l -list" ;;
    esac
    for a in "$@"; do
        if [[ $a =~ [[:cntrl:]] ]]; then
            log_err "Argumento inválido (caracteres de controle) em --$tool"; return 1
        fi
        for d in $deny; do
            if [[ ${a%%=*} == "$d" ]]; then
                log_err "Flag '$d' não é permitida em --$tool (controlada pelo ATL4SAPP)"; return 1
            fi
        done
    done
    return 0
}

# split_args <string>  -> preenche TA[] (sem eval, sem globbing)
split_args() { TA=(); local -a _x=(); read -r -a _x <<<"${1:-}"; TA=("${_x[@]}"); }

# ----------------------------------------------------------------------------
# Diretórios seguros
# ----------------------------------------------------------------------------
safe_mkdir() {
    local d=$1
    if [[ -L $d ]]; then log_err "Recusando symlink em diretório de saída: $d"; return 1; fi
    [[ -d $d ]] || mkdir -m 750 -- "$d" 2>/dev/null || [[ -d $d ]] || { log_err "Falha ao criar: $d"; return 1; }
    [[ -d $d && ! -L $d ]]
}

make_tmp_dir() {
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/atl4sapp.XXXXXXXX") || return 1
    chmod 700 "$d"
    _TMP_DIRS+=("$d")
    printf '%s\n' "$d"
}

cleanup_tmp() {
    (( PRESERVE )) && return 0
    local d
    for d in "${_TMP_DIRS[@]:-}"; do
        [[ -n $d && $d == */atl4sapp.* && -d $d && ! -L $d ]] && rm -rf -- "$d"
    done
    return 0
}

# ----------------------------------------------------------------------------
# Controle de processos
# ----------------------------------------------------------------------------
register_child() { _CHILD_PIDS+=("$1"); }

kill_tree() {
    local pid=$1 sig=${2:-TERM} c
    for c in $(pgrep -P "$pid" 2>/dev/null); do kill_tree "$c" "$sig"; done
    kill "-$sig" "$pid" 2>/dev/null || true
}

terminate_children() {
    local p j
    for p in "${_CHILD_PIDS[@]:-}"; do [[ -n $p ]] && kill_tree "$p" TERM; done
    for j in $(jobs -p 2>/dev/null); do kill_tree "$j" TERM; done
    sleep 0.6
    for p in "${_CHILD_PIDS[@]:-}"; do
        [[ -n $p ]] && kill -0 "$p" 2>/dev/null && kill_tree "$p" KILL
    done
    return 0
}

# Semáforo de jobs em background
job_slot_wait() {
    local max=${1:-1}
    (( max < 1 )) && max=1
    while (( $(jobs -rp | wc -l) >= max )); do wait -n 2>/dev/null || true; done
}

wait_stage() {
    local p
    for p in "${_STAGE_PIDS[@]:-}"; do [[ -n $p ]] && wait "$p" 2>/dev/null; done
    _STAGE_PIDS=()
    return 0
}

# ----------------------------------------------------------------------------
# Ferramentas externas
# ----------------------------------------------------------------------------
find_tool() {   # find_tool nome [alternativas...]
    local n p d
    for n in "$@"; do
        if p=$(command -v -- "$n" 2>/dev/null) && [[ -n $p && -x $p && -f $p ]]; then
            printf '%s\n' "$p"; return 0
        fi
        for d in "${GOBIN:-}" "${GOPATH:-$HOME/go}/bin" "$HOME/go/bin" "$HOME/.local/bin" "/usr/local/go/bin"; do
            [[ -n $d ]] || continue
            if [[ -f "$d/$n" && -x "$d/$n" ]]; then printf '%s\n' "$d/$n"; return 0; fi
        done
    done
    return 1
}

is_pd_httpx() { timeout 8 "$1" -version 2>&1 </dev/null | grep -qi 'projectdiscovery'; }

resolve_tools() {
    local t p
    for t in "${TOOLS_DISCOVERY[@]}" "${TOOLS_AUX[@]}"; do
        p=""
        case $t in
            xnlinkfinder) p=$(find_tool xnLinkFinder xnlinkfinder) || p="" ;;
            httpx)
                p=$(find_tool httpx) || p=""
                if [[ -n $p ]] && ! is_pd_httpx "$p"; then
                    if [[ -x $HOME/go/bin/httpx ]] && is_pd_httpx "$HOME/go/bin/httpx"; then
                        p="$HOME/go/bin/httpx"
                    else
                        log_warn "'httpx' no PATH não é o do ProjectDiscovery — ignorando ($p)"
                        p=""
                    fi
                fi ;;
            *) p=$(find_tool "$t") || p="" ;;
        esac
        TOOL_BIN[$t]=$p
    done
}

# tool_version <nome> <binário> -> imprime versão (ou n/d)
tool_version() {
    local name=$1 bin=$2 out="" v="" f
    local -a flags=(-version --version -V version)
    [[ $name == gowitness ]] && flags=(version --version)
    for f in "${flags[@]}"; do
        out=$(timeout 6 "$bin" "$f" 2>&1 </dev/null | head -n 12) || true
        v=$(grep -iE 'version|^v?[0-9]+\.[0-9]+' <<<"$out" | grep -Eo 'v?[0-9]+\.[0-9]+(\.[0-9]+)*' | head -n1)
        [[ -n $v ]] && { printf '%s\n' "$v"; return 0; }
    done
    if have go; then
        v=$(go version -m "$bin" 2>/dev/null | awk '$1=="mod"{print $3; exit}')
        [[ -n $v ]] && { printf '%s\n' "$v"; return 0; }
    fi
    if have python3 && [[ $name == uro || $name == xnlinkfinder ]]; then
        v=$(python3 -m pip show "$( [[ $name == uro ]] && echo uro || echo xnLinkFinder )" 2>/dev/null | awk '/^Version:/{print $2}')
        [[ -n $v ]] && { printf '%s\n' "$v"; return 0; }
    fi
    printf 'n/d\n'
}

# tool_ready <nome> : tool habilitada + instalada? registra status se não.
tool_ready() {
    local n=$1
    if [[ ${TOOL_ON[$n]:-0} != 1 ]]; then tool_status "$n" disabled 0 0; return 1; fi
    if [[ -z ${TOOL_BIN[$n]:-} ]]; then
        log_warn "$n não instalado — etapa ignorada (veja: atl4sapp --check)"
        tool_status "$n" missing 0 0; return 1
    fi
    return 0
}

tool_ready_active() {
    if ! tool_ready "$1"; then return 1; fi
    if (( ! APP_ALIVE )); then tool_status "$1" skipped-no-http 0 0; return 1; fi
    if (( ${APP_TRIAGED:-0} )); then case $1 in katana|hakrawler|xnlinkfinder|subjs|whatweb) tool_status "$1" skipped-triage 0 0; return 1 ;; esac; fi
    return 0
}

# tool_args <nome> -> TA[] = args do perfil + args customizados (CLI)
tool_args() {
    local n=$1 v="${1^^}_ARGS" _ca
    split_args "${!v:-}"
    if [[ -n ${CUSTOM_ARGS[$n]:-} ]]; then
        local -a _x=()
        read -r -a _x <<<"${CUSTOM_ARGS[$n]}"
        TA+=("${_x[@]}")
    fi
    return 0
}

tool_status() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "${3:-0}" "${4:-0}" >>"${STATUS_FILE:-/dev/null}"; }

# run_tool <nome> <saida> <stdin|""> -- cmd args...
# - sem eval; timeout com kill-after; stderr isolado por ferramenta;
# - falha de uma ferramenta NUNCA derruba a execução.
run_tool() {
    local name=$1 out=$2 input=$3
    shift 4
    local errf="$LOGS_DIR/$name.stderr" start=$SECONDS rc=0 status n dur
    printf '%s\t%s\n' "$name" "$(printf '%q ' "$@")" >>"$RUN_DIR/commands.txt"
    if (( DRY_RUN )); then
        log_info "[dry-run] $name: $(printf '%q ' "$@")"
        tool_status "$name" dry-run 0 0
        return 0
    fi
    log_dbg "cmd[$name]: $(printf '%q ' "$@")"
    if [[ -n $input ]]; then
        timeout --kill-after=15 "$TOOL_TIMEOUT" "$@" <<<"$input" >"$out" 2>"$errf" || rc=$?
    else
        timeout --kill-after=15 "$TOOL_TIMEOUT" "$@" </dev/null >"$out" 2>"$errf" || rc=$?
    fi
    dur=$((SECONDS - start))
    n=$(count_lines "$out")
    case $rc in
        0)       status=ok ;;
        124|137) status=timeout ;;
        *)       status=failed ;;
    esac
    case $status in
        ok)      log_ok "$name: $n linhas em $(human_dur "$dur")" ;;
        timeout) log_warn "$name: timeout após $(human_dur "$dur") (resultado parcial: $n linhas)" ;;
        failed)  [[ -s $errf ]] || printf 'rc=%s (a ferramenta não escreveu mensagem de erro)\ncomando: %s\n' "$rc" "$(printf '%q ' "$@")" >"$errf"
                 log_err  "$name: falhou (rc=$rc) — seguindo com as demais ferramentas (logs/$name.stderr)"
                 tail -n 3 "$errf" 2>/dev/null | cut -c1-300 | sed 's/^/      /' >&2 ;;
    esac
    [[ -s $errf ]] || (( VERBOSE )) || rm -f -- "$errf"
    LAST_TOOL_STATUS=$status
    tool_status "$name" "$status" "$dur" "$n"
    return 0
}

# launch <nome> <saida> <stdin> -- cmd...   (background controlado)
launch() {
    job_slot_wait "${TOOL_PARALLEL:-4}"
    run_tool "$@" &
    _STAGE_PIDS+=("$!")
    register_child "$!"
}

# ----------------------------------------------------------------------------
# v1.1 — utilidades adicionais
# ----------------------------------------------------------------------------
rand_hex() { od -An -N"${1:-6}" -tx1 /dev/urandom | tr -d ' \n'; }

parse_duration() {   # 30s|15m|6h|1d|900 -> segundos
    local v=${1,,} n u
    if [[ $v =~ ^([0-9]{1,9})([smhd]?)$ ]]; then
        n=${BASH_REMATCH[1]}; u=${BASH_REMATCH[2]:-s}
        case $u in s) echo "$n" ;; m) echo $((n * 60)) ;; h) echo $((n * 3600)) ;; d) echo $((n * 86400)) ;; esac
        return 0
    fi
    return 1
}

safe_append() {   # stdin -> <arquivo>; nunca escreve através de symlink
    local f=$1
    if [[ -L $f ]]; then log_err "Recusando escrita via symlink: $f"; return 1; fi
    cat >>"$f"
}

safe_write_new() {   # stdin -> <arquivo>; falha se já existe
    local f=$1
    if [[ -e $f || -L $f ]]; then log_err "Recusando sobrescrever: $f"; return 1; fi
    cat >"$f"
}

is_valid_project_name() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,63}$ && $1 != *..* ]]; }

validate_regex() {
    local re=$1 ok='^[]A-Za-z0-9_.*+?()|[\\^$:,/@%~=-]+$'
    (( ${#re} >= 1 && ${#re} <= 256 )) || return 1
    [[ $re =~ $ok ]] || return 1
    printf 'x\n' | grep -E -e "$re" >/dev/null 2>&1
    [[ $? -le 1 ]]
}

ver_ge() {
    [[ $1 == "$2" ]] && return 0
    [[ $(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1) == "$2" ]]
}
