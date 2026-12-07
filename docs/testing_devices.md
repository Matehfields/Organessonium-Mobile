# Testes no aparelho

O Galaxy J7 Prime 2 SM-G611MT é a referência de entrada. Registre também modelo, Android, tela, densidade, fonte, orientação e redução de movimento dos demais aparelhos disponíveis. Repita o roteiro em outro aparelho de entrada e em um intermediário ou avançado antes de generalizar os resultados.

## Preparar a bancada

```powershell
adb devices -l
./tool/stage00_device.ps1 -Device <id> -Mode Smoke
./tool/stage00_device.ps1 -Device <id> -Mode Smoke -EmptyTransfers
./tool/stage00_device.ps1 -Device <id> -Mode Profile -Files 500 -Thumbnails -SlowReads -Transfers
```

Use o identificador de `adb devices`. Os scripts verificam que o APK pertence a `com.matehfields.organessonium.stage00` antes de usar `adb install -r`. O smoke usa arquivos de exemplo. O Profile usa PNGs locais, carregamento simulado de 120 ms quando solicitado e progresso sintético de envio e download. A bancada mantém token, dados e caches do app instalado separados.

Para iniciar com 0, 50, 500 ou 5.000 arquivos, passe `-Files` ou altere a coleção em uma sessão Profile aberta. Quando há arquivos, também há uma subpasta com uma imagem.

```powershell
$vm = '<URI HTTP local do Dart VM Service>'
./tool/stage00_session.ps1 -VmService $vm -Action Library -Files 5000 -ViewMode list
```

Repita sem `-Thumbnails` para o cenário sem prévias. Passe `-Offline` para reproduzir a interface offline sem mudar a conectividade do aparelho. Ao terminar, remova o encaminhamento local criado para o VM Service. Preserve os valores anteriores de orientação, fonte e movimento se precisar mudar alguma configuração do Android.

Para testar o decodificador Android e o visualizador com um MP4 local, gere um clipe sintético com FFmpeg e passe-o ao smoke. A opção aceita até 3 KiB e destina-se a dados de exemplo.

```powershell
New-Item -ItemType Directory -Force .codex_tmp
ffmpeg -f lavfi -i 'color=c=black:s=320x240:r=15:d=3' -an -c:v libx264 -profile:v baseline -pix_fmt yuv420p -crf 32 -g 45 -movflags +faststart .codex_tmp/fixture-baseline.mp4
./tool/stage00_device.ps1 -Device <id> -Mode Smoke -EmptyTransfers -VideoFixture .codex_tmp/fixture-baseline.mp4
```

## Percurso

| Cenário | Ações e verificação |
| --- | --- |
| Abertura | Abra após encerrar o processo. Veja o voo completo da logo até a barra e a assinatura animada na busca. Repita com redução de movimento habilitada no sistema e confira que a navegação permanece acessível. |
| 0, 50, 500 e 5.000 | Alterne grade e lista. Com zero, veja a ilustração do estado vazio. Com arquivos, role nos dois sentidos, abra uma subpasta, volte e confira posição, ordem, busca, seleção múltipla e arrasto. |
| Drawer e páginas | Abra e feche o drawer. Deslize e toque nas abas Arquivos, Dispositivos, Favoritos e Transferências. Volte à pasta aberta. Confira totais, top bar e indicadores. |
| Miniaturas | Role com e sem prévias durante trocas de aba. No cenário lento, observe as imagens surgindo progressivamente. Em seguida, simule pressão na bancada com `adb -s <id> shell am send-trim-memory com.matehfields.organessonium.stage00 RUNNING_CRITICAL`. |
| Rede e transferências | Veja o aviso offline, os cartões de envio/download simultâneos e o estado vazio. Execute separadamente os testes HTTP de pausa, cancelamento, retomada e rede intermitente. Reserve tráfego real e vídeo remoto para arquivos e conta descartáveis. |
| Vídeo | No smoke local, confira abertura, reprodução e busca no visualizador. Em uma conta descartável, repita durante streaming e interrupção de rede. Confira a posição e a liberação da leitura ao trocar de mídia. |
| Energia e acessibilidade | Confira economia de bateria quando disponível. Teste paisagem, fonte 1,5, PT-BR e inglês na rota aberta. Restaure os ajustes e a instalação release ao encerrar. |

## Medir

Use Profile para comparação e rode duas versões com o mesmo roteiro e as mesmas flags. Registre a carga, temperatura inicial e final, alimentação e conectividade. Evite mudar escala de fonte, tema ou estado da rede entre as séries.

```powershell
./tool/benchmark_j7.ps1 -Device <id> -Apk <apk-profile-da-bancada> -OutputDirectory .codex_tmp/j7-candidate -Repetitions 3 -Files 500,5000
```

O wrapper usa as coordenadas do J7 em retrato 1080 × 1920. Ele coleta o início da bancada, quatro ciclos de rolagem e transição horizontal, frames, heap, RSS, CPU quando legível e temperatura. Compare também `-ViewMode list` em uma série equivalente. Para um percurso diferente, abra DevTools Performance e grave a interação conforme a [bancada de referência](benchmark_baseline.md). Guarde os JSONs de medição e anote as condições. Use [resultados de benchmark](benchmark_results.md) como exemplo de registro.

## Cobertura da Etapa 10

| Verificação | Evidência |
| --- | --- |
| J7 Prime 2, biblioteca e navegação | A bancada Profile exibiu 0, 50, 500 e 5.000 arquivos em grade e lista. O percurso com 500 e 5.000 incluiu rolagem e transições horizontais. O drawer e os cartões de envio e download simultâneos foram inspecionados no aparelho. |
| J7 Prime 2, smoke Debug | O smoke abriu o drawer e a subpasta, exibiu a ilustração de Transferências vazia, voltou à subpasta e mostrou o estado vazio da biblioteca. No visualizador, o decodificador Android iniciou a reprodução do MP4 sintético e o controle de progresso buscou outro trecho. |
| Miniaturas e pressão | A bancada offline exibiu as miniaturas locais. O evento Android `RUNNING_CRITICAL` reduziu o cache de 32 para 12 MiB, com miniaturas ainda visíveis. O atraso da leitura foi simulado. |
| Idioma e acessibilidade | PT-BR e inglês foram alternados na mesma rota em retrato e paisagem com fonte 1,5. As abas continuaram navegáveis com as escalas de animação do Android em zero. As configurações foram restauradas. A trajetória da logo e a assinatura foram verificadas pelos testes de widget e goldens. |
| Rede e energia | O aviso offline foi exercitado com a flag da bancada. Interrupção e retomada de transporte usaram HTTP mockado. Economia de bateria foi coberta por sinais simulados nos testes. A coleta física usou USB. |
| Demais aparelhos | Havia somente o J7 conectado. Outro aparelho de entrada e aparelhos intermediários ou avançados continuam na matriz. |
