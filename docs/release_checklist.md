# Release, rollback e suporte

## Preparar e verificar

- [ ] Registre o commit, a versão e o build de `pubspec.yaml`, a versão de esquema em `LocalDatabase` e o ambiente. Ao preparar uma distribuição nova, use um `versionCode` compatível com a sequência de publicação.
- [ ] Rode as verificações do [README](../README.md#develop-and-verify-on-android). Confira o APK debug e o relatório de dependências do CI. Rode a [bancada no aparelho](testing_devices.md) separada da instalação de uso diário.
- [ ] Teste atualização sobre a versão anterior em uma instalação de bancada com preferências e checkpoints sintéticos. Para mudanças de esquema, confira cada migração aplicável e retome um checkpoint antigo. Preserve os vetores e contratos de serial, chave, metadados, chunks e versões usados por desktop e mobile.
- [ ] Configure `android/key.properties` e o keystore fora do Git e dos artefatos de CI. Compile `flutter build apk --release` para instalação direta ou `flutter build appbundle --release` para distribuição pela Play.
- [ ] Rode `apksigner verify` no APK, confira o identificador `com.matehfields.organessonium`, o build esperado e a ausência de `application-debuggable`. Compare a assinatura com a da instalação existente antes de usar `adb install -r`. Confira a abertura após a atualização e a preservação da configuração.
- [ ] Registre notas de release com mudanças visíveis, compatibilidade e cenários validados. Para publicação pela Play, use primeiro a faixa de teste interno e avance gradualmente após verificar falhas e suporte. Consulte o [checklist da Play](play-store/PLAY_STORE_RELEASE_CHECKLIST.md).

## Voltar após uma regressão

1. Pause a distribuição. Registre os builds afetados e se houve migração de banco, serial ou journal. Mantenha o APK, a revisão e o esquema da última versão estável.
2. Confira assinatura, regras de instalação do Android e compatibilidade com o banco e os dados remotos atuais. Valide o retorno primeiro em uma instalação descartável com dados representativos. Evite desinstalar ou limpar dados de uma instalação em uso, pois isso pode perder chaves, caches offline e checkpoints.
3. Se o APK anterior não puder ser instalado sobre o atual ou ler seu esquema, publique uma correção com código de versão mais alto e migração compatível. Reverta o código no Git com um commit rastreável e repita o roteiro de atualização.

## Reproduzir e investigar

- Anote versão/build, modelo, Android, modo do app, idioma, operação e passos. Reproduza com uma fixture de tamanho semelhante antes de usar um ambiente conectado.
- No app, faça o gesto de agitar até o painel de relato. Abra o formulário, visualize o diagnóstico redigido e compartilhe-o somente após consentimento. O e-mail abre um rascunho editável. Revise o que será compartilhado antes de confirmar no Android.
- Para falhas nativas ou ANR, colete `adb logcat` no intervalo do incidente. Tombstones e traces do sistema dependem do acesso permitido pelo aparelho. Revise e redija qualquer coleta do sistema antes de anexá-la. A captura Dart cobre as falhas que chegam aos handlers e pode perder eventos em encerramento abrupto.
- Mantenha o ticket e os artefatos livres de tokens, cabeçalhos de autorização, URLs assinadas, arquivos de recuperação, nomes de arquivos pessoais e caminhos privados.
