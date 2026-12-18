# InstanceBot - correcoes desta versao

## NPC de dificuldade

A Exploradora do Espaco Infinito e localizada exclusivamente pelas coordenadas `42,8`.
O plugin nao procura pelo nome `Exploradora Imprudente`, `#w0_0`, `#w0` nem por um ID de NPC.
A tarefa `Task::TalkNPC` recebe somente `x => 42` e `y => 8` para localizar o ator no tile.

As coordenadas ficam em `config.txt`:

```ini
explorer_x=42
explorer_y=8
```

## Entrada automatica

1. `ib start` envia `08D7 action=2` para criar a instancia.
2. O evento `npc_talk` le o texto decodificado em `args->{msg}` e identifica a confirmacao de criacao.
3. O loop principal envia `08D7 action=1` para solicitar a entrada.
4. O evento `npc_talk` identifica o convite do Gerenciador.
5. O evento `npc_talk_responses` recebe as opcoes decodificadas em `args->{responses}` e, quando reconhece `Sim` e `Nao/Não`, executa `talk resp 0`.
6. A mudanca para `1@infi` confirma a entrada.

Os hooks `npc_talk` e `npc_talk_responses` sao mantidos com esses nomes: o OpenKore os dispara depois de decodificar os pacotes e entrega `msg`/`responses`. O erro anterior era tentar ler `RAW_MSG` nesses callbacks.

## Timeout

O timeout agora usa `entry_wait_since`, atualizado em cada envio de criacao/entrada e ao selecionar Sim. Assim, uma tentativa de `ib resume` nao continua usando o horario antigo de criacao.

## Instalacao

1. Encerre ou descarregue o OpenKore.
2. Faca uma copia de seguranca da pasta atual `plugins/InstanceBot`.
3. Copie a pasta `InstanceBot` deste pacote para `plugins/InstanceBot`, substituindo os arquivos de codigo e `config.txt`.
4. Nao e necessario copiar arquivos `state` ou `logs`; eles sao mantidos/gerados pela instalacao local.
5. Abra o OpenKore e use `ib status`. Para um novo teste desde a criacao, use `ib reset` e depois `ib start`. Para retomar uma instancia ja criada, use `ib resume`.

A primeira validacao deve ser feita com `repeat=0`.


## Correcoes apos o teste real (01/12/2026)

### Confirmacao automatica do Gerenciador

O log mostrou que o hook de menu nao enviava a resposta mesmo com o convite detectado. A nova versao:

- Responde diretamente com `messageSender->sendTalkResponse(ID, 1)`, equivalente a `talk resp 0`.
- Confere somente se a primeira opcao do menu e `Sim`, porque a captura confirmou que ela e a opcao de entrada.
- Mantem um segundo caminho de verificacao no `mainLoop_pre`, consultando o estado decodificado `%talk` do OpenKore caso o callback do menu nao tenha tratado a resposta.
- Registra quando o menu foi respondido e aguarda a mudanca de mapa, tanto na criacao inicial quanto na reentrada apos morte.

### Recuperacao apos morte

O log mostrou que o personagem renasceu com HP/SP muito baixos e o InstanceBot enviou `action=1` quase imediatamente. Ele entrou na sala ainda sem recursos e morreu outra vez. Agora:

- Eventos `self_died` repetidos para a mesma morte nao reiniciam o temporizador.
- Apos renascer, o temporizador de recuperacao e reiniciado.
- A reentrada so e solicitada quando HP atinge 80% e SP atinge 35% (configuraveis).
- Se HP/SP nao forem recuperados em 180 segundos, o bot pausa em vez de repetir o ciclo de morrer/reentrar. Depois de verificar o `@restock` e o uso automatico de pocoes, pode-se executar `ib resume`.

Configuracoes novas em `config.txt`: `recovery_min_hp_percent`, `recovery_min_sp_percent` e `recovery_max_wait`.


## Correcoes de navegacao do Espaco Infinito (01/12/2026)

O log da segunda execucao mostrou que a sala `30,41` estava selecionando novamente o portal antigo em `(30,31)`. A saida cadastrada para a sala `30,41` fica perto de `(29,61)`.

A navegacao foi ajustada para:

- Validar um portal detectado pela proximidade com a coordenada de saida cadastrada para a sala atual (`portal_match_radius=8`).
- Ignorar portais distantes dessa saida, mesmo que ainda estejam na lista interna `portalsList` do OpenKore.
- Usar a coordenada de fallback da propria sala quando nao houver um portal atual valido proximo. Para a sala `30,41`, o destino passa a ser `(29,61)`, em vez do portal antigo `(30,31)`.
- Manter a distancia de aproximacao `1` do OpenKore e enviar um movimento final para o tile do portal (ou para a coordenada de fallback).
- Remover a chamada `sendTalk()` em objetos `Actor::Portal`: essa classe nao implementa esse metodo; a passagem de mapa ocorre por movimento ate o portal.
- Repetir o movimento para o portal/coordenada de saida durante as tentativas de espera por mudanca de mapa.

Configuracoes adicionadas/ajustadas em `config.txt`: `portal_match_radius=8` e `portal_arrival_distance=1`.

Validacao realizada nesta versao: sintaxe Perl do modulo `EndlessSpace.pl`; teste isolado da selecao de portal confirmando que o portal antigo `(30,31)` e ignorado quando a sala atual e `30,41`, que o fallback `(29,61)` e escolhido e que um portal proximo da saida atual e aceito. A navegacao real no mapa do servidor ainda precisa de confirmacao em execucao.


## Correcao de retomada da instancia ja iniciada (v4)

- `ib resume`, morte, desconexao e recarga do plugin marcam a execucao como retomada (`resume_mode=1`).
- Na sala inicial (`*,10`), se ja houver monstros proximos, o plugin conclui que a dificuldade ja foi iniciada e nao procura novamente a Exploradora.
- Se a Exploradora estiver visivel em `(42,8)`, o plugin ainda inicia a conversa normalmente; assim uma instancia apenas criada, mas que ainda nao teve dificuldade escolhida, continua podendo iniciar o desafio.
- Se a retomada ocorrer em uma sala diferente da inicial ou houver salas concluidas salvas, a etapa da Exploradora e ignorada imediatamente.
- Se for retomada na sala inicial, a NPC nao estiver visivel e ainda nao houver monstros, o plugin aguarda `explorer_resume_wait` segundos (padrao 30). Se continuar ausente, assume que a dificuldade ja foi escolhida e segue a progressao, em vez de ficar preso no log `Aguardando NPC`.
- Em `ib start` (instancia nova), a ausencia temporaria da NPC nao pula a dificuldade; o plugin continua aguardando a Exploradora.
- O estado `resume_mode` e salvo em `state/EndlessSpace.state` para sobreviver a reinicios.

