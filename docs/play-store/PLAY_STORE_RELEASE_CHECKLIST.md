# Checklist de publicação na Google Play

## A) Implementado ou verificado no código

- [x] `applicationId` e namespace preservados como
  `com.matehfields.organessonium`.
- [x] `targetSdk` 36 e `minSdk` 24 preservados.
- [x] versão preservada em `0.1.0+1`.
- [x] assinatura release externa continua usando `android/key.properties` e
  upload keystore fora do versionamento.
- [x] `android:allowBackup="false"` corrigido como atributo de `application`.
- [x] `READ_MEDIA_AUDIO` removido do manifest mesclado; áudio manual continua no
  seletor de documentos.
- [x] `READ_MEDIA_IMAGES` e `READ_MEDIA_VIDEO` mantidos somente para Backup da
  galeria.
- [x] divulgação clara e ação afirmativa antes de toda rota que pode solicitar a
  permissão de galeria.
- [x] recusa/cancelamento preserva as demais funções.
- [x] Foreground Service `dataSync`, interno e com notificação única de progresso.
- [x] timeout do serviço integrado aos checkpoints existentes e encerramento do
  foreground.
- [x] boot não inicia diretamente upload/FGS e WorkManager respeita configuração.
- [x] política pública acessível na configuração inicial e na tela Sobre.
- [x] política em Markdown e HTML estático sem trackers.
- [x] documentação Data Safety, mídia, FGS e acesso do revisor criada.
- [x] sem Firebase, analytics, anúncios, Crashlytics ou tráfego HTTP cleartext.
- [x] componentes internos e FileProviders não exportados, conforme o manifest
  mesclado.
- [x] `flutter analyze --no-pub`: nenhum problema encontrado.
- [x] Suíte completa: 106 testes aprovados; validação final focada: 10 testes
  aprovados.
- [x] AAB release gerado, assinado e verificado.
- [x] APK release gerado e assinatura release verificada.
- [x] Alinhamento de 16 KB validado nas bibliotecas nativas do APK.
- [x] Build compatível instalado em aparelho físico; gaveta e tela Sobre com
  versão/build foram verificadas visualmente.
- [ ] Publicar e abrir a política pela tela Sobre no aparelho físico.
- [ ] Validar no aparelho o fluxo de divulgação, concessão e recusa da permissão
  de galeria.
- [ ] Testar upload, download e timeout com dados descartáveis antes da produção.

## B) Ainda precisa ser feito manualmente

### Identidade e política

- [ ] Preencher nome do responsável/operador na política.
- [ ] Preencher e-mail público de privacidade.
- [ ] Definir público etário pretendido.
- [ ] Publicar `docs/play-store/policy.html` exatamente em
  `https://organessonium.matehfields.com.br/policy.html`.
- [ ] Confirmar que a URL responde publicamente, sem login, em celular e desktop.

### Play Console

- [ ] Criar ou revisar o app no Play Console com o package correto.
- [ ] Concluir Developer Verification e registrar/verificar o package quando
  aplicável.
- [ ] Ativar ou confirmar Play App Signing sem substituir a upload key existente.
- [ ] Preencher App content.
- [ ] Informar a URL da Política de Privacidade.
- [ ] Preencher Data Safety com base em `PLAY_DATA_SAFETY.md`.
- [ ] Decidir e documentar se Discord atende à exceção de prestador de serviço;
  na dúvida, declarar compartilhamento.
- [ ] Enviar declaração de `READ_MEDIA_IMAGES` e `READ_MEDIA_VIDEO`.
- [ ] Enviar declaração de Foreground Service `dataSync`.
- [ ] Gravar e anexar vídeo demonstrativo do FGS.
- [ ] Preencher App access e fornecer credenciais temporárias de revisão.
- [ ] Declarar que o app não contém anúncios.
- [ ] Definir target audience e confirmar requisitos para crianças.
- [ ] Responder classificação de conteúdo/IARC.
- [ ] Preparar título, descrição curta, descrição completa e categoria.
- [ ] Enviar ícone, feature graphic e screenshots reais em temas/tamanhos
  exigidos.
- [ ] Definir países/regiões e dados de contato públicos.

### Testes e lançamento

- [ ] Criar faixa de teste interno e validar instalação via Play.
- [ ] Executar teste fechado quando exigido.
- [ ] Para conta pessoal nova sujeita à regra, manter pelo menos 12 testadores
  inscritos continuamente por 14 dias antes de solicitar produção.
- [ ] Solicitar acesso à produção quando elegível.
- [ ] Revisar Pre-launch report e corrigir somente problemas reproduzíveis.
- [ ] Testar atualização sobre a versão anterior sem limpar dados.
- [ ] Confirmar notificações e limites de segundo plano em Android 13, 14, 15 e
  16 quando houver aparelhos disponíveis.
- [ ] Acompanhar a migração dos plugins Flutter para Built-in Kotlin antes de uma
  futura atualização do Flutter que torne a migração obrigatória.
- [ ] Validar upload/download com arquivos de teste e apagar o conteúdo de
  revisão depois.

## Bloqueadores de publicação

Não enviar para produção enquanto houver placeholder na política, URL pública
indisponível, credencial de revisão inválida, Data Safety incompatível com o
comportamento real ou AAB sem validação de assinatura release.
