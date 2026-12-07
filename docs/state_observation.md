# Observação de estado e reconstruções

[Assinaturas](#assinaturas) · [Notificações](#notificações) · [Medição](#medição)

## Assinaturas

Antes da Etapa 02, `AppScope.of` e, por consequência, `AppStrings.of` assinavam todo o `AppState`. Isso incluía o shell, o drawer, a lista de arquivos, os cartões, as miniaturas e as telas de atividade.

`AppScope.watch` usa `InheritedModel` para comparar valores da mesma responsabilidade. O modelo captura as mudanças de cada frame. `AppState` segue como fachada de operações, `AppScope.read` serve a ações, e `AppScope.of` atende chamadas legadas. A mudança de instância da fachada atualiza os assinantes. Os observadores do widget raiz ainda filtram tema, idioma e o estado de inicialização.

| Dono observável | Consumidores e propriedades |
| --- | --- |
| Navegação e catálogo | O shell usa pasta, estado inicial, erro, rede, modo de demonstração, atividade de transferência e entradas para as ações de seleção. |
| Biblioteca | `FilesHomeScreen` usa as entradas, pasta, consulta, ordenação, layout, carregamento e política de pré-carregamento. O drawer observa totais, disponibilidade, revisão e progresso dos seriais. A mensagem do serial tem um `ValueListenable` separado. |
| Seleção | `FileSelectionController` entrega a seleção por ID. O cabeçalho usa a contagem. Cartões, linhas e fontes de arrasto observam o estado de cada item. Entrar ou sair do modo de seleção troca os controles visíveis. A prévia e o conteúdo do cartão podem ser reutilizados nesse processo. |
| Coleções secundárias | Favoritos e Lixeira observam revisão e layout. Dispositivos usa `DevicesViewModel`, com comparação da fonte da pasta atual para recarregar apenas quando a fonte muda. |
| Transferências | A aba usa tarefas e checkpoints. O shell recebe a transição do indicador de atividade. Cada cartão controla o contador de espera de uma tentativa. |
| Backup | O painel de status usa progresso, estado e contagens. Preferências observam as opções da galeria. A atividade recebe os itens ativos e a tela da fila consulta o repositório quando muda a revisão. |
| Configurações e idioma | Configurações usa as preferências e os limites efetivos do perfil. `AppStrings` observa o idioma e a localização do Flutter. |
| Prévias | `FileThumbnail` observa a revisão da chave e a política de miniaturas. A conclusão do pedido atualiza o `FutureBuilder` do item correspondente. |

`AppScope` fica em `state/app_scope.dart`. Isso retira de `AppStrings` a dependência de `app.dart`. O catálogo e a pasta usam listas imutáveis da fachada. Tarefas e checkpoints são comparados como snapshots, incluindo fontes que reutilizam listas mutáveis. A grade reutiliza a estrutura e os cartões cujo arquivo e opções de apresentação têm a mesma identidade.

## Notificações

O `AppState` tinha 75 chamadas a `notifyListeners()` na revisão de referência. O volume em execução depende da ação.

| Origem | Frequência e destino na interface |
| --- | --- |
| `_updateTransfer` | Uma chamada por callback recebido de progresso ou mudança de estado. A bancada emite uma a cada 500 ms para as tarefas sintéticas. A aba de transferências observa essas mudanças. |
| `_runGalleryBackup` | Chamadas por progresso de operação, atualização de item e revisão da fila. Os assinantes observam apenas os valores que exibem. |
| Pasta, busca, favoritos e lixeira | Mudanças de consulta, navegação, mutação ou reconciliação. Os assinantes usam a pasta e o conteúdo da lista ou a revisão da coleção. |
| Configurações e prévias | Preferências e política de desempenho mudam por configuração, rede ou memória. A chegada de uma miniatura é entregue pelo pedido do item. |

`PreviewDiagnostics` mantém em memória os builds de shell, drawer, telas, cartões, controles de seleção, miniaturas e painéis de transferências e backup. Conta também as notificações recebidas pela fachada. Os contadores entram no resumo da sessão junto com o tempo de UI e de raster.

## Medição

Use o [roteiro da bancada](benchmark_baseline.md) com `-Mode Profile -Files 500 -Thumbnails -Transfers`. Após a abertura, encerre a coleta de inicialização. Abra **Arquivos** e deixe as duas transferências sintéticas progredirem durante 12 segundos por coleta. Compare a mesma aba, aparelho, orientação e configuração de tela.

Os testes de widget verificam separadamente a visibilidade de progresso, busca, favoritos, tema, idioma, miniaturas e seleção. O teste de reconstrução usa o gancho de debug do Flutter para contar builds de widgets já montados. Use o modo profile para comparar duração de frames.

### Coleta no aparelho

Usei o Xiaomi M2101K6G conectado, com Android 13, 1080 × 2400, 440 dpi, fonte 0,86 e tela a 120 Hz. Foram três coletas por versão, com a aba Arquivos parada, 500 arquivos sintéticos, miniaturas locais e duas transferências atualizadas a cada 500 ms. Cada janela efetiva durou de 12,21 a 12,32 s. Todas registraram zero requisições ao Discord.

| Métrica por repetição | Antes (`2401561`) | Depois |
| --- | --- | --- |
| Notificações da fachada | Contador ainda ausente | 25 / 25 / 24 |
| Builds do shell | 24 / 24 / 24 | 0 / 0 / 0 |
| Builds da coleção | 24 / 24 / 24 | 0 / 0 / 0 |
| Builds de miniatura | 240 / 240 / 240 | 0 / 0 / 0 |
| Builds de tela de arquivos e cartão | Contadores ainda ausentes | 0 em todas |
| Tempo de UI p50 (ms) | 46,58 / 47,12 / 45,82 | 1,75 / 1,74 / 1,84 |
| Tempo de UI p95 (ms) | 49,44 / 48,23 / 48,47 | 2,40 / 2,56 / 2,40 |
| Tempo de raster p95 (ms) | 8,83 / 8,78 / 9,16 | 10,25 / 10,13 / 10,35 |
| Frames fora do orçamento | 24/24 · 24/24 · 25/25 | 23/25 · 24/25 · 23/25 |

A mediana do p95 de UI caiu de 48,47 ms para 2,40 ms. Depois da alteração, todo o excesso de orçamento registrado na amostra veio do raster. O orçamento a 120 Hz era de 8,33 ms. A comparação cobre progresso simultâneo na aba Arquivos e foi feita no Xiaomi disponível nesta rodada.

No mesmo aparelho, abri a pasta sintética, troquei de aba e confirmei a pasta ativa ao retornar. Os dois cartões da aba Transferências exibiram a evolução de 14% para 69% entre as inspeções. A bancada não tem serial de favoritos e exibiu o erro de configuração nessa aba. A atualização de favoritos com uma fonte válida foi verificada no teste de widget.
