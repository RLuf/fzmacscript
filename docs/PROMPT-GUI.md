# Prompt — Interface multiplataforma do fzmacscript (orientada a agentes / IA)

> Cole o bloco abaixo, inteiro, numa sessão de um modelo de código (Claude Code, etc.) aberta na raiz deste repositório. Os trechos entre `{{ }}` são decisões em aberto. O modelo deve perguntá-las antes de codar, a não ser que você já as tenha preenchido.

---

```text
Você vai projetar e implementar a interface gráfica multiplataforma do projeto
fzmacscript (este repositório). Leia antes: README.md, AGENTS.md,
HOWTO-macos-snow-leopard-proxmox.md, pve-macos-legacy.sh, lib/*.py, urls.conf.

## 1. Contexto do domínio

O fzmacscript cria, num host Proxmox VE, uma VM pronta para instalar Mac OS X
legado (10.6 Snow Leopard / 10.7 Lion) a partir do DVD retail, com OpenCore.
Hoje existe um fluxo de terminal (pve-macos-legacy.sh) com as etapas:

  E1. Checagens do host (root, qm/pvesm/pvesh, VT-x/AMD-V, SSE4.2, python3, sfdisk)
  E2. kvm.ignore_msrs (consulta e, se o usuário aceitar, liga e persiste)
  E3. Escolha da imagem do instalador (ISOs em /var/lib/vz/template/iso)
  E4. Detecção do volume HFS+ (lib/apm_hfs.py -> offset, tamanho, nome | DMG | NADA)
  E5. Parâmetros da VM: VMID, nome, storage, disco (GB), cores, RAM, bridge,
      modelo de CPU, modo legado, verbose
  E6. Download do OpenCore (URL em urls.conf) e patch (lib/oc_legacy_patch.py)
  E7. Criação da VM (qm create), import do OpenCore em ide0
  E8. Disco do instalador: pvesm alloc + GPT (sfdisk) + dd do HFS+ + checagem "H+"
  E9. args do QEMU (applesmc/OSK, smbios, usb-kbd, cpu), ordem de boot
  E10. Ligar a VM e acompanhar o boot (screendump via qm monitor / noVNC)

Fatos que a interface precisa respeitar:
- Tudo que mexe na VM roda NO HOST Proxmox (como root). A GUI roda na máquina
  do usuário (Linux, Windows ou macOS) e fala com o host por SSH e/ou pela
  API REST do Proxmox (https://<host>:8006/api2/json, token de API).
- E8 é demorada (cópia de ~6,5 GB). Precisa de progresso, cancelamento e
  retomada segura.
- Erros conhecidos e suas causas estão na seção 9 do HOWTO. A interface deve
  reconhecê-los e mostrar a causa e a correção, não só o erro bruto.
- Picker do OpenCore: a entrada é "Mac OS X Install". O instalador mostra a
  lista de destino vazia até o disco ser formatado no Utilitário de Disco.
- Kernel panic "Spinlock acquisition timed out" / "pmap_flush_tlbs timeout"
  = config do OpenCore sem o patch legado (CPUID falso / Lilu).

## 2. Objetivo

Uma aplicação desktop multiplataforma (Linux, Windows, macOS) que:
  a) execute o fluxo E1–E10 com formulários, validação e progresso;
  b) exponha o MESMO fluxo como ferramentas (tools) para agentes de IA;
  c) permita alternar entre os modos de operação da seção 4.

## 3. Arquitetura obrigatória (independe do framework escolhido)

Camadas, com fronteiras explícitas:

  [core]     Biblioteca sem UI. Cada etapa E1–E10 é uma função/operação com
             entrada tipada, saída tipada, erros tipados e modo dry-run.
             Reaproveita lib/apm_hfs.py e lib/oc_legacy_patch.py (ou porta
             fiel com os mesmos testes). Nada de lógica de negócio na UI.
  [executor] Abstração de "onde roda": SSHExecutor (comandos no host) e
             ProxmoxAPIExecutor (REST). Interface única: run(cmd), upload,
             download, stream de saída, cancelamento.
  [tools]    Cada operação do core publicada como ferramenta com JSON Schema
             (nome, descrição, parâmetros, efeitos colaterais, se é
             destrutiva, se precisa de confirmação). Expor também como
             servidor MCP (Model Context Protocol) via stdio, para qualquer
             cliente de agente usar sem a GUI.
  [agent]    Orquestrador opcional: recebe um objetivo em linguagem natural,
             planeja usando só as ferramentas de [tools], pede confirmação
             humana antes de qualquer operação destrutiva e registra cada
             passo no log de auditoria.
  [ui]       A interface gráfica. Consome [core] e [agent]; nunca chama
             comandos de shell diretamente.

Requisitos transversais:
- Log de auditoria append-only (JSONL): timestamp, operação, parâmetros
  (segredos mascarados), quem decidiu (humano | agente), resultado.
- Segredos (senha SSH, token da API Proxmox, chave de API do provedor de IA)
  ficam no cofre do sistema operacional (Keychain / Credential Manager /
  Secret Service). Nunca em arquivo de config versionado nem em log.
- Operações destrutivas (qm destroy, sobrescrever disco, mudar ignore_msrs)
  exigem confirmação explícita, inclusive quando o agente as propõe.
- Internacionalização com pt-BR padrão e English.
- Tudo testável sem um Proxmox real: executor falso que grava/reproduz
  sessões, mais testes de contrato das ferramentas.

## 4. Modos de operação (o usuário alterna em tempo de execução)

  M1. Assistente clássico: wizard passo a passo E1–E10, sem IA.
  M2. Copiloto: o wizard continua no comando, e um painel lateral de chat
      explica a etapa atual, lê os logs/screendumps e sugere valores. As
      sugestões só entram com um clique do usuário.
  M3. Orientado a agentes: o usuário descreve o objetivo ("VM de Snow
      Leopard no pv01, 64 GB, 2 cores"). O agente monta o plano, mostra-o
      como checklist editável e executa etapa por etapa, parando em cada
      confirmação. O usuário pode pausar, editar o plano ou assumir o
      controle manual a qualquer momento.

{{MODO_INICIAL: M1 | M2 | M3}}

## 5. Telas mínimas

- Hosts: cadastro de hosts Proxmox (SSH e/ou API), teste de conexão, status
  (versão do PVE, CPU, ignore_msrs, storages, ISOs).
- Nova VM: o fluxo E1–E10 (wizard em M1/M2, checklist do plano em M3).
- Execução: progresso por etapa, saída ao vivo, cancelar, tempo estimado do dd.
- Console: noVNC embutido da VM, ou screendump periódico com botão de
  atualizar, e envio de teclas.
- VMs: lista das VMs criadas pelo fzmacscript (tag no Proxmox), ações
  ligar/desligar/destruir (com confirmação), "remover disco do instalador".
- Diagnóstico: reconhece padrões conhecidos no log/tela (seção 1) e mostra
  causa e correção.
- Configurações: urls.conf editável, provedor/modelo de IA, idioma, cofre.
- Auditoria: visualização e exportação do log JSONL.

## 6. Decisões em aberto (pergunte antes de implementar)

  {{FRAMEWORK_UI}}       ex.: Tauri (Rust + web), Electron, Flutter, Qt/PySide,
                         .NET MAUI/Avalonia, Wails (Go + web)
  {{LINGUAGEM_CORE}}     ex.: Python (reuso direto de lib/), Rust, Go, TypeScript
  {{PROVEDOR_IA}}        ex.: Anthropic API, modelo local (Ollama/LM Studio), ambos
  {{TRANSPORTE_HOST}}    SSH, API Proxmox, ou ambos
  {{EMPACOTAMENTO}}      formatos por SO (AppImage/deb/rpm, MSI/winget, dmg)
  {{TELEMETRIA}}         nenhuma | opt-in local
  {{LICENCA}}            manter GPLv2 do projeto ou outra

Para cada decisão, apresente as opções com os prós e contras no contexto
deste projeto e espere a escolha.

## 7. Entregáveis e critérios de aceite

1. Documento de arquitetura (docs/gui/ARCHITECTURE.md) com diagrama das
   camadas e o contrato (JSON Schema) de cada ferramenta.
2. [core] + [executor] com testes. Os testes atuais (tests/) continuam
   passando, e a saída de E4/E6 é idêntica à do script bash para as mesmas
   entradas.
3. Servidor MCP de [tools] funcionando via stdio, testado com um cliente MCP.
4. [ui] com M1 completo. M2 e M3 atrás de feature flag até ficarem estáveis.
5. CI (GitHub Actions) com build e testes nos três SOs e artefatos
   empacotados na release por tag vN.NN, seguindo .github/workflows.
6. Atualizar README.md (pt-BR + English), CHANGELOG.md e AGENTS.md.

Restrições:
- Não remova nem quebre o fluxo de terminal (pve-macos-legacy.sh): ele
  continua sendo a referência e o fallback.
- Nada de segredos em código, testes ou fixtures.
- Antes de cada etapa grande, mostre o plano. Ao terminar, diga o que foi
  verificado de verdade e o que ficou sem verificar.
```

---

## Notas para quem for usar

- O prompt foi escrito pra servir tanto pra uma GUI "tradicional" (M1) quanto pra uma orientada a agentes (M3), já que essa definição ainda está em aberto. As camadas `[tools]`/MCP fazem os dois caminhos usarem o mesmo núcleo.
- Se a ideia ficar mais clara, preencha os `{{ }}` antes de colar, e o modelo pula as perguntas.
