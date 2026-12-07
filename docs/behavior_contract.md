# Contrato de comportamento do Android

A Etapa 00 fixa o que deve continuar observável durante mudanças internas. A fonte final é a implementação. O checkout contém testes sob `test/` e um smoke de integração sob `integration_test/`. A ausência de `test/` no ZIP de referência não representa o repositório completo.

| Fluxo | Comportamento a preservar | Evidência de referência |
| --- | --- | --- |
| Configuração e login | Token e campos opcionais permanecem ao voltar. A etapa de segurança antecede a descoberta de canais. Erros e ausência de canais permitem corrigir a configuração. | `setup_screen_test.dart`, `setup_screen_rebuild_test.dart` |
| Criptografia e metadados | Ler layouts legados e dados autenticados. Chave incorreta ou envelope inválido falha explicitamente. Importação de recuperação e proteção personalizada continuam disponíveis. | `encryption_service_test.dart`, `metadata_codec_test.dart`, `custom_encryption_import_test.dart` |
| Upload e download | Conteúdo reconstruído deve corresponder ao original. Partes, confirmações, metadados e versões preservam as identidades existentes. | `shared_storage_v2_test.dart`, `multi_attachment_transport_test.dart`, `progressive_download_test.dart` |
| Pausa, cancelamento e retomada | O cancelamento libera a vaga. A retomada conserva o checkpoint e só reaproveita bytes verificados. A pausa da galeria preserva os itens retomáveis. | `shared_storage_v2_test.dart`, `progressive_download_test.dart`, `transfer_concurrency_gate_test.dart` |
| Vídeo, prévias e miniaturas | Reproduzir, buscar no vídeo e renovar anexos sem trocar a identidade do conteúdo. Preservar miniaturas carregadas e interação do visualizador. | `shared_video_lease_test.dart`, `video_stream_source_test.dart`, `preview_load_coordinator_test.dart` |
| Favoritos e pastas | Abrir um favorito ou navegar entre abas preserva a pasta ativa. Abrir, voltar, mover e selecionar destinos mantêm a hierarquia. | `tab_and_transfer_history_regression_test.dart`, `folder_destination_screen_test.dart`, smoke de integração |
| Lixeira | Mover e restaurar preservam os payloads e o histórico. Exclusão permanente requer confirmação. A listagem e os totais seguem a implementação vigente. | `trash_lifecycle_test.dart`, `serial_refresh_maintenance_test.dart` |
| Versões | Abrir, baixar ou restaurar uma versão conserva as demais e usa o conteúdo da versão escolhida. | `file_versions_screen_test.dart`, `file_version_history_test.dart` |
| Sincronização | Ativação, permissões, pausa e retomada mantêm as escolhas de álbuns, a fila e a identificação do dispositivo. | `gallery_backup_settings_test.dart`, `backup_queue_item_test.dart`, `synchronized_device_catalog_test.dart` |
| Busca e seleção múltipla | Buscar sem alterar a pasta ativa. Selecionar por toque longo e arrasto, preservar ações e impedir troca de página indevida durante uma seleção. | `files_drag_selection_test.dart`, `file_selection_controller_test.dart`, roteiro no J7 |
| Drawer e abas | As quatro abas mantêm a ordem e o estado de navegação. O drawer mantém métricas e acessos durante a atualização silenciosa. | `library_summary_drawer_test.dart`, `tab_and_transfer_history_regression_test.dart`, smoke de integração |
| Abertura e assinatura | A logo parte do centro e chega ao destino. A assinatura `By Matehfields` anima seus caracteres na busca. Verificar também navegação por gestos, geometria e textos. | Roteiro visual no J7 e marcadores de inicialização. Os marcadores são temporais e a inspeção é visual. |

Os testes de serviço usam `SharedStorageServer`, adaptadores ou repositórios locais com fixtures. O smoke usa o shell do app com uma biblioteca sintética e confirma o identificador separado no Android. Nenhum teste precisa de token ou conta do Discord.

```powershell
flutter test test/stage00_diagnostics_test.dart test/setup_screen_test.dart test/library_summary_drawer_test.dart test/files_drag_selection_test.dart test/shared_storage_v2_test.dart test/progressive_download_test.dart
./tool/stage00_device.ps1 -Device <id> -Mode Smoke
```

O roteiro Android compila primeiro, verifica o identificador `.stage00` no APK e usa `adb install -r` sem desinstalação automática. O driver se conecta à instância já instalada. O bootstrap Android de `flutter test -d` é bloqueado porque seu alvo temporário não identifica a bancada com segurança.

O smoke cobre abertura, drawer, subpasta e navegação até Transferências com 50 arquivos sintéticos. A variante `-EmptyTransfers` verifica o texto e a ilustração da fila vazia. A Etapa 00 encontrou uma asserção de dimensões intrínsecas nessa tela. A Etapa 10 a reproduziu em teste e passou a usar as dimensões do viewport para o `LayoutBuilder`. O smoke também verifica a ilustração da biblioteca com zero arquivos.

Antes de qualquer golden, fixe dimensão lógica, densidade, escala de texto, locale, tema e fontes. O teste do relatório usa superfície lógica de 400 × 800, DPR 1, locale em inglês e fontes padrão do ambiente de teste. O roteiro no aparelho registra a configuração física em [Benchmark de referência](benchmark_baseline.md). Uma captura estática complementa os testes de navegação, gestos e animação.
