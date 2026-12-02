# ATL4SAPP v1.1 — Atlas Application Discovery

Módulo 2 da suíte ATL4S (após ATL4SDNS). **Descobrir. Classificar. Organizar. Documentar.**
Não faz varredura de vulnerabilidades (reservada ao futuro ATL4SVULN); apenas gera saídas estruturadas para ele.

## Instalação
```bash
sudo ./install.sh            # /opt/atl4sapp + /usr/local/bin/atl4sapp
atl4sapp --install-deps      # katana gau waybackurls hakrawler xnlinkfinder subjs uro unfurl gowitness (go/pipx, sem sudo)
atl4sapp --check
```
Requisitos: bash ≥ 4.4, curl, awk, timeout, sha256sum; recomendados: jq, flock.

## Uso rápido
```bash
atl4sapp init empresa --workspace ~/projetos           # cria o projeto
cp all-alive.txt ~/projetos/empresa/inputs/             # entrada (formato ATL4SDNS)
atl4sapp --project ~/projetos/empresa --aggressive --html
cd ~/projetos/empresa && atl4sapp -u portal.empresa.com --expand-scope=subdomain
atl4sapp crawl|assets|technologies|screenshots -u app.empresa.com    # etapa isolada
atl4sapp --continuous --interval 6h --json
```
Resolução do projeto: `--project` › `--workspace` › `ATL4S_WORKSPACE` › `WORKSPACE=` (config global) › diretório atual com `atl4s.project`. `atl4sapp --where` mostra o resultado.

## Estrutura de um projeto
```
atl4s.project  config/  inputs/  findings/  reports/{inventory,<ts>}/  history/{runs.tsv,baseline.tsv,known-assets.tsv,apps-history.json}
apps/<host>/latest -> runs/<ts>/
  raw/ processed/{urls,paths,params,js,api,graphql,swagger,files}.txt assets/{discovered-subs,new-assets,external-hosts,asset-types.json,…}
  technologies/{technologies,favicons}.txt screenshots/index.html diff/new-*.txt
  baseline.json summary.json manifest.json commands.txt logs/
```
Runs nunca são sobrescritos; `--preserve` gera `MANIFEST.sha256` e torna o run somente-leitura.

## Escopo
Padrão `*.alvo`. Avançado: `--parent-domain`, `--scope-file` (`*.dom`, `=host`, `~regex`, `!exclusão`), `--scope-regex`, `--scope-exclude`. Exclusão vence sempre; terceiros (google, cloudflare, akamai, microsoft…) nunca são seguidos.

## Perfis
`light`, `normal`, `aggressive`, `deep` (+ `GLOBAL_RL`/`GLOBAL_THREADS` por perfil, divididos entre apps e ferramentas paralelas). Configuração em camadas: defaults › instalação › `~/.atl4sapp` › projeto `config/` › CLI.

Veja `atl4sapp --help`, `CHANGELOG.md`, `ROADMAP.md` e `docs/`.
