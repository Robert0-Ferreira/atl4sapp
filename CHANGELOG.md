# Changelog

## v1.14.0 — descoberta tech-aware multi-stack (seeds orientados a dados) + headless real
- **Seeds por tecnologia orientados a dados**: o casamento fingerprint→wordlist deixou de ser hardcoded (só ORDS/APEX e JBoss/WildFly dentro do código) e passou a um mapa extensível em `templates/tech-seed-map.tsv` → `wordlists/seeds/*.txt`. Agora cobre **OpenAM/ForgeRock, Keycloak, Spring Boot Actuator, Tomcat, Jenkins, GitLab, Grafana, Kibana/Elasticsearch, Kubernetes**, além de WordPress, Drupal, Joomla, Laravel, Django, Rails, Express, Next.js, phpMyAdmin e Adminer (22 seeds). A regra especial `__always__` sonda em **todo** app exposição de VCS/config/backup (`.git/HEAD`, `.env`, `.DS_Store`, `backup.sql`...), Swagger/OpenAPI e GraphQL. Adicionar uma stack nova = criar `wordlists/seeds/<nome>.txt` e uma linha `assinatura<TAB><nome>` no mapa — **sem tocar no código**. Os seeds legados (`tech-ords-apex.txt`, `tech-jboss-wildfly.txt`) continuam funcionando por compatibilidade (o resolvedor procura `seeds/<nome>.txt` e cai para `tech-<nome>.txt`).
  - **Motivação**: o ATL4SAPP achava o *host* (ex.: um SSO OpenAM descoberto pelo ATL4SDNS) mas não as URLs internas — crawler/passivo não alcançam caminho que não está linkado nem arquivado (raiz que responde 404, hash route de SPA, URL parametrizada de login). Agora o content discovery sonda os caminhos conhecidos da stack detectada e expande a superfície.
- **`KATANA_HEADLESS` finalmente ligado**: a flag existia na config (default 0; `aggressive`/`deep` = 1) e era registrada, mas **nunca era passada ao katana** — o modo headless anunciado na v1.11 era no-op. Agora `discovery_stage1` adiciona `-headless -jc -no-sandbox` quando ativa, alcançando rotas client-side (hash routes) e XHR dinâmicos de SPAs.
- Os seeds por tecnologia entram no conjunto **prioritário** (nunca cortado pelo teto `CONTENT_WORDLIST_MAX`) e passam pela mesma calibração de soft-404/catch-all do `probe_paths_strict` — nada de falso-positivo por catch-all.

## v1.13.0 — correção: alvos adicionados com `-u`/`-t` não persistiam no projeto
- **Bug**: `atl4sapp -u HOST` (ou `-t arquivo`) adiciona o host àquela execução e cria a pasta em `apps/<host>/`, mas nunca gravava esse host em `inputs/all-alive.txt`. Resultado: uma run "cheia" seguinte (`atl4sapp --project . --profile aggressive`, sem `-u`) voltava a ler só `inputs/all-alive.txt` e **ignorava silenciosamente** todo host adicionado manualmente antes — mesmo já tendo pasta/histórico em `apps/`. Era preciso lembrar de repetir `-u HOST` pra cada host extra em toda execução futura.
- **Correção**: alvo(s) explícito(s) novo(s) (que ainda não estavam no arquivo) agora são somados automaticamente a `inputs/$INPUT_FILE` do projeto (o mesmo arquivo que `project_inputs_file()` já usa — raiz ou `inputs/`, o que já existir) logo depois da run. Dedup por host/URL evita duplicar em runs futuras; `--dry-run` nunca grava. Log: `alvo(s) explícito(s) somado(s) a inputs/all-alive.txt (N) — uma próxima run sem -u/-t já inclui`.
- Testado de ponta a ponta pelo binário real: host novo via `-u` → persiste; run seguinte sem `-u` já inclui os dois alvos; repetir `-u` com o mesmo host não duplica; `--dry-run` não grava nada.

## v1.12.0 — wordlists próprias do usuário + big.txt como prioridade
- **`big.txt` agora é a primeira escolha do auto-SecLists** (`CONTENT_WORDLIST_AUTO`): é a mais completa do SecLists para descoberta de conteúdo, e foi a que mais achou coisa no gobuster manual do usuário comparado ao ATL4SAPP. Continua caindo para `raft-large-words-lowercase` → `raft-large-directories` → `directory-list-2.3-medium` → `common` se `big.txt` não existir.
- **Nova `CONTENT_WORDLIST_DIR`** (config, machine-local — defina em `~/.atl4sapp/atl4sapp.conf`): pasta própria do usuário com wordlists extras (ex.: `~/hacking/wordlists`). O ATL4SAPP soma automaticamente, por nome de arquivo:
  - **Universais** (sempre, se existirem): `admin.txt`, `api.txt`, `api_seen_in_wild.txt`, `backup_files_only.txt`, `backup_files_with_path.txt`, `cgi-bin.txt`, `cgi-files.txt`, `config.txt`, `env.txt`, `fuzz.txt`, `log_files_only.txt`, `log.txt`, `phpmyadmin.txt`, `phpmyadmin-locations.txt`, `webconfig.txt`, `yaml.txt`, `words_and_files_top5000.txt`, `short-wordlist.txt`, `wordlist.dict`.
  - **`pt-wordlist.txt`**: entra junto com a wordlist PT-BR embutida (conjunto prioritário, nunca cortado pelo teto).
  - **Por tecnologia detectada** (fingerprint em `technologies.txt`): WordPress → `wp-content.txt`/`wp-plugins.fuzz.txt`/`wordpress.fuzz.txt`/`wordpress-random.txt`; PHP → `php_files_only.txt`/`Filenames_PHP_*.wordlist`/`Backup-wp-config.php-WordList.txt`; ASP.NET/IIS → `aspx.txt`/`asp_files_only.txt`/`dll_files.txt`; JSP/Tomcat → `jsp.txt`.
  - Ficam de fora de propósito (não é escopo de descoberta de URL): listas de senha/credencial (`rockyou.txt`, pastas de senha), payloads de exploração (`SQL.txt`, `LFI-WordList-Linux`, `All_attack.txt`) e listas de subdomínio (essas servem ao ATL4SDNS).
- **Mesclagem reformulada para nunca perder entradas próprias**: antes, a wordlist final (PT-BR + técnicas + SecLists) era ordenada alfabeticamente e cortada no teto (`CONTENT_WORDLIST_MAX`) — o que podia descartar entradas nossas em favor de palavras do SecLists que vêm antes em ordem alfabética. Agora existe um conjunto **prioritário** (PT-BR embutida + técnicas por fingerprint + `pt-wordlist.txt` do usuário) que nunca é cortado, e um conjunto **bulk** (universais do usuário + SecLists/`--wordlist`) que preenche o que sobrar do teto — nessa ordem, então o excedente cortado é sempre da lista genérica grande, nunca das nossas.
- `CONTENT_WORDLIST_MAX` subiu nos perfis agressivos para caber o `big.txt` inteiro: `aggressive` 3000 → 22000, `deep` 15000 → 60000 (e `TOOL_TIMEOUT` desses perfis subiu de 30min/2h para 1h30/4h, já que sondar uma wordlist tão maior demora mais).

## v1.11.0 — descoberta mais funda (menos depender de exploração manual)
- **katana com navegador headless nos perfis `aggressive`/`deep`** (`KATANA_HEADLESS`): pega endpoints/JS carregados dinamicamente em runtime (ex.: módulos AMD do RequireJS, chamadas XHR/fetch disparadas por JS) que o parsing estático não enxerga. Mais lento — por isso só nos perfis que já esperam demorar mais; se não houver Chrome/Chromium disponível, o katana cai de volta para o modo normal sozinho.
- **Wordlist de conteúdo bem maior nos perfis mais agressivos**: `aggressive` sobe de 400 para 3000 caminhos sondados, `deep` para 15000; e se o SecLists estiver instalado (`apt install seclists`), soma automaticamente a maior wordlist de Web-Content disponível — sem precisar passar `--wordlist` toda vez.
- **Permutação de extensão** (`EXT_PERMUTE=1` nos perfis aggressive/deep): soma `.php`, `.json`, `.xml`, `.js`, `.bak`, `.zip`, `.sql`, `.env`, `.config`, `.txt`, `.log` às palavras da wordlist embutida — pega arquivo solto/backup que uma wordlist só de diretório não acha.
- **Wordlists técnicas automáticas** (`TECH_WORDLIST=1`): quando o fingerprint do host indica Oracle ORDS/APEX ou JBoss/WildFly, soma automaticamente caminhos específicos dessas stacks (`/ords/_/landing`, `/apex/f`, `/jmx-console`, `/management`, etc.) — sem precisar reconhecer a tecnologia na mão primeiro.

## v1.10.1 — correção crítica: filtro de falsos positivos não filtrava nada
- **Bug sério desde a v1.8**: a sondagem de caminhos conhecidos/wordlist comparava cada resultado com um "caminho aleatório" de referência (catch-all do host) usando o campo `.input` do httpx para casar os dois. Só que o `.input` de cada chamada já vem com o caminho testado embutido (o aleatório numa chamada, o da wordlist na outra), então os dois **nunca batiam** — a referência saía sempre vazia e **todo caminho testado era aceito como "confirmado"**, mesmo os inexistentes. Na prática, desde a v1.8 (`known-paths`) e em todo alvo que rodou a v1.10 (`wordlist`), os achados de API/Swagger/GraphQL/caminhos conhecidos eram só ruído — o mesmo conjunto de "achados" aparecia em qualquer host, independente do que o servidor realmente respondia.
- **Correção**: a comparação agora casa pelo host (authority extraído da URL real da resposta), não pelo campo `.input`. Testado com um cenário onde o host redireciona/bloqueia tudo igual (deve zerar) e outro com um caminho genuinamente diferente (deve aparecer) — confirmado nos dois.
- **Se você rodou qualquer versão entre a v1.8 e a v1.10, os achados de API/Swagger/GraphQL e os `known-paths`/`content-wordlist` daquelas runs não são confiáveis — vale rodar de novo.**

## v1.10.0 — wordlist de descoberta de conteúdo em português
- **Nova sondagem `wordlist`** (`PROBE_CONTENT=1`, `--no-wordlist`): soma a uma wordlist **PT-BR** embutida (~260 termos — admin, área-cliente, financeiro, segunda-via, ouvidoria, trabalhe-conosco, intranet, relatórios, licitações, etc., comuns em sites e portais de empresas brasileiras) uma wordlist externa opcional (`--wordlist ARQUIVO`, ex.: um arquivo do SecLists já instalado no Kali com `apt install seclists`). Útil porque muitos alvos brasileiros nomeiam diretórios/páginas em português, e as wordlists públicas mais usadas (SecLists etc.) são majoritariamente em inglês.
- Reusa o mesmo filtro de soft-404/catch-all dos caminhos conhecidos (`probe_paths_strict`, refatorado de `probe_known_paths` na v1.9): um achado só conta se o status/corpo diferir do comportamento do host para um caminho aleatório.
- Saídas: `processed/content-wordlist-status.txt`; URLs confirmadas entram no mapa via `raw/content-wordlist.txt`. Limite configurável `CONTENT_WORDLIST_MAX` (padrão 400 caminhos sondados).

## v1.9.0 — mineração de JavaScript
- **Nova etapa `jsmine`** (`JS_MINE=1`, `--no-jsmine`): baixa os `.js` em escopo (até `JS_MINE_MAX`=40 arquivos, 3 MB cada, somente GET) e extrai: **endpoints/rotas** (`/api/...`, `/rest/...`, strings de rota), **hosts externos** referenciados, **sourcemaps** (`sourceMappingURL`) e **possíveis segredos** (chaves AWS/Google, JWT, tokens Slack/GitHub, chave privada, `apiKey/secret/password` fixos) — **sempre mascarados**.
- Endpoints extraídos só entram no mapa se **confirmados** por GET e diferentes do comportamento catch-all do host (mesmo filtro dos caminhos conhecidos). Máx. `JS_MINE_PROBE_MAX`=300 sondagens.
- Saídas: `processed/js-endpoints.txt` (por frequência), `js-hosts.txt`, `js-sourcemaps.txt`, `js-secrets.tsv`, `js-endpoints-status.txt`; cópias dos JS em `jsmine/files/` (evidência). JS históricos (gau/wayback) entram pois já fazem parte de `js.txt`.
- `probe_known_paths` refatorado em `probe_paths_strict` (reuso).

## v1.8.0 — resultados confiáveis: sem falsos positivos e com triagem de hosts
- **Caminhos conhecidos sem falsos positivos**: `/swagger`, `/graphql`, `/api-docs`… só viram achado se forem diferentes do comportamento "catch-all" do host (status e hash/tamanho de um caminho aleatório). Redirects genéricos http→https, "tudo redireciona" e respostas 403/200 idênticas à do caminho aleatório são descartados. Antes, um host que redireciona tudo gerava dezenas de "APIs/Swagger/GraphQL" inexistentes (e classificava o app como "API").
- **Triagem de hosts** (`TRIAGE=1`, `--no-triage`): se nenhum endpoint do app responde 2xx/3xx/401 (só 403/404/5xx), katana, hakrawler, xnlinkfinder e subjs são pulados (status `skipped-triage`), e as screenshots ficam só na raiz. Fontes passivas (gau/waybackurls) e caminhos conhecidos continuam. `summary.json` ganha `"triaged"`.

## v1.7.1 — correção do katana e das screenshots
- **katana falhava em todos os apps (rc=2)**: os perfis passavam `-kf robotstxt,sitemapxml`, e o katana v1.8 só aceita **um** valor em `-kf` (`robotstxt`, `sitemapxml` ou `all`). Perfis normal/aggressive agora usam `-kf all` (profundidade ≥ 3); o light não usa `-kf`.
- Se o katana recusar os argumentos extras do perfil/CLI, ele é **repetido automaticamente só com o básico**; o status deixa de ficar `partial` por isso.
- **Erros de ferramentas nunca mais ficam invisíveis**: quando a ferramenta falha sem escrever erro, `logs/<ferramenta>.stderr` é mantido com o rc e o comando, e as últimas linhas aparecem no terminal.
- `summary.json` passa a contar screenshots `.jpeg` (antes mostrava 0).
- Mapa HTML: o 📷 agora reconhece o nome dos arquivos do gowitness (`https---host-443-caminho.jpeg`) e ignora capturas inconsistentes como `http://host:443/`.

## v1.7.0 — importar lista de URLs
- **`atl4sapp --import-urls LISTA.txt [--keep-dead]`** (também `sitemap --import-urls`): lê um `.txt` (uma URL ou host/caminho por linha; `#` comenta), normaliza, **distribui pelos apps existentes** conforme o host, aplica escopo/exclusões, **valida em HTTP e HTTPS** e adiciona ao mapa só as acessíveis (com `--keep-dead` adiciona também as inacessíveis, marcadas). Linhas sem esquema testam `https://` e `http://`.
- Relatório por URL em `reports/sitemap/import-<data>.tsv` (adicionada, já estava no mapa, descartada, fora do escopo, sem app, inválida). Hosts sem app indicam o comando `atl4sapp -u HOST` para criar o app.
- As URLs entram como edições manuais (`sitemap-edits.tsv`, nota `import:<arquivo>`), persistem entre execuções e não duplicam.

## v1.6.0 — HTTP e HTTPS testados separadamente + informações da página no mapa
- **HTTP e HTTPS sempre sondados** (`PROBE_BOTH_SCHEMES=1`, padrão): o httpx roda com `-nf` e o fallback curl testa os dois esquemas, mesmo quando o alvo veio com `http://` ou `https://`. Resolve o caso em que o HTTPS leva a um site diferente do HTTP. `live-urls.txt` passa a ter os dois, então o crawling cobre ambos.
- **Mapa do site (HTML)**: HTTP e HTTPS da mesma URL agora ficam no mesmo nó, com selos por esquema (`HTTPS 200`, `HTTP 301 → https`, `—` quando não visto). Detecta e destaca **divergências** (um esquema responde e o outro não, redirecionamento para outro host, títulos ou tamanhos muito diferentes) com `⚠`.
- **Informações da página**: título, servidor, tecnologias, tamanho, content-type, redirecionamento, tempo, IP e CDN (do httpx do pipeline; `--verify` usa httpx `-nfs` ou curl). Painel de detalhes, **screenshots do GoWitness no painel** (📷), Lista em tabela, novos filtros (HTTP+HTTPS, Só HTTPS, Só HTTP, Divergentes, Inacessíveis, Sem validar, Com screenshot), cartões-resumo, busca também por título/tecnologia e **exportação CSV**.
- `--verify*`/botões “Validar” testam também o esquema oposto (`SITEMAP_CHECK_BOTH=1`).

## v1.5.0 — projeto compartilhado com o ATL4SDNS
- **Mesmo projeto, em sequência**: o ATL4SAPP lê o `all-alive.txt` que o ATL4SDNS grava na raiz do projeto (ou `inputs/all-alive.txt`) e os dois usam as mesmas pastas (`inputs/`, `config/`, `history/`, `reports/`). Atalho: `atl4sdns --then-app` roda o DNS e em seguida o ATL4SAPP.
- **`inputs/exclude.txt` respeitado**: `host.exato.com` e `*.dominio.com` (mesma sintaxe do ATL4SDNS) viram regras de exclusão — hosts excluídos saem da lista de alvos e das URLs do mapa/relatórios.
- **Marcador `atl4s.project` unificado** (`PROJECT_SCHEMA=`, `PROJECT_NAME=`, `PROJECT_CREATED=`, `PROJECT_CREATED_BY=`): projetos criados pelo ATL4SAPP agora abrem no ATL4SDNS sem avisos; o formato antigo (`schema=`, `name=`…) continua sendo lido.

## v1.4.2 — banner no formato oficial da suíte (igual ao ATL4SVULN)
- Banner idêntico ao do ATL4SVULN: orbe + logo ATL4S + `SECURITY SUITE` + linha do escudo + tag do módulo (`A T L 4 S A P P · App Discovery Framework`) + linha `Atlas Security Suite · ATL4SAPP vX`. Cor do módulo violeta (`ATL4S_COLOR`, padrão 141).
- Impresso em sequência: **sem limpar a tela e sem fixar no topo** (acabou o espaço vazio). Animação de planeta removida; `--animation` apenas revela o banner linha a linha.

## v1.4.1 — banner padronizado e sem animação
- A animação do planeta agora é **opcional**: por padrão só aparece o banner estático; use `--animation` para ligar (`--no-animation` continua aceito).
- Banner refeito como um bloco único, **centralizado em 47 colunas** (planeta, wordmark ATL4S, tag do módulo, versão e slogan alinhados no mesmo eixo); removido o emoji de escudo (largura ambígua que desalinhava) e o texto agora é só de largura simples.
- Planeta do banner agora é um globo gerado por fórmula (21x9, simétrico), no lugar do contorno ASCII irregular; `planet.txt` próprio em `~/.atl4s/templates` continua tendo prioridade. Linha da versão encurtada para a largura do logo.
- O banner só é fixado no topo quando o terminal tem altura suficiente (banner + 10 linhas).

## v1.4 — validação de acesso no mapa do site
- Botões **✓ Validar novas / ✓ Validar todas / ✓ Validar este ramo / ✓ (por URL)** e opção "validar após adicionar" no diálogo de adicionar URL. Selos **● acessível** (verde) e **✕ inacessível** (vermelho) por URL e somados por pasta/host.
- Critério: *acessível* = HTTP 2xx/3xx/401/403/405 (o servidor respondeu); *inacessível* = sem resposta, 404/410, 5xx e demais. Sem seguir redirecionamentos, só URLs dentro do escopo, timeout `SITEMAP_CHECK_TIMEOUT` (padrão 10 s), 8 em paralelo.
- A página precisa do servidor local (`atl4sapp sitemap -u HOST --serve`) para validar, pois navegadores bloqueiam a leitura do status HTTP em arquivos locais (CORS). Em modo arquivo, o botão mostra o comando equivalente.
- CLI: `atl4sapp sitemap -u HOST --verify URL [--verify URL…] | --verify-new | --verify-all`.
- **Arquivos atualizados a cada validação**: `sitemap/checks.tsv` (histórico: URL, código, data, nota), `sitemap/sitemap-alive.txt`, `sitemap-dead.txt`, `sitemap-unchecked.txt`, e `processed/live-urls.txt` (+ acessíveis, − inacessíveis). `sitemap-urls.txt` continua com todas as URLs. Novas chaves: `SITEMAP_CHECK_TIMEOUT`, `SITEMAP_CHECK_MAX`.

## v1.3 — mapa HTML do site
- **Mapa do site por domínio/subdomínio** em `apps/<app>/sitemap/index.html`: todas as URLs e diretórios encontrados, em três visões — **Pastas** (árvore), **Organograma** (host → diretórios → páginas) e **Lista** — com busca, filtros (API, JS, GraphQL, Swagger, Arquivos, Params, Novas, Manuais), painel de detalhes e destaque de URLs novas.
- **Atualização ao vivo**: durante a descoberta o mapa é regravado a cada `SITEMAP_INTERVAL` s (padrão 5) e a página se atualiza sozinha (abre direto por `file://`, sem servidor). Status: *em andamento* / *concluído* / *interrompido* (Ctrl+C).
- **Editável**: adicionar URLs (só dentro do escopo), remover URL ou pasta inteira, notas, desfazer (Ctrl+Z), restaurar removidas, exportar/importar edições. As edições ficam em `sitemap-edits.tsv` (`ADD`/`DEL`/`TREE`/`NOTE`) e são reaplicadas em toda execução; o que você adiciona nunca é apagado pela ferramenta.
- Também por CLI: `atl4sapp sitemap [-u HOST] --add URL [--note TXT] | --remove URL | --remove-tree PREFIXO`, e `--serve` abre um servidor local (127.0.0.1, token + cookie) que salva as edições direto no projeto.
- Novos: `--no-sitemap`, `--sitemap-interval`, chaves `ENABLE_SITEMAP`, `SITEMAP_LIVE`, `SITEMAP_INTERVAL`, `SITEMAP_MAX_URLS`; `reports/sitemap/index.html` (índice de todos os apps); `processed/sitemap-urls.txt` (lista final = descobertas − removidas + adicionadas); bloco `sitemap` em `summary.json`.
- Segurança: dados entram na página só via `textContent`; links apenas http/https; CSP restritiva com hash SHA-256 do script; edições validadas e filtradas pelo escopo; sem `eval`.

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
