# Leitura direta de downloads

O download reutiliza a hidratação de metadados e o índice de pastas quando estão disponíveis. O journal mantém a autorização de leitura, as verificações de exclusão e a recuperação de escopos. A descoberta do journal ainda pode consultar o canal de registros quando sua localização não é conhecida.

O leitor de payload consulta os IDs explícitos e usa a ordem do metadado. O cache de 30 segundos armazena mensagens por thread e ID, com uma solicitação compartilhada entre consumidores simultâneos. A concorrência segue a configuração de downloads, com teto de oito consultas simultâneas por serviço. O limitador do Discord continua aplicando as cotas do canal e do bot. `chunkRefs` agrupados consultam uma mensagem uma vez e escolhem cada anexo pelo ID. No legado, um 404 na consulta direta permite paginar até 500 mensagens para buscar apenas os IDs faltantes. A busca para quando encontra todos eles e registra `download.legacy_listing.direct_404` com a quantidade de ausentes.

Cada corpo do CDN precisa ter o tamanho declarado do anexo. HTTP 403 ou 404 permite renovar a URL uma vez com o mesmo ID e tamanho. A montagem mantém um prefixo temporário e só publica depois da validação disponível para o formato. O download continua usando AES-GCM e SHA-256 quando declarados. Uma retomada com outro ID, versão, armazenamento, contexto criptográfico ou manifesto é recusada quando esse campo consta no checkpoint. Checkpoints legados continuam identificando seus chunks pelo ID da mensagem. A gravação do prefixo autenticado e a verificação final continuam separadas para permitir a retomada e a publicação segura por renomeação.

## Instrumentação

Em Profile, procure `organessonium.download` no Timeline do DevTools. Para habilitar em testes, passe `--dart-define=ORGANESSONIUM_DOWNLOAD_TRACE=true`. O evento inclui a quantidade de chunks, o estado de conclusão, as recuperações por 404 e o tempo total. Para metadados, journal, listagem, GET de mensagem, renovação e CDN, registra chamadas, bytes de corpo recebidos no adaptador, soma de tempos de HTTP e tempo de parede da etapa. Uma consulta compartilhada é atribuída ao download que a iniciou. Tempos de chamadas paralelas podem se sobrepor. O evento não inclui corpos, identificadores, URLs ou credenciais.

## Comparação HTTP simulada

Uma rodada por versão com 500 mensagens no histórico e todas as referências legadas nessas páginas. Cada chunk contém um byte. O adaptador simula 2 ms de atraso por resposta e usa o limitador de API do app. A tabela mostra, por célula, chamadas / bytes de corpo / soma de tempo no adaptador em ms. O tempo total inclui cotas, arquivos temporários e montagem. As duas execuções tinham o cache frio e o registro de Timeline desativado. A fixture isola a busca de payload, sem metadados remotos nem journal.

| Chunks | Listagem antes → depois | GET por ID antes → depois | CDN antes → depois | Total antes → depois (ms) |
| ---: | --- | --- | --- | ---: |
| 1 | 5 / 42.062 / 24,0 → 0 / 0 / 0 | 0 / 0 / 0 → 1 / 140 / 4,6 | 1 / 1 / 3,4 → 1 / 1 / 3,0 | 74 → 48 |
| 10 | 5 / 42.575 / 19,3 → 0 / 0 / 0 | 0 / 0 / 0 → 10 / 1.400 / 34,1 | 10 / 10 / 33,8 → 10 / 10 / 33,3 | 86 → 112 |
| 120 | 5 / 49.235 / 17,6 → 0 / 0 / 0 | 0 / 0 / 0 → 120 / 17.190 / 418,8 | 120 / 120 / 402,2 → 120 / 120 / 414,4 | 673 → 2.925 |

Com muitos IDs legados na mesma faixa do histórico, a busca direta lê menos bytes e faz mais chamadas. Nesse cenário, 120 GETs ultrapassam a cota de 45 admissões por segundo do cliente. A fixture agrupada de 120 chunks usa 12 GETs compartilhados por dois downloads. Os testes também verificam a hidratação com o índice em cache, a abertura e a liberação do escopo do journal, a renovação do CDN e a montagem após falha. Esses tempos descrevem a fixture local.

Na versão atual, execute o cenário com

```powershell
flutter test --no-pub --reporter expanded --dart-define=STAGE06_BENCHMARK=true --name '^legacy download with' test/direct_download_test.dart
```

Para repetir a referência, use um checkout separado de `f35e20c`, copie `test/direct_download_test.dart` e `lib/src/services/download_diagnostics.dart` da versão atual para os mesmos caminhos nesse checkout e instale as dependências com `flutter pub get --offline`. A classe de diagnóstico copiada permite compilar a fixture, e o serviço da referência segue o caminho antigo. Execute o comando acima com mais um argumento, `--dart-define=STAGE06_LEGACY_BASELINE=true`.
