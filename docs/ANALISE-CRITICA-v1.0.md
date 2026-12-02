# Análise crítica da arquitetura v1.0 e decisões da v1.1

| Área | Problema na v1.0 | Decisão na v1.1 (justificativa) |
|---|---|---|
| Acoplamento | Caminho fixo `~/hacking/alvos`; só funcionava no layout do autor | Conceito de **projeto** (`atl4s.project`) com resolução por prioridade; legado só se explícito — portabilidade e testabilidade |
| Segurança | Config validada, mas escopo por regex ad hoc; `grep -P`; args de ferramentas só parcialmente filtrados | Motor de escopo único (awk compartilhado), validação de regex, deny-list por ferramenta, checagem de dono/permissão das libs, sem `eval`/`source` |
| Concorrência | Sem trava por projeto; `latest` com lock por app apenas | `flock` por projeto; registros append-only; `mv -T` atômico |
| Perda de dados | Resultados espalhados; sem baseline; interrupção deixava run ambíguo | `.incomplete`/`INCOMPLETE`, baseline append-only, histórico imutável, manifesto SHA-256 |
| Dependência de jq | `summary.json` exigia jq | JSON próprio em bash puro; jq só para ler saída de terceiros, isolado em `jsonx.sh` |
| Desempenho | Rate/threads por app, sem orçamento global; parse em múltiplos greps | `GLOBAL_RL/GLOBAL_THREADS` divididos; classificação de URLs em passada única |
| Ativos | Sem detecção de wildcard DNS, sem registro de conhecidos, sem tipos | Wildcard por sondagem aleatória, registro `known-assets.tsv`, `asset-types.json` por regras editáveis |
| UX | Um único fluxo monolítico; sem relatórios | Subcomandos por etapa com reaproveitamento, `--json/--csv/--html`, `--where`, `index.html` de screenshots |
| Integração futura | Saídas sem contrato | `manifest.json` (role/path/linhas/sha256) + schemas `atl4s.*/1` |

Pontos que continuam frágeis: flags de ferramentas de terceiros mudam entre versões (por isso `--check` mostra versões); `getent` como fallback de DNS é lento; o modo contínuo é um laço em primeiro plano (use systemd/tmux).
