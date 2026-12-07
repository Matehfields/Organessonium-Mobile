# ADR 0002. Autoridade de recuperação no armazenamento compartilhado

**Contexto.** Um upload ou download pode ser interrompido entre o envio, a confirmação e a gravação local. O journal pode mudar em outro dispositivo durante esse intervalo.

**Decisão.** Retomar com checkpoints e snapshots autenticados quando o escopo, as referências e os cursores forem válidos. Conferir plano, recibo e publicação remotos em caso de estado incerto. Autorizar exclusão de payload pelo histórico remoto completo e pelas referências atuais.

**Consequência.** O caminho normal reutiliza trabalho salvo e paga o custo do replay completo em recuperação ou exclusão física. Uma alteração de formato precisa preservar a leitura de checkpoints antigos e ser verificada com fixtures desktop/mobile. Veja o [protocolo de transferências](../transfer_protocol.md).
