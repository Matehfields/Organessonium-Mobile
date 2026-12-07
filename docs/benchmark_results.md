# Resultados de integração e desempenho

## Navegação em Profile no J7

Galaxy J7 Prime 2 SM-G611MT, Android 9, 1080 × 1920 em retrato, 420 dpi, fonte 1,1 e 60 Hz. Nas séries, o aparelho estava ligado por USB, com bateria em 100% e rede padrão disponível. A bancada usa as mesmas flags de miniaturas, leitura de 120 ms e transferências simultâneas simuladas. Cada série tem duas passagens por volume, com quatro ciclos de rolagem vertical e navegação horizontal. Cada passagem dura cerca de 24 s.

A referência é o APK Profile arquivado da preparação da Etapa 08 (`2b8d7f1` com alterações locais daquela sessão, SHA-256 começando em `26c256beb84a`). O candidato mede `307784a` com as alterações locais que já estavam no checkout (SHA-256 começando em `8493df994a74`). A coleta antecede a correção da tela de transferências vazia e da bancada com zero itens. O cenário medido passa por Arquivos e Dispositivos, com biblioteca preenchida. A revisão dos APKs, as flags e as condições precisam acompanhar qualquer comparação.

Os percentis em ms são medianas dos percentis por passagem. O contador soma os frames em que UI ou raster ultrapassou 16,67 ms. Ele mede estouro de orçamento por estágio.

| Série | Arquivos | Temperatura da bateria (°C) | UI p50/p95/p99 (ms) | Raster p50/p95/p99 (ms) | Frames fora do orçamento |
| --- | ---: | ---: | --- | --- | ---: |
| Referência, primeira série | 500 | 33,3 a 33,4 | 1,40 / 3,82 / 14,52 | 10,88 / 17,59 / 28,49 | 102/1.813 (5,63%) |
| Candidato | 500 | 34,0 a 34,3 | 1,34 / 3,64 / 13,33 | 12,78 / 18,78 / 30,70 | 288/1.799 (16,01%) |
| Referência, repetição | 500 | 35,0 a 35,2 | 1,45 / 4,07 / 15,16 | 13,74 / 20,78 / 28,72 | 503/1.762 (28,55%) |
| Referência, primeira série | 5.000 | 33,3 a 33,6 | 1,38 / 3,75 / 14,68 | 8,56 / 15,48 / 25,23 | 66/1.823 (3,62%) |
| Candidato | 5.000 | 34,2 a 34,5 | 1,35 / 3,59 / 12,94 | 11,97 / 18,01 / 26,74 | 214/1.824 (11,73%) |
| Referência, repetição | 5.000 | 35,1 a 35,2 | 1,44 / 3,90 / 14,71 | 15,04 / 20,23 / 27,00 | 605/1.750 (34,57%) |

O raster respondeu pela maior parte dos estouros em todas as séries. Ao repetir o APK de referência mais tarde, o sentido da diferença em relação ao candidato se inverteu. A temperatura da bateria e a ordem variaram entre as séries. A amostra não isola a causa nem sustenta ganho ou regressão atribuível a uma revisão.

Como controle adicional, houve uma passagem por APK com 5.000 arquivos, candidato seguido pela referência, a 35,6 °C de bateria no início e no fim de ambas. O ambiente e os gestos foram mantidos. Uma passagem isolada não controla frequência da GPU nem processos concorrentes.

| APK no controle | UI p50/p95/p99 (ms) | Raster p50/p95/p99 (ms) | Frames fora do orçamento | CPU (ticks) | PSS / heap final (MiB) |
| --- | --- | --- | ---: | ---: | --- |
| Referência | 1,49 / 4,48 / 16,08 | 13,99 / 22,31 / 28,98 | 263/865 (30,40%) | 1.396 | 170,85 / 14,85 |
| Candidato | 1,35 / 4,18 / 13,60 | 13,23 / 19,66 / 31,67 | 160/883 (18,12%) | 1.422 | 170,12 / 15,52 |

Nesse controle, o candidato teve menos frames acima do orçamento e p99 de raster mais alto. É uma observação do cenário, com duas bases que também contêm mudanças anteriores à Etapa 10.

| Série | CPU em ticks do processo, duas passagens (500 / 5.000) | PSS final mediano (MiB) | Heap Dart final mediano (MiB) |
| --- | --- | --- | --- |
| Referência, primeira série | 1.362 e 1.275 / 1.286 e 1.284 | 169,27 / 172,44 | 14,18 / 16,09 |
| Candidato | 1.373 e 1.238 / 1.259 e 1.271 | 168,40 / 172,61 | 13,02 / 16,33 |
| Referência, repetição | 1.370 e 1.218 / 1.275 e 1.191 | 170,09 / 173,20 | 14,06 / 15,60 |

Na primeira abertura observada, os marcadores internos foram 50 ms até o primeiro frame Flutter e 177 ms até a tela inicial na referência, e 57 ms e 329 ms no candidato. No controle a 35,6 °C foram 51 ms e 334 ms na referência, e 51 ms e 136 ms no candidato. São amostras individuais, medidas a partir da criação do estado, sem a partida nativa ou a preparação dos PNGs. Todas as passagens registraram zero requisições Discord. A alimentação por USB e o tráfego sintético impedem inferir consumo ou throughput de transferência real.

Para repetir, compile os APKs Profile com as mesmas flags, mantenha-os separados e use o [roteiro de aparelhos](testing_devices.md). Para comparar renderização, intercale as versões e espere uma mesma faixa térmica antes de cada execução. Na [bancada de referência](benchmark_baseline.md) estão as instruções de DevTools e o significado dos marcadores. Os resultados de Debug ficam fora desta comparação.

## Transporte com HTTP mockado

Em Windows, com `STAGE06_BENCHMARK=true`, o leitor de legado consultou 1, 10 e 120 mensagens específicas e fez 1, 10 e 120 GETs de CDN, respectivamente. Nenhum caso listou o canal. O total observado foi 49,5 ms, 112,6 ms e 2.979,0 ms. O cenário histórico com os mesmos IDs fazia cinco GETs de listagem. As [medições de leitura direta](download_lookup.md) mostram o custo de muitos GETs pequenos sob a cota.

Com `STAGE07_BENCHMARK=true`, o lote parcial levou 62,0 ms do fim da criptografia até o plano com um produtor e 255,9 ms com outro produtor bloqueado. Cada caso leu uma página de journal e zero catálogos por ID. O cenário com catálogo fora da página manteve um GET por ID e levou 56,2 ms. As [medições de upload](upload_pipeline.md) documentam a referência da etapa.

## Resultado e limites

- **Comprovado no checkout da etapa.** O teste reproduziu a falha de dimensões intrínsecas da tela de transferências vazia e passou após a correção. A suíte de 406 testes Dart passou com os goldens existentes. No checkout de trabalho, que também contém alterações locais de outras tarefas, passaram 408 testes. Os sete testes Android de JVM e os seis cenários HTTP de medição também passaram.
- **Ambiente.** Debug, Profile e Release compilaram no Windows. A checagem de formatação na raiz do checkout de trabalho esbarrou em um caminho antigo de build abaixo de `.codex_tmp`. A checagem nos diretórios fonte e o comando completo em um checkout limpo passaram.
- **Esperado.** O CI automatiza as verificações e publica o APK debug e o inventário de dependências. A validação do arquivo de workflow é local. A execução no runner deve ser confirmada quando houver um push ou PR.
- **Pendente.** A coleta Profile registrou frames acima do orçamento. Ampliar o controle com temperatura pareada e gravar uma Timeline de raster antes de alterar a composição. O smoke validou a reprodução nativa de um MP4 local no J7. Faltam medições físicas de energia, vídeo remoto e transferências de ponta a ponta com rede intermitente em um ambiente descartável. Nesta etapa havia um único modelo disponível.
