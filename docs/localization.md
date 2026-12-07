# Idiomas do Organessônium Android

O inglês de `lib/l10n/app_en.arb` define as chaves, descrições e tipos de placeholders. `lib/l10n/app_pt.arb` contém os textos em português do Brasil. A preferência gravada `pt-BR` continua válida e resolve para esse catálogo. Usar o código base `pt` evita duplicar as mensagens, pois o gerador exige um catálogo base quando há um arquivo regional.

O `MaterialApp` usa os delegates e a lista de idiomas de `AppLocalizations`. **Sistema** acompanha a lista de idiomas preferidos do aparelho e usa inglês quando nenhum é reconhecido. A seleção manual atualiza a interface aberta e preserva a navegação e as operações em andamento. Novas mensagens de transferência usam o idioma ativo. Uma mensagem de etapa já emitida muda quando chega o próximo texto da operação, e o histórico antigo conserva as mensagens gravadas.

## Adicionar um idioma

1. Copie as chaves de mensagem de `app_en.arb` para um arquivo como `app_es.arb` e ajuste `@@locale`. Traduza também `languageAutonym`, usado no seletor. Para uma variante regional, mantenha o catálogo base exigido pelo Flutter.
2. Preserve nomes e tipos dos placeholders. Use plurais ICU com os casos pertinentes e `other`. Mantenha os valores das chaves `select` e os nomes de canais e outros identificadores técnicos. As descrições `@chave` do inglês dão contexto aos tradutores.
3. Rode `flutter gen-l10n` e confira os avisos de mensagens ausentes. O resultado em `lib/l10n/generated` é regenerado pelo Flutter. A lista de idiomas do seletor vem dessa geração.
4. Rode `flutter test test/localization_test.dart`. Confira o novo idioma nas telas de configuração, biblioteca, detalhes e transferências em retrato, paisagem e com fonte ampliada. Inclua o idioma nos testes de paridade do catálogo quando ampliá-los.

Os erros conhecidos do Discord carregam códigos e argumentos para tradução na apresentação. Códigos HTTP, exceções técnicas e detalhes de diagnóstico de serviços e bibliotecas conservam seu texto de origem. Mensagens conhecidas do seletor de arquivos e de permissões do Android chegam à interface por código e usam o idioma do app.

Textos geridos pelo Android, como o nome do app no launcher e os rótulos padrão das notificações nativas, ficam em `android/app/src/main/res/values*/strings.xml`. Adicione os recursos do novo idioma nessa camada se precisar traduzir esses textos também.

O catálogo usa a [internacionalização oficial do Flutter](https://docs.flutter.dev/ui/internationalization).
