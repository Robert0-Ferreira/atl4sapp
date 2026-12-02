# Arquitetura v1.1

```
bin/atl4sapp   parse CLI › resolve projeto › config em camadas › escopo › loop (contínuo) › run_all
lib/helpers    validações, processos, run_tool/launch      lib/jsonx    JSON próprio + wrappers jq
lib/config     parser .conf seguro, overrides, orçamento   lib/project  workspace/projeto/lock
lib/scope      regras → awk/RE2                            lib/discovery katana gau wayback hakrawler xnlinkfinder subjs
lib/parsing    normalização/classificação                  lib/assets   DNS→HTTP→registro→tipos→expansão
lib/technologies httpx/favicon/whatweb                     lib/screenshots gowitness + index.html
lib/runs       runs, diff, summary, baseline, manifest, history   lib/inventory + report  agregação/exportação
lib/deps       --install-deps/--update                     lib/app      orquestração por etapas (DO_*)
```
Fluxo por app: probe → tecnologias → descoberta (2 estágios paralelos) → parsing → ativos ∥ screenshots → registro/classificação/expansão → comparação → baseline → summary → manifest → history → `latest`.
Fim da rodada: `history_rebuild` → `inventory_build` → `export_reports`.
