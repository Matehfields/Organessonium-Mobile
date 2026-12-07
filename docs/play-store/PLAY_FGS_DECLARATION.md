# Declaração de Foreground Service dataSync

## Funcionalidade

O serviço `com.matehfields.organessonium.TransferForegroundService` usa
`foregroundServiceType="dataSync"` para uploads e downloads iniciados pelo
usuário. O serviço é interno (`exported=false`) e mantém uma única notificação de
progresso enquanto existe transferência correspondente.

O Backup automático da galeria usa WorkManager para agendamento. Ele não inicia
indiscriminadamente esse Foreground Service no boot.

## Fluxo do usuário

- Início: o usuário seleciona arquivo(s) para enviar ou escolhe baixar um item.
- Necessidade imediata: o arquivo pode ser grande e a operação deve continuar
  enquanto o usuário troca de tela ou minimiza o app.
- Impacto da interrupção: a transferência ficaria incompleta e precisaria ser
  retomada a partir dos checkpoints persistidos.
- Visibilidade: o Android mostra uma notificação persistente com progresso ou
  estado de preparação.
- Controle: a aba Transferências exibe a tarefa e permite cancelá-la. O usuário
  também pode desativar notificações persistentes nas configurações, sujeito às
  regras do Android para trabalho em primeiro plano.
- Término: quando não existe upload/download ativo, o app chama `stopForeground`
  e `stopSelf` e remove a notificação.
- Erro/cancelamento: o estado é atualizado, temporários são limpos conforme a
  preferência e o serviço deixa de permanecer ativo sem trabalho.

## Timeout em Android moderno

Em API compatível, `Service.onTimeout(startId, fgsType)`:

1. grava um marcador local de timeout;
2. notifica o Flutter quando o engine está disponível;
3. cancela as requisições Dio em andamento com os tokens das transferências;
4. persiste transferências não terminais como `recovering` usando os checkpoints
   JSON existentes;
5. remove a notificação e encerra o foreground;
6. chama `stopSelf()` dentro da janela permitida;
7. não marca transferência incompleta como concluída.

Ao voltar ao primeiro plano, o app pode restabelecer a notificação para trabalho
ainda ativo. Se o processo tiver sido encerrado, o marcador e os checkpoints são
consumidos na próxima inicialização.

## Texto sugerido para o Play Console

> O Organessonium usa um Foreground Service do tipo dataSync somente durante
> uploads e downloads de arquivos iniciados pelo usuário. Transferências grandes
> precisam continuar quando o app é minimizado; interrompê-las deixa o arquivo
> incompleto. Uma notificação persistente mostra o progresso, e a aba
> Transferências permite acompanhar e cancelar. O serviço termina assim que não
> há trabalho ativo. Em caso de limite de tempo do Android, checkpoints existentes
> são marcados para recuperação e o serviço encerra foreground e processo de forma
> segura.

## Roteiro do vídeo de demonstração

1. Abrir o Organessonium configurado no ambiente de revisão.
2. Abrir Arquivos e escolher um arquivo grande pelo seletor Android.
3. Iniciar o upload e mostrar a tarefa ativa na aba Transferências.
4. Minimizar o aplicativo.
5. Abrir a cortina de notificações e mostrar a notificação persistente com
   progresso.
6. Voltar ao app e mostrar o mesmo progresso.
7. Demonstrar o botão de cancelar em uma segunda tarefa ou aguardar conclusão.
8. Mostrar que a notificação desaparece quando não existe transferência ativa.
9. Repetir resumidamente com um download, se o formulário permitir um único
   vídeo para os dois fluxos.

Não incluir token, IDs privados ou conteúdo pessoal na gravação.
