# Roadmap v1.4

1. **Contrato ATL4SVULN**: congelar `manifest.json`/`asset-types.json` como schemas versionados (JSON Schema) e comando `atl4sapp export --for vuln`.
2. **Escopo assinado**: `scope.txt` com hash registrado no `manifest` para provar qual escopo valeu em cada run.
3. **Alertas no modo contínuo**: webhook/e-mail só quando `new-assets`/`new-api` ≠ vazio; janela de silêncio.
4. **Fingerprint de favicon**: mapa hash→produto e correlação entre ativos (mesmo favicon = mesma aplicação).
5. **Diff semântico**: detectar mudança de tecnologia/título/status por ativo entre runs, não só URLs novas.
6. **Fila persistente e retomada** (`--resume`) de runs interrompidos.
7. **Testes automatizados** (bats) com stubs de ferramentas e CI; verificação real contra as versões atuais de cada ferramenta.
8. **Relatório HTML navegável** por app com árvore de caminhos e filtros (sem JS externo).
9. **Integração ATL4SDNS** via arquivo de manifesto do projeto (sem depender de `all-alive.txt`).
10. **Perfis customizados** (`config/<nome>.conf` livre) e limites por host (rate por alvo).

## Concluído
- v1.3: mapa HTML editável do site, atualizado ao vivo.
- v1.4: validação de acesso das URLs do mapa (botões + CLI) com atualização dos .txt.
