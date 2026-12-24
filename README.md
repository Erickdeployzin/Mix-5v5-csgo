# Mix Competitivo 5x5 — CS:GO Legacy

Plugin SourceMod desenvolvido para gerenciar partidas competitivas 5x5 no CS:GO Legacy, com sistema de READY, balanceamento de equipes, votação, pausa, transferência de dinheiro, preferências de armas e gravação de demos GOTV.

## Informações

- **Nome:** Mix Competitivo 5x5
- **Versão:** 2.8
- **Desenvolvedor:** Erick deploy & Mix Team
- **Jogo:** CS:GO Legacy
- **Framework:** SourceMod
- **Linguagem:** SourcePawn

## Funcionalidades

### Sistema de READY
- Comandos `.ready` e `.r` para confirmar presença.
- Comandos `.unready` e `.ur` para cancelar a confirmação.
- HUD com quantidade de jogadores prontos.
- Inicialização automática quando o número necessário de jogadores estiver pronto.
- Comando administrativo para forçar o início da partida.

### Gerenciamento de equipes
- Controle de equipes CT e TR.
- Limite de jogadores por equipe.
- Bloqueio de alterações indevidas de equipe.
- Balanceamento automático entre as equipes.
- Controle de entrada de jogadores durante a partida.

### Sistema de votação
- Votação para expulsar jogadores.
- Sistema de aprovação baseado nos votos.
- Controle de pausa e retomada da partida.
- Jogadores podem solicitar pausa e votar para despausar.

### Transferência de dinheiro
- Menu para selecionar o jogador que receberá o dinheiro.
- Transferência por valor informado no chat.
- Sistema de transferência rápida pelo comando `!jt`.
- Cancelamento da operação pelo chat.

### Preferências de armas
Os jogadores podem configurar suas armas preferidas:

- M4A4 ou M4A1-S.
- P2000 ou USP-S.
- Tec-9, Five-SeveN ou CZ75-Auto.
- Desert Eagle ou R8 Revolver.

As preferências são armazenadas em banco de dados MySQL.

### Sistema GOTV
- Inicialização e verificação do GOTV.
- Gravação automática de demos.
- Nome personalizado para os arquivos.
- Identificação da partida por mapa e data.
- Tentativa de recuperação da gravação quando o SourceTV desconecta.

## Requisitos

- Servidor CS:GO Legacy.
- SourceMod instalado e funcionando.
- Compilador SourcePawn (`spcomp`).
- Banco de dados MySQL, caso queira persistir as preferências de armas.
- GOTV habilitado, caso queira utilizar a gravação automática de demos.

## Instalação

### 1. Compilação

Coloque o arquivo `mix5v5.sp` na pasta de compilação do SourceMod.

Compile utilizando:

```bash
spcomp mix5v5.sp
```

O processo deverá gerar:

```text
mix5v5.smx
```

### 2. Instalação do plugin

Copie o arquivo compilado para:

```text
csgo/addons/sourcemod/plugins/
```

Reinicie o servidor ou carregue o plugin pelo console:

```text
sm plugins load mix5v5
```

### 3. Configuração

Na primeira inicialização, o SourceMod gera o arquivo:

```text
csgo/cfg/sourcemod/mix5v5.cfg
```

Principais configurações:

| ConVar | Padrão | Descrição |
|---|---:|---|
| `sm_mix_minplayers` | 10 | Quantidade padrão de jogadores necessária |
| `sm_mix_autostart` | 1 | Ativa o início automático |
| `sm_mix_votekick` | 1 | Ativa a votação para expulsar jogadores |
| `sm_mix_readyhud` | 1 | Ativa o HUD de READY |
| `sm_mix_balance` | 1 | Ativa o balanceamento automático |
| `sm_mix_overtime` | 1 | Ativa o overtime |
| `sm_mix_ot_rounds` | 5 | Quantidade de rounds do overtime |
| `sm_mix_record_demo` | 1 | Ativa a gravação automática de demos |
| `sm_mix_demo_prefix` | `mix5v5_` | Prefixo dos arquivos de demo |

Os valores podem ser alterados nesse arquivo de configuração.

## Banco de dados MySQL

O plugin utiliza a configuração `mix_guns` do arquivo:

```text
csgo/addons/sourcemod/configs/databases.cfg
```

Adicione:

```text
"Databases"
{
    "mix_guns"
    {
        "driver"   "mysql"
        "host"     "127.0.0.1"
        "database" "nome_do_banco"
        "user"     "usuario_mysql"
        "pass"     "senha_mysql"
        "port"     "3306"
    }
}
```

Crie um banco de dados MySQL e conceda ao usuário as permissões necessárias.

O plugin cria automaticamente a tabela:

```sql
CREATE TABLE IF NOT EXISTS mix_guns_prefs (
    authid VARCHAR(32) PRIMARY KEY,
    m4 INT,
    pistolct INT,
    cz INT,
    deagle INT
);
```

A tabela armazena as preferências de armas de cada jogador pelo SteamID.

Caso a configuração `mix_guns` não exista, o código tenta utilizar a conexão `default` do SourceMod.

## Comandos

### Jogadores

| Comando | Descrição |
|---|---|
| `.ready` / `.r` | Ficar pronto |
| `.unready` / `.ur` | Cancelar READY |
| `!ready` / `sm_ready` | Ficar pronto |
| `!unready` / `sm_unready` | Cancelar READY |
| `!status` | Consultar o estado da partida |
| `!guns` / `!gun` | Abrir preferências de armas |
| `!m4` | Configurar preferência de M4 |
| `!m4a4` | Selecionar M4A4 |
| `!m4a1s` | Selecionar M4A1-S |
| `!m4a1` | Comando alternativo de M4 |
| `!pause` | Solicitar pausa |
| `!unpause` | Solicitar retomada |
| `!transfer` | Abrir transferência de dinheiro |
| `!darmoney` | Abrir transferência de dinheiro |
| `!pix` | Abrir transferência de dinheiro |
| `!money` | Abrir transferência de dinheiro |
| `!quicktransfer` | Iniciar transferência rápida |
| `!jt` | Selecionar jogador para transferência rápida |

### Administradores

| Comando | Descrição |
|---|---|
| `sm_vk` | Abrir votação para expulsar jogador |
| `sm_forceready` | Forçar READY/início conforme a implementação |
| `sm_fs` | Comando administrativo de início |
| `sm_fr` | Comando administrativo relacionado ao READY |

Os comandos administrativos registrados pelo plugin exigem `ADMFLAG_GENERIC`.

## Gravação de demos

Com a opção abaixo ativada:

```cfg
sm_mix_record_demo 1
```

O plugin utiliza o GOTV para gravar as partidas.

O prefixo pode ser personalizado:

```cfg
sm_mix_demo_prefix "mix5v5_"
```

Verifique se o servidor possui GOTV habilitado e espaço suficiente para armazenar os arquivos.

## Estrutura esperada

```text
csgo/
├── addons/
│   └── sourcemod/
│       ├── configs/
│       │   └── databases.cfg
│       └── plugins/
│           └── mix5v5.smx
└── cfg/
    └── sourcemod/
        └── mix5v5.cfg
```

## Observações técnicas

Antes de utilizar em um servidor público ou de produção, considere os seguintes pontos da implementação atual:

- A votação de expulsão não impede votos duplicados do mesmo jogador.
- O alvo da votação utiliza índice de cliente, o que exige cuidado com desconexões e reutilização de slots.
- A chamada `FinishMatch()` está comentada no evento de encerramento da partida. Portanto, o encerramento e a limpeza de estado precisam ser revisados.
- A contagem de jogadores ativos pode incluir espectadores, enquanto o READY exige que o jogador esteja em CT ou TR.
- A transferência de dinheiro precisa de validação adicional de limites e valores máximos.
- As consultas SQL utilizam concatenação de strings; prepared statements são recomendados.
- O comportamento do GOTV, das preferências de armas e das transferências deve ser testado no servidor real.

Esses pontos são importantes para evitar inconsistências durante partidas competitivas.

## Licença

Defina aqui a licença escolhida para a publicação do projeto no GitHub.

## Créditos

**Desenvolvimento:** Erick deploy & Mix Team

Perfil: https://steamcommunity.com/id/Erickdeployzin/
