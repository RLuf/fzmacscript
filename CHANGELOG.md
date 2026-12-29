# Changelog

Formato: [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). Versões: `vN.NN`.

## [Unreleased]

### Added
- `CITATION.cff`, `README.md` and `README.pt-BR.md`: DOI of the Zenodo record, `10.5281/zenodo.25739003`, valid for all versions.

## [1.02] - 2026-12-29

Release de documentação: autoria e citação do projeto, com registro no Zenodo. O script funciona como na v1.01.

*English:* documentation release: authorship and citation of the project, with a Zenodo record. The script works as in v1.01.

### Added
- `CITATION.cff` and `.zenodo.json`: author, ORCID, license and third-party origins for citation and for the Zenodo record.
- `README.md` and `README.pt-BR.md`: row for them, and the license of KVM-Opencore in the credits.
- `tools/package.sh`: the packages carry both files.
- `release.yml`: the release notes end with the recommendation text.

### Changed
- `AGENTS.md` no longer asks for pull request reviews from Jules, GitHub Copilot and Gemini Code Assist.
- `AGENTS.md`: one branch per release version (`release/vN.NN`), kept as history, versioning and backup; `main` changes only through a pull request.

### Fixed
- HOWTO (pt-BR e English): o passo manual do `ignore_msrs` sobrescrevia o `/etc/modprobe.d/kvm.conf`; agora troca só a linha do `ignore_msrs` e guarda `kvm.conf.bak`, como o script.

## [1.01] - 2026-11-28

Script, launchers e CI mais robustos, release por tag ou disparo manual, e documentação em inglês e pt-BR.

*English:* hardened script, launchers and CI (OpenCore v21 fallback, `kvm.conf` kept intact, partial-VM hint, `root@` default in the Linux launcher, anonymous `install.sh` download), releases by tag or manual dispatch, and English + pt-BR documentation (README and HOWTO).

### Added
- OpenCore com fallback: se a última release do KVM-Opencore não baixar ou não aceitar o patch do modo legado, o script usa a v21 testada (`OPENCORE_V21` no `urls.conf`).
- Aviso de VM incompleta: se o script falhar depois do `qm create`, ele mostra o `qm destroy <id> --purge` (não apaga nada sozinho).
- `install.sh` baixa pela API pública sem credencial quando o repositório é público (gh e `GITHUB_TOKEN` continuam valendo para repo privado).
- README em inglês (`README.md`) com versão pt-BR (`README.pt-BR.md`) e HOWTO traduzido (`HOWTO-macos-snow-leopard-proxmox.en.md`).

### Changed
- CI: job Python fixado em ubuntu-24.04, pois o ubuntu-latest (26.04) não tem Python 3.9.
- CI: o upload do artefato de teste não derruba mais o job quando a cota de armazenamento de artefatos da conta lota; o empacotamento continua sendo o teste.
- Release (`.github/workflows/release.yml`): aceita disparo manual (`workflow_dispatch` com a tag `vN.NN`, criada pelo próprio GitHub) além do push de tag; roda em ubuntu-24.04, faz `bash -n` e `shellcheck` nos 4 scripts, confere o `config.plist` contra o patch e acha a entrada do CHANGELOG por texto exato (o ponto da versão não vira curinga).

### Fixed
- `linux/fzmacscript-remote.sh` sem usuário (`./fzmacscript-remote.sh 192.168.0.24`) conectava com o usuário local em vez de `root@`, porque `ssh -G` sempre imprime `user`. Agora só não usa root quando o `~/.ssh/config` define um User para o host.
- `kvm.ignore_msrs`: o script sobrescrevia o `/etc/modprobe.d/kvm.conf` inteiro, apagando outras opções. Agora troca só a linha dele e guarda `kvm.conf.bak`. Sem o módulo kvm carregado, explica o motivo em vez de quebrar no `cat`.

## [1.00] - 2026-10-17

Primeira versão estável. Cria no Proxmox VE uma VM pronta para instalar o Mac OS X 10.6 Snow Leopard (DVD retail) com OpenCore em modo legado.

*English:* first stable release. Creates a Proxmox VE VM ready to install Mac OS X 10.6 Snow Leopard (retail DVD) through OpenCore in legacy mode. It ships Linux/Windows SSH launchers, CI and release packaging.

### Added
- `pve-macos-legacy.sh`: script interativo que cria a VM (q35/OVMF, Penryn, SATA, e1000-82545em, vga std, applesmc), baixa e ajusta o OpenCore e extrai a partição HFS+ do DVD retail para um disco GPT.
- `lib/apm_hfs.py`: detecção do volume HFS+ (APM do DVD retail, HFS+/HFSX cru, aviso para .dmg).
- `lib/oc_legacy_patch.py`: modo legado do config.plist do KVM-Opencore:
  - `AllowRelocationBlock`;
  - CPUID falso de Skylake-SP removido, com `DummyPowerManagement` mantido;
  - kexts da família Lilu só a partir do Darwin 12;
  - `-v`.
- Launchers remotos: `linux/fzmacscript-remote.sh` e `windows/fzmacscript.ps1` (OpenSSH nativo).
- `install.sh`: baixa a última release no host (gh ou `GITHUB_TOKEN`), e `urls.conf` com as URLs de download.
- Testes unitários (`tests/`), CI (bash -n, shellcheck, unittest em Python 3.9/3.11/3.13, PSScriptAnalyzer) e release automática por tag (tar.gz Linux, zip Windows, SHA256SUMS).
- `docs/PROMPT-GUI.md`: prompt para a futura GUI multiplataforma orientada a agentes/IA.
- HOWTO completo (artigo para o Viva o Linux).

### Fixed
- Kernel panic `Spinlock acquisition timed out` / `pmap_flush_tlbs timeout` e instalador travado a 100% de CPU no 10.6. A causa era o CPUID falso e os kexts Lilu do config padrão do KVM-Opencore.
- Lista de disco de destino vazia: documentado que o disco vem cru e precisa ser formatado no Utilitário de Disco.
