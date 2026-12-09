#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/project.sh
#  Workspace agnóstico: a suíte trabalha com PROJETOS, nunca com caminhos fixos.
#
#  Prioridade de resolução da raiz do projeto:
#    1. --project DIR            raiz do projeto, exatamente
#    2. --workspace DIR <nome>   DIR/<nome>
#    3. $ATL4S_WORKSPACE <nome>  idem
#    4. WORKSPACE (configuração global/usuário) <nome>
#    5. diretório atual          atl4s.project (cwd/ancestrais) ou ./<nome>
#
#  Layout: atl4s.project config/ inputs/ apps/ reports/ findings/ history/
#  Layouts legados (sem atl4s.project, com all-alive.txt e/ou apps/) são
#  reconhecidos e funcionam; nunca são assumidos nem procurados sem LEGACY_ROOT.
# =============================================================================
[[ -n "${_ATL4SAPP_PROJECT_LOADED:-}" ]] && return 0
_ATL4SAPP_PROJECT_LOADED=1

PROJECT_MARKER="atl4s.project"; PROJECT_SCHEMA=1
PROJECT_ROOT=""; PROJECT_NAME=""; PROJECT_SRC=""; PROJECT_LEGACY=0
CLI_PROJECT=""; CLI_WORKSPACE=""; CLI_LEGACY_ROOT=""; OUT_BASE=""

_forbidden_root() {
    case $1 in
        /|/bin|/boot|/dev|/etc|/lib|/lib64|/proc|/root|/run|/sbin|/sys|/usr|/var|/opt|/home|/tmp|"$HOME") return 0 ;;
    esac
    return 1
}

_canon_path() {
    local p=$1
    [[ $p == "~" || $p == "~/"* ]] && p="$HOME${p:1}"
    [[ -n $p && ! $p =~ [[:cntrl:]] ]] || return 1
    realpath -m -- "$p" 2>/dev/null
}

find_project_marker() {
    local d=$PWD n=0
    while (( n < 8 )); do
        if [[ -f $d/$PROJECT_MARKER && ! -L $d/$PROJECT_MARKER ]]; then printf '%s\n' "$d"; return 0; fi
        [[ $d == / ]] && break
        d=$(dirname -- "$d"); n=$((n + 1))
    done
    return 1
}

# Formato do marcador (compartilhado com o ATL4SDNS): PROJECT_SCHEMA= PROJECT_NAME= PROJECT_CREATED= PROJECT_CREATED_BY=
# Também lê o formato antigo do ATL4SAPP (schema= name= created= tool=). Chaves minúsculas são equivalentes.
marker_get() {   # <arquivo> <chave>  — parser seguro key=value
    local line k want=${2,,}
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^([A-Za-z_]+)=([A-Za-z0-9._:@\ /+-]*)$ ]]; then
            k=${BASH_REMATCH[1],,}; k=${k#project_}
            [[ $k == "$want" ]] && { printf '%s\n' "${BASH_REMATCH[2]}"; return 0; }
        fi
    done <"$1"
    return 1
}

is_legacy_layout() { [[ -d $1 && ! -f $1/$PROJECT_MARKER && ( -f $1/all-alive.txt || -d $1/apps ) ]]; }

derive_project_name() {   # <arquivo host|base|port>
    local label="" h l uniq=1
    [[ -s ${1:-} ]] || { printf '_adhoc\n'; return; }
    while IFS='|' read -r h _ _; do
        if is_ipv4 "$h"; then uniq=0; break; fi
        l=$(parent_domain "$h"); l=${l%%.*}
        if [[ -z $label ]]; then label=$l; elif [[ $label != "$l" ]]; then uniq=0; break; fi
    done <"$1"
    if (( uniq )) && is_valid_project_name "$label"; then printf '%s\n' "$label"; else printf '_adhoc\n'; fi
}

resolve_project() {   # <nome|""> <arquivo de alvos explícitos|"">
    local name=${1:-} targets=${2:-} ws="" root="" src="" cwd_proj
    if [[ -n $name ]] && ! is_valid_project_name "$name"; then die "Nome de projeto inválido: '$name'"; fi
    if [[ -n $CLI_PROJECT ]]; then
        root=$(_canon_path "$CLI_PROJECT") || die "--project inválido: $CLI_PROJECT"
        src="--project"
    else
        if   [[ -n $CLI_WORKSPACE ]];       then ws=$CLI_WORKSPACE; src="--workspace"
        elif [[ -n ${ATL4S_WORKSPACE:-} ]]; then ws=$ATL4S_WORKSPACE; src="ATL4S_WORKSPACE"
        elif [[ -n ${WORKSPACE:-} ]];       then ws=$WORKSPACE; src="configuração global"
        fi
        if [[ -n $ws ]]; then
            ws=$(_canon_path "$ws") || die "workspace inválido"
            [[ -n $name ]] || name=$(derive_project_name "$targets")
            root="$ws/$name"
            if cwd_proj=$(find_project_marker) && [[ $cwd_proj != "$root" ]]; then
                log_warn "há um atl4s.project em $cwd_proj, mas a prioridade escolheu o workspace ($src). Use --project . para forçar o diretório atual"
            fi
        else
            src="diretório atual"
            if cwd_proj=$(find_project_marker) && [[ -z $name ]]; then
                root=$cwd_proj; src="atl4s.project detectado"
            else
                [[ -n $name ]] || name=$(derive_project_name "$targets")
                root="$(_canon_path "$PWD")/$name"
            fi
        fi
    fi
    if [[ ! -d $root && -n $name ]]; then   # legado: somente se configurado explicitamente
        local lr=${CLI_LEGACY_ROOT:-${LEGACY_ROOT:-}}
        if [[ -n $lr ]]; then
            lr=$(_canon_path "$lr") && [[ -d $lr/$name ]] && { root="$lr/$name"; src="LEGACY_ROOT"; }
        fi
    fi
    _forbidden_root "$root" && die "Raiz de projeto recusada: $root"
    [[ -e $root && ! -d $root ]] && die "O caminho do projeto não é um diretório: $root"
    PROJECT_ROOT=$root
    PROJECT_NAME=$(basename -- "$root")
    [[ -f $root/$PROJECT_MARKER ]] && PROJECT_NAME=$(marker_get "$root/$PROJECT_MARKER" name || basename -- "$root")
    PROJECT_SRC=$src
    PROJECT_LEGACY=0
    is_legacy_layout "$root" && PROJECT_LEGACY=1
    return 0
}

_write_project_marker() {
    printf '# ATL4S — marcador de projeto. Não apague: é ele que identifica a raiz.\nPROJECT_SCHEMA=%s\nPROJECT_NAME=%s\nPROJECT_CREATED=%s\nPROJECT_CREATED_BY=atl4sapp %s\n# DEFAULT_PROFILE=normal\n' "$PROJECT_SCHEMA" "$2" "$(iso_now)" "$ATL4SAPP_VERSION" | safe_write_new "$1/$PROJECT_MARKER"
}

ensure_layout() {
    local root=$1 d
    mkdir -p -m 750 -- "$root" || return 1
    for d in config inputs apps reports findings history; do safe_mkdir "$root/$d" || return 1; done
}

init_project() {   # <nome>
    local name=$1 root created=0
    is_valid_project_name "$name" || die "Nome de projeto inválido: '$name' (letras, números, . _ -)"
    resolve_project "$name" ""
    root=$PROJECT_ROOT
    [[ -d $root ]] || created=1
    ensure_layout "$root" || die "Falha ao criar a estrutura em $root"
    if [[ ! -f $root/$PROJECT_MARKER ]]; then
        (( PROJECT_LEGACY )) && log_warn "layout legado em $root — marcador atl4s.project adicionado sem alterar o conteúdo"
        _write_project_marker "$root" "$name" || die "Falha ao gravar $PROJECT_MARKER"
    fi
    [[ -e $root/config/atl4sapp.conf ]] || cat >"$root/config/atl4sapp.conf" <<CONF
# Configuração do projeto "$name" (sobrescreve a global; perfis em config/<perfil>.conf)
#DEFAULT_PROFILE=normal
#ASSET_VALIDATION=http
#continuous.interval=6h
#SCOPE_FILE=config/scope.txt
CONF
    [[ -e $root/config/scope.txt ]] || cat >"$root/config/scope.txt" <<'SCOPE'
# Regras de escopo avançadas (ative com SCOPE_FILE=config/scope.txt ou --scope-file)
#   example.com | *.example.com   domínio e subdomínios      =host.example.com   host exato
#   ~^(api|auth)\.example\.com$   regex no hostname           !secret.example.com exclusão (vence sempre)
SCOPE
    [[ -e $root/inputs/README.txt ]] || cat >"$root/inputs/README.txt" <<README
Coloque aqui a lista de alvos (um host/URL por linha).
Sem -u/-t, o ATL4SAPP lê inputs/$INPUT_FILE (formato do all-alive.txt do ATL4SDNS).
README
    if (( created )); then log_ok "projeto criado: $root"; else log_info "projeto já existia — estrutura completada: $root"; fi
    printf '%s\n' "$root"
}

project_inputs_file() {
    local f
    for f in "$PROJECT_ROOT/inputs/$INPUT_FILE" "$PROJECT_ROOT/$INPUT_FILE"; do
        [[ -f $f && ! -L $f ]] && { printf '%s\n' "$f"; return 0; }
    done
    return 1
}

acquire_project_lock() {
    have flock || { log_warn "flock ausente — sem trava de projeto"; return 0; }
    [[ -L $PROJECT_ROOT/.atl4s.lock ]] && die "trava é um symlink: $PROJECT_ROOT/.atl4s.lock"
    exec 8>"$PROJECT_ROOT/.atl4s.lock" || die "não foi possível criar a trava do projeto"
    flock -n 8 || die "outra execução do ATL4SAPP está ativa neste projeto ($PROJECT_ROOT)"
}

describe_project() {
    printf 'projeto:   %s\nraiz:      %s\norigem:    %s\nlayout:    %s\n' "$PROJECT_NAME" "$PROJECT_ROOT" "$PROJECT_SRC" \
        "$( (( PROJECT_LEGACY )) && echo legado || echo atl4s )"
}
