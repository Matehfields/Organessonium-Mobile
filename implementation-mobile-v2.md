# Shared Storage V2 no Android

## Contrato e componentes

A referência de transporte é `implementation2.md`; `implementation.md` mantém
o contrato de versões. Não há variante criptográfica Android: os formatos
Encrypted Metadata V1, ORGAESGC V1, AES-256-GCM, HKDF, standard/custom e OSER
permanecem inalterados. Os índices JSON são zero-based; a API de criptografia
Dart recebe `index + 1` para o cabeçalho existente.

`DiscordRestStorageService` integra os parts `discord_rest_shared_storage.dart`
e `discord_rest_shared_upload.dart`. O primeiro cuida de catálogo, reservas,
journal, claims, referências e GC; o segundo prepara e agrupa os payloads.
`discord_rest_multi_attachment.dart` conserva o transporte dedicado e a retomada
dos layouts anteriores. Upload manual e Backup da galeria passam pelo mesmo
`UploadService`, `TransferManager` e transporte.

`StorageLayout` e `AttachmentReference` validam `storage` e `thumbnailRef`.
`FileMetadata`, `OrganessoniumFile`, histórico, cópias e checkpoints conservam
esses campos e os demais campos de extensão do desktop. SQLite v15 acrescenta
colunas JSON sem apagar os dados das versões anteriores.

## Identidade, catálogo e alocação

`SqliteSharedStorageLocalStore` gera um UUID-N aleatório por instalação, em um
banco separado do cache da interface. Não deriva esse `ownerId` do bot, de
hardware, de uma chave ou de identificadores do desktop. O mesmo banco serializa
as seções de escrita do foreground e de engines WorkManager dessa instalação.
Intenções são gravadas e descarregadas em disco fora da transação longa: uma
falha de rede não faz o SQLite desfazer a identidade de um POST já aceito.

O catálogo remoto decide a capacidade. Um pool aceita 256 `fileId` distintos;
novas versões e prévias de um membro não consomem outra vaga. Apenas pools
`open` do owner local admitem novas reservas. Uma retomada valida a identidade
e a reserva existente, inclusive quando o pool foi fechado para novas entradas.
Leitura de dados de outro owner é permitida; reserva e limpeza física não são.

Arquivos de até 1.073.741.824 bytes usam shared. Acima desse tamanho, o novo
payload usa dedicated. O primeiro post dedicated conserva o chunk unitário;
um novo pool shared começa com `storageControl` criptografado, sem attachment,
sob o título técnico `storage-<storageId>`.

Antes de criar o post, o app persiste a intenção com seu storageId. Se perder
a resposta, procura o título em threads ativas e arquivadas e autentica o
controle. Ausência ambígua, mais de um resultado ou controle incompatível
interrompem a operação; não há criação cega de um substituto.

O checkpoint recebe fileId/versionId/salt e alocação pendente antes da reserva.
Depois da confirmação remota, recebe storage/threadId e deixa o estado pendente.
Uma intenção local de alocação cobre a janela entre a reserva e esse ACK local.

## Journal

O mapping técnico `folderId: storage-v2` fica em `names`; seus registros ficam
na thread indicada no fórum `folders`. Ele não é pasta navegável, card, entrada
de Favoritos nem serial de usuário. Não são publicados registros operacionais
novos em `names`. Os registros antigos nesse canal continuam participando da
leitura.

A reprodução ordena por `BigInt(legacyNamesMessageId ?? messageId)`, com o ID
físico como desempate. A paginação usa o ID físico. Atualizações incrementais
leem até o frontier; uma cópia com origem lógica anterior provoca reprodução
completa. O catálogo selecionado é relido diretamente antes da reserva e do
batch, porque revision não é compare-and-swap. O cache normal de planos/recibos
é limitado; retomada percorre o journal para recuperar os planos da versão.
GC exige reprodução fresca completa. Schema ou tipo desconhecido bloqueia
alteração e limpeza, em vez de indicar catálogo vazio.

## Preparação, agrupamento e memória

O batcher agrupa originais, thumbnails e chunks 480p de arquivos diferentes,
sempre da mesma thread. Cada ciphertext tem nome UUID-N `.bin`. O multipart
usa `payload_json`, attachments locais e `files[0]` a `files[9]`. A resposta é
validada por nome exato, tamanho e IDs únicos, sem depender de sua ordem.

| Condição de memória/perfil | Attachments por mensagem | Attachments admitidos na preparação/envio |
| --- | ---: | ---: |
| Minimum ou pressão de memória | 2 | 4 |
| Standard ou automático até 4 GiB | 4 | 8 |
| Demais perfis, sem pressão | até 10 | até 20 |

A detecção existente de memória tem precedência sobre um perfil mais alto.
Uma rejeição específica de capacidade pode reduzir o limite até 1. O limite
individual continua em 20 MiB, incluindo os 70 bytes do envelope. Não existe
limite agregado antigo de 25 MiB para esses multiparts.

Há um batch shared em envio por serviço/engine. Arquivos passam pelos workers
já existentes; criptografia e geração de mídia mantêm a preparação pesada
serializada. Um permit é adquirido antes de gerar o ciphertext, incluindo os
anexos já em voo no orçamento. Dio lê arquivos como streams; não monta um
buffer de 200 MiB. Os números da tabela limitam ciphertext preparado, não
reservam essa quantidade de RAM.

Producers são registrados antes de aguardar o worker de arquivo. A agregação
espera 250 ms, envia ao completar o batch ou drena um batch parcial em até
5 segundos, evitando esperar por workers retidos pelo envio anterior. O pool
fica aberto durante producers pendentes; o último lease rearquiva. A leitura
de um anexo não adquire lease de escrita do pool. Threads bloqueadas ou sem
permissão não são substituídas por outro post.

## Confirmação, retomada e cancelamento

`storageBatchPlan` antecede o POST dos bytes. Após validar a resposta inteira,
`storageBatchReceipt` é confirmado remotamente antes de distribuir os ACKs aos
checkpoints individuais. O batchId de transporte é independente do batchId do
arquivo. Metadados só são publicados com todos os payloads necessários
confirmados. A preparação inicial permanece em 0%; o progresso real de geração
480p continua compondo o total.

Checkpoints sem layout continuam como 1; os de multi-attachment dedicado
continuam como 2; novos shared usam 3, com storage, versão, thumbnailRef e
alocação pendente. Um upload antigo não muda de layout ao ser retomado.
Source checksum e os parâmetros de criptografia são verificados antes de
reutilizar chunks confirmados.

HTTP 429 conserva o rate limiter/backoff. HTTP 400 genérico não é repetido.
Uma resposta perdida de payload não provoca novo POST automático: a retomada
relaciona plano, recibo, caption autenticado e attachments. A recuperação usa
planos remotos mesmo se a intenção local do batch estiver ausente. Após leitura completa e autenticada do pool, um plano sem mensagem de payload pode ser enviado novamente. Mensagens duplicadas, leituras incompletas e confirmações inválidas continuam bloqueando a publicação. Uma rejeição
definitiva conserva uma marca local que distingue o plano não enviado de uma
resposta incerta. Ciphertext necessário à reconciliação não é descartado.

Cancelar um participante não cancela os demais. Um batch já admitido confirma
seu recibo e os ACKs válidos antes da limpeza do participante cancelado. Se
todos forem cancelados, a requisição pode ser interrompida; seu resultado
incerto continua recuperável. Cada participante recebe seu motivo de
cancelamento, preservando a distinção entre timeout recuperável do Android e
cancelamento explícito, mesmo quando todo o multipart é interrompido.
Após reinício, reservas locais abandonadas são
comparadas com checkpoints e metadados frescos antes da limpeza.

## Leituras, streaming e caches

`chunkRefs` e `preview.video480p.chunkRefs` resolvem cada attachmentId exato;
thumbnailRef tem precedência sobre a referência unitária antiga. Declarações
novas inválidas não fazem fallback. O legado exige seleção unitária inequívoca.
Chunks continuam sendo baixados, autenticados e montados individualmente.

`PayloadMessageCache` mantém no máximo 256 DTOs por serviço, por thread/message,
com TTL de 30 segundos a partir da conclusão. GETs em voo são deduplicados;
cancelar um waiter não aborta os demais. Com todas as vagas pendentes, uma nova
resolução espera. PATCH/DELETE invalidam o DTO; CDN 403/404 renova pelo mesmo
attachmentId. Uma falha de autenticação não é tratada como expiração de URL.

O cache de conteúdo e miniaturas inclui arquivo, versão e identidade de
payload. A fila de miniaturas inclui essa identidade; mudanças conhecidas de
salt/thumbnailRef invalidam o provider. Um resumo OSER hidrata o metadata
completo antes de tentar selecionar o attachment de sua miniatura.

Leituras V2 e leituras legadas em um repositório com journal usam scopes
download/preview. Um download pausado mantém a referência com seu checkpoint.
No vídeo, limpar a chave Dart não libera o conteúdo remoto: o scope termina
depois do dispose nativo, inclusive quando a criação termina após um
cancelamento. O protocolo Flutter/Kotlin de chunks, seek e prefetch permanece
inalterado. O player nativo mantém a restrição aos hosts HTTPS do Discord.

## Alterações de metadata, versões e exclusão

Claims `storageMutation` são publicados como pending antes da alteração;
o menor ID lógico pendente para o arquivo vence. O app relê os metadados antes
de publicar e não completa claims de outro owner. Processos ativos dessa
instalação não são declarados abandonados por um timeout.

O scope file conserva conteúdo atual e histórico, incluindo storage e
referências de todas as funções de mídia. Renomear, mover, favoritar, enviar
à Lixeira e restaurar mantêm os attachments. Substituição cria outra versão,
sem mover/recriptografar versões anteriores. Pools estrangeiros e transições
shared/dedicated podem mudar o local da nova versão. O leitor conserva payloads
`syncRevision`; o Android não cria um sincronizador desktop ou formato novo de
revisão como efeito desta alteração.

Uma edição de nome, favorito ou pasta feita sobre um snapshot antigo aplica
somente os campos solicitados ao metadata mais recente, conservando a versão,
o histórico e as referências atuais. Um checkpoint dedicated que aponta para
um pool shared é recusado antes do envio; o app não escreve nele como dedicado.

A exclusão definitiva registra `storageCleanup` antes de remover metadata.
GC lê novamente catálogo, journal, índices de metadata, Lixeira, revisões,
reservas e referências de leitura. A busca mantém payloads relevantes às
threads alvo. JSON ilegível, permissão negada, timeout e schema desconhecido
impedem conclusão física; não são equivalentes a 404.

Em pool local, a mensagem é relida e seus IDs são comparados com o snapshot
antes de PATCH JSON contendo somente `attachments` a conservar. A resposta
precisa manter conteúdo e o conjunto exato de IDs. Attachments desconhecidos
são mantidos. Mesmo o último anexo passa por PATCH/validação antes de DELETE
da mensagem vazia. O controle e a thread shared nunca são apagados nessa ação.
O membro só sai após desaparecerem as proteções; `storageCleanupApplied`
registra conclusão. Dedicated/legado também passam pelas verificações de
referência antes de DELETE da thread.

Pools de outro owner e conteúdos ainda em leitura ficam com limpeza pendente.
A interface distingue esse estado da remoção lógica na Lixeira. O owner local
reprocessa suas limpezas no início do app, sem forçar recarga das pastas visíveis.

## Validação e limites operacionais

Os testes de transporte usam Dio e um servidor/CDN simulados, criptografia
real, persistência de checkpoints e reconstrução byte a byte. Cobrem lotes
mistos, respostas fora de ordem/incompletas, redução de capacidade, ACK perdido,
owner estrangeiro, pool cheio, versões, Lixeira, GC seletivo e scopes de vídeo.
Os vetores públicos C# existentes validam standard/custom e os três roles.
Testes do adaptador verificam que a referência dura até o dispose nativo.

Sem confirmação remota suficiente, um POST incerto conserva seu checkpoint e
pode exigir nova reconciliação; o app não adivinha se os bytes foram aceitos.
Não há TTL que autorize remover claims/referências de outra instalação. Uma
instalação sem acesso ao journal não pode prometer limpeza física de um pool.
O limite efetivo de agrupamento depende dos producers disponíveis, dos workers
do perfil e da memória, não apenas do máximo de dez aceito pelo protocolo.
Verificação real de streaming/seek contra o Discord exige uma sessão do usuário;
essa conta não é usada pelos testes automatizados desta implementação.

O Foreground Service de transferência e o WorkManager da galeria permanecem
os existentes. O timeout Android cancela os tokens e mantém os checkpoints em
`recovering`; o layout 3 conserva os ACKs e a alocação para essa retomada. A
preparação e os envios passam pelos mesmos recorders e notificações do upload
manual e da galeria.

O ensaio isolado em Android 8/API 28 usou SQLite real, geração nativa de
miniatura/480p, criptografia, reconstrução e os cards existentes, com API/CDN
simulados. A verificação visual distinguiu as duas imagens e suas miniaturas
na mesma thread. O identificador persistiu entre duas instâncias do store;
a geração de 480p publicou progresso real. Os temporários desse ensaio foram
removidos, sem limpar configurações, filas ou arquivos do usuário.

O teste cruzado real com os clientes desktop e Discord e o streaming/seek
nativo contra a CDN real não foram executados nesta tarefa. As verificações
de referências, renovação de URL e ciclo de vida do player usam fixtures e
MethodChannel simulado. A restrição nativa de hosts Discord foi mantida.

Validação automatizada executada nesta implementação:

- `flutter pub get`: dependências resolvidas, sem adicionar pacotes.
- `dart format lib test tool`: executado; os arquivos da alteração também
  passaram por uma verificação final de formato sem mudanças.
- `flutter analyze --no-pub`: nenhum problema encontrado.
- `flutter test --no-pub --reporter expanded`: 308 testes aprovados,
  incluindo regressões de legado, versões, Lixeira, transporte, criptografia
  e cancelamento de todos os participantes com motivos distintos.
- `flutter build apk --release`: APK normal compilado e instalado com `adb
  install -r`, preservando os dados. O SHA-256 instalado foi comparado ao APK
  de `build/app/outputs/flutter-apk/app-release.apk` e corresponde ao build.
  A abertura conectada à conta configurada não faz parte desse ensaio.

O `dart format .` esbarrou em um caminho gerado longo do Gradle no Windows;
a formatação foi aplicada às árvores de fontes, testes e ferramentas acima,
sem apagar os artefatos de build ou incluir mudanças de estilo não relacionadas.
