# Virtualização da biblioteca

## Grade, lista e gestos

A aba Arquivos usa `SliverGrid` e `SliverList.separated`. A grade conserva as dimensões e colunas definidas para cada largura. O cache de rolagem continua em 192 dp durante a leitura inicial e nos perfis de pré-carregamento reduzido, ou 960 dp nos demais perfis. Os delegates liberam os filhos fora da janela do viewport e do cache. O keep-alive da aba, as fronteiras de pintura dos itens e a transição entre pastas continuam com a configuração existente.

A coleção ordenada recebe um mapa de IDs para índices ao mudar de snapshot. As chaves locais usam esses índices para preservar a identidade de itens montados que mudam de posição. A validação da seleção usa um conjunto de IDs calculado sob demanda por revisão do catálogo. Durante o arrasto, a seleção consulta o hit test do viewport que recebeu o toque inicial. A rolagem automática acompanha a posição corrente desse viewport. A aba guarda o último deslocamento assentado de cada pasta na memória da tela.

## Como medir

Use a [bancada isolada](benchmark_baseline.md) em profile com `-Files 50 -Thumbnails`. Exporte a coleta de abertura antes de iniciar o percurso. Use a mesma tela, tema, escala de fonte, orientação e frequência em cada versão. A bancada usa 16 PNGs sintéticos e não inicializa uma conta.

```powershell
./tool/stage00_device.ps1 -Device <id> -Mode Profile -Files 50 -Thumbnails
$vm = '<URI HTTP local do Dart VM Service>'
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/startup.json
./tool/stage00_session.ps1 -VmService $vm -Action Library -Files 0 -ViewMode grid
./tool/stage00_session.ps1 -VmService $vm -Action Start -Scenario grid_500
./tool/stage00_session.ps1 -VmService $vm -Action Library -Files 500 -ViewMode grid
# Aguarde 550 ms, deslize para cima oito vezes e espere dois segundos.
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/grid_500.json
```

Repita com 50, 500 e 5.000 arquivos e com `-ViewMode list`. O tamanho se refere aos arquivos da raiz. A bancada acrescenta uma pasta com uma imagem. No Xiaomi com 1080 × 2400 pixels, cada deslize usado na coleta foi de `513 1850` até `513 410`, com 240 ms de duração e um intervalo de 220 ms após o comando ADB. O DevTools permite inspecionar os eventos de Timeline `BUILD`, `LAYOUT (root)` e `PAINT (root)`. Eventos de build de filhos podem ocorrer dentro do layout, então os tempos dessas fases não são aditivos.

## Medições no Android

A referência foi `a276fed` com a mesma bancada e dependências da versão nova. A coleta usou o Xiaomi M2101K6G conectado via ADB, com Android 13, 1080 × 2400 pixels, 440 dpi, escala de fonte 0,86, tema escuro e 120 Hz. O Flutter era 3.44.0. Houve uma execução por combinação e versão, com duração de 7,34 a 7,65 s por execução e zero requisições ao Discord. A bancada sinalizou o fim da leitura inicial em ambas as versões antes de medir a biblioteca com miniaturas.

Valores antes → depois. Os tempos estão em ms. O orçamento por frame era de 8,33 ms para UI ou raster.

| Modo e arquivos | UI p95 | Raster p95 | Frames fora do orçamento | Builds da coleção | Builds de cartões ou linhas | Primeiros frames de miniatura |
| --- | --- | --- | --- | --- | --- | --- |
| Grade 50 | 2,59 → 2,72 | 9,05 → 8,83 | 66/585 → 60/600 | 1 → 1 | 51 → 51 | 50 → 50 |
| Grade 500 | 3,96 → 4,18 | 7,45 → 6,87 | 32/628 → 30/619 | 2 → 1 | 116 → 116 | 115 → 115 |
| Grade 5.000 | 3,34 → 3,16 | 6,70 → 7,10 | 19/650 → 13/658 | 2 → 1 | 116 → 116 | 115 → 115 |
| Lista 50 | 3,11 → 3,48 | 6,15 → 6,95 | 13/613 → 14/622 | 1 → 1 | 51 → 51 | 50 → 50 |
| Lista 500 | 4,03 → 4,18 | 8,29 → 6,50 | 33/654 → 11/654 | 1 → 1 | 125 → 125 | 124 → 124 |
| Lista 5.000 | 3,82 → 4,18 | 6,49 → 6,78 | 17/662 → 17/649 | 1 → 1 | 126 → 127 | 125 → 125 |

Na amostra de Timeline, cada execução reteve de 280 a 324 eventos completos de layout. O p95 de cada fase está em ms.

| Modo e arquivos | Build p95 | Layout p95 | Paint p95 |
| --- | --- | --- | --- |
| Grade 50 | 0,23 → 0,25 | 0,40 → 0,48 | 1,00 → 1,28 |
| Grade 500 | 0,96 → 1,80 | 3,35 → 3,59 | 0,52 → 0,54 |
| Grade 5.000 | 0,84 → 0,79 | 2,76 → 2,51 | 0,53 → 0,52 |
| Lista 50 | 0,15 → 0,14 | 0,21 → 0,20 | 0,92 → 0,87 |
| Lista 500 | 1,09 → 1,17 | 2,27 → 2,29 | 1,16 → 1,22 |
| Lista 5.000 | 1,07 → 1,06 | 2,13 → 2,05 | 1,15 → 1,81 |

Nas duas grades maiores, a coleção foi construída uma vez, na abertura, sem a reconstrução que ocorria ao atravessar a janela manual. Os tempos de UI e raster variaram nos dois sentidos. A amostra mede esse percurso no Xiaomi. O Galaxy J7 Prime 2 fica pendente para esta etapa.

## Regressão visual e funcional

As duas referências douradas foram capturadas antes da alteração em 360 × 800 dp, DPR 1, escala de texto 1, fonte de teste Flutter, português e tema escuro. O teste compara os pixels da grade e da lista no mesmo ponto de rolagem. A comparação de debug da lista filtra apenas o diagnóstico de `ListTile` sob o fundo colorido do painel, presente na referência.

No Xiaomi, as capturas em profile com miniaturas carregadas foram idênticas pixel a pixel na região de 1080 × 2230 pixels, excluindo a faixa superior e o rodapé da captura. A comparação cobre a grade e a lista no início da biblioteca. A regressão via ADB também abriu uma pasta, voltou pela seta da tela, alternou grade e lista e confirmou os rótulos de seleção de um e dois itens.

O teste de virtualização verifica que os totais de widgets montados na abertura são iguais em cada modo nas três escalas. Exercita um salto na grade para além do item 4.000, o recálculo de colunas em 1024 × 650 dp, rolagem contínua da lista para além do item 100, ordenação com seleção, posição ao voltar de uma pasta e a transição de uma busca para a pasta que contém o mesmo arquivo. Os testes de arrasto em grade e lista verificam o rótulo do grupo, o contorno da pasta de destino e a presença dos itens movidos após abrir a pasta.

A lista tem linhas de altura variável. Saltos absolutos muito distantes podem exigir medir linhas intermediárias pelo `SliverList`. O percurso de tempo mede rolagem por gesto e os testes de posição exercitam o retorno a uma pasta no deslocamento usado.
