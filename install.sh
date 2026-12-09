#!/usr/bin/env bash
# ATL4SAPP v1.10.1 - instalador (sem workspace fixo). Uso: sudo ./install.sh [--deps] [--force] [--dir /opt/atl4sapp] [--bin /usr/local/bin/atl4sapp]
set -uo pipefail

INSTALL_DIR=/opt/atl4sapp
BIN_LINK=/usr/local/bin/atl4sapp
FORCE=0; DEPS=0
SRC=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)

err()  { printf '[x] %s\n' "$*" >&2; }
info() { printf '[*] %s\n' "$*"; }
ok()   { printf '[+] %s\n' "$*"; }

while (( $# )); do
    case $1 in
        --deps)  DEPS=1 ;;
        --force) FORCE=1 ;;
        --dir)   INSTALL_DIR=${2:-}; shift ;;
        --bin)   BIN_LINK=${2:-}; shift ;;
        -h|--help) sed -n '2p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) err "opcao desconhecida: $1"; exit 1 ;;
    esac
    shift
done

[[ $INSTALL_DIR == /* && $INSTALL_DIR != / && ${#INSTALL_DIR} -gt 4 ]] || { err "diretorio de instalacao invalido: $INSTALL_DIR"; exit 1; }
[[ $BIN_LINK == /* ]] || { err "--bin deve ser caminho absoluto"; exit 1; }
(( EUID == 0 )) || { err "execute como root: sudo ./install.sh"; exit 1; }
[[ -f $SRC/bin/atl4sapp && -d $SRC/lib ]] || { err "fonte invalida: $SRC"; exit 1; }
(( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )) || { err "bash >= 4.4 necessario"; exit 1; }

for c in curl jq awk timeout; do command -v "$c" >/dev/null || { err "dependencia obrigatoria ausente: $c"; MISSING=1; }; done
[[ ${MISSING:-0} == 1 ]] && exit 1

# Nao sobrescrever algo que nao e nosso
if [[ -e $BIN_LINK || -L $BIN_LINK ]]; then
    if [[ -L $BIN_LINK && $(readlink -f -- "$BIN_LINK") == "$INSTALL_DIR/bin/atl4sapp" ]]; then :
    elif (( FORCE )); then info "substituindo $BIN_LINK (--force)"
    else err "$BIN_LINK ja existe e nao pertence ao ATL4SAPP (use --force)"; exit 1; fi
fi

STAGE=$(mktemp -d /opt/.atl4sapp-stage.XXXXXX) || { err "falha ao criar staging"; exit 1; }
trap 'rm -rf -- "$STAGE"' EXIT
for d in bin config lib templates wordlists docs; do cp -a -- "$SRC/$d" "$STAGE/$d" || { err "falha ao copiar $d"; exit 1; }; done
cp -a -- "$SRC/README.md" "$SRC/CHANGELOG.md" "$SRC/ROADMAP.md" "$SRC/install.sh" "$SRC/uninstall.sh" "$STAGE/" 2>/dev/null
printf 'atl4sapp-install\n' >"$STAGE/.atl4sapp-install"
chown -R root:root "$STAGE"
find "$STAGE" -type d -exec chmod 755 {} +
find "$STAGE" -type f -exec chmod 644 {} +
chmod 755 "$STAGE/bin/atl4sapp" "$STAGE/install.sh" "$STAGE/uninstall.sh"
chmod 755 "$STAGE"

# Instalacao anterior nunca e perdida: vira backup datado
if [[ -e $INSTALL_DIR ]]; then
    [[ -f $INSTALL_DIR/.atl4sapp-install ]] || { err "$INSTALL_DIR existe e nao e uma instalacao do ATL4SAPP"; exit 1; }
    BK="$INSTALL_DIR.bak-$(date +%Y%m%d-%H%M%S)"
    mv -- "$INSTALL_DIR" "$BK" && info "instalacao anterior preservada em $BK"
fi
mv -- "$STAGE" "$INSTALL_DIR" || { err "falha ao instalar em $INSTALL_DIR"; exit 1; }
trap - EXIT

ln -sfn -- "$INSTALL_DIR/bin/atl4sapp" "$BIN_LINK" || { err "falha ao criar $BIN_LINK"; exit 1; }
ok "instalado em $INSTALL_DIR"
ok "comando global: $BIN_LINK"

if (( DEPS )); then
    REAL_USER=${SUDO_USER:-}
    if [[ -n $REAL_USER && $REAL_USER != root ]]; then
        info "instalando dependencias como $REAL_USER (atl4sapp --install-deps)"
        sudo -u "$REAL_USER" -H bash -lc "$INSTALL_DIR/bin/atl4sapp --install-deps --no-banner" || err "algumas dependencias falharam"
    else err "--deps requer sudo a partir de um usuario normal (ou rode: atl4sapp --install-deps)"; fi
fi
info "execute: atl4sapp --check"
