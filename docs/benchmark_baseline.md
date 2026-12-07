# Bancada de referência no Galaxy J7 Prime 2

Use o APK de bancada gerado pelo alvo `tool/stage00_main.dart`. O identificador termina em `.stage00` e a biblioteca sintética usa o shell existente, em português e tema escuro. Nenhuma conta é inicializada. O APK de produção continua usando o alvo padrão.

## Preparação

Registre modelo, Android, versão do Flutter, revisão, orientação, tema e modo de animação. Registre também tamanho, densidade e escala de fonte antes de cada série. No SM-G611MT conectado durante a preparação da etapa, o ADB informou Android 9, 1080 × 1920, 420 dpi e escala de fonte 1,1. Mantenha a configuração constante entre execuções e anote variações de temperatura ou outros processos ativos.

```powershell
adb devices -l
adb -s <id> shell wm size
adb -s <id> shell wm density
adb -s <id> shell settings get system font_scale
./tool/stage00_device.ps1 -Device <id> -Mode Profile -Files 500 -Thumbnails
```

O roteiro monta o APK com `flutter build apk --profile`, verifica o identificador e instala somente `.stage00`. Se precisar do terminal interativo de `flutter run`, use `flutter run --profile -d <id> --use-application-binary <APK-de-bancada-verificado>` com o mesmo binário já verificado. O identificador do APK deve ser `com.matehfields.organessonium.stage00`.

O modo profile é a referência para métricas de renderização. Use sempre a mesma configuração de instrumentação ao comparar duas execuções. O build de teste em debug verifica comportamento, com tempos que ficam fora da comparação. [Profiling Flutter](https://docs.flutter.dev/perf/ui-performance)

## Roteiro reproduzível

Execute três repetições por combinação. Para o cenário de abertura, reinicie o processo da bancada. Para o cenário de navegação, faça uma passagem inicial e comece a medição após o conteúdo estabilizar.

| Cenário | Dados e ações |
| --- | --- |
| Abertura | Execute com 0, 50, 500 e 5.000 arquivos da raiz, com e sem `STAGE00_THUMBS=true`. Veja splash, voo da logo e assinatura na busca. Com zero arquivos, confira o estado vazio. |
| Navegação rápida | Em cada escala preenchida, role cinco telas, troque três vezes entre Arquivos, Dispositivos, Favoritos e Transferências, abra a pasta de teste, volte e abra o drawer. Compare listas e grade com as mesmas ações. |
| Seleção e busca | Faça toque longo e arraste sobre três cartões, volte, pesquise `Imagem 00020` e confira o resultado ao sair da busca. |
| Leitura local lenta | Use 500 ou 5.000 arquivos, miniaturas e `--dart-define=STAGE00_SLOW_READS=true`. Repita o percurso de navegação. A bancada acrescenta 120 ms por leitura no carregador de miniaturas, com até duas buscas locais concorrentes. |
| Sem rede | Use `--dart-define=STAGE00_OFFLINE=true`. Repita abertura, navegação e drawer. A flag simula o estado de interface sem internet. A bancada permanece local em todas as combinações. |
| Transferências simultâneas | Use `--dart-define=STAGE00_TRANSFERS=true`. Faça o percurso de navegação enquanto os cartões sintéticos de envio e download recebem progresso. A regressão de integridade do transporte é executada separadamente contra o serviço falso. |

Quando há arquivos, a bancada inclui também uma pasta com uma imagem. As miniaturas vêm de 16 PNGs locais reutilizados. Os cenários exercitam a interface, o cache de imagem e a disputa por frames com atualizações de estado. O volume e o custo de transferência real dependem de outros cenários e do ambiente.

## Coleta e exportação

Abra o DevTools pelo link de `flutter run` ou com `dart devtools` e conecte a URI local impressa pelo roteiro. Escolha **Performance** e use **Record** para o percurso. Ao terminar, aguarde dois segundos para receber os últimos lotes de `FrameTiming`, pare a gravação e use **Export**. Os eventos `organessonium.measure`, `organessonium.firstFlutterFrame` e `organessonium.homeReady` aparecem na Timeline. [Performance e exportação no DevTools](https://docs.flutter.dev/tools/devtools/performance)

Em outro terminal, use a URI HTTP local do **Dart VM Service** indicada pelo roteiro ou por `flutter run`. A primeira sessão começa ao montar o estado da bancada. Exporte-a antes de iniciar uma sessão nomeada. Mantenha a URI da sessão no terminal local. Ao encerrar o roteiro de profile, o encaminhamento pode ser removido com `adb -s <id> forward --remove tcp:<porta-local>`.

```powershell
$vm = '<URI HTTP local do Dart VM Service>'
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/j7-startup-500.json
./tool/stage00_session.ps1 -VmService $vm -Action Start -Scenario navigation_500
# Execute o percurso no aparelho e aguarde os últimos lotes de frames.
./tool/stage00_session.ps1 -VmService $vm -Action Stop -OutputFile .codex_tmp/j7-navigation-500.json
```

O JSON inclui UI, raster e duração total em microssegundos com p50, p90, p95 e p99. O orçamento vem da frequência da tela, com referência de 60 Hz se o valor estiver indisponível. Um frame entra no contador fora do orçamento se UI ou raster ultrapassar o orçamento. O percentil usa até 18.000 amostras e o JSON indica frames além desse limite. O tempo de abertura vai do começo da construção do `AppState` ao primeiro frame Flutter e ao primeiro frame da tela inicial. A preparação dos PNGs da bancada e o tempo nativo anterior ao Dart ficam fora desse intervalo.

O heap Dart vem de `getMemoryUsage` no início e fim de sessões iniciadas pelo script. A primeira sessão pode começar antes da conexão com o VM e ter a amostra inicial ausente. RSS é informado separadamente. Os contadores registram reconstruções do shell, coleções e miniaturas, eventos de prévia e requisições admitidas pelo limitador REST do Discord. A fixture tem zero requisições Discord. As medições ficam em memória e o arquivo JSON é escrito em lote no fim.

## Captura e exportação de uma falha

```powershell
./tool/stage00_session.ps1 -VmService $vm -Action Probe
```

O probe só existe na bancada. Ele agenda um `Future` que falha sem ser aguardado. Faça cerca de dez movimentos firmes em sequência até aparecer **Encontrou um problema?**. Toque em **Relatar problema**, abra **Revisar diagnóstico** e localize o evento `dart.zone` e o tipo `StateError`. O texto bruto da falha fica fora do relatório. Marque o consentimento e toque em **Compartilhar** para abrir o seletor do sistema com o mesmo texto da prévia. Cancele o seletor após verificar o arquivo. O rascunho de e-mail continua disponível separadamente.

Os registros privados ficam em `OrganessoniumData/Diagnostics` dentro do armazenamento de suporte do app, com dois arquivos rotativos de até 128 KiB por origem (`app` e `worker`). A captura conserva coordenadas reconhecidas do stack Dart/Flutter, tipo da exceção, operação e tela. Ela omite mensagens brutas, argumentos de rota, nomes, caminhos e URLs. A exportação considera até 48 registros recentes desse diretório. Os logs antigos em Downloads ficam fora da coleta.

O armazenamento em lote pode perder registros ainda em memória se o processo terminar. `FlutterError`, `PlatformDispatcher` e a zona cobrem falhas Dart observáveis. Os isolates de `compute` e `Isolate.run` devolvem falhas pelo `Future`. O WorkManager instala os manipuladores na engine de background e grava falhas do worker no log separado. Para SIGKILL, OOM, ANR e falhas nativas, use o diagnóstico do Android quando disponível. [Logcat](https://developer.android.com/tools/logcat) · [ANR](https://developer.android.com/topic/performance/issues/anr) · [Relatórios do Android](https://developer.android.com/studio/debug/bug-report)

```powershell
adb -s <id> shell pidof com.matehfields.organessonium.stage00
adb -s <id> logcat -d -v threadtime --pid=<pid>
adb -s <id> logcat -d -b crash -v threadtime
adb -s <id> shell ls /data/tombstones /data/anr
```

Em aparelhos comerciais, o acesso a tombstones e traces de ANR pode estar restrito. Se necessário, `adb bugreport` coleta o relatório do sistema para análise local. Revise e redija qualquer saída nativa antes de compartilhá-la.

## Primeira coleta no aparelho

Uma execução de referência usou 500 arquivos, miniaturas locais e dois cartões de transferência simulada, em profile no SM-G611MT. Foram registradas duas rolagens e trocas de abas. Os tempos abaixo estão em ms, em ordem p50, p90, p95 e p99.

| Sessão | UI | Raster | Fora do orçamento |
| --- | --- | --- | --- |
| Abertura | 6,00 / 23,07 / 27,79 / 143,37 | 17,19 / 43,15 / 52,14 / 259,31 | 61 de 79 frames |
| Navegação | 1,67 / 26,75 / 30,90 / 48,10 | 7,69 / 17,64 / 31,17 / 59,77 | 51 de 223 frames |

O primeiro frame Flutter foi registrado em 38,17 ms e o primeiro frame da tela inicial em 283,92 ms. O heap Dart na navegação foi de 11.992.752 para 12.126.384 bytes. As duas sessões registraram zero requisições ao Discord. Essa amostra inicial é de bancada e antecede a matriz de repetições.
