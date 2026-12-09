#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/scope.sh   (v1.1 — motor de escopo por regras)
#
#  Padrão (por app): alvo portal.x.com.br -> portal.x.com.br e *.portal.x.com.br
#  --parent-domain : *.x.com.br      --no-default-scope : só vale o declarado
#  --scope-file / --scope-regex / --scope-exclude : regras avançadas (aditivas)
#
#  Formato do --scope-file (um por linha, # comenta):
#     example.com | *.example.com   domínio + subdomínios
#     =host.example.com             host exato
#     ~^(api|auth)\.x\.com$         regex ERE sobre o hostname
#     !<qualquer das formas acima>  EXCLUSÃO (vence sempre)
#
#  Classes: 1 em escopo | 2 mesma organização (só registro) | 3 excluído | 0 terceiro
#  Sufixos públicos (com.br, co.uk...) são recusados como regra de permissão.
# =============================================================================
[[ -n "${_ATL4SAPP_SCOPE_LOADED:-}" ]] && return 0
_ATL4SAPP_SCOPE_LOADED=1

declare -ga SCOPE_RULES_GLOBAL=()
declare -ga SCOPE_ROOTS=()
ROOTS_FILE=""; ORG_ROOT=""; PARENT_MODE=""; EXPAND_SCOPE=off; NO_DEFAULT_SCOPE=0; SCOPE_DESC=""

SECOND_LEVEL_SUFFIXES=" com.br net.br org.br gov.br edu.br mil.br art.br blog.br eco.br ind.br jus.br leg.br mp.br tur.br co.uk org.uk ac.uk gov.uk me.uk com.au net.au org.au edu.au gov.au co.nz org.nz govt.nz co.jp or.jp ne.jp com.mx org.mx gob.mx com.ar gob.ar com.co com.pe com.cn com.hk com.sg com.tr co.in net.in org.in co.za org.za com.ua com.pt com.es "

parent_domain() {
    local host=${1,,} n last2
    local -a L=()
    if is_ipv4 "$host"; then printf '%s\n' "$host"; return 0; fi
    IFS=. read -r -a L <<<"$host"
    n=${#L[@]}
    if (( n <= 2 )); then printf '%s\n' "$host"; return 0; fi
    last2="${L[n-2]}.${L[n-1]}"
    if [[ $SECOND_LEVEL_SUFFIXES == *" $last2 "* ]]; then
        if (( n <= 3 )); then printf '%s\n' "$host"; else printf '%s\n' "${L[n-3]}.$last2"; fi
    else
        printf '%s\n' "$last2"
    fi
}

is_public_suffix() {
    local d=$1
    [[ $d != *.* ]] && return 0
    [[ $SECOND_LEVEL_SUFFIXES == *" $d "* ]] && return 0
    return 1
}

# add_scope_rule <allow|deny> <token>
add_scope_rule() {
    local mode=$1 tok=$2 kind val
    tok=${tok#"${tok%%[![:space:]]*}"}; tok=${tok%"${tok##*[![:space:]]}"}
    [[ -n $tok ]] || return 0
    case $tok in
        '~'*) kind=R; val=${tok:1} ;;
        '='*) kind=E; val=${tok:1} ;;
        '*.'*) kind=A; val=${tok:2} ;;
        *)    kind=A; val=$tok ;;
    esac
    val=${val,,}
    case $kind in
        R) validate_regex "$val" || { log_err "regex de escopo inválida: '$tok'"; return 1; } ;;
        E) is_valid_host "$val" || { log_err "host de escopo inválido: '$tok'"; return 1; } ;;
        A) is_valid_host "$val" || { log_err "domínio de escopo inválido: '$tok'"; return 1; }
           if [[ $mode == allow ]] && is_public_suffix "$val"; then
               log_err "regra '$tok' é um sufixo público — recusada como permissão"; return 1
           fi ;;
    esac
    [[ $mode == deny ]] && kind=${kind,,}
    SCOPE_RULES_GLOBAL+=("$kind"$'\t'"$val")
}

load_scope_file() {
    local f=$1 line n=0 mode
    f=$(readlink -f -- "$f") || return 1
    [[ -f $f && -r $f ]] || { log_err "scope-file ilegível: $f"; return 1; }
    (( $(stat -c %s -- "$f") <= 262144 )) || { log_err "scope-file grande demais (>256 KiB)"; return 1; }
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1)); (( n > 5000 )) && { log_warn "scope-file: limite de 5000 linhas"; break; }
        line=${line%$'\r'}
        [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
        [[ $line =~ [[:cntrl:]] ]] && { log_err "$f:$n: caracteres de controle"; return 1; }
        line=${line%%[[:space:]]#*}
        mode=allow
        if [[ $line == '!'* ]]; then mode=deny; line=${line:1}; fi
        add_scope_rule "$mode" "$line" || { log_err "$f:$n: regra recusada"; return 1; }
    done <"$f"
}

# Exclusões do projeto compartilhado com o ATL4SDNS: inputs/exclude.txt
#   host.exato.com  -> nega só esse host        *.interno.com -> nega qualquer subdomínio (não o próprio)
load_project_excludes() {
    local f=${PROJECT_ROOT:-}/inputs/exclude.txt line n=0 d cnt=0
    [[ -n ${PROJECT_ROOT:-} && -f $f && ! -L $f && -r $f ]] || return 0
    (( $(stat -c %s -- "$f") <= 262144 )) || { log_warn "inputs/exclude.txt grande demais — ignorado"; return 0; }
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1)); (( n > 5000 )) && break
        line=${line%%#*}; line=${line//[[:space:]]/}; line=${line,,}; line=${line#*://}; line=${line%%/*}
        [[ -n $line ]] || continue
        if [[ $line == '*.'* ]]; then
            d=${line:2}; is_valid_host "$d" || { log_warn "exclude.txt:$n regra inválida ignorada: $line"; continue; }
            add_scope_rule deny "~^.+\\.${d//./\\.}\$" || continue
        else
            is_valid_host "$line" || { log_warn "exclude.txt:$n regra inválida ignorada: $line"; continue; }
            add_scope_rule deny "=$line" || continue
        fi
        cnt=$((cnt + 1))
    done <"$f"
    (( cnt )) && log_info "exclusões do projeto (inputs/exclude.txt): $cnt regra(s)"
    return 0
}

# remove de TARGETS_FILE (host|...|porta) os hosts negados por regras de exclusão
drop_denied_targets() {
    local rf="$TMP_ROOT/deny.rules" r n0 n1; : >"$rf"
    for r in "${SCOPE_RULES_GLOBAL[@]:-}"; do [[ -n $r && ${r%%$'\t'*} =~ ^[aer]$ ]] && printf '%s\n' "${r//$'\t'/|}" >>"$rf"; done
    [[ -s $rf ]] || return 0
    n0=$(count_lines "$TARGETS_FILE")
    LC_ALL=C awk -F'|' "$SCOPE_AWK_LIB"' BEGIN{FS="|"} { if (cls($1) != 3) print }' "$rf" "$TARGETS_FILE" >"$TARGETS_FILE.f" 2>/dev/null && mv -f -- "$TARGETS_FILE.f" "$TARGETS_FILE"
    n1=$(count_lines "$TARGETS_FILE")
    (( n0 > n1 )) && log_info "$((n0 - n1)) alvo(s) removido(s) por regra de exclusão"
    return 0
}

# build_scope <host> : escreve $ROOTS_FILE (T<TAB>valor) e define ORG_ROOT/SCOPE_DESC
build_scope() {
    local host=$1 root r
    ORG_ROOT=$(parent_domain "$host")
    ROOTS_FILE="$TMP_APP/scope.rules"
    : >"$ROOTS_FILE"
    SCOPE_ROOTS=()
    if (( ! NO_DEFAULT_SCOPE )); then
        if [[ -n $PARENT_MODE ]]; then
            if [[ $PARENT_MODE == auto ]]; then root=$ORG_ROOT
            else
                root=$PARENT_MODE
                if [[ $host != "$root" && $host != *".$root" ]]; then
                    log_err "--parent-domain=$root não é pai de $host"; return 1
                fi
            fi
        else
            root=$host
        fi
        if is_public_suffix "$root"; then log_err "Escopo '$root' é um sufixo público — recusado"; return 1; fi
        SCOPE_ROOTS+=("$root")
        printf 'A\t%s\n' "$root" >>"$ROOTS_FILE"
    fi
    for r in "${SCOPE_RULES_GLOBAL[@]:-}"; do
        [[ -n $r ]] || continue
        printf '%s\n' "$r" >>"$ROOTS_FILE"
        [[ ${r%%$'\t'*} == A ]] && SCOPE_ROOTS+=("${r#*$'\t'}")
    done
    printf 'O\t%s\n' "$ORG_ROOT" >>"$ROOTS_FILE"
    for r in "${SCOPE_ROOTS[@]:-}"; do [[ -n $r ]] && printf 'O\t%s\n' "$r" >>"$ROOTS_FILE"; done
    if (( ${#SCOPE_ROOTS[@]} == 0 )) && ! grep -qE $'^(E|R)\t' "$ROOTS_FILE"; then
        log_err "escopo vazio (--no-default-scope sem regras permitidas)"; return 1
    fi
    SCOPE_DESC=$(awk -F'\t' '$1=="A"{printf "*.%s ", $2} $1=="E"{printf "=%s ", $2} $1=="R"{printf "~%s ", $2} $1=="a"||$1=="e"||$1=="r"{printf "!%s ", $2}' "$ROOTS_FILE")
    return 0
}

SCOPE_AWK_LIB='
function sufmatch(set, h,   s, i) { s=h; while (1) { if (s in set) return 1; i=index(s,"."); if (!i) return 0; s=substr(s,i+1) } }
function allowed(h,   i) { if (sufmatch(A,h)) return 1; if (h in E) return 1; for (i=1;i<=nR;i++) if (h ~ R[i]) return 1; return 0 }
function denied(h,   i)  { if (sufmatch(DA,h)) return 1; if (h in DE) return 1; for (i=1;i<=nr;i++) if (h ~ r[i]) return 1; return 0 }
function cls(h) { if (denied(h)) return 3; if (allowed(h)) return 1; if (sufmatch(O,h)) return 2; return 0 }
function hostof(u,   h) { h=u; sub(/^[a-zA-Z]+:\/\//,"",h); sub(/[\/?#].*$/,"",h); sub(/:[0-9]+$/,"",h); return h }
FNR==NR {
    t=$1; v=$2
    if (t=="A") A[v]=1; else if (t=="E") E[v]=1; else if (t=="R") R[++nR]=v
    else if (t=="a") DA[v]=1; else if (t=="e") DE[v]=1; else if (t=="r") r[++nr]=v
    else if (t=="O") O[v]=1
    next
}'

scope_filter()       { LC_ALL=C awk -F'\t' "$SCOPE_AWK_LIB"' { if (cls(hostof($0)) == 1) print }' "$1" -; }
scope_filter_hosts() { LC_ALL=C awk -F'\t' "$SCOPE_AWK_LIB"' { if (cls($0) == 1) print }' "$1" -; }
hosts_not_denied()   { LC_ALL=C awk -F'\t' "$SCOPE_AWK_LIB"' { if (cls($0) != 3) print }' "$1" -; }

# scope_split <urls> <rules> <out_urls_in> <out_hosts_in> <out_hosts_org> <out_hosts_ext> <out_hosts_excl>
scope_split() {
    : >"$3"; : >"$4"; : >"$5"; : >"$6"; : >"$7"
    LC_ALL=C awk -F'\t' -v ou="$3" -v hi="$4" -v ho="$5" -v he="$6" -v hx="$7" "$SCOPE_AWK_LIB"'
        { u=$0; h=hostof(u); c=cls(h)
          if (c==1) { print u > ou; Hin[h]=1 } else if (c==2) Horg[h]=1
          else if (c==3) Hex[h]=1; else Hext[h]=1 }
        END { for (h in Hin) print h > hi; for (h in Horg) print h > ho
              for (h in Hext) print h > he; for (h in Hex) print h > hx }
    ' "$2" "$1"
}

# Regex RE2 (katana). Sem âncora = "contém", igual ao awk.
_strip_anchors() {
    local x=$1 pre='[^/?#:@]*' suf='[^/?#:@]*'
    if [[ $x == '^'* ]]; then x=${x#^}; pre=''; fi
    if [[ $x == *'$' ]]; then x=${x%\$}; suf=''; fi
    printf '%s(?:%s)%s' "$pre" "$x" "$suf"
}

_alt_from_rules() {   # <tipo-sufixo> <tipo-exato> <tipo-regex>
    local alt="" t v
    while IFS=$'\t' read -r t v; do
        [[ -n $t ]] || continue
        if [[ $t == "$1" ]]; then alt+="${alt:+|}(?:[A-Za-z0-9_-]+\\.)*${v//./\\.}"
        elif [[ $t == "$2" ]]; then alt+="${alt:+|}${v//./\\.}"
        elif [[ $t == "$3" ]]; then alt+="${alt:+|}$(_strip_anchors "$v")"; fi
    done <"$ROOTS_FILE"
    printf '%s' "$alt"
}

katana_scope_regex() { local alt; alt=$(_alt_from_rules A E R); printf '^https?://(?:[^/@]*@)?(?:%s)(?::[0-9]+)?(?:[/?#]|$)' "$alt"; }
katana_exclude_regex() {
    local alt; alt=$(_alt_from_rules a e r)
    [[ -n $alt ]] && printf '^https?://(?:[^/@]*@)?(?:%s)(?::[0-9]+)?(?:[/?#]|$)' "$alt"
    return 0
}

hosts_under() {   # <raiz> : stdin hosts -> raiz e filhos
    local root=$1 h
    while IFS= read -r h; do [[ $h == "$root" || $h == *".$root" ]] && printf '%s\n' "$h"; done
}
