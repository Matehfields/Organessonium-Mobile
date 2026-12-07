# Orçamento de recursos no Android

**Configurações → Avançado** reúne os perfis, a concorrência preferida, as miniaturas, o cache e os controles de vídeo. **Voltar ao automático** troca o modo e guarda os valores de Manual para uso futuro. Mínimo continua exibindo miniaturas visíveis. O desligamento manual de miniaturas continua disponível.

## Política

O `ResourceBudgetController` publica um perfil imutável quando mudam os limites efetivos ou o estado apresentado. A aplicação usa as filas existentes. Uma redução segura impede novas admissões acima do limite e deixa o trabalho em andamento terminar ou gravar seu checkpoint.

| Capacidade permitida | Uploads | Downloads | Miniaturas remotas | Cache de imagens | Teto de pixels de card |
| --- | ---: | ---: | ---: | ---: | ---: |
| Mínimo | 1 | 1 | 1 | 24 MiB | 512² |
| Standard | 1 | 2 | 2 | 32 MiB | 640² |
| Padrão | 2 | 4 | 3 | 64 MiB | 768² |
| Completo | 4 | 6 | 4 | 96 MiB | 768² |

- A RAM total e o limite do heap Java dão o teto inicial. O Android também informa RAM disponível, limiar de pouca memória e heap ocupado. O app começa em Mínimo até ter uma amostra válida. Pressão severa ou até 48 MiB livres no heap Java limita novas tarefas a Mínimo e reduz o cache de imagens a 12 MiB. Dois avisos de RAM baixa limitam a Standard. A recuperação de memória requer leituras estáveis por dois minutos.
- O app amostra a cada 15 segundos em primeiro plano. Em segundo plano, limita novos trabalhos a Mínimo e amostra a cada 45 segundos enquanto há transferência ativa. O worker da galeria tem um slot de upload. O aviso de memória usa o nível de trim do Android. Ocultar a interface por mudança de tela do sistema tem o tratamento de segundo plano. [Níveis de trim do Android](https://developer.android.com/reference/android/content/ComponentCallbacks2)
- O link informa estimativas separadas de ida e volta. Deltas de tráfego do UID do app em janelas com transferências ativas ajudam a baixar os tetos por direção. Esses deltas incluem tráfego do app além do payload e servem como sinal aproximado de carga. O app descarta janelas ociosas, deltas pequenos e reinícios de contadores. [Android TrafficStats](https://developer.android.com/reference/android/net/TrafficStats)
- UI e raster são contados separadamente por janela com o orçamento da taxa de atualização da tela. Duas janelas com pelo menos 30 frames e 25% acima do orçamento reduzem decodes e trabalho especulativo. A recuperação requer janelas saudáveis e 30 segundos de estabilidade. Vídeo ou transferências e miniaturas simultâneas restringem a busca antecipada. A economia de bateria do Android limita prefetch e a contenção térmica severa restringe novas admissões quando o sinal existe. [Android PowerManager](https://developer.android.com/reference/android/os/PowerManager)
- Decodes, buscas locais e buscas remotas de miniaturas têm limites separados. Cards mantêm a imagem já desenhada durante ajustes de orçamento. O visualizador em tela cheia usa o fluxo de resolução existente. A preparação pesada de uploads continua serializada. Os lotes de diagnóstico usam de dois a quatro segundos de espera, com os mesmos limites de buffer e flush explícito. Gravações de arquivos, seriais, journal e checkpoints conservam seus contratos de durabilidade.

## Como reproduzir

Use a [bancada isolada](benchmark_baseline.md) em Profile. Configure 500 e 5.000 arquivos no mesmo aparelho, com `STAGE00_THUMBS=true`, `STAGE00_SLOW_READS=true` e `STAGE00_TRANSFERS=true`. A versão antes da etapa usa o commit `2b8d7f1` com as alterações preexistentes da bancada de trabalho. Na aba Arquivos, repita quatro vezes rolagem vertical de ida e volta e deslizes de ida e volta entre Arquivos e Dispositivos. Use `tool/stage00_session.ps1` para guardar os tempos de UI e raster, RSS, heap Dart e contadores de miniaturas. O extenso catálogo e as transferências são simulados. O app roda no aparelho e utiliza os sinais de recursos do Android.

Na bancada atual, o RPC local `ext.organessonium.fixtureBudget` informa limites, RAM e o estado da política. No Android compatível, `adb shell am send-trim-memory com.matehfields.organessonium.stage00 RUNNING_CRITICAL` aciona o caminho de pressão. Confira o novo limite em **Avançado** e a presença de miniaturas no grid. Use apenas o pacote de bancada nesse teste.

Os testes de política simulam aparelhos de 3 GiB e 12 GiB, pressão no heap Java, frames lentos de UI e raster, variação de throughput de entrada e saída, concorrência, segundo plano e recuperação. A regressão inclui o painel de configurações, arquivos antigos e atuais com fixtures de transporte, miniaturas durante gestos, prioridades e cancelamento.

## Medições no Galaxy J7 Prime 2

Android 9 a 60 Hz, com cerca de 24 s por cenário, em Profile. As colunas de tempo são p95 em milissegundos. Frames lentos contam UI e raster separadamente com orçamento de 16,67 ms. RSS e heap são amostras ao fim de cada cenário.

| Arquivos | Build | Frames | UI p95 | Raster p95 | UI lentos | Raster lentos | RSS MiB | Heap Dart MiB |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 500 | Referência | 888 | 3,95 | 18,86 | 1 | 61 | 257,3 | 13,2 |
| 500 | Etapa 08 | 893 | 3,61 | 18,46 | 3 | 73 | 243,5 | 13,2 |
| 5.000 | Referência | 927 | 3,68 | 15,77 | 0 | 36 | 264,4 | 16,2 |
| 5.000 | Etapa 08 | 924 | 3,52 | 15,78 | 0 | 29 | 250,7 | 15,2 |

O RSS final ficou cerca de 14 MiB menor nas duas amostras. O raster teve mais frames lentos no cenário de 500 itens e menos no de 5.000. A bancada registrou 10 e 8 primeiras pinturas de miniatura na etapa 08, ante 32 e 24 na referência. Os contadores incluem cards fora da área visível e refletem a redução de carregamento antecipado.

O Android reportou 2,75 GiB de RAM e 192 MiB de limite para o heap Java. Com o aviso `RUNNING_CRITICAL`, o teto do cache caiu de 32 para 12 MiB, os limites de download e miniaturas passaram de 2 para 1 e o limite de upload permaneceu em 1. A grade exibiu miniaturas sob pressão após a rolagem. O teste por ADB também conferiu Automático e a expansão de Avançado com os limites na tela.

O aparelho estava carregando via USB. A referência passou de 95% a 96% e de 29,0 °C a 29,1 °C. A etapa 08 ficou em 97% e passou de 29,4 °C a 29,6 °C. As janelas curtas com carga USB servem para registrar as condições do teste. A bancada fez zero chamadas ao Discord. Os testes de taxa usam deltas simulados e o desempenho de uploads e downloads via Discord requer medição de rede dedicada. A validação física desta rodada usou o J7.
