# ATL4SAPP v1.13.0 — Atlas Application Discovery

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

## Usar com o ATL4SDNS (mesmo projeto)
```bash
atl4sdns init acme -d acme.com --workspace ~/hacking/alvos
cd ~/hacking/alvos/acme
atl4sdns normal && atl4sapp --profile normal      # ou: atl4sdns normal --then-app
```
O ATL4SAPP lê `all-alive.txt` (gerado pelo ATL4SDNS) e respeita `inputs/exclude.txt`.

## v1.13.0 — alvos adicionados com `-u`/`-t` persistem no projeto
Host adicionado na mão (`-u`/`-t`) sem estar em `inputs/all-alive.txt` só entrava naquela execução — rodar o projeto inteiro de novo (sem `-u`) voltava a ignorá-lo. Agora qualquer alvo explícito novo é somado automaticamente a `inputs/all-alive.txt` (ou ao `all-alive.txt` da raiz, se for esse o que o projeto já usa — compartilhado com o ATL4SDNS), então a próxima run "cheia" já inclui todos. Veja o [Changelog](CHANGELOG.md).

## v1.12.0 — wordlists próprias do usuário (`CONTENT_WORDLIST_DIR`)
Agora dá pra apontar uma pasta própria de wordlists (`CONTENT_WORDLIST_DIR=~/hacking/wordlists` em `~/.atl4sapp/atl4sapp.conf`) e o ATL4SAPP soma automaticamente, por nome de arquivo, as universais (admin/api/backup/config/...) e as específicas por tecnologia detectada (WordPress, PHP, ASP.NET, JSP). Elas **somam** à wordlist PT-BR embutida e ao SecLists auto-detectado — nunca o substituem — e nunca são cortadas pelo teto por causa do corte alfabético da lista genérica grande. Veja o [Changelog](CHANGELOG.md).

## v1.11.0 — descoberta mais funda
katana com navegador headless (JS dinâmico/XHR) e wordlist de conteúdo bem maior (+ SecLists automático, com `big.txt` como prioridade, + permutação de extensão + wordlists de ORDS/APEX e JBoss/WildFly) nos perfis `aggressive`/`deep`.

## v1.10.1 — correção crítica
Desde a v1.8, o filtro de falsos positivos de `known-paths`/`wordlist` **não filtrava nada** (bug de comparação por campo errado do httpx): todo caminho testado aparecia como "confirmado", mesmo os inexistentes. Corrigido — veja o [Changelog](CHANGELOG.md). **Rode de novo** qualquer alvo testado entre a v1.8 e a v1.10.

## Novidades da v1.10
- **Wordlist de descoberta de conteúdo em português** (`--no-wordlist` desliga): soma ~260 termos comuns em sites brasileiros (área-cliente, financeiro, segunda-via, ouvidoria, trabalhe-conosco, intranet, licitações…) a uma wordlist externa opcional (`--wordlist ARQUIVO`, ex.: SecLists). Reaproveita o filtro de soft-404/catch-all.

## Novidades da v1.9
- **Mineração de JavaScript** (`--no-jsmine` desliga): baixa os `.js` em escopo e extrai endpoints, hosts externos, sourcemaps e possíveis segredos (mascarados) em `processed/js-*`. Endpoints só entram no mapa se confirmados por GET.

## Novidades da v1.8
- **Sem falsos positivos de API/Swagger/GraphQL**: caminhos adivinhados só contam se diferirem do comportamento catch-all do host.
- **Triagem**: hosts que só respondem 403/404/5xx não recebem rastreadores ativos (`--no-triage` desliga).

## Novidades da v1.7
- **Importar lista de URLs**: `atl4sapp --import-urls lista.txt` lê, valida (HTTP+HTTPS) e distribui as URLs pelos apps existentes; só as acessíveis entram no mapa (`--keep-dead` para manter todas). Relatório em `reports/sitemap/`.

## Novidades da v1.6
- **HTTP e HTTPS sempre testados separadamente** (`PROBE_BOTH_SCHEMES=1`): evita perder o caso em que o HTTPS leva a um site diferente do HTTP.
- **Mapa do site**: HTTP e HTTPS da mesma URL no mesmo nó, com selos por esquema e alerta `⚠` de divergência (um esquema não responde, redireciona para outro host, título/tamanho muito diferentes).
- **Informações da página** (título, servidor, tecnologias, tamanho, content-type, tempo, IP, CDN) e **screenshots do GoWitness** no painel; Lista em tabela, novos filtros e exportação CSV.
- O mapa **é atualizado a cada execução, não recriado**: `seen.tsv`, `checks.tsv` e `sitemap-edits.tsv` acumulam o histórico.
- Projeto compartilhado com o ATL4SDNS (v1.5): mesma pasta, `all-alive.txt` e `inputs/exclude.txt`.

## Mapa do site
Cada app (domínio/subdomínio) ganha `apps/<app>/sitemap/index.html`: árvore de pastas, organograma e lista de todas as URLs achadas. A página **atualiza sozinha durante a descoberta** e é **editável** (adicionar/remover URL ou pasta inteira, notas, desfazer, exportar/importar).

```bash
firefox projeto/apps/portal.example.com.br/sitemap/index.html          # abre direto, sem servidor
atl4sapp sitemap -u portal.example.com.br --add https://portal.example.com.br/admin --note "achado manual"
atl4sapp sitemap -u portal.example.com.br --remove-tree https://portal.example.com.br/old
atl4sapp sitemap -u portal.example.com.br --serve                       # salva edições direto do navegador
```
**Validar se as URLs respondem**: com `--serve`, use os botões *✓ Validar* no mapa (ou `atl4sapp sitemap -u HOST --verify URL | --verify-new | --verify-all`). O resultado atualiza `sitemap-alive.txt`, `sitemap-dead.txt`, `sitemap-unchecked.txt`, `checks.tsv` e `processed/live-urls.txt`. Acessível = HTTP 2xx/3xx/401/403/405.

Edições manuais ficam em `sitemap/sitemap-edits.tsv` e valem em todas as execuções seguintes. Índice de todos os apps: `reports/sitemap/index.html`. Desligar: `--no-sitemap` ou `ENABLE_SITEMAP=0`.

## Escopo
Padrão `*.alvo`. Avançado: `--parent-domain`, `--scope-file` (`*.dom`, `=host`, `~regex`, `!exclusão`), `--scope-regex`, `--scope-exclude`. Exclusão vence sempre; terceiros (google, cloudflare, akamai, microsoft…) nunca são seguidos.

## Perfis
`light`, `normal`, `aggressive`, `deep` (+ `GLOBAL_RL`/`GLOBAL_THREADS` por perfil, divididos entre apps e ferramentas paralelas). Configuração em camadas: defaults › instalação › `~/.atl4sapp` › projeto `config/` › CLI.

Veja `atl4sapp --help`, `CHANGELOG.md`, `ROADMAP.md` e `docs/`.
