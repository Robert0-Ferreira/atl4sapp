# Changelog

## v1.2 — identidade visual da suíte
**Novo**
- Banner atualizado: abaixo do planeta, bloco **ATL4S** (ANSI Shadow) + `SECURITY SUITE` + linha de escudo `◉──────🛡──────◉` + tag do módulo (**A T L 4 S A P P · App Discovery Framework**).
- Cor do banner por módulo via `ATL4S_COLOR` (APP = violeta / `38;5;141`); `BANNER_H` ajustado para o pin.

Sem mudanças funcionais; apenas identidade visual.

## v1.1 — evolução arquitetural
**Projetos e workspace**
- Workspace-agnóstico: nenhum caminho fixo (`~/hacking/alvos` removido). Prioridade: `--project` › `--workspace` › `ATL4S_WORKSPACE` › `WORKSPACE=` no config global › diretório atual (`atl4s.project`).
- `atl4sapp init NOME` cria `atl4s.project`, `config/ inputs/ apps/ reports/ findings/ history/`.
- Detecção automática do projeto no diretório atual (e ancestrais). `--where` mostra qual projeto seria usado.
- Compatibilidade legada: layout com `all-alive.txt`/`apps/` é reconhecido; `--legacy-root`/`LEGACY_ROOT` só se explícitos. Trava de projeto (`flock`) contra execuções concorrentes. Raízes perigosas (`/`, `/etc`, `$HOME`…) recusadas.

**Segurança**
- Sem `eval`/`source` de dados; parser `.conf` com whitelist de chaves e regex de valores; bibliotecas carregadas só após checar dono/permissão/symlink.
- Nomes de projeto/host/regex/cabeçalhos validados; parâmetros de ferramentas filtrados por deny-list; escrita sem seguir symlinks; `mkdir` atômico para runs; Ctrl+C encerra a árvore de processos e marca runs como `INCOMPLETE`.

**Escopo**
- Motor por regras (`*.dom`, `=host`, `~regex`, `!exclusão`): `--scope-file`, `--scope-regex`, `--scope-exclude`, `--no-default-scope`, `--parent-domain`. Exclusão sempre vence; sufixos públicos recusados; terceiros nunca contatados; redirecionamentos só no mesmo host.

**Ativos**
- Fluxo DNS → HTTP → registro → classificação. `discovered-subs.txt`, `new-assets.txt`, `known-assets.txt`, `external-hosts.txt`, `excluded-hosts.txt`, `wildcard-suspects.txt` (detecção de DNS wildcard). Registro do projeto append-only.
- `--expand-scope=off|subdomain|parent` promove só ativos validados e não excluídos.
- `asset-types.json` (API, Dashboard, Authentication, Administration, Non-Production, DevOps, …) por regras editáveis em `templates/asset-types.tsv`.

**Descoberta e saídas**
- Fontes: katana, gau, waybackurls, hakrawler, xnLinkFinder, subjs; normalização (uro/unfurl com fallback em awk); `paths.txt`, `params.txt`, `js.txt`, `api.txt`, `graphql.txt`, `swagger.txt`, `files.txt`, estatística por fonte.
- Tecnologias (httpx + WhatWeb opcional), `favicons.txt` (hash), screenshots + `screenshots/index.html` estático.
- `baseline.json`, comparação entre runs (`diff/new-*.txt`), `manifest.json` (contrato para o ATL4SVULN), `summary.json` sem depender de jq, `history/apps-history.json`, inventário global (`reports/inventory/`), `--json/--csv/--html`.

**Operação**
- Subcomandos `crawl`, `assets`, `technologies`, `screenshots`, `report` (reaproveitam o último run). `--continuous`/`continuous.interval`, `--install-deps`, `--update`, `--global-rl`/`--global-threads` por perfil, `--preserve` mantido.
- Planeta Atlas: `templates/planet.txt` e `planet-frames.txt` (busca em `~/.atl4s/` e `templates/`) com validação de tamanho e fallback automático; estático após a animação.

**Removido/alterado**: `TARGETS_DIR`; `atl4sapp-runs.jsonl` (substituído por `history/`); `grep -P`; dependência de jq para escrever JSON próprio.

## v1.0 — primeira versão
Descoberta de URLs/endpoints/APIs/JS/Swagger/GraphQL/arquivos/tecnologias, escopo obrigatório, perfis, runs versionados, `latest`, comparação e `--preserve`.
