# Miniaturas durante a navegação

## Do catálogo à imagem

1. O classificador de arquivos decide se o item admite miniatura. O viewport usa os offsets e as dimensões dos filhos dos slivers para priorizar o que aparece na tela, incluindo linhas de altura variável. A página horizontal também participa da prioridade quando há uma lista dentro da aba. O observador compartilha o listener de cada posição, guarda os próximos limites que podem alterar uma prioridade e visita apenas os filhos da faixa montada. Uma imagem resolvida nos perfis que a mantêm carregada sai desse acompanhamento.
2. `AppState.requestThumbnail` reúne os pedidos por identidade, versão do conteúdo, referência de miniatura e revisão da chave. O coordenador valida primeiro o arquivo esperado pelo `LocalCacheManager` e os caminhos locais elegíveis. Metadados hidratados são reutilizados quando correspondem ao item do serial. No cache miss, a hidratação busca a referência da miniatura quando necessário.
3. A miniatura remota passa pelo fluxo autenticado de prévias. Uma imagem antiga sem anexo de miniatura pode usar o caminho de cache do original para gerar uma prévia local. A geração antiga reserva duas unidades de carga quando há duas ou mais vagas disponíveis. Cada consumidor cancela individualmente. O último consumidor encerra o trabalho remoto ainda em andamento.
4. O coordenador atualiza a posição de um pedido na fila quando sua prioridade efetiva muda. Leituras em curso e resultados prontos ocupam capacidade. Os caminhos prontos chegam com até uma entrega a cada 16 ms, inclusive durante o voo da logo e a troca de abas. Um erro pode ser retomado ao voltar à área visível ou ao recuperar a rede.
5. O provider usa o caminho, a revisão e as dimensões físicas como chave de imagem. O alvo cobre a área do cartão preservando a proporção. O limite é de 768² pixels decodificados e 2.048 pixels no maior eixo, com até duas operações pequenas ou uma grande por vez. O cache de imagens do Flutter permite reutilizar os pixels ao retornar. A tela cheia tem sua rota de carregamento e resolução.

## Roteiro

Use a [bancada isolada](benchmark_baseline.md) em modo profile com 500 arquivos, miniaturas sintéticas e leitura local simulada de 120 ms. As miniaturas são 16 PNGs reutilizados. A aba Favoritos recebe os itens marcados da mesma biblioteca.

```powershell
./tool/stage00_device.ps1 -Device <id> -Mode Profile -Files 500 -Thumbnails -SlowReads
$vm = '<URI HTTP local do Dart VM Service>'
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/thumb-startup.json
./tool/stage00_session.ps1 -VmService $vm -Action Library -Files 0 -ViewMode grid
./tool/stage00_session.ps1 -VmService $vm -Action Start -Scenario vertical
./tool/stage00_session.ps1 -VmService $vm -Action Library -Files 500 -ViewMode grid
# Faça o percurso no telefone e espere três segundos.
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/thumb-vertical.json
```

O percurso vertical usa cinco deslizes para cima e dois de volta, de `513 1790` até `513 700` na ida, com 420 ms por gesto e 180 ms entre comandos. O horizontal usa dois deslizes de `930 1050` até `165 1050`, com 900 ms por gesto e 400 ms entre comandos. Ambos começam na aba Arquivos. O primeiro frame de cada imagem e as decodificações são contados separadamente, pois uma imagem que reutiliza pixels do cache também aparece na tela.

## Medições no Xiaomi

Foram duas execuções por versão em profile no Xiaomi M2101K6G, Android 13, Flutter 3.44.0, 1080 × 2400, 440 dpi e 120 Hz. A referência foi `ae2b51e` com a instrumentação adicional e a mesma biblioteca sintética. Nas tabelas, cada par de amostras está na ordem da coleta.

| Evento | Vertical antes → depois | Horizontal antes → depois |
| --- | --- | --- |
| Registros de listener | 232 / 232 → 35 / 35 | 168 / 168 → 6 / 6 |
| Callbacks de scroll | 43.494 / 45.810 → 1.309 / 1.309 | 100 / 20 → 740 / 764 |
| Callbacks depois do frame | 35.746 / 36.728 → 499 / 482 | 328 / 188 → 178 / 179 |
| Consultas de geometria | 17.828 / 18.312 → 204 / 227 | 188 / 131 → 41 / 41 |
| Candidatos examinados pela fila | 439 / 450 → 126 / 122 | 947 / 946 → 62 / 62 |
| Leituras locais | 61 / 63 → 63 / 61 | 31 / 31 → 31 / 31 |
| Primeiros frames de miniatura | 61 / 63 → 63 / 61 | 31 / 31 → 31 / 31 |

O contador horizontal passa a incluir o observador da posição da página, além das posições das listas. Nenhum pedido simultâneo da bancada precisou juntar consumidores. A deduplicação foi exercitada com dois consumidores nos testes. Em cada abertura fria, o decoder recebeu 23.449 bytes de entrada em 16 decodificações. A versão nova mediu 1.048.576 bytes de pixels produzidos por abertura. Com o cache aquecido, os dois percursos reaproveitaram as imagens sem novas decodificações. A bancada fez zero requisições ao Discord. A instrumentação do caminho remoto conta bytes de miniaturas aceitas no disco, depois da autenticação, e a falha de rede foi simulada em teste.

| Percurso | UI p95 em ms antes → depois | Raster p95 em ms antes → depois | Frames fora de 8,33 ms antes → depois |
| --- | --- | --- | --- |
| Abertura | 13,38 / 26,47 → 18,21 / 11,23 | 21,03 / 24,96 → 20,49 / 17,20 | 68/145 e 57/120 → 80/140 e 73/175 |
| Vertical | 3,54 / 3,07 → 3,14 / 2,02 | 8,04 / 7,52 → 7,94 / 7,31 | 33/607 e 29/617 → 31/633 e 21/636 |
| Horizontal | 1,95 / 2,38 → 2,30 / 1,74 | 7,68 / 8,04 → 7,60 / 7,73 | 19/393 e 21/395 → 17/372 e 19/380 |

Ao fim do percurso vertical, o heap Dart mediu 26,2 e 31,0 MiB na referência e 23,0 e 23,0 MiB na versão nova. O RSS mediu 249,4 e 253,7 MiB na referência e 263,8 e 254,8 MiB na versão nova. Ao fim do percurso horizontal, o RSS mediu 252,8 e 251,4 MiB na referência e 267,8 e 259,3 MiB na versão nova. São amostras de fim de sessão, sujeitas a variações de memória nativa e cache. Permanecem pendentes uma sessão longa de memória, o perfil no Galaxy J7 Prime 2 e a medição de rede com anexos reais.

## Regressão

Os testes usam dados sintéticos para verificar linhas de alturas diferentes, miniaturas enquanto o dedo mantém o gesto vertical ou horizontal, voo de abertura ainda ativo, atualização de versão no mesmo caminho de cache e recuperação depois de falha offline. A fila é verificada com concorrência limitada, resultados prontos em espera, prioridades, deduplicação, cancelamento individual e geração antiga mais cara.

Na comparação por ADB da grade e da lista com miniaturas carregadas, os pixels das imagens coincidiram. Cada captura de 1080 × 2230 pixels teve 11 pixels com diferença de até uma unidade por canal perto do botão de ação. As referências douradas da etapa anterior também passaram.
