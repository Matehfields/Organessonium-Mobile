# Protocolo de transferências e segurança dos dados

[Identidades](#identidades) · [Escrita e leitura](#escrita-e-leitura) · [Recuperação](#recuperação) · [Verificação](#verificação)

## Identidades

| Camada | Identidade e responsabilidade |
| --- | --- |
| `names` | `folderIndex` liga o `folderId` estável ao post de metadados e ao descritor de serial. |
| Fórum `folders` | Metadados de filhos no post do pai. `namesMessageId` identifica a mensagem que hidrata o registro completo. `fileId` identifica a entrada lógica e `versionId` a versão de conteúdo. |
| `serial` | Índices binários de pastas e favoritos com hash do conteúdo transportado. Um serial local é uma projeção da biblioteca. |
| Fórum `files` | Armazena originais, prévias, catálogos do pool e journal. O pool tem `storageId` e referências de versões. Um `chunkRef` identifica mensagem e anexo no post. |
| Disco local | SQLite v16 para preferências, caches e estado compartilhado. `TransferStateRepository` grava um JSON por transferência com temporário, flush e rename. O armazenamento seguro guarda token e chaves. |

Os formatos remotos continuam descritos no [sistema de seriais](serial_system.md) e no [contrato desktop/mobile](../implementation.md).

## Escrita e leitura

1. **Upload.** O app prepara a origem e as prévias, calcula SHA-256 e grava a intenção. Criptografa as partes com AES-256-GCM. O cabeçalho autenticado identifica papel, posição e tamanho. A derivação separa originais, miniaturas e prévias de vídeo.
2. **Confirmação.** Para pools compartilhados, catálogo, plano e recibo mantêm a relação entre versão, chunk e anexo. O writer envia até dez anexos em uma mensagem conforme o orçamento e os limites do Discord. O checkpoint só confirma o lote depois de validar as identidades, tamanhos e o recibo. A publicação de metadados e a atualização dos seriais vêm depois. Uma resposta incerta exige recuperação do plano, recibo ou versão antes de republicar. Veja [lotes e retomada](upload_pipeline.md).
3. **Download.** A leitura abre um escopo protegido pelo journal para conteúdo compartilhado. O resolvedor agrupa `chunkRefs` por mensagem e valida cada `attachmentId`. Em arquivos legados usa os IDs de mensagem e pode listar até 500 mensagens se uma referência retornar 404. A URL do CDN pode ser renovada pelo ID original. A montagem preserva a ordem e verifica comprimento, AES-GCM e hashes conforme o formato. O destino final é publicado após a validação. Veja [leitura direta](download_lookup.md).
4. **Versões e lixeira.** Uma substituição de conteúdo mantém o histórico por versão. Mover para a lixeira reloca metadados, preserva payloads e guarda o pai original. Restaurar relê esse registro. A exclusão física exige confirmação e verificações de referências vigentes, inclusive leitores ativos. Falhas retomáveis mantêm o checkpoint. A indexação publica a mudança depois da operação correspondente.

## Recuperação

- **Backup da galeria.** O usuário habilita a função e concede acesso à mídia. A fila local mantém itens retomáveis e a execução espera pela rede quando a conectividade cai. O backup usa a mesma validação e publicação do upload. Consulte [backup da galeria](gallery_backup.md).
- **Troca de chave.** A criação de chave personalizada usa sal aleatório. A mesma frase em outro aparelho não substitui a importação do arquivo de recuperação. Payloads personalizados usam a chave identificada no metadado. O envelope V1 de metadados personalizados resolve a chave ativa e não inclui ID de chave. Uma troca que deixe essa chave indisponível pode impedir a leitura dos registros antigos. Preserve as chaves anteriores e teste a abertura do catálogo antes de trocar a chave usada para novas escritas. O arquivo `.organessonium-key` contém material de chave e deve ser guardado como credencial.
- **Modo padrão.** A versão pública usa chave personalizada. Builds privados podem receber a chave mestra legada pelo parâmetro de compilação documentado no README e preservar a leitura dos dados existentes.
- **Sem rede e saída da conta.** A biblioteca pode abrir do serial local. No Android, Sair solicita que o sistema limpe o armazenamento privado do app e encerre seu processo. A próxima abertura volta à configuração. Arquivos exportados em Downloads continuam acessíveis. O manifesto Android desativa o backup da aplicação.
- **Queda ou reinício.** O checkpoint guarda versão, referências e temporários. A retomada confere o contexto da transferência e os bytes já aceitos. O snapshot autenticado do journal tem escopo por conta e origem. Ausência, corrupção ou incompatibilidade voltam ao replay remoto. Exclusão física exige confirmação pelo histórico remoto completo e estado atual das referências.
- **Indexação.** O bootstrap apresenta o que já está disponível localmente. O hash remoto e a autenticação validam o serial antes da troca. A varredura silenciosa reconcilia alterações em metadados após o índice. Erros de leitura podem manter a última projeção válida. A publicação espera pela leitura completa.

## Verificação

| Contrato | Testes locais |
| --- | --- |
| Autenticação, alteração de chave e formatos de recuperação | `encryption_service_test.dart`, `metadata_codec_test.dart`, `custom_encryption_key_manager_test.dart`, `custom_encryption_import_test.dart` |
| Planos, lotes e retomada com estado remoto concorrente | `shared_storage_v2_test.dart`, `multi_attachment_transport_test.dart`, `upload_batch_latency_test.dart` |
| Leitura direta, anexos expirados, corrupção, reinício e vídeo | `direct_download_test.dart`, `progressive_download_test.dart`, `shared_video_lease_test.dart` |
| Versões, índices, falhas parciais e exclusão | `file_version_history_test.dart`, `serial_refresh_maintenance_test.dart`, `trash_lifecycle_test.dart`, `pending_deletion_repository_test.dart` |
| Backup e fila de dispositivos | `gallery_backup_settings_test.dart`, `backup_queue_item_test.dart`, `synchronized_device_catalog_test.dart` |

As fixtures cobrem formatos legados e vetores do desktop. Um ensaio entre instalações desktop e mobile e operações sobre a rede real exigem um ambiente descartável, com dados e contas de teste. Confira o [roteiro de release](release_checklist.md).
