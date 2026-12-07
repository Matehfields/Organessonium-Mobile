# Google Play Data Safety - Organessonium

Este documento mapeia o comportamento do código em 31 de agosto de 2026. Ele
serve como base para o formulário Data Safety, mas as respostas finais devem ser
revisadas pelo responsável legal e comparadas com as definições vigentes no
Play Console.

## Premissas

- O Organessonium não possui backend próprio para arquivos.
- O usuário fornece um bot e uma estrutura Discord.
- Dados enviados ao Discord saem do dispositivo e, portanto, não devem ser
  tratados como puramente locais.
- HTTPS/WSS protege o transporte.
- A classificação de Discord como "prestador de serviço" e a aplicação da
  exceção de compartilhamento dependem dos termos usados pelo responsável.
  Na dúvida, declarar compartilhamento com terceiro é a opção conservadora.
- Não há Firebase, analytics, anúncios, atribuição ou crash reporting externo.

## Matriz de dados

| Tipo de dado | Acessado | Sai do dispositivo | Destino e finalidade | Obrigatório/opcional | Proteção e exclusão |
| --- | --- | --- | --- | --- | --- |
| Fotos | Sim | Sim, quando selecionadas manualmente ou incluídas no Backup da galeria | Discord configurado, para armazenamento, sincronização e visualização | Opcional e iniciado/configurado pelo usuário | HTTPS; bytes, chunks e miniaturas de novos uploads usam AES-256-GCM; metadados ficam legíveis; exclusão pode ser solicitada no app |
| Vídeos | Sim | Sim, nas mesmas condições | Discord configurado, para armazenamento, sincronização e visualização | Opcional | HTTPS; bytes e prévias 480p de novos uploads usam AES-256-GCM; metadados ficam legíveis |
| Áudio | Somente arquivo escolhido pelo seletor | Sim, se o usuário fizer upload | Discord configurado, para armazenamento | Opcional e pontual | Não há varredura ampla nem `READ_MEDIA_AUDIO`; novo payload criptografado antes do envio |
| Documentos e outros arquivos | Sim, após escolha | Sim | Discord configurado, para armazenamento e sincronização | Opcional e pontual | Novo payload criptografado; nome, MIME, tamanho e referências ficam em metadados legíveis |
| Conteúdo gerado pelo usuário | Sim | Sim | Nomes de arquivos/pastas, Markdown criado no app e estrutura enviada ao Discord | Opcional | Estrutura não é criptografada pelo app; usuário pode apagar pelo app ou administrar o Discord |
| Credenciais | Token do bot informado pelo usuário | Sim, enviado ao Discord para autenticação | Discord REST e Gateway | Necessário para usar o armazenamento real, dispensável no modo demo | Armazenado em secure storage local e enviado por HTTPS/WSS; nunca versionado ou enviado ao desenvolvedor |
| IDs e configuração de conta/serviço | IDs de guild, canal, fórum, thread e mensagem | Sim | Discord, para localizar e operar o armazenamento | Necessário quando configurado | Preferências locais em SQLite; IDs aparecem em metadados e chamadas Discord |
| Identificadores de arquivo e pasta | Sim | Sim | Discord, para reconstruir relações e chunks | Necessário para armazenamento | Legíveis em metadados e seriais; exclusão acompanha a remoção do item quando concluída |
| Informações de dispositivo | Nome e tipo do dispositivo sincronizado; rótulos técnicos genéricos da conexão Gateway | Sim | Discord, para organizar Dispositivos e manter presença do bot | Necessário apenas para sincronização/presença usadas | Nome/tipo aparecem em metadados estruturais; não são usados para publicidade |
| Atividade no app | Upload, download, exclusão, favoritos e estrutura de navegação geram estado funcional | Parcialmente | Discord recebe operações e metadados necessários; histórico detalhado de UI não é enviado a analytics | Vinculado à função solicitada | Checkpoints ficam locais; mensagens/threads Discord refletem as operações |
| Logs e diagnósticos | Sim, em falhas | Não automaticamente | Arquivo local privado e possível cópia em Downloads | Opcional para diagnóstico | Pode conter nome/ID, erro e stack trace; só sai se o usuário compartilhar manualmente |
| Localização | Não | Não | Não aplicável | Não aplicável | Nenhuma permissão de localização |
| Contatos | Não | Não | Não aplicável | Não aplicável | Nenhuma permissão de contatos |
| SMS e chamadas | Não | Não | Não aplicável | Não aplicável | Nenhuma permissão correspondente |
| Saúde, finanças e calendário | Não como categorias próprias | Não | O app pode armazenar qualquer documento escolhido, mas não interpreta essas categorias | Opcional como conteúdo de arquivo | Tratado como arquivo genérico escolhido pelo usuário |
| Mensagens pessoais | Não como serviço de mensagens | Não como categoria própria | O app cria mensagens técnicas no Discord para metadados e chunks | Funcional | Não declarar comunicação pessoal sem outra evidência |
| Analytics | Não | Não | Nenhum SDK encontrado | Não aplicável | Não coletado para analytics |
| Publicidade | Não | Não | Nenhum SDK ou identificador de anúncios encontrado | Não aplicável | Não coletado para anúncios |

## Criptografia e transporte

- REST e anexos usam HTTPS; o Gateway usa WSS.
- Novos bytes de arquivos, chunks, miniaturas e prévias 480p são criptografados
  com AES-256-GCM antes do upload.
- Metadados, nomes, tamanhos, datas, IDs, relações de pasta e seriais não são
  criptografados pelo aplicativo.
- O modo padrão usa uma chave derivável do protocolo e não deve ser apresentado
  como segredo exclusivo do usuário.
- O modo personalizado usa chave derivada por Argon2id e armazenada no secure
  storage. O desenvolvedor não mantém mecanismo de recuperação.
- Entradas legadas podem existir em texto simples.

## Controle e exclusão

- Upload manual, compartilhamento e abertura externa dependem de ação do
  usuário.
- Backup da galeria é opcional, exige ativação afirmativa e pode ser pausado ou
  desativado.
- Arquivos e pastas podem ser apagados pelo app. A remoção remota pode ficar em
  fila e o Discord pode manter backups conforme sua política.
- Desinstalação remove dados privados locais, mas não remove automaticamente o
  conteúdo Discord nem arquivos exportados para armazenamento público.
- Não existe conta Organessonium em servidor próprio para receber um pedido de
  exclusão centralizado. O usuário controla o Discord e os dados locais.

## Respostas sugeridas para o Play Console

As sugestões abaixo são conservadoras. Conferir os nomes exatos das categorias
na versão atual do formulário.

1. **O app coleta ou compartilha dados?** Sim. Arquivos e metadados saem do
   dispositivo para o Discord configurado.
2. **Dados são criptografados em trânsito?** Sim, por HTTPS/WSS.
3. **Usuários podem solicitar exclusão?** Sim para itens pelo app e diretamente
   no Discord, mas não afirmar exclusão instantânea de backups do Discord.
4. **Fotos e vídeos:** coletados para funcionalidade do app e, conforme a
   interpretação contratual do Discord, compartilhados com terceiro.
5. **Arquivos e documentos:** coletados para funcionalidade do app e
   potencialmente compartilhados com Discord.
6. **Credenciais ou informações de conta:** o token do bot é processado e enviado
   ao Discord. **DECISÃO DO DESENVOLVEDOR:** confirmar a categoria exata no
   formulário, pois não existe conta Organessonium própria.
7. **Identificadores:** IDs Discord, IDs de arquivo/pasta e nome/tipo do
   dispositivo são transmitidos para funcionalidade.
8. **Atividade no app:** não há analytics de interação. **DECISÃO DO
   DESENVOLVEDOR:** avaliar se operações materializadas como metadados Discord
   entram em "App interactions" na versão vigente do formulário.
9. **Diagnósticos:** não são enviados automaticamente. Marcar como não coletados
   fora do dispositivo, salvo se o processo de suporte passar a exigir upload.
10. **Localização, contatos, SMS, chamadas, analytics, publicidade e IDs de
    publicidade:** não coletados pelo código atual.
11. **Compartilhamento:** **DECISÃO DO DESENVOLVEDOR:** só aplicar exceção de
    prestador de serviço se os termos e o uso do Discord realmente atenderem à
    definição da Google Play. Caso contrário, declarar compartilhamento.
12. **Processamento temporário:** não usar essa exceção para arquivos enviados ao
    Discord, pois permanecem armazenados até exclusão.

## Revisão obrigatória antes do envio

- Preencher responsável, e-mail e público etário na política.
- Conferir a política de retenção e os termos atuais do Discord.
- Garantir que qualquer processo de suporte futuro não introduza upload de logs.
- Atualizar este documento se analytics, backend próprio ou novo SDK externo for
  adicionado.
