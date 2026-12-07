# Movimento do shell

## Composição

O deslocamento da barra superior aciona o recorte arredondado de Arquivos pelo `reclip` do Flutter. O recorte usa os mesmos limites e raios do painel. Nos painéis das abas adjacentes, o inset móvel usa a decoração, o recorte e o conteúdo como filho estável do observador.

Cada caractere animado da assinatura aplica deslocamento, perspectiva e escala em uma matriz. A opacidade do grupo continua abrangendo o glifo e sua sombra. O voo da logo usa a trajetória de 760 ms até o retângulo da barra superior. A assinatura usa seu controlador de dois segundos. O drawer usa o `DrawerController` do Flutter, que já separa a pintura da cortina e do conteúdo. O `PageView` mantém a rolagem horizontal e a seleção bloqueia a troca de aba enquanto está ativa.

## Referência visual

Os oito PNGs em `test/goldens/shell_*.png` foram gerados na referência `d12721e`. O teste usa tema escuro, português, fonte de teste Flutter, 390 × 840 dp, DPR 1 e escala de fonte 0,86. Ele captura o início, o meio em 380 ms e a chegada em 759 ms da logo. A assinatura aparece inteira no quadro de 380 ms, em transição em 1.220 ms e assentada em 2.000 ms. O teste também confere a posição e a opacidade de um caractere em 650 ms. Os outros quadros mostram o drawer aberto, a troca horizontal com o gesto mantido e o recorte durante a rolagem. O quadro assentado serve de referência para o drawer fechado.

```powershell
flutter test --no-pub test/shell_motion_test.dart
```

## Roteiro em profile

Use a [bancada Android](benchmark_baseline.md) em profile com 500 arquivos, miniaturas locais e leituras simuladas de 120 ms. Exporte a sessão de abertura. Para cada cenário de navegação, comece na raiz de Arquivos e colete quatro idas e voltas do mesmo gesto. Aguarde dois segundos depois do último gesto para receber o lote de frames.

| Cenário | Percurso no Xiaomi de 1080 × 2400 pixels |
| --- | --- |
| Drawer | Toque em `82 192`, aguarde 390 ms, toque em `1000 990` e aguarde 390 ms. |
| Abas | Deslize de `930 1080` a `160 1080`, depois no sentido inverso, com 420 ms por gesto e 330 ms entre gestos. |
| Cartões | Deslize de `520 1670` a `520 1080`, depois no sentido inverso, com 330 ms por gesto e 230 ms entre gestos. |

Exporte uma sessão curta separada com os rastreadores de builds e paints do DevTools. A instrumentação detalhada acrescenta custo, então a tabela de tempos usa as sessões sem esses rastreadores.

## Medições da bancada

Duas rodadas por versão no Xiaomi M2101K6G com Android 13 e tela a 120 Hz. Os tempos são p95 de UI e raster em milissegundos, nessa ordem. A última coluna conta os frames em que UI ou raster ultrapassaram o orçamento de 8,33 ms. O J7 Prime 2 ficou pendente nesta etapa.

| Cenário | Rodada | Antes, UI / raster | Depois, UI / raster | Fora do orçamento, antes → depois |
| --- | ---: | ---: | ---: | ---: |
| Abertura | 1 | 16,61 / 16,21 | 24,54 / 25,91 | 96/162 → 64/121 |
| Abertura | 2 | 11,90 / 17,05 | 12,65 / 16,90 | 80/173 → 86/153 |
| Drawer | 1 | 3,08 / 10,31 | 1,75 / 12,43 | 161/361 → 167/360 |
| Drawer | 2 | 3,02 / 10,06 | 3,17 / 10,90 | 180/380 → 180/362 |
| Abas | 1 | 1,41 / 5,68 | 2,65 / 6,51 | 6/850 → 13/839 |
| Abas | 2 | 1,37 / 5,21 | 1,37 / 5,85 | 5/857 → 4/863 |
| Cartões | 1 | 1,86 / 5,14 | 3,49 / 8,47 | 2/637 → 34/513 |
| Cartões | 2 | 2,03 / 6,78 | 1,77 / 6,93 | 18/556 → 17/526 |

Na sessão detalhada de rolagem, o Timeline passou de 14 builds de `ClipPath` a zero. Os eventos de pintura da raiz passaram de 65 a 61 nessa captura. Na troca de abas, ficaram em 91 e 87. No drawer, o raster excedeu o orçamento com mais frequência do que a UI nas quatro rodadas. Na captura de abertura, os eventos `Canvas::saveLayer` foram de 2.798 a 2.298, com 117 e 121 pinturas da raiz. As janelas de captura e a quantidade de frames variaram. Esses contadores descrevem o trabalho observado na sessão. Os tempos de frame não demonstram um ganho consistente.

## Medições com a biblioteca real

No mesmo aparelho, o APK release assinado foi instalado sobre a versão anterior. O drawer mostrou 12.105 itens e 1,1 TB na precisão exibida pelo app. O percurso abriu e fechou o drawer, alternou entre Arquivos e Dispositivos por deslize, abriu uma pasta de mídia e percorreu a grade. Na release final, foram mais dez deslizes em uma parte da pasta fora do primeiro percurso. Cinco dos seis cartões amostrados nessa região passaram do ícone para a miniatura durante a observação. O Android registrou 15.967.637 bytes recebidos e 598.779 enviados pelo app durante a navegação pela pasta. Esses totais incluem todo o tráfego do app naquele intervalo.

O SurfaceFlinger mediu o intervalo entre apresentações do Flutter em release. A métrica inclui o ritmo do compositor, enquanto a bancada mede a duração de cada fase de UI e raster. A tabela usa o p95 em milissegundos por gesto. A sequência repetida ocorreu com a biblioteca já aberta.

| Cenário | Release anterior | Release final | Três repetições da release final |
| --- | ---: | ---: | ---: |
| Abrir drawer | 17,04 | 33,18 | 8,75 a 16,46 |
| Fechar drawer | 16,94 | 16,66 | 8,78 a 33,63 |
| Deslizar para Dispositivos | 8,65 | 16,87 | 8,73 a 8,82 |
| Deslizar de volta para Arquivos | 16,75 | 16,96 | 8,70 a 8,87 |
| Abrir pasta de mídia | 33,56 | 41,69 | |
| Rolar a grade, sete gestos | 8,61 a 24,61 | 8,64 a 16,81 | |
| Rolar a grade, dez gestos adicionais | | 8,59 a 16,72 | |

Dos 1.581 intervalos durante os 17 gestos na grade final, 12 ultrapassaram dois ciclos de tela mais 0,75 ms de tolerância. Na troca de abas, as repetições tiveram p95 entre 8,70 e 8,87 ms. Persistiram picos no drawer e na entrada da pasta. O estado do cache e a atividade de rede variaram entre as versões, o que limita a comparação direta.
