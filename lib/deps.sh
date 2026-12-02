#!/usr/bin/env bash
# =============================================================================
#  ATL4SAPP :: lib/deps.sh — --install-deps / --update (v1.1)
#  Fonte: templates/deps.tsv (nome, método, pacote, versão mínima).
#  Nunca usa sudo, nunca baixa-e-executa scripts; apenas `go install` e `pipx`.
# =============================================================================
[[ -n "${_ATL4SAPP_DEPS_LOADED:-}" ]] && return 0
_ATL4SAPP_DEPS_LOADED=1

deps_run() {   # <install|update>
    local mode=$1 f="$ATL4SAPP_HOME/templates/deps.tsv" name method pkg min bin ver action rc fail=0 ok=0
    [[ -r $f ]] || die "templates/deps.tsv ausente"
    log_progress "dependências ($mode) — $f"
    while IFS=$'\t' read -r name method pkg min; do
        [[ -z $name || $name == \#* ]] && continue
        case $name in xnlinkfinder) bin=$(find_tool xnLinkFinder xnlinkfinder) || bin="" ;; *) bin=$(find_tool "$name") || bin="" ;; esac
        action=""
        if [[ -z $bin ]]; then action=install
        elif [[ $mode == update ]]; then action=update
        fi
        if [[ -n $action ]]; then
            if (( DRY_RUN )); then log_info "[dry-run] $action $name ($method $pkg)"; continue; fi
            case $method in
                go)
                    have go || { log_err "$name: 'go' não encontrado (instale Go ≥1.21)"; fail=$((fail + 1)); continue; }
                    log_info "$action $name"; go install "$pkg@latest" >"$TMP_ROOT/dep-$name.log" 2>&1; rc=$? ;;
                pipx)
                    if have pipx; then pipx install --force "$pkg" >"$TMP_ROOT/dep-$name.log" 2>&1; rc=$?
                    else log_err "$name: 'pipx' não encontrado"; fail=$((fail + 1)); continue; fi ;;
                *) log_err "$name: método desconhecido '$method'"; fail=$((fail + 1)); continue ;;
            esac
            (( rc == 0 )) || { log_err "$name: falha ($(tail -n1 "$TMP_ROOT/dep-$name.log" 2>/dev/null))"; fail=$((fail + 1)); continue; }
            case $name in xnlinkfinder) bin=$(find_tool xnLinkFinder xnlinkfinder) || bin="" ;; *) bin=$(find_tool "$name") || bin="" ;; esac
        fi
        if [[ -z $bin ]]; then log_err "$name: ausente após instalação (verifique o PATH: \$HOME/go/bin, \$HOME/.local/bin)"; fail=$((fail + 1)); continue; fi
        ver=$(tool_version "$name" "$bin")
        if [[ $min != - && $ver != n/d ]] && ! ver_ge "${ver#v}" "$min"; then
            log_warn "$name $ver < mínimo recomendado $min"; fail=$((fail + 1))
        else
            log_ok "$name ${ver} ($bin)"; ok=$((ok + 1))
        fi
    done <"$f"
    have whatweb || log_info "whatweb (opcional): instale via gerenciador de pacotes do sistema"
    log_info "dependências: $ok ok, $fail com problema"
    (( fail == 0 ))
}
