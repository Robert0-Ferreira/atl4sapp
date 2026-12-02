#!/usr/bin/env bash
# ATL4SAPP - desinstalador. Uso: sudo ./uninstall.sh [--yes] [--purge-logs] [--dir /opt/atl4sapp] [--bin /usr/local/bin/atl4sapp]
# Nunca toca nas saidas (todos os projetos): seus resultados sao preservados.
set -uo pipefail
INSTALL_DIR=/opt/atl4sapp; BIN_LINK=/usr/local/bin/atl4sapp; YES=0; PURGE=0
while (( $# )); do
    case $1 in
        --yes|-y) YES=1 ;; --purge-logs) PURGE=1 ;;
        --dir) INSTALL_DIR=${2:-}; shift ;; --bin) BIN_LINK=${2:-}; shift ;;
        *) echo "[x] opcao desconhecida: $1" >&2; exit 1 ;;
    esac; shift
done
(( EUID == 0 )) || { echo "[x] execute como root" >&2; exit 1; }
[[ $INSTALL_DIR == /* && $INSTALL_DIR != / && ${#INSTALL_DIR} -gt 4 ]] || { echo "[x] diretorio invalido" >&2; exit 1; }
if (( ! YES )); then read -r -p "Remover $INSTALL_DIR e $BIN_LINK? [s/N] " a; [[ $a == [sSyY] ]] || { echo "cancelado"; exit 0; }; fi
if [[ -L $BIN_LINK && $(readlink -f -- "$BIN_LINK") == "$INSTALL_DIR/bin/atl4sapp" ]]; then rm -f -- "$BIN_LINK" && echo "[+] removido $BIN_LINK"
elif [[ -e $BIN_LINK ]]; then echo "[!] $BIN_LINK nao aponta para esta instalacao — mantido"; fi
if [[ -d $INSTALL_DIR && ! -L $INSTALL_DIR && -f $INSTALL_DIR/.atl4sapp-install ]]; then rm -rf -- "$INSTALL_DIR" && echo "[+] removido $INSTALL_DIR"
elif [[ -e $INSTALL_DIR ]]; then echo "[x] $INSTALL_DIR nao e uma instalacao do ATL4SAPP (marcador ausente) — nada removido" >&2; exit 1; fi
if (( PURGE )); then
    H=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6)
    [[ -n $H && -d $H/.atl4sapp && ! -L $H/.atl4sapp ]] && rm -rf -- "$H/.atl4sapp" && echo "[+] removido $H/.atl4sapp"
fi
echo "[*] projetos e saidas preservados"
