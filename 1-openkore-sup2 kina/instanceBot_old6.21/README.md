# InstanceBot - OpenKore

Versao inicial para automatizar a instancia Espaco Infinito com base no arquivo PCAPNG enviado.

## O que foi identificado na captura

- Mapa: `1@infi.gat`.
- Nome enviado no pacote de entrada: `Infinite Space`.
- Pacote de entrada observado: `08D7`, com 28 bytes.
- Acao `2`: criacao da instancia.
- Acao `1`: entrada/reentrada na instancia.
- NPC de dificuldade: localizado por coordenadas fixas `42,8`; o log mostrou os atores `#w0_0` e `#w0` no mesmo tile. O plugin nao usa nome nem ID para seleciona-lo.
- A captura escolheu a segunda opcao de dificuldade, equivalente a `hard`.
- Mensagem de sala limpa: `Esta area esta segura. Atravesse a passagem para a proxima area.`
- Mensagem de conclusao: `Parece que nao ha outro caminho a partir daqui... e melhor voce voltar para fora.`
- Comando de saida observado depois da instancia: `@go 17`.

A captura mostra uma primeira passagem parcial, uma saida com `@go 17`, uma nova entrada com a acao `1` e a continuacao do percurso ate a mensagem final. Isso confirma a reentrada e a preservacao de progresso entre as duas passagens. O PCAP, isoladamente, nao comprova que a primeira saida foi causada por morte; por isso a recuperacao tambem usa os eventos `self_died` e `self_resurrected` do OpenKore.

## Compatibilidade com o Task framework do OpenKore

O OpenKore representa o fim de uma tarefa com `Task::DONE`, tanto quando ela termina normalmente quanto quando termina com erro. Para distinguir os casos, o plugin consulta `getError()`. Nao existe um status `Task::ERROR`; por isso, esta versao nao utiliza essa constante.

## Instalacao

1. Extraia a pasta `InstanceBot` dentro da pasta `plugins` do OpenKore.
2. Confirme que o OpenKore possui os dados do mapa `1@infi`.
3. Abra `plugins/InstanceBot/config.txt`.
4. Mantenha `repeat=0` no primeiro teste.
5. Inicie o OpenKore e use `ib start` no console.

Comandos:

- `ib start` - cria uma instancia nova.
- `ib resume` - tenta entrar novamente na instancia existente, preservando o progresso local.

## Correcoes desta revisao

- Os hooks `npc_talk` e `npc_talk_responses` foram mantidos: sao os nomes usados pelo OpenKore para os eventos ja decodificados. O codigo agora le `args->{msg}` e `args->{responses}`, em vez de tentar decodificar `RAW_MSG` nesses callbacks.
- Depois da mensagem de criacao bem-sucedida, o plugin envia automaticamente `08D7 action=1` para solicitar a entrada. Quando o menu Sim/Nao chega, seleciona `talk resp 0`.
- A Exploradora e localizada exclusivamente em `explorer_x=42` e `explorer_y=8`, usando `Task::TalkNPC` por coordenadas.
- O timeout agora usa `entry_wait_since`, atualizado a cada pacote de criacao/entrada e ao selecionar Sim. Uma tentativa nova nao herda o horario antigo de criacao.
- `ib status` - mostra a fase atual e quantas salas foram marcadas como limpas.
- `ib stop` - pausa o InstanceBot sem limpar tarefas de outros plugins.
- `ib reset` - apaga o estado local salvo.

## Comportamento

- O plugin nao substitui a IA de combate do OpenKore. A IA normal continua responsavel por atacar.
- O InstanceBot nao usa `AI::clear`, nao troca o modo global da IA e nao remove tarefas de outros plugins.
- Antes de iniciar uma rota ou conversa, verifica se ja existe uma tarefa `Route`, `MapRoute` ou `TalkNPC`; se existir, aguarda.
- A mensagem do servidor que confirma a sala segura e o principal gatilho para avancar.
- Salva as salas concluidas em `state/EndlessSpace.state` para tentar continuar depois de morte, desconexao ou reinicio do plugin.
- Prefere portais detectados pelo OpenKore. As coordenadas extraidas da captura sao apenas fallback.
- A saida automatica usa `exit_command=@go 17`. Para desativar, deixe o valor vazio.
- Para repeticao automatica, ajuste `repeat=1`. `repeat_count=0` significa sem limite; use com cautela.

## Limites desta versao

Este e um primeiro pacote de implementacao, nao uma validacao final em servidor ao vivo. O envio bruto do pacote `08D7` foi derivado da captura e depende de o servidor e a versao de protocolo serem os mesmos. O plugin foi estruturado para parar em seguranca quando nao reconhece uma sala, nao encontra um portal ou nao consegue concluir uma rota.

A coordenada de portal e dinamica quando o OpenKore consegue detectar o ator Portal. A tabela de fallback foi extraida das posicoes observadas na captura e pode precisar de ajuste caso o servidor escolha outro caminho/portal.

Antes de ativar repeticao ilimitada, teste uma execucao com `repeat=0` e confira `logs/InstanceBot.log`.


### Navegacao dos portais do Espaco Infinito

O InstanceBot cruza a lista de portais do OpenKore com a coordenada de saida esperada da sala atual. Portais antigos que estejam longe da saida cadastrada sao ignorados. Se nao houver um portal valido proximo, o bot usa a coordenada de fallback daquela sala. Ao chegar, envia movimento para o tile do portal ou para a coordenada de saida; nao tenta abrir dialogo com objeto `Actor::Portal`.


## Correcao de retomada da instancia ja iniciada (v4)

- `ib resume`, morte, desconexao e recarga do plugin marcam a execucao como retomada (`resume_mode=1`).
- Na sala inicial (`*,10`), se ja houver monstros proximos, o plugin conclui que a dificuldade ja foi iniciada e nao procura novamente a Exploradora.
- Se a Exploradora estiver visivel em `(42,8)`, o plugin ainda inicia a conversa normalmente; assim uma instancia apenas criada, mas que ainda nao teve dificuldade escolhida, continua podendo iniciar o desafio.
- Se a retomada ocorrer em uma sala diferente da inicial ou houver salas concluidas salvas, a etapa da Exploradora e ignorada imediatamente.
- Se for retomada na sala inicial, a NPC nao estiver visivel e ainda nao houver monstros, o plugin aguarda `explorer_resume_wait` segundos (padrao 4). Se continuar ausente, assume que a dificuldade ja foi escolhida e segue a progressao, em vez de ficar preso no log `Aguardando NPC`.
- Em `ib start` (instancia nova), a ausencia temporaria da NPC nao pula a dificuldade; o plugin continua aguardando a Exploradora.
- O estado `resume_mode` e salvo em `state/EndlessSpace.state` para sobreviver a reinicios.


## V5.6

Veja V5.6.md: coleta de recompensas MVP antes do portal, dificuldade normal e retomada em 4 segundos.

## V5.7

Veja V5.7.md: retorno a Jawaii apos ressuscitar, cura e reentrada na instancia existente.

## V5.8

Veja V5.8.md: retomada em andar de MVP com bau ausente, sem registrar coleta ficticia.

### v5.9
Consulte `V5.9.md` para a recuperacao de reconexao e os modos de coleta de recompensas. A dificuldade normal e `explorer_resume_wait=4` permanecem os padroes.
