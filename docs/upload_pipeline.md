# Preparação, lotes e retomada de uploads

## Fluxo

1. O seletor entrega os arquivos a `PickedFileStager`. A fila do `AppState` prepara as fontes por demanda. No Android, a cópia do URI usa espaço reservado e não descarta os outros arquivos se um item falhar.
2. `UploadService` prepara miniatura e MP4 quando aplicável. O checkpoint registra a identidade da transferência. O serviço calcula SHA-256 do conteúdo e dos chunks da fonte que será enviada. A retomada valida o manifesto salvo.
3. A alocação compartilhada registra a versão pendente no catálogo e a intenção local. A preparação serializada usa a chave e o contexto da versão para criptografar cada parte com AES-256-GCM, em um isolate. O ciphertext fica em disco.
4. `discord_rest_upload_batcher.dart` agrupa anexos por thread. No writer, `discord_rest_shared_storage.dart` lê o journal remoto e verifica a versão pendente e as exclusões. A intenção local e o plano remoto precedem o POST multipart. O corpo sai do disco em streaming.
5. A resposta deve corresponder ao plano por nome técnico, tamanho e identidade do anexo. O recibo remoto completo precede o checkpoint de cada participante. A confirmação só libera o ciphertext daquele participante.
6. Depois de validar os chunks e a fonte, `discord_rest_shared_upload.dart` publica a versão, grava o ID de metadados no checkpoint e finaliza referências e reservas. O chamador atualiza o cache e reconcilia o serial da pasta ou finaliza os seriais da rodada de backup.

O writer continua protegendo plano, envio e recibo nos pontos de entrada existentes. Quando o catálogo aparece na página remota do replay do lote, o serviço valida essa mensagem e usa sua revisão na mesma transação. O GET por ID continua necessário para um catálogo fora da página. A leitura dos canais do journal e a verificação de cercas continuam ocorrendo antes de cada lote.

## Limites e recuperação

A RAM é amostrada uma vez por janela de 15 segundos por isolate. Chamadas simultâneas compartilham o probe. Uma leitura indisponível usa o limite conservador e pode ser refeita depois de cinco segundos. O evento de pressão recebido pelo app em primeiro plano invalida inclusive um probe em andamento, e limita a admissão por 30 segundos. A decisão seguinte usa uma nova observação. Engines de segundo plano têm a amostragem por prazo.

O primeiro anexo pronto mantém a prioridade de sua thread. Um lote cheio pode sair assim que o envio anterior termina. Um lote parcial com um produtor e sem outra parte prevista tem uma janela de 50 ms. Com mais produtores ou outra parte prevista, a janela tem 250 ms. A idade do primeiro anexo é monotônica, inclui o tempo esperando o lote anterior e não reinicia a cada chegada. Os prazos tratam da espera para agrupar, além de fila, writer e rede.

O snapshot local autenticado mantém o formato V1. A conta inclui o contexto do bot e da instalação. Os cursores físicos devem corresponder às fontes conhecidas e conter os IDs dos registros salvos. As ordens lógicas preservam os snowflakes de migração. Um cursor à frente do servidor força a leitura completa e é substituído pelo cursor observado. Uma chave incompatível, uma gravação parcial ou um cache ausente exige replay remoto. A recuperação de planos históricos tem suas verificações remotas completas. A limpeza física exige o pedido vigente no replay completo e a confirmação das referências. A recuperação de alocações órfãs consulta a reserva no catálogo remoto antes de agendar uma limpeza.

Um POST de payload incerto usa o plano e o recibo, ou procura o lote pelo documento autenticado na thread. Um POST incerto de metadados compartilhados termina a tentativa e deixa o checkpoint. Na retomada com todos os chunks originais confirmados, o app procura a versão na pasta de destino. A reutilização exige a mesma identidade, armazenamento, contexto criptográfico e referências confirmadas. Uma versão conflitante bloqueia nova publicação.

## Rastreamento e medidas

Em Profile, o Timeline do DevTools mostra `organessonium.upload.*`. Em testes, habilite com `--dart-define=ORGANESSONIUM_UPLOAD_TRACE=true`. Os eventos incluem a espera até o writer, a idade e o tamanho dos lotes, os probes, as páginas do journal e a origem da linha de catálogo. As fases cronometradas incluem staging, checksums, espera e criptografia, plano, POST, recibo, checkpoint e publicação. Os nomes são fixos e os campos contêm contagens e durações.

Uma rodada HTTP simulada mediu o intervalo entre a conclusão da criptografia e a chegada do plano ao servidor simulado. A fixture tem um anexo e o catálogo na página lida. A variante bloqueada mantém outro produtor registrado sem disponibilizar anexos.

| Cenário | Antes | Depois | GET por ID do catálogo |
| --- | ---: | ---: | ---: |
| Um produtor | 265 ms | 63 ms | 1 → 0 |
| Segundo produtor bloqueado | 5.041 ms | 255 ms | 1 → 0 |

Em ambos os cenários, a leitura do journal manteve uma página antes do plano. A fixture de cinco fotos e cinco miniaturas manteve um lote de dez anexos com um probe simulado de RAM. Com a amostra indisponível, quatro anexos respeitaram o teto de dois por lote com um probe. As medidas de latência são locais.

```powershell
flutter test --no-pub --reporter expanded --dart-define=STAGE07_BENCHMARK=true test/upload_batch_latency_test.dart
```

Para a referência, copie somente o teste de latência para um checkout separado de `00464d2` e execute o mesmo comando com `--dart-define=STAGE07_BASELINE=true`. O mock de referência precisa do helper `test/support/shared_storage_server.dart` daquele checkout. A publicação de dez anexos e a compatibilidade de formato são exercitadas pelas fixtures V2 e pelos vetores de criptografia do desktop.
