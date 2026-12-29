# AGENTS.md

Projeto **fzmacscript**: cria no Proxmox VE uma VM para instalar Mac OS X legado (10.6/10.7) com OpenCore. Repositório: `RLuf/fzmacscript` (público).

## Estrutura
- `pve-macos-legacy.sh`: script bash interativo, roda no host PVE como root. Depende de qm, pvesm, pvesh, curl, python3, sfdisk, losetup, gunzip e dd, e de `lib/` ao lado.
- `lib/apm_hfs.py`: acha o volume HFS+ (APM do DVD retail, HFS+ cru; detecta .dmg).
- `lib/oc_legacy_patch.py`: modo legado do config.plist do KVM-Opencore.
- `linux/fzmacscript-remote.sh`, `windows/fzmacscript.ps1`: launchers via SSH. Só copiam e executam no host.
- `install.sh`: baixa a última release no host (gh, GITHUB_TOKEN ou API pública se o repo for público).
- `urls.conf`: URLs (o script lê OPENCORE_API e OPENCORE_V21, o fallback testado).
- `opencore/`: config.plist v21 original, ajustado (gerado pelo patch) e diff.
- `tools/package.sh`: gera `dist/` (tar.gz Linux, zip Windows, SHA256SUMS).
- `docs/PROMPT-GUI.md`: prompt para a futura GUI.
- `HOWTO-macos-snow-leopard-proxmox.md`: manual/artigo (pt-BR); `HOWTO-macos-snow-leopard-proxmox.en.md` é a tradução. Mantenha os dois sincronizados com o script.
- `README.md` (English) e `README.pt-BR.md`: página inicial; mudou um, mude o outro.

## Validação
- `bash -n` e `shellcheck -S warning` em todos os .sh.
- `python3 -m unittest discover -s tests -v`.
- `opencore/config.plist` precisa ser igual ao resultado de `lib/oc_legacy_patch.py` sobre o original (teste e CI conferem).
- `tools/package.sh <versão>` precisa gerar os 3 arquivos.
- Teste real: no pv01 (192.168.0.24, `ssh pv01`), rodar o pacote com um VMID descartável. Com `qm monitor <id>` → `screendump`, conferir:
  - que o picker mostra "Mac OS X Install";
  - que o instalador chega na tela de idioma;
  - que a CPU do kvm fica ociosa (sem os 100% de travamento);
  - que não há panic depois de alguns minutos.
  Depois destruir a VM de teste.

## Pontos sensíveis
- Nunca usar `qm set --delete unusedN` para anexar um disco importado, porque isso apaga o volume. Use `qm disk import --target-disk`.
- O DVD retail como CD não é visto pelo OpenCore; o instalador vai em disco GPT.
- No modo legado, o `DummyPowerManagement` precisa continuar `true`. Não ponha `MinKernel` no bloco `Kernel > Emulate` (ele desligaria o DPM também).
- Não pré-formate o disco de destino pelo Linux (hfsprogs): o instalador trava. A formatação é pelo Utilitário de Disco.
- Clique sintético via QMP `input-send-event` não aciona botões do instalador; teste de GUI fica com o humano via noVNC.

## Workflow git
- Cada versão de release tem o seu ramo, `release/vN.NN` (o número da tag), guardado como histórico, versionamento e backup. Antes de qualquer mudança, conferir que o ramo da release atual existe no GitHub e trabalhar no ramo da próxima versão. A `main` só muda por pull request.
- Commits convencionais (`feat:`, `fix:`, `docs:`, `chore:`, `ci:`).
- Versões estáveis: tag anotada `vN.NN`, CHANGELOG atualizado (a release falha sem entrada da versão) e teste real feito antes.
- Atualizar README.md + README.pt-BR.md, CHANGELOG.md e este arquivo a cada mudança relevante.
- Mudou autor, licença ou projeto de terceiros nos créditos do README: mudar também `CITATION.cff` e `.zenodo.json`. O Zenodo arquiva cada release com os dados do `.zenodo.json` e gera um DOI permanente.
- Nunca versionar `archived/`, `historico/`, `dist/`, imagens (.iso/.img/.dmg) nem segredos. Tokens só via `gh auth` ou variável de ambiente.
- Release também por disparo manual do workflow `Release` (Actions → Release → Run workflow, campo `tag` = `vN.NN`): o GitHub cria a tag no commit da `main` e publica.
