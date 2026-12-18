# InstanceBot — perfis preliminares de três instâncias

Não é uma atualização instalável da V5. O código-fonte da V5 não foi recuperado. Os módulos Perl são metadados e classificadores de mensagens, sem hooks nem comandos de movimento, para futura integração. Não substituir a instalação atual.

Cada módulo expõe `profile()` e `classify_message($msg)`. A mensagem deve ser texto Unicode já decodificado. A recompensa é a confirmação de conclusão; derrota de chefe isolada não equivale à conclusão. Coordenadas são destinos de pacotes 0091 observados, não coordenadas de portais nem uma rota validada. Reentradas não devem incrementar progresso.

Faltam a identificação dos NPCs e coordenadas de interação, caminhos caminháveis, condições de avanço e integração com os hooks e persistência da V5. Não há testes em jogo. Não contém dados brutos das capturas.
